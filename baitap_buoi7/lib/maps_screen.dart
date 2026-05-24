import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'OSRM Navigator',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        fontFamily: 'Roboto',
        brightness: Brightness.light,
        scaffoldBackgroundColor: Colors.white,
      ),
      home: const MapScreen(),
    );
  }
}

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  GoogleMapController? mapController;
  LatLng? start;
  LatLng? end;
  final Set<Marker> markers = {};
  final Set<Polyline> polylines = {};

  final startController = TextEditingController();
  final endController = TextEditingController();

  String distance = "";
  String duration = "";
  String vehicle = "driving"; // driving, walking, cycling

  Database? db;

  @override
  void initState() {
    super.initState();
    initDB();
  }

  // ================= DATABASE =================
  Future<void> initDB() async {
    db = await openDatabase(
      p.join(await getDatabasesPath(), "routes.db"),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE routes(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start TEXT,
            end TEXT,
            distance TEXT,
            duration TEXT,
            vehicle TEXT
          )
        ''');
      },
    );
  }

  // ================= LOCATION =================
  Future<void> getCurrentLocation() async {
    await Geolocator.requestPermission();
    final pos = await Geolocator.getCurrentPosition();
    setState(() {
      start = LatLng(pos.latitude, pos.longitude);
      markers.removeWhere((m) => m.markerId.value == "start");
      markers.add(
        Marker(
          markerId: const MarkerId("start"),
          position: start!,
          infoWindow: const InfoWindow(title: "Vị trí của bạn"),
        ),
      );
    });
    mapController?.animateCamera(CameraUpdate.newLatLng(start!));
  }

  // ================= TAP ON MAP =================
  void onMapTap(LatLng pos) {
    setState(() {
      if (start == null) {
        start = pos;
        markers.add(Marker(markerId: const MarkerId("start"), position: pos));
      } else if (end == null) {
        end = pos;
        markers.add(Marker(markerId: const MarkerId("end"), position: pos));
      } else {
        // Reset route
        start = pos;
        end = null;
        markers.clear();
        polylines.clear();
        markers.add(Marker(markerId: const MarkerId("start"), position: pos));
        distance = "";
        duration = "";
      }
    });
  }

  // ================= GEOCODING (Nominatim) =================
  Future<LatLng?> geocode(String address) async {
    final url = Uri.parse(
      "https://nominatim.openstreetmap.org/search?q=${Uri.encodeComponent(address)}&format=json&limit=1",
    );
    final res = await http.get(url, headers: {"User-Agent": "FlutterApp"});
    final data = jsonDecode(res.body);
    if (data is! List || data.isEmpty) return null;
    return LatLng(
      double.parse(data[0]["lat"]),
      double.parse(data[0]["lon"]),
    );
  }

  // ================= OSRM ROUTE (FIXED URL) =================
  Future<void> getRoute() async {
    if (start == null || end == null) return;

    final url = Uri.parse(
      "https://router.project-osrm.org/route/v1/$vehicle/"
      "${start!.longitude},${start!.latitude};"
      "${end!.longitude},${end!.latitude}"
      "?overview=full&geometries=geojson",
    );

    try {
      final res = await http.get(url);
      final data = jsonDecode(res.body);

      if (res.statusCode != 200 || data["routes"] == null || data["routes"].isEmpty) {
        debugPrint("OSRM error: ${res.body}");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Không tìm thấy đường đi")),
          );
        }
        return;
      }

      final route = data["routes"][0];
      final coords = route["geometry"]["coordinates"];

      final List<LatLng> points = (coords as List)
          .map((c) => LatLng(
                (c[1] as num).toDouble(),
                (c[0] as num).toDouble(),
              ))
          .toList();

      // Điều chỉnh thời gian cho thực tế (UI demo)
      double factor = 1.0;
      if (vehicle == "walking") factor = 1.3;
      if (vehicle == "cycling") factor = 1.1;

      setState(() {
       polylines.add(
          Polyline(
            polylineId: const PolylineId("route"),
            points: points,
            width: 5,
            color: Colors.blue.shade700,
    // KHÔNG dùng pattern để tránh lỗi
          ),
        );
        distance = "${(route["distance"] / 1000).toStringAsFixed(1)} km";
        duration = "${((route["duration"] / 60) * factor).toStringAsFixed(0)} phút";
      });
    } catch (e) {
      debugPrint("Route error: $e");
    }
  }

  // ================= SEARCH BY ADDRESS =================
  Future<void> findByAddress() async {
    if (startController.text.isEmpty || endController.text.isEmpty) return;

    final s = await geocode(startController.text);
    final e = await geocode(endController.text);

    if (s == null || e == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Không tìm thấy địa chỉ")),
        );
      }
      return;
    }

    setState(() {
      start = s;
      end = e;
      markers.clear();
      polylines.clear();
      markers.add(Marker(markerId: const MarkerId("start"), position: s));
      markers.add(Marker(markerId: const MarkerId("end"), position: e));
    });
    await getRoute();
  }

  // ================= SAVE TO DATABASE =================
  Future<void> saveRoute() async {
    if (start == null || end == null) return;
    if (distance.isEmpty || duration.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Hãy tìm đường trước khi lưu")),
      );
      return;
    }
    await db?.insert("routes", {
      "start": startController.text,
      "end": endController.text,
      "distance": distance,
      "duration": duration,
      "vehicle": vehicle,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Đã lưu lộ trình")),
      );
    }
  }

  // ================= SHOW SAVED ROUTES =================
  Future<void> showSaved() async {
    final data = await db?.query("routes") ?? [];
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.8,
        expand: false,
        builder: (context, scrollController) => Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              "Lộ trình đã lưu",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const Divider(),
            Expanded(
              child: ListView.separated(
                controller: scrollController,
                itemCount: data.length,
                separatorBuilder: (_, __) => const Divider(height: 0),
                itemBuilder: (ctx, i) {
                  final e = data[i];
                  return ListTile(
                    leading: const Icon(Icons.route, color: Colors.blue),
                    title: Text("${e["start"]} → ${e["end"]}"),
                    subtitle: Text(
                        "${e["distance"]} - ${e["duration"]} - ${_vehicleName(e["vehicle"])}"),
                    trailing: const Icon(Icons.history),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

 String _vehicleName(dynamic vehicleValue) {
  final v = vehicleValue?.toString() ?? "";
  switch (v) {
    case "driving": return "Ô tô";
    case "walking": return "Đi bộ";
    case "cycling": return "Xe máy";
    default: return "";
  }
}

  // ================= UI =================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          GoogleMap(
            initialCameraPosition: const CameraPosition(
              target: LatLng(10.762622, 106.660172),
              zoom: 13,
            ),
            onMapCreated: (c) => mapController = c,
            markers: markers,
            polylines: polylines,
            onTap: onMapTap,
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
          ),

          // Overlay top card
          Positioned(
            top: 40,
            left: 16,
            right: 16,
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(24),
              color: Colors.white.withOpacity(0.95),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.route, color: Colors.blue),
                        const SizedBox(width: 8),
                        const Text(
                          "Tìm lộ trình",
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        Text(
                          "OSRM",
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: startController,
                      decoration: InputDecoration(
                        hintText: "Điểm đi",
                        prefixIcon: const Icon(Icons.my_location, size: 20),
                        filled: true,
                        fillColor: Colors.grey.shade50,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: endController,
                      decoration: InputDecoration(
                        hintText: "Điểm đến",
                        prefixIcon: const Icon(Icons.location_on, size: 20),
                        filled: true,
                        fillColor: Colors.grey.shade50,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: vehicle,
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: Colors.grey.shade50,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(16),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: "driving", child: Text("🚗 Ô tô")),
                              DropdownMenuItem(
                                  value: "walking", child: Text("🚶 Đi bộ")),
                              DropdownMenuItem(
                                  value: "cycling", child: Text("🏍️ Xe máy")),
                            ],
                            onChanged: (v) => setState(() => vehicle = v!),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: findByAddress,
                            icon: const Icon(Icons.search),
                            label: const Text("Tìm"),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.blue.shade700,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (distance.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 8, horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.straighten, size: 18),
                                const SizedBox(width: 4),
                                Text(distance,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                            Row(
                              children: [
                                const Icon(Icons.access_time, size: 18),
                                const SizedBox(width: 4),
                                Text(duration,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Floating action buttons group
          Positioned(
            bottom: 20,
            right: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildFab(Icons.my_location, "Vị trí", getCurrentLocation),
                const SizedBox(height: 12),
                _buildFab(Icons.directions, "Vẽ đường", getRoute),
                const SizedBox(height: 12),
                _buildFab(Icons.save, "Lưu", saveRoute),
                const SizedBox(height: 12),
                _buildFab(Icons.list_alt, "Danh sách", showSaved),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFab(IconData icon, String label, VoidCallback onPressed) {
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(28),
      color: Colors.white,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(28),
        child: Container(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Icon(icon, color: Colors.blue.shade700, size: 24),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(fontSize: 10, color: Colors.grey.shade700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    startController.dispose();
    endController.dispose();
    super.dispose();
  }
}