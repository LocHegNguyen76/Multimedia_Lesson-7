import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

class RouteFinderScreen extends StatefulWidget {
  const RouteFinderScreen({super.key});

  @override
  _RouteFinderScreenState createState() => _RouteFinderScreenState();
}

class _RouteFinderScreenState extends State<RouteFinderScreen> {
  final Completer<GoogleMapController> _controller = Completer();
  final Set<Marker> _markers = {};
  final Set<Polyline> _polylines = {};

  // Controllers cho TextField (sẽ được cập nhật tự động khi bạn nhấn chọn điểm)
  final TextEditingController _startController = TextEditingController();
  final TextEditingController _endController = TextEditingController();

  LatLng? _startLatLng;
  LatLng? _endLatLng;

  static const CameraPosition _initialPosition = CameraPosition(
    target: LatLng(10.7769, 106.7009), // TP.HCM mặc định
    zoom: 12,
  );

  // Hàm này sẽ được gọi khi người dùng nhấn chọn điểm
  void _onMapTapped(LatLng tappedPoint) async {
    // Hiển thị một hộp thoại đơn giản để chọn điểm này là "Xuất phát" hay "Đích đến"
    final shouldBeStart = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Chọn loại điểm'),
        content: Text('Bạn muốn đặt điểm này làm:'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true), // true = Xuất phát
            child: const Text('Xuất phát'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false), // false = Đích đến
            child: const Text('Đích đến'),
          ),
        ],
      ),
    );

    if (shouldBeStart == null) return; // Người dùng đóng hộp thoại

    if (shouldBeStart) {
      // Đặt làm điểm xuất phát
      setState(() {
        // Xóa marker cũ nếu có
        _markers.removeWhere((marker) => marker.markerId.value == 'start_marker');
        _startLatLng = tappedPoint;
        _addMarker(_startLatLng!, "Điểm xuất phát", 'start_marker');
        // Cập nhật TextField
        _startController.text = "${tappedPoint.latitude}, ${tappedPoint.longitude}";
      });
    } else {
      // Đặt làm điểm đích
      setState(() {
        _markers.removeWhere((marker) => marker.markerId.value == 'end_marker');
        _endLatLng = tappedPoint;
        _addMarker(_endLatLng!, "Điểm đích", 'end_marker');
        _endController.text = "${tappedPoint.latitude}, ${tappedPoint.longitude}";
      });
    }

    // Sau khi có đủ cả 2 điểm, tự động tìm đường
    if (_startLatLng != null && _endLatLng != null) {
      await _findRoute();
    }
  }

  // Hàm lấy vị trí hiện tại làm điểm xuất phát mặc định
  Future<void> _getCurrentLocation() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return;
    }

    Position position = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
    );

    setState(() {
      _startLatLng = LatLng(position.latitude, position.longitude);
      _addMarker(_startLatLng!, "Vị trí hiện tại (Xuất phát)", 'start_marker');
      _moveCamera(_startLatLng!);
      _startController.text = "${position.latitude}, ${position.longitude}";
    });
  }

  // Hàm thêm marker lên bản đồ
  void _addMarker(LatLng position, String title, String markerIdValue) {
    final markerId = MarkerId(markerIdValue);
    _markers.remove(markerId); // Xóa marker cũ nếu có để tránh trùng lặp
    _markers.add(
      Marker(
        markerId: markerId,
        position: position,
        infoWindow: InfoWindow(title: title),
      ),
    );
  }

  // Hàm di chuyển camera
  Future<void> _moveCamera(LatLng position) async {
    final GoogleMapController controller = await _controller.future;
    controller.animateCamera(CameraUpdate.newLatLng(position));
  }

  // Hàm tìm đường đi
  Future<void> _findRoute() async {
    if (_startLatLng == null || _endLatLng == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vui lòng chọn đủ điểm xuất phát và đích đến!')),
      );
      return;
    }

    // 🔑 NHỚ: THAY THẾ 'YOUR_API_KEY' BẰNG API KEY THẬT CỦA BẠN
    const String apiKey = "YOUR_API_KEY";
    final String url =
        "https://maps.googleapis.com/maps/api/directions/json?origin=${_startLatLng!.latitude},${_startLatLng!.longitude}&destination=${_endLatLng!.latitude},${_endLatLng!.longitude}&key=$apiKey";

    final response = await http.get(Uri.parse(url));
    if (response.statusCode == 200) {
      final Map<String, dynamic> data = jsonDecode(response.body);
      if (data['routes'] != null && data['routes'].isNotEmpty) {
        final String polylinePoints = data['routes'][0]['overview_polyline']['points'];
        final List<LatLng> points = _decodePolyline(polylinePoints);
        setState(() {
          _polylines.clear();
          _polylines.add(
            Polyline(
              polylineId: const PolylineId('route'),
              points: points,
              color: Colors.blue,
              width: 5,
            ),
          );
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không tìm thấy tuyến đường nào! Vui lòng chọn điểm khác.')),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi khi gọi API: ${response.statusCode}')),
      );
    }
  }

  // Hàm giải mã polyline
  List<LatLng> _decodePolyline(String encoded) {
    List<LatLng> points = [];
    int index = 0, len = encoded.length;
    int lat = 0, lng = 0;

    while (index < len) {
      int b, shift = 0, result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      int dlat = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lat += dlat;

      shift = 0;
      result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      int dlng = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lng += dlng;

      points.add(LatLng(lat / 1E5, lng / 1E5));
    }
    return points;
  }

  @override
  void initState() {
    super.initState();
    _getCurrentLocation();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Route Finder (Tap on Map)')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Column(
              children: [
                TextField(
                  controller: _startController,
                  decoration: const InputDecoration(
                    labelText: 'Điểm xuất phát (lat, lng)',
                    hintText: 'Hoặc nhấn trên bản đồ để chọn',
                  ),
                  readOnly: true, // Cho phép chỉnh sửa thủ công nếu muốn, nhưng gợi ý để true
                ),
                TextField(
                  controller: _endController,
                  decoration: const InputDecoration(
                    labelText: 'Điểm đích (lat, lng)',
                    hintText: 'Hoặc nhấn trên bản đồ để chọn',
                  ),
                  readOnly: true,
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _findRoute,
                  child: const Text('Tìm đường đi'),
                ),
              ],
            ),
          ),
          Expanded(
            child: GoogleMap(
              initialCameraPosition: _initialPosition,
              markers: _markers,
              polylines: _polylines,
              onMapCreated: (GoogleMapController controller) {
                _controller.complete(controller);
              },
              onTap: _onMapTapped, // 🎯 GÁN SỰ KIỆN NHẤN VÀO BẢN ĐỒ
              myLocationEnabled: true,
              myLocationButtonEnabled: true,
            ),
          ),
        ],
      ),
    );
  }
}