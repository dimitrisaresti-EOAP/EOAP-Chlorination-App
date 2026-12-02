import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cache/flutter_map_cache.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:mailer/mailer.dart';
import 'package:mailer/smtp_server.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart' as xml;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EoapApp());
}

class EoapApp extends StatelessWidget {
  const EoapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ΕΟΑΠ Έλεγχος Χλωρίου',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(primarySwatch: Colors.blue, useMaterial3: true),
      home: const MapHomeScreen(),
    );
  }
}

class MapPoint {
  String id;
  String name;
  double lat;
  double lng;

  MapPoint({required this.id, required this.name, required this.lat, required this.lng});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'lat': lat, 'lng': lng};
  factory MapPoint.fromJson(Map<String, dynamic> json) =>
      MapPoint(id: json['id'], name: json['name'], lat: json['lat'], lng: json['lng']);
}

class CheckRecord {
  String pointId;
  String pointName;
  String photometer;
  String chlorineAmount;
  String chlorineUnit;
  String notes;
  String? photoPath;
  String timestamp;

  CheckRecord({
    required this.pointId,
    required this.pointName,
    required this.photometer,
    required this.chlorineAmount,
    required this.chlorineUnit,
    required this.notes,
    this.photoPath,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'pointId': pointId,
        'pointName': pointName,
        'photometer': photometer,
        'chlorineAmount': chlorineAmount,
        'chlorineUnit': chlorineUnit,
        'notes': notes,
        'photoPath': photoPath,
        'timestamp': timestamp,
      };

  factory CheckRecord.fromJson(Map<String, dynamic> json) => CheckRecord(
        pointId: json['pointId'],
        pointName: json['pointName'],
        photometer: json['photometer'],
        chlorineAmount: json['chlorineAmount'],
        chlorineUnit: json['chlorineUnit'],
        notes: json['notes'],
        photoPath: json['photoPath'],
        timestamp: json['timestamp'],
      );
}

class MapHomeScreen extends StatefulWidget {
  const MapHomeScreen({super.key});

  @override
  State<MapHomeScreen> createState() => _MapHomeScreenState();
}

class _MapHomeScreenState extends State<MapHomeScreen> {
  final MapController _mapController = MapController();
  final CacheStore _cacheStore = MemCacheStore();

  String _userName = '';
  List<MapPoint> _points = [];
  Map<String, CheckRecord> _todayRecords = {};
  Position? _currentPosition;
  bool _isSending = false;

  String get _todayStr => DateFormat('dd-MM-yyyy').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    await [Permission.location, Permission.camera, Permission.storage].request();
    await _loadData();
    _checkDailyUser();
    _startLocationUpdates();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final pointsJson = prefs.getString('saved_points');
    if (pointsJson != null) {
      final List decoded = jsonDecode(pointsJson);
      _points = decoded.map((e) => MapPoint.fromJson(e)).toList();
    } else {
      _points = [
        MapPoint(id: '1', name: 'Κεντρική Δεξαμενή (Δείγμα)', lat: 34.7754, lng: 32.4245),
      ];
      await _savePoints();
    }

    final recordsJson = prefs.getString('records_$_todayStr');
    if (recordsJson != null) {
      final Map<String, dynamic> decoded = jsonDecode(recordsJson);
      _todayRecords = decoded.map((k, v) => MapEntry(k, CheckRecord.fromJson(v)));
    }
    setState(() {});
  }

  Future<void> _savePoints() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_points', jsonEncode(_points.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveTodayRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = _todayRecords.map((k, v) => MapEntry(k, v.toJson()));
    await prefs.setString('records_$_todayStr', jsonEncode(encoded));
  }

  Future<void> _checkDailyUser() async {
    final prefs = await SharedPreferences.getInstance();
    final savedDate = prefs.getString('user_date');
    final savedName = prefs.getString('user_name');

    if (savedDate == _todayStr && savedName != null && savedName.isNotEmpty) {
      setState(() => _userName = savedName);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _askUserNameDialog());
    }
  }

  void _askUserNameDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('Καλημέρα! ($_todayStr)'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Εισάγετε το Ονοματεπώνυμό σας',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () async {
              if (controller.text.trim().isNotEmpty) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('user_date', _todayStr);
                await prefs.setString('user_name', controller.text.trim());
                setState(() => _userName = controller.text.trim());
                Navigator.pop(ctx);
              }
            },
            child: const Text('Συνέχεια'),
          ),
        ],
      ),
    );
  }

  void _startLocationUpdates() {
    Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
    ).listen((pos) {
      if (mounted) setState(() => _currentPosition = pos);
    });
  }

  void _onPointTap(MapPoint point) async {
    Position? pos = _currentPosition;
    pos ??= await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);

    double distanceInMeters = Geolocator.distanceBetween(
      pos.latitude,
      pos.longitude,
      point.lat,
      point.lng,
    );

    if (distanceInMeters > 50.0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Εκτός εμβέλειας! Απέχετε ${distanceInMeters.toStringAsFixed(0)}μ. Πλησιάστε στα 50μ.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (!mounted) return;
    _openPointFormDialog(point);
  }

    void _openPointFormDialog(MapPoint point) {
    final existing = _todayRecords[point.id];
    final photoController = TextEditingController(text: existing?.photometer ?? '');
    final chlorineController = TextEditingController(text: existing?.chlorineAmount ?? '');
    final notesController = TextEditingController(text: existing?.notes ?? '');
    String selectedUnit = existing?.chlorineUnit ?? 'g';
    String? currentPhotoPath = existing?.photoPath;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(point.name, style: const TextStyle(fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: photoController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: '1. Ένδειξη φωτομέτρου (mg/L)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: chlorineController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: '2. Προσθήκη χλωρίου',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 1,
                      child: DropdownButtonFormField<String>(
                        value: selectedUnit,
                        decoration: const InputDecoration(border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: 'g', child: Text('g')),
                          DropdownMenuItem(value: 'Μπιτόνια', child: Text('Μπιτόνια')),
                        ],
                        onChanged: (val) => setDialogState(() => selectedUnit = val!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: '3. Παρατηρήσεις',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: currentPhotoPath != null ? Colors.green : Colors.orange,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  icon: const Icon(Icons.camera_alt),
                  label: Text(
                    currentPhotoPath != null
                        ? 'Φωτογραφία ΟΚ (Πάτα για νέα)'
                        : 'Λήψη Φωτογραφίας (Υποχρεωτικό)',
                  ),
                  onPressed: () async {
                    final picker = ImagePicker();
                    final XFile? photo = await picker.pickImage(
                      source: ImageSource.camera,
                      imageQuality: 75,
                    );
                    if (photo != null) {
                      final dir = await getApplicationDocumentsDirectory();
                      final dayDir = Directory('${dir.path}/photos_$_todayStr');
                      if (!await dayDir.exists()) await dayDir.create(recursive: true);

                      final safeName = point.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
                      final targetPath = '${dayDir.path}/$safeName.jpg';

                      final oldFile = File(targetPath);
                      if (await oldFile.exists()) {
                        await oldFile.delete();
                      }

                      await File(photo.path).copy(targetPath);
                      setDialogState(() => currentPhotoPath = targetPath);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Ακύρωση')),
            ElevatedButton(
              onPressed: () async {
                if (photoController.text.isEmpty ||
                    chlorineController.text.isEmpty ||
                    currentPhotoPath == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Συμπληρώστε φωτόμετρο, χλώριο και βγάλτε φωτογραφία!'),
                      backgroundColor: Colors.red,
                    ),
                  );
                  return;
                }

                _todayRecords[point.id] = CheckRecord(
                  pointId: point.id,
                  pointName: point.name,
                  photometer: photoController.text.trim(),
                  chlorineAmount: chlorineController.text.trim(),
                  chlorineUnit: selectedUnit,
                  notes: notesController.text.trim(),
                  photoPath: currentPhotoPath,
                  timestamp: DateFormat('HH:mm').format(DateTime.now()),
                );

                await _saveTodayRecords();
                setState(() {});
                Navigator.pop(ctx);
              },
              child: const Text('Αποθήκευση'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _sendEndOfDayReport() async {
    final prefs = await SharedPreferences.getInstance();
    final senderEmail = prefs.getString('sender_email') ?? '';
    final senderPass = prefs.getString('sender_pass') ?? '';
    final recipientsStr = prefs.getString('recipient_emails') ?? '';

    if (senderEmail.isEmpty || senderPass.isEmpty || recipientsStr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ρυθμίστε πρώτα τα Emails από το γρανάζι (Διαχείριση)!'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isSending = true);

    try {
      final dir = await getApplicationDocumentsDirectory();
      final safeUser = _userName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      final csvBuffer = StringBuffer();
      csvBuffer.write('\uFEFF');
      csvBuffer.writeln('Σημείο;Κατάσταση;Φωτόμετρο (mg/L);Προσθήκη Χλωρίου;Παρατηρήσεις;Ώρα');

      List<String> missingPoints = [];

      for (var p in _points) {
        final rec = _todayRecords[p.id];
        if (rec != null && rec.photoPath != null) {
          csvBuffer.writeln(
            '${p.name};ΟΚ;${rec.photometer};${rec.chlorineAmount} ${rec.chlorineUnit};${rec.notes.replaceAll(';', ',')};${rec.timestamp}',
          );
        } else {
          missingPoints.add(p.name);
          csvBuffer.writeln('${p.name};ΕΚΚΡΕΜΕΙ;;;;');
        }
      }

      final csvFile = File('${dir.path}/${safeUser}_$_todayStr.csv');
      await csvFile.writeAsString(csvBuffer.toString(), encoding: utf8);

      final zipFile = File('${dir.path}/${safeUser}_$_todayStr.zip');
      if (await zipFile.exists()) await zipFile.delete();

      final encoder = ZipFileEncoder();
      encoder.create(zipFile.path);
      final dayDir = Directory('${dir.path}/photos_$_todayStr');
      if (await dayDir.exists()) {
        for (var entity in dayDir.listSync()) {
          if (entity is File) encoder.addFile(entity);
        }
      }
      encoder.close();

      final smtpServer = gmail(senderEmail, senderPass);
      final recipients = recipientsStr
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      String missingText = missingPoints.isEmpty
          ? 'Όλα τα σημεία ελέγχθηκαν και φωτογραφήθηκαν επιτυχώς!'
          : 'ΠΡΟΣΟΧΗ - Τα ακόλουθα σημεία ΔΕΝ ελέγχθηκαν / δεν έχουν φωτογραφία:\n- ${missingPoints.join('\n- ')}';

      final message = Message()
        ..from = Address(senderEmail, 'Εφαρμογή ΕΟΑΠ - $_userName')
        ..recipients.addAll(recipients)
        ..subject = 'Αναφορά Χλωρίου ΕΟΑΠ - $_userName - $_todayStr'
        ..text = 'Χρήστης: $_userName\nΗμερομηνία: $_todayStr\n'
            'Ολοκληρωμένα σημεία: ${_todayRecords.length} από ${_points.length}\n\n'
            '$missingText\n\n'
            'Επισυνάπτονται το αρχείο Excel (CSV) και οι φωτογραφίες (ZIP).'
        ..attachments = [
          FileAttachment(csvFile),
          FileAttachment(zipFile),
        ];

      await send(message, smtpServer);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Η αναφορά στάλθηκε επιτυχώς σε όλους τους παραλήπτες!'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Σφάλμα αποστολής: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _openAdminPrompt() {
    final pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Πρόσβαση Διαχειριστή'),
        content: TextField(
          controller: pinCtrl,

          obscureText: true,
keyboardType: TextInputType.number,
decoration: const InputDecoration(labelText: 'Κωδικός PIN (Προεπιλογή: 1234)'),
),
actions: [
TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Άκυρο')),
ElevatedButton(
onPressed: () {
if (pinCtrl.text == '1234') {
Navigator.pop(ctx);
Navigator.push(
context,
MaterialPageRoute(
builder: (_) => AdminScreen(
points: _points,
onPointsUpdated: (newPoints) async {
setState(() => _points = newPoints);
await _savePoints();
},
),
),
);
}
},
child: const Text('Είσοδος'),
),
],
),
);
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(
title: Text('ΕΟΑΠ • $_userName'),
actions: [
IconButton(
icon: const Icon(Icons.my_location),
tooltip: 'Η θέση μου',
onPressed: () {
if (_currentPosition != null) {
_mapController.move(
LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
15,
);
}
},
),
IconButton(
icon: const Icon(Icons.settings),
tooltip: 'Διαχείριση',
onPressed: _openAdminPrompt,
),
],
),
body: Stack(
children: [
FlutterMap(
mapController: _mapController,
options: MapOptions(
initialCenter: _points.isNotEmpty
? LatLng(_points.first.lat, _points.first.lng)
: const LatLng(34.7754, 32.4245),
initialZoom: 12.5,
),
children: [
TileLayer(
urlTemplate: 'openstreetmap.org{z}/{x}/{y}.png',
userAgentPackageName: 'com.eoap.chlorine',
tileProvider: CachedTileProvider(store: _cacheStore),
),
MarkerLayer(
markers: [
if (_currentPosition != null)
Marker(
point: LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
width: 30,
height: 30,
child: const Icon(Icons.navigation, color: Colors.blue, size: 30),
),
..._points.map((p) {
final isDone = _todayRecords.containsKey(p.id);
return Marker(
point: LatLng(p.lat, p.lng),
width: 110,
height: 70,
child: GestureDetector(
onTap: () => _onPointTap(p),
child: Column(
children: [
Container(
padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
decoration: BoxDecoration(
color: Colors.white.withOpacity(0.9),
borderRadius: BorderRadius.circular(4),
),
child: Text(
p.name,
maxLines: 1,
overflow: TextOverflow.ellipsis,
style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
),
),
Icon(
Icons.location_on,
color: isDone ? Colors.green : Colors.red,
size: 40,
),
],
),
),
);
}),
],
),
],
),
Positioned(
bottom: 20,
left: 16,
right: 16,
child: ElevatedButton.icon(
style: ElevatedButton.styleFrom(
backgroundColor: Colors.blue.shade800,
foregroundColor: Colors.white,
padding: const EdgeInsets.symmetric(vertical: 16),
),
icon: _isSending
? const SizedBox(
width: 20,
height: 20,
child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
)
: const Icon(Icons.send),
label: Text(
_isSending
? 'Αποστολή σε εξέλιξη...'
: 'Αποστολή Τέλους Ημέρας (${_todayRecords.length}/${_points.length})',
style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
),
onPressed: _isSending ? null : _sendEndOfDayReport,
),
),
],
),
);
}
}
