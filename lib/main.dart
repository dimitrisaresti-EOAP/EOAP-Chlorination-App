class AdminScreen extends StatefulWidget {
  final List<MapPoint> points;
  final Function(List<MapPoint>) onPointsUpdated;

  const AdminScreen({super.key, required this.points, required this.onPointsUpdated});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  late List<MapPoint> _localPoints;

  @override
  void initState() {
    super.initState();
    _localPoints = List.from(widget.points);
  }

  void _configureRecipients() async {
    final prefs = await SharedPreferences.getInstance();
    final ctrl = TextEditingController(text: prefs.getString('recipient_emails') ?? '');

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('1. Emails Παραληπτών'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Γράψτε 2-3 emails χωρισμένα με κόμμα (,)',
            hintText: 'email1@eoap.org.cy, email2@eoap.org.cy',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Άκυρο')),
          ElevatedButton(
            onPressed: () async {
              await prefs.setString('recipient_emails', ctrl.text.trim());
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Οι παραλήπτες αποθηκεύτηκαν!')),
              );
            },
            child: const Text('Αποθήκευση'),
          ),
        ],
      ),
    );
  }

  void _managePointsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.75,
            child: Column(
              children: [
                const Text('2. Διαχείριση Σημείων Χάρτη',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.upload_file),
                        label: const Text('Εισαγωγή KML'),
                        onPressed: () async {
                          final result = await FilePicker.platform.pickFiles(type: FileType.any);
                          if (result != null && result.files.single.path != null) {
                            final file = File(result.files.single.path!);
                            final content = await file.readAsString();
                            final doc = xml.XmlDocument.parse(content);
                            final placemarks = doc.findAllElements('Placemark');

                            List<MapPoint> imported = [];
                            int counter = 1;
                            for (var pm in placemarks) {
                              final nameEl = pm.findElements('name').firstOrNull;
                              final coordEl = pm.findAllElements('coordinates').firstOrNull;
                              if (nameEl != null && coordEl != null) {
                                final parts = coordEl.innerText.trim().split(',');
                                if (parts.length >= 2) {
                                  final lng = double.tryParse(parts[0].trim());
                                  final lat = double.tryParse(parts[1].trim());
                                  if (lat != null && lng != null) {
                                    imported.add(MapPoint(
                                      id: '${DateTime.now().millisecondsSinceEpoch}_$counter',
                                      name: nameEl.innerText.trim(),
                                      lat: lat,
                                      lng: lng,
                                    ));
                                    counter++;
                                  }
                                }
                              }
                            }
                            if (imported.isNotEmpty) {
                              setSheetState(() => _localPoints = imported);
                              widget.onPointsUpdated(_localPoints);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Εισήχθησαν ${imported.length} σημεία!')),
                              );
                            }
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.add_location_alt),
                        label: const Text('+ Νέο Σημείο'),
                        onPressed: () => _addOrEditPointDialog(null, setSheetState),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24),
                Expanded(
                  child: ListView.builder(
                    itemCount: _localPoints.length,
                    itemBuilder: (context, index) {
                      final p = _localPoints[index];
                      return ListTile(
                        title: Text(p.name),
                        subtitle: Text('${p.lat.toStringAsFixed(5)}, ${p.lng.toStringAsFixed(5)}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () => _addOrEditPointDialog(p, setSheetState),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: () {
                                setSheetState(() => _localPoints.removeAt(index));
                                widget.onPointsUpdated(_localPoints);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _addOrEditPointDialog(MapPoint? existing, StateSetter setSheetState) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final coordsCtrl = TextEditingController(
      text: existing != null ? '${existing.lat}, ${existing.lng}' : '',
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Προσθήκη Σημείου' : 'Επεξεργασία Σημείου'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Όνομα Σημείου (Pin)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: coordsCtrl,
              decoration: const InputDecoration(
                labelText: 'Συντεταγμένες (Lat, Lng)',
                hintText: 'π.χ. 34.7754, 32.4245',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Άκυρο')),
          ElevatedButton(
            onPressed: () {
              final parts = coordsCtrl.text.split(',');
              if (nameCtrl.text.isNotEmpty && parts.length == 2) {
                final lat = double.tryParse(parts[0].trim());
                final lng = double.tryParse(parts[1].trim());
                if (lat != null && lng != null) {
                  setSheetState(() {
                    if (existing == null) {
                      _localPoints.add(MapPoint(
                        id: DateTime.now().millisecondsSinceEpoch.toString(),
                        name: nameCtrl.text.trim(),
                        lat: lat,
                        lng: lng,
                      ));
                    } else {
                      existing.name = nameCtrl.text.trim();
                      existing.lat = lat;
                      existing.lng = lng;
                    }
                  });
                  widget.onPointsUpdated(_localPoints);
                  Navigator.pop(ctx);
                }
              }
            },
            child: const Text('Αποθήκευση'),
          ),
        ],
      ),
    );
  }

  void _configureSender() async {
    final prefs = await SharedPreferences.getInstance();
    final emailCtrl = TextEditingController(text: prefs.getString('sender_email') ?? '');
    final passCtrl = TextEditingController(text: prefs.getString('sender_pass') ?? '');

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('3. Email Αποστολής (Gmail)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: emailCtrl,
              decoration: const InputDecoration(
                labelText: 'Λογαριασμός Gmail αποστολής',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passCtrl,
              obscureText: true,
              decoration: const InputDecoration(
labelText: 'Κωδικός Εφαρμογής (16ψήφιο App Password)',
border: OutlineInputBorder(),
),
),
],
),
actions: [
TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Άκυρο')),
ElevatedButton(
onPressed: () async {
await prefs.setString('sender_email', emailCtrl.text.trim());
await prefs.setString('sender_pass', passCtrl.text.trim());
Navigator.pop(ctx);
ScaffoldMessenger.of(context).showSnackBar(
const SnackBar(content: Text('Τα στοιχεία αποστολέα αποθηκεύτηκαν!')),
);
},
child: const Text('Αποθήκευση'),
),
],
),
);
}
@override
Widget build(BuildContext context) {
return Scaffold(
appBar: AppBar(title: const Text('Διαχείριση Εφαρμογής')),
body: Padding(
padding: const EdgeInsets.all(20),
child: Column(
crossAxisAlignment: CrossAxisAlignment.stretch,
children: [
ElevatedButton.icon(
style: ElevatedButton.styleFrom(padding: const EdgeInsets.all(18)),
icon: const Icon(Icons.mark_email_read, size: 28),
label: const Text('1. Emails Παραληπτών (2-3 Emails)', style: TextStyle(fontSize: 16)),
onPressed: _configureRecipients,
),
const SizedBox(height: 16),
ElevatedButton.icon(
style: ElevatedButton.styleFrom(padding: const EdgeInsets.all(18)),
icon: const Icon(Icons.map, size: 28),
label: const Text('2. Σημεία Χάρτη (KML & Χειροκίνητα)', style: TextStyle(fontSize: 16)),
onPressed: _managePointsSheet,
),
const SizedBox(height: 16),
ElevatedButton.icon(
style: ElevatedButton.styleFrom(padding: const EdgeInsets.all(18)),
icon: const Icon(Icons.outbox, size: 28),
label: const Text('3. Email Αποστολής (Gmail)', style: TextStyle(fontSize: 16)),
onPressed: _configureSender,
),
],
),
),
);
}
}
