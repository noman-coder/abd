import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const apiUrl = String.fromEnvironment('API_URL'); // khali = demo mode
typedef J = Map<String, dynamic>;
num n(dynamic v, [num d = 0]) => num.tryParse('${v ?? ''}') ?? d;

class Store extends ChangeNotifier {
  late SharedPreferences p;
  String? token;
  J user = {};
  List<J> orders = [];
  List<J> services = [
    {'id': 'srv-ac-repair', 'name': 'AC Master Service & Repair', 'basePrice': 1800, 'equipmentFee': 350, 'urgentDispatchFee': 150},
    {'id': 'srv-electrician', 'name': 'Certified Electrician', 'basePrice': 1200, 'equipmentFee': 350},
  ];
  List<J> vehicles = [
    {'id': 'veh-loader-rickshaw', 'name': 'Loader Rickshaw', 'baseFare': 650, 'perKmRate': 50, 'helperRate': 500},
    {'id': 'veh-mini-pickup', 'name': 'Mini Pickup', 'baseFare': 1200, 'perKmRate': 80, 'helperRate': 600},
  ];

  Map<String, String> get headers => {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};
  void _save() => p.setString('state', jsonEncode({'token': token, 'user': user, 'orders': orders}));

  Future<void> init() async {
    p = await SharedPreferences.getInstance();
    final s = jsonDecode(p.getString('state') ?? '{}');
    token = s['token'];
    user = J.from(s['user'] ?? {});
    orders = List<J>.from(s['orders'] ?? []);
    refresh();
  }

  Future<J> _call(String path, [J? body]) async {
    final u = Uri.parse('$apiUrl$path');
    final http.Response r;
    final J d;
    try {
      r = await (body == null ? http.get(u, headers: headers) : http.post(u, headers: headers, body: jsonEncode(body)))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 401 && token != null) logout();
      d = J.from(jsonDecode(r.body));
    } catch (e) {
      debugPrint('$e');
      throw Exception('Internet ya server se rabta nahi ho saka. Net check kar ke dobara koshish karen.');
    }
    if (r.statusCode >= 300) throw Exception(d['error'] ?? 'Server error');
    return d;
  }

  Future<void> refresh() async {
    if (apiUrl.isEmpty) return;
    try {
      final c = await _call('/api/catalog');
      List<J> live(dynamic l) => List<J>.from(l ?? []).where((e) => e['isPublished'] != false).toList();
      if (c['services'] != null) services = live(c['services']);
      if (c['vehicles'] != null) vehicles = live(c['vehicles']);
      if (user['id'] != null) {
        final o = await _call('/api/app/me/orders');
        orders = List<J>.from(o['orders']);
        _save();
      }
    } catch (e) {
      debugPrint('$e'); // offline: saved data dikhta rahega
    }
    notifyListeners();
  }

  Future<void> login(String id, String pass) async {
    await _enter('/api/app/login', {'identifier': id, 'password': pass});
  }

  Future<void> register(J form) => _enter('/api/app/register', form);

  Future<void> _enter(String path, J body) async {
    final d = await _call(path, body);
    token = d['token'];
    user = J.from(d['user']);
    orders = [];
    _save();
    await refresh();
    notifyListeners();
  }

  void logout() {
    token = null;
    user = {};
    orders = [];
    _save();
    notifyListeners();
  }

  Future<J> send(String path, J body) => _call(path, body);

  List<String> get addresses => p.getStringList('addr-${user['id'] ?? 'guest'}') ?? [];

  Future<void> saveProfile(J form) async {
    final d = await _call('/api/app/me/profile', form);
    user = J.from(d['user']);
    _save();
    notifyListeners();
  }

  Future<void> place(String category, String detailKey, J detail, J pricing, String name, String phone, String address) async {
    final now = DateTime.now().toUtc().toIso8601String();
    user = {...user, 'name': name, 'phone': phone, 'address': address};
    final J o = {
      'id': 'OS-${DateTime.now().millisecondsSinceEpoch}',
      'category': category, detailKey: detail, 'pricing': pricing,
      'customerId': user['id'] ?? 'guest-$phone', 'customerName': name, 'customerPhone': phone,
      'deliveryAddress': address, 'status': 'pending', 'createdAt': now, 'updatedAt': now,
      'paymentMethod': 'cod', 'paymentStatus': 'pending', 'currentStepIndex': 0,
      'timeline': [{'status': 'pending', 'label': 'Order placed', 'timestamp': now}],
    };
    if (apiUrl.isNotEmpty && token == null) throw Exception('Pehle Account tab se login karen.');
    final saved = apiUrl.isEmpty ? o : J.from((await _call('/api/app/me/orders', o))['order']);
    orders.insert(0, saved);
    await p.setStringList('addr-${user['id'] ?? 'guest'}', {address, ...addresses}.take(5).toList());
    _save();
    notifyListeners();
  }
}

final store = Store();
