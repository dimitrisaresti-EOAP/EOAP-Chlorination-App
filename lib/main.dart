import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:dio_cache_interceptor_file_store/dio_cache_interceptor_file_store.dart';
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
import 'admin.dart';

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
  String pointId, pointName, photometer, chlorineAmount, chlorineUnit, notes, timestamp;
  String? photoPath;
  CheckRecord({
    required this.pointId, required this.pointName, required this.photometer,
    required this.chlorineAmount, required this.chlorineUnit, required this.notes,
    this.photoPath, required this.timestamp,
  });
  Map<String, dynamic> toJson() => {
    'pointId': pointId, 'pointName': pointName, 'photometer': photometer,
    'chlorineAmount': chlorineAmount, 'chlorineUnit': chlorineUnit,
    'notes': notes, 'photoPath': photoPath, 'timestamp': timestamp,
  };
  factory CheckRecord.fromJson(Map<String, dynamic> json) => CheckRecord(
    pointId: json['pointId'], pointName: json['pointName'], photometer: json['photometer'],
    chlorineAmount: json['chlorineAmount'], chlorineUnit: json['chlorineUnit'],
    notes: json['notes'], photoPath: json['photoPath'], timestamp: json['timestamp'],
  );
}

class MapHomeScreen extends StatefulWidget {
  const MapHomeScreen({super.key});
  @override
  State<MapHomeScreen> createState() => MapHomeScreenState();
}

class MapHomeScreenState extends State<MapHomeScreen> {
  final MapController mapController = MapController();
  CacheStore? cacheStore;
  String userName = '';
  List<MapPoint> points = [];
  Map<String, CheckRecord> todayRecords = {};
  Position? currentPosition;
  bool isSending = false;
  String get todayStr => DateFormat('dd-MM-yyyy').format(DateTime.now());

  @override
  void initState() {
    super.initState();
    initApp();
  }

  Future<void> initApp() async {
    final dir = await getApplicationDocumentsDirectory();
    setState(() {
      cacheStore = FileCacheStore('${dir.path}/mapCache');
    });
    await [Permission.location, Permission.camera, Permission.storage].request();
    await loadData();
    checkDailyUser();
    Geolocator.getPositionStream(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
    ).listen((pos) { if (mounted) setState(() => currentPosition = pos); });
  }

  Future<void> loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final pointsJson = prefs.getString('savedPoints');
    if (pointsJson != null) {
      final List decoded = jsonDecode(pointsJson);
      points = decoded.map((e) => MapPoint.fromJson(e)).toList();
    } else {
      points = [MapPoint(id: '1', name: 'Κεντρική Δεξαμενή (Δείγμα)', lat: 34.7754, lng: 32.4245)];
      await savePoints();
    }
    final recordsJson = prefs.getString('records$todayStr');
    if (recordsJson != null) {
      final Map<String, dynamic> decoded = jsonDecode(recordsJson);
      todayRecords = decoded.map((k, v) => MapEntry(k, CheckRecord.fromJson(v)));
    }
    setState(() {});
  }

  Future<void> savePoints() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('savedPoints', jsonEncode(points.map((e) => e.toJson()).toList()));
  }

  Future<void> saveTodayRecords() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('records$todayStr', jsonEncode(todayRecords.map((k, v) => MapEntry(k, v.toJson()))));
  }

  Future<void> checkDailyUser() async {
    final prefs = await SharedPreferences.getInstance();
    final savedDate = prefs.getString('userDate');
    final savedName = prefs.getString('userName');
    if (savedDate == todayStr && savedName != null && savedName.isNotEmpty) {
      setState(() => userName = savedName);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
        final ctrl = TextEditingController();
        showDialog(
          context: context, barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text('Καλημέρα! ($todayStr)'),
            content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Ονοματεπώνυμο')),
            actions: [
              ElevatedButton(
                onPressed: () async {
                  if (ctrl.text.trim().isNotEmpty) {
                    await prefs.setString('userDate', todayStr);
                    await prefs.setString('userName', ctrl.text.trim());
                    setState(() => userName = ctrl.text.trim());
                    Navigator.pop(ctx);
                  }
                },
                child: const Text('Συνέχεια'),
              ),
            ],
          ),
        );
      });
    }
  }

  void onPointTap(MapPoint point) async {
    Position? pos = currentPosition ?? await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
    double dist = Geolocator.distanceBetween(pos.latitude, pos.longitude, point.lat, point.lng);
    if (dist > 50.0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Εκτός εμβέλειας! Απέχετε ${dist.toStringAsFixed(0)}μ. Πλησιάστε στα 50μ.'),
        backgroundColor: Colors.red,
      ));
      return;
    }
    if (!mounted) return;
    openPointFormDialog(point);
  }

  void openPointFormDialog(MapPoint point) {
    final existing = todayRecords[point.id];
    final photoCtrl = TextEditingController(text: existing?.photometer ?? '');
    final chlCtrl = TextEditingController(text: existing?.chlorineAmount ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    String unit = existing?.chlorineUnit ?? 'g';
    String? photoPath = existing?.photoPath;

    showDialog(
      context: context, barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(point.name, style: const TextStyle(fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: photoCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: '1. Ένδειξη φωτομέτρου (mg/L)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(flex: 2, child: TextField(
                  controller: chlCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: '2. Χλώριο', border: OutlineInputBorder()),
                )),
                const SizedBox(width: 8),
                Expanded(flex: 1, child: DropdownButtonFormField<String>(
                  value: unit, decoration: const InputDecoration(border: OutlineInputBorder()),
                  items: const [DropdownMenuItem(value: 'g', child: Text('g')), DropdownMenuItem(value: 'Μπιτόνια', child: Text('Μπιτόνια'))],
                  onChanged: (v) => setDialogState(() => unit = v!),
                )),
              ]),
              const SizedBox(height: 10),
              TextField(controller: notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: '3. Παρατηρήσεις', border: OutlineInputBorder())),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: photoPath != null ? Colors.green : Colors.orange, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 48)),
                icon: const Icon(Icons.camera_alt),
                label: Text(photoPath != null ? 'Φωτογραφία ΟΚ (Πάτα για νέα)' : 'Λήψη Φωτογραφίας'),
                onPressed: () async {
                  final XFile? photo = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 75);
                  if (photo != null) {
                    final dir = await getApplicationDocumentsDirectory();
                    final dayDir = Directory('${dir.path}/photos$todayStr');
                    if (!await dayDir.exists()) await dayDir.create(recursive: true);
                    final safeName = point.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
                    final target = '${dayDir.path}/$safeName.jpg';
                    if (await File(target).exists()) await File(target).delete();
                    await File(photo.path).copy(target);
                    setDialogState(() => photoPath = target);
                  }
                },
              ),
            ]),

            ),
actions: [
TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Ακύρωση')),
ElevatedButton(
onPressed: () async {
if (photoCtrl.text.isEmpty || chlCtrl.text.isEmpty || photoPath == null) {
ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Συμπληρώστε όλα τα πεδία & φωτογραφία!'), backgroundColor: Colors.red));
return;
}
todayRecords[point.id] = CheckRecord(
pointId: point.id, pointName: point.name, photometer: photoCtrl.text.trim(),
chlorineAmount: chlCtrl.text.trim(), chlorineUnit: unit, notes: notesCtrl.text.trim(),
photoPath: photoPath, timestamp: DateFormat('HH:mm').format(DateTime.now()),
);
await saveTodayRecords();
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
Future sendEndOfDayReport() async {
final prefs = await SharedPreferences.getInstance();
final senderEmail = prefs.getString('senderEmail') ?? '';
final senderPass = prefs.getString('senderPass') ?? '';
final recipientsStr = prefs.getString('recipientEmails') ?? '';
if (senderEmail.isEmpty || senderPass.isEmpty || recipientsStr.isEmpty) {
ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ρυθμίστε τα Emails από το γρανάζι!'), backgroundColor: Colors.red));
return;
}
setState(() => isSending = true);
try {
final dir = await getApplicationDocumentsDirectory();
final safeUser = userName.replaceAll(RegExp(r'[\/:*?"<>|]'), '-');
final csv = StringBuffer()..write('\uFEFF')..writeln('Σημείο;Κατάσταση;Φωτόμετρο (mg/L);Προσθήκη Χλωρίου;Παρατηρήσεις;Ώρα');
List missing = [];
for (var p in points) {
final rec = todayRecords[p.id];
if (rec != null && rec.photoPath != null) {
csv.writeln('${p.name};ΟΚ;${rec.photometer};${rec.chlorineAmount} ${rec.chlorineUnit};${rec.notes.replaceAll(';', ',')};${rec.timestamp}');
} else {
missing.add(p.name);
csv.writeln('${p.name};ΕΚΚΡΕΜΕΙ;;;;');
}
}
final csvFile = File('${dir.path}/${safeUser}-$todayStr.csv')..writeAsStringSync(csv.toString(), encoding: utf8);
final zipFile = File('${dir.path}/${safeUser}-$todayStr.zip');
if (await zipFile.exists()) await zipFile.delete();
final encoder = ZipFileEncoder()..create(zipFile.path);
final dayDir = Directory('${dir.path}/photos$todayStr');
if (await dayDir.exists()) {
for (var f in dayDir.listSync().whereType()) { encoder.addFile(f); }
}
encoder.close();
final recipients = recipientsStr.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
final missingTxt = missing.isEmpty ? 'Όλα τα σημεία ελέγχθηκαν!' : 'ΔΕΝ ελέγχθηκαν / χωρίς φωτογραφία:\n- ${missing.join('\n- ')}';
final msg = Message()
..from = Address(senderEmail, 'ΕΟΑΠ - $userName')
..recipients.addAll(recipients)
..subject = 'Αναφορά Χλωρίου ΕΟΑΠ - $userName - $todayStr'
..text = 'Χρήστης: $userName\nΗμερομηνία: $todayStr\nΟλοκληρωμένα: ${todayRecords.length}/${points.length}\n\n$missingTxt'
..attachments = [FileAttachment(csvFile), FileAttachment(zipFile)];
await send(msg, gmail(senderEmail, senderPass));
if (!mounted) return;
ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Εστάλη επιτυχώς!'), backgroundColor: Colors.green));
} catch (e) {
if (!mounted) return;
ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Σφάλμα: $e'), backgroundColor: Colors.red));
} finally {
if (mounted) setState(() => isSending = false);
}
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(
title: Text('ΕΟΑΠ • $userName'),
actions: [
IconButton(icon: const Icon(Icons.my_location), onPressed: () {
if (currentPosition != null) mapController.move(LatLng(currentPosition!.latitude, currentPosition!.longitude), 15);
}),
IconButton(icon: const Icon(Icons.settings), onPressed: () {
final pinCtrl = TextEditingController();
showDialog(context: context, builder: (ctx) => AlertDialog(
title: const Text('PIN Διαχειριστή'),
content: TextField(controller: pinCtrl, obscureText: true, keyboardType: TextInputType.number),
actions: [
TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Άκυρο')),
ElevatedButton(onPressed: () {
if (pinCtrl.text == '1234') {
Navigator.pop(ctx);
Navigator.push(context, MaterialPageRoute(builder: (BuildContext ctx2) => AdminScreen(
points: points, onPointsUpdated: (np) async { setState(() => points = np); await savePoints(); },
)));
}
}, child: const Text('Είσοδος')),
],
));
}),
],
),
body: SafeArea(
child: cacheStore == null
? const Center(child: CircularProgressIndicator())
: Stack(children: [
FlutterMap(
mapController: mapController,
options: MapOptions(initialCenter: points.isNotEmpty ? LatLng(points.first.lat, points.first.lng) : const LatLng(34.7754, 32.4245), initialZoom: 13.0),
children: [
TileLayer(
urlTemplate: 'arcgisonline.com{z}/{y}/{x}',
tileProvider: CachedTileProvider(store: cacheStore!),
),
MarkerLayer(markers: [
if (currentPosition != null)
Marker(point: LatLng(currentPosition!.latitude, currentPosition!.longitude), width: 30, height: 30, child: const Icon(Icons.navigation, color: Colors.blue, size: 30)),
...points.map((p) => Marker(
point: LatLng(p.lat, p.lng), width: 110, height: 70,
child: GestureDetector(
onTap: () => onPointTap(p),
child: Column(children: [
Container(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), decoration: BoxDecoration(color: Colors.white.withOpacity(0.9), borderRadius: BorderRadius.circular(4)),
child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold))),
Icon(Icons.location_on, color: todayRecords.containsKey(p.id) ? Colors.green : Colors.red, size: 40),
]),
),
)),
]),
],
),
Positioned(bottom: 16, left: 16, right: 16, child: ElevatedButton.icon(
style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade800, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 16)),
icon: isSending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)) : const Icon(Icons.send),
label: Text(isSending ? 'Αποστολή...' : 'Αποστολή Τέλους Ημέρας (${todayRecords.length}/${points.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
onPressed: isSending ? null : sendEndOfDayReport,
)),
]),
),
);
}
}
