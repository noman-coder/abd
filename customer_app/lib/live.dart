import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'data.dart';
import 'main.dart';

const liveStatuses = ['assigned', 'on_the_way', 'work_started'];

class LiveMap extends StatefulWidget {
  final String orderId;
  const LiveMap({super.key, required this.orderId});
  @override
  State<LiveMap> createState() => _LiveMap();
}

class _LiveMap extends State<LiveMap> {
  final map = MapController();
  LatLng? rider, me;
  Position? last;
  Timer? timer;
  StreamSubscription<Position>? gps;
  String message = '';
  bool busy = false, ready = false, fitted = false;

  @override
  void initState() {
    super.initState();
    startGps();
    sync();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => sync());
  }

  @override
  void dispose() {
    timer?.cancel();
    gps?.cancel();
    super.dispose();
  }

  Future<void> startGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw Exception();
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) throw Exception();
      if (!mounted) return;
      gps = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high))
          .listen((x) => last = x, onError: (_) {});
    } catch (_) {
      if (mounted) toast(context, 'Apni location ke liye GPS on karen aur permission den.');
    }
  }

  LatLng? point(dynamic p) => p == null ? null : LatLng(n(p['lat']).toDouble(), n(p['lng']).toDouble());

  // Sends my position (if known) and receives both positions
  Future<void> sync() async {
    if (busy) return;
    busy = true;
    try {
      final u = Uri.parse('$apiUrl/api/orders/${widget.orderId}/location');
      final at = last;
      final r = await (at == null
              ? http.get(u, headers: store.headers)
              : http.post(u, headers: store.headers, body: jsonEncode({'lat': at.latitude, 'lng': at.longitude})))
          .timeout(const Duration(seconds: 10));
      final d = jsonDecode(r.body);
      if (!mounted) return;
      setState(() {
        if (r.statusCode < 300) {
          rider = point(d['provider']);
          me = point(d['customer']);
          message = '';
        } else {
          message = '${d['error']}';
          if (r.statusCode == 409) timer?.cancel();
        }
      });
      fit();
    } catch (_) {
      if (mounted) setState(() => message = 'Internet se rabta nahi ho saka.');
    } finally {
      busy = false;
    }
  }

  // Centre once when the rider first appears, then let the user move the map
  void fit() {
    final r = rider;
    if (!ready || fitted || r == null) return;
    fitted = true;
    final m = me;
    if (m == null || m == r) {
      map.move(r, 15);
    } else {
      map.fitCamera(CameraFit.coordinates(coordinates: [r, m], padding: const EdgeInsets.all(60), maxZoom: 16));
    }
  }

  Marker pin(LatLng at, IconData icon, Color color) =>
      Marker(point: at, width: 44, height: 44, child: CircleAvatar(backgroundColor: color, child: Icon(icon, color: Colors.white)));

  @override
  Widget build(BuildContext context) {
    final r = rider, m = me;
    return Scaffold(
      appBar: AppBar(title: const Text('Live location')),
      body: Column(children: [
        Expanded(
          child: FlutterMap(
            mapController: map,
            options: MapOptions(initialCenter: const LatLng(30.3017, 71.9321), initialZoom: 13, onMapReady: () { ready = true; fit(); }),
            children: [
              TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'online.kwlconnect.khanewal_services_customer'),
              MarkerLayer(markers: [
                if (m != null) pin(m, Icons.person, ink),
                if (r != null) pin(r, Icons.two_wheeler, orange),
              ]),
              const Align(alignment: Alignment.bottomRight, child: Text('© OpenStreetMap', style: TextStyle(fontSize: 10, color: ink))),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
                message.isNotEmpty
                    ? message
                    : r == null
                        ? 'Rider ki location ka intezar hai…'
                        : m == null
                            ? 'Rider nazar aa raha hai'
                            : 'Fasla: ${(const Distance()(r, m) / 1000).toStringAsFixed(2)} km (seedha)',
                style: big(17)),
          ),
        ),
      ]),
    );
  }
}
