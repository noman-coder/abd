import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'push.dart';

const apiUrl = String.fromEnvironment('API_URL');
const orange = Color(0xFFFF6A13), ink = Color(0xFF2B1A10), peach = Color(0xFFFFF1E7);
const steps = ['pending', 'assigned', 'on_the_way', 'work_started', 'completed', 'cancelled'];
typedef J = Map<String, dynamic>;
String? token;
String label(dynamic s) => '$s'.replaceAll('_', ' ');

Future<J> call(String path, {String method = 'GET', J? body}) async {
  final r = http.Request(method, Uri.parse('$apiUrl$path'))
    ..headers.addAll({'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'});
  if (body != null) r.body = jsonEncode(body);
  final http.Response res;
  final J d;
  try {
    res = await http.Response.fromStream(await r.send().timeout(const Duration(seconds: 20)));
    d = J.from(jsonDecode(res.body));
  } catch (e) {
    debugPrint('$e');
    throw Exception('Internet ya server se rabta nahi ho saka. Net check kar ke dobara koshish karen.');
  }
  if (res.statusCode >= 300) throw Exception(d['error'] ?? 'Server error');
  return d;
}

void toast(BuildContext c, Object m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$m'.replaceFirst('Exception: ', ''))));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  token = (await SharedPreferences.getInstance()).getString('token');
  await setupPush();
  runApp(MaterialApp(
      title: 'KC Admin',
      scaffoldMessengerKey: messenger,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: orange, primary: orange, surface: Colors.white),
        scaffoldBackgroundColor: Colors.white,
        inputDecorationTheme: const InputDecorationTheme(filled: true, fillColor: peach, border: UnderlineInputBorder()),
      ),
    builder: (context, child) => ColoredBox(
          color: peach,
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640),
              child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!))),
        ),
      home: token == null ? const Login() : const Panel(),
    ));
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _Login();
}

class _Login extends State<Login> {
  final id = TextEditingController(), pass = TextEditingController();
  bool busy = false;
  Future<void> login() async {
    setState(() => busy = true);
    try {
      if (apiUrl.isEmpty) throw Exception('API_URL set kar ke app dobara build karen.');
      final d = await call('/api/app/login', method: 'POST', body: {'identifier': id.text.trim(), 'password': pass.text});
      if (d['user']?['role'] != 'admin') throw Exception('Ye account admin nahi hai.');
      token = d['token'];
      await (await SharedPreferences.getInstance()).setString('token', token!);
      if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Panel()));
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: ListView(padding: const EdgeInsets.fromLTRB(24, 120, 24, 24), children: [
          const Icon(Icons.admin_panel_settings, size: 72, color: orange),
          const Text('Admin login', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: ink)),
          const SizedBox(height: 32),
          TextField(controller: id, decoration: const InputDecoration(labelText: 'Email ya phone')),
          const SizedBox(height: 12),
          TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 24),
          FilledButton(onPressed: busy ? null : login, child: Text(busy ? 'Check ho raha hai…' : 'Login')),
        ]),
      );
}

class Panel extends StatefulWidget {
  const Panel({super.key});
  @override
  State<Panel> createState() => _Panel();
}

class _Panel extends State<Panel> {
  int tab = 0;
  String filter = 'pending', query = '';
  Timer? timer;
  List<J> orders = [], users = [], services = [], vehicles = [];

  @override
  void initState() {
    super.initState();
    load();
    pushTopic('admins');
    timer = Timer.periodic(const Duration(seconds: 30), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> logout() async {
    timer?.cancel();
    token = null;
    await pushTopic(null);
    await (await SharedPreferences.getInstance()).remove('token');
    if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const Login()));
  }

  Future<void> load() async {
    try {
      final r = await Future.wait([call('/api/app/admin/orders'), call('/api/app/admin/users'), call('/api/catalog')]);
      List<J> list(dynamic l) => List<J>.from(l ?? []);
      if (!mounted) return;
      setState(() {
        orders = list(r[0]['orders']);
        users = list(r[1]['users']);
        services = list(r[2]['services']);
        vehicles = list(r[2]['vehicles']);
      });
    } catch (e) {
      if (!mounted) return;
      toast(context, e);
      if ('$e'.contains('Dobara login') || '$e'.contains('Ijazat')) await logout();
    }
  }

  Future<void> send(String path, String method, J body) async {
    try {
      final d = await call(path, method: method, body: body);
      final c = d['conflicts'];
      if (mounted) {
        toast(context, c != null && ('${c['services']}${c['vehicles']}' != '[][]')
            ? 'Kisi aur ne pehle badal diya. Dobara check karen.' : 'Save ho gaya');
      }
    } catch (e) {
      if (mounted) toast(context, e);
    }
    await load();
  }

  void openOrder(J o) => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) {
          void update(String status, [J extra = const {}]) {
            Navigator.pop(sheet);
            final i = steps.indexOf(status);
            send('/api/app/admin/orders/${o['id']}/status', 'PATCH', {'status': status, 'stepIndex': i < 5 ? i : 0, ...extra});
          }

          final providers = users.where((u) => u['role'] == 'provider' && u['status'] == 'active');
          return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${o['id']}  Rs ${o['pricing']?['total']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            SelectableText('${o['customerName']}\n${o['customerPhone']}\n${o['deliveryAddress']}'),
            FilledButton.icon(icon: const Icon(Icons.call), label: const Text('Customer ko call'), onPressed: () => launchUrl(Uri.parse('tel:${o['customerPhone']}'))),
            OutlinedButton.icon(icon: const Icon(Icons.edit), label: const Text('Edit / Delete'), onPressed: () { Navigator.pop(sheet); editOrder(o); }),
            const SizedBox(height: 16),
            Wrap(spacing: 8, children: [
              for (final s in steps) ChoiceChip(label: Text(label(s)), selected: o['status'] == s, onSelected: (_) => update(s)),
            ]),
            const SizedBox(height: 16),
            const Text('Provider ko assign karen', style: TextStyle(fontWeight: FontWeight.w800)),
            for (final u in providers)
              ListTile(
                title: Text('${u['name']}'),
                subtitle: Text('${u['phone']}'),
                trailing: o['assignedProviderId'] == u['id'] ? const Icon(Icons.check_circle, color: orange) : null,
                onTap: () => update('assigned', {'assignedProviderId': u['id'], 'assignedProviderName': u['name'], 'assignedProviderPhone': u['phone']}),
              ),
          ])));
        },
      );

  // One form for every add / edit. Returns null on cancel, {'_delete': true} on delete.
  Future<J?> form(String title, Map<String, dynamic> fields, {bool canDelete = false}) async {
    final c = {for (final e in fields.entries) e.key: TextEditingController(text: '${e.value ?? ''}')};
    final r = await showDialog<J>(context: context, builder: (d) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final e in c.entries) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: TextField(controller: e.value, decoration: InputDecoration(labelText: e.key))),
      ])),
      actions: [
        if (canDelete) TextButton(onPressed: () => Navigator.pop(d, <String, dynamic>{'_delete': true}), child: const Text('Delete', style: TextStyle(color: Colors.red))),
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, <String, dynamic>{for (final e in c.entries) e.key: e.value.text.trim()}), child: const Text('Save')),
      ],
    ));
    return r;
  }

  Future<void> delete(String kind, J x) async {
    final yes = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Pakka delete karna hai?'),
      content: Text('${x['name'] ?? x['id']} wapas nahi aayega.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Nahi')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
      ],
    ));
    if (yes == true) await send('/api/app/admin/$kind/${x['id']}', 'DELETE', {});
  }

  Future<void> editOrder(J o) async {
    final r = await form('Order edit', {'Naam': o['customerName'], 'Phone': o['customerPhone'], 'Address': o['deliveryAddress'], 'Total Rs': o['pricing']?['total']}, canDelete: true);
    if (r == null) return;
    if (r['_delete'] == true) return delete('orders', o);
    await send('/api/app/admin/order', 'POST', {'id': o['id'], 'customerName': r['Naam'], 'customerPhone': r['Phone'], 'deliveryAddress': r['Address'], 'total': r['Total Rs']});
  }

  Future<void> editUser([J u = const {}]) async {
    final r = await form(u.isEmpty ? 'Naya user' : 'User edit', {'Naam': u['name'], 'Email': u['email'], 'Phone': u['phone'],
      'Role (customer / provider)': u['role'] ?? 'provider', 'Naya password': ''}, canDelete: u.isNotEmpty);
    if (r == null) return;
    if (r['_delete'] == true) return delete('users', u);
    await send('/api/app/admin/user', 'POST', {'id': u['id'], 'name': r['Naam'], 'email': r['Email'], 'phone': r['Phone'],
      'role': r['Role (customer / provider)'], 'password': r['Naya password']});
  }

  Future<void> editItem(String type, [J x = const {}]) async {
    final r = await form(x.isEmpty ? 'Naya add karen' : 'Edit', {'Naam': x['name'], 'Price Rs': x[type == 'vehicles' ? 'baseFare' : 'basePrice']}, canDelete: x.isNotEmpty);
    if (r == null) return;
    if (r['_delete'] == true) return delete(type, x);
    await send('/api/app/admin/item', 'POST', {'type': type, 'id': x['id'], 'name': r['Naam'], 'price': r['Price Rs']});
  }

  Future<void> editSettings() async {
    const names = {'deliveryBaseFee': 'Delivery base fee', 'deliveryPerKmFee': 'Delivery per km', 'deliveryUrgentFee': 'Urgent fee',
      'technicianVisitingFee': 'Visit fee', 'technicianHourlyRate': 'Hourly rate', 'platformCommissionRate': 'Commission %',
      'platformFixedFee': 'Platform fee', 'whatsappSupportPhone': 'WhatsApp number', 'whatsappDefaultMessage': 'WhatsApp message', 'supportHelpline': 'Helpline'};
    try {
      final s = J.from((await call('/api/app/admin/settings'))['settings']);
      final r = await form('Settings', {for (final e in names.entries) e.value: s[e.key]});
      if (r == null) return;
      await send('/api/app/admin/settings', 'POST', {for (final e in names.entries)
          e.key: s[e.key] is num ? num.tryParse(r[e.value]) ?? s[e.key] : r[e.value]});
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  Widget stat(String t, Object v) => Expanded(child: Column(children: [
        Text('$v', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white)),
        Text(t, style: const TextStyle(color: Colors.white)),
      ]));

  @override
  Widget build(BuildContext context) {
    final revenue = orders.where((o) => o['status'] == 'completed').fold<num>(0, (s, o) => s + (num.tryParse('${o['pricing']?['total']}') ?? 0));
    final body = [
      [
        Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(color: orange, borderRadius: BorderRadius.only(topRight: Radius.circular(48), bottomLeft: Radius.circular(48))),
          child: Row(children: [stat('Orders', orders.length), stat('Pending', orders.where((o) => o['status'] == 'pending').length), stat('Total Rs', revenue)]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: TextFormField(initialValue: query,
            decoration: const InputDecoration(hintText: 'Naam, phone ya order ID', prefixIcon: Icon(Icons.search)),
            onChanged: (x) => setState(() => query = x.toLowerCase()))),
        SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
          for (final s in steps) Padding(padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(label: Text(label(s)), selected: filter == s, onSelected: (_) => setState(() => filter = s))),
        ])),
        for (final o in orders.where((o) => o['status'] == filter && '${o['customerName']} ${o['customerPhone']} ${o['id']}'.toLowerCase().contains(query)))
          ListTile(title: Text('${o['customerName']}'), subtitle: Text('${o['id']}  ${label(o['category'])}'),
              trailing: Text('Rs ${o['pricing']?['total']}'), onTap: () => openOrder(o)),
      ],
      [
        for (final u in users.where((u) => u['role'] != 'admin'))
          SwitchListTile(
            title: Text('${u['name']}'),
            subtitle: Text('${u['role']}  ${u['phone'] ?? ''}\n${u['status'] == 'active' ? 'Active' : u['status']}'),
            value: u['status'] == 'active',
            secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () => editUser(u)),
            onChanged: (on) => send('/api/app/admin/users/${u['id']}', 'PATCH', {'status': on ? 'active' : 'blocked'}),
          ),
      ],
      [
        for (final s in services)
          SwitchListTile(title: Text('${s['name']}'), subtitle: Text('Rs ${s['basePrice']}  '), value: s['isPublished'] != false,
              onChanged: (on) => send('/api/app/admin/catalog', 'PATCH', {'type': 'services', 'id': s['id'], 'isPublished': on}),
              secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () => editItem('services', s))),
        for (final v in vehicles)
          SwitchListTile(title: Text('${v['name']}'), subtitle: Text('Rs ${v['baseFare']}  '), value: v['isPublished'] != false,
              onChanged: (on) => send('/api/app/admin/catalog', 'PATCH', {'type': 'vehicles', 'id': v['id'], 'isPublished': on}),
              secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () => editItem('vehicles', v))),
      ],
    ][tab];
    return Scaffold(
      floatingActionButton: tab == 0 ? null : FloatingActionButton(
        child: const Icon(Icons.add),
        onPressed: () => tab == 1 ? editUser() : showModalBottomSheet(context: context, builder: (s) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in {'services': 'Nayi service', 'vehicles': 'Nayi gaari'}.entries)
            ListTile(title: Text(e.value), onTap: () { Navigator.pop(s); editItem(e.key); }),
        ]))),
      ),
      appBar: AppBar(title: Text(['Orders', 'Users', 'Prices'][tab]), actions: [IconButton(onPressed: editSettings, icon: const Icon(Icons.settings)), IconButton(onPressed: load, icon: const Icon(Icons.refresh)), IconButton(onPressed: logout, icon: const Icon(Icons.logout))]),
      body: RefreshIndicator(onRefresh: load, child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: body)),
      bottomNavigationBar: NavigationBar(selectedIndex: tab, onDestinationSelected: (i) => setState(() => tab = i), destinations: const [
        NavigationDestination(icon: Icon(Icons.receipt_long), label: 'Orders'),
        NavigationDestination(icon: Icon(Icons.people), label: 'Users'),
        NavigationDestination(icon: Icon(Icons.sell), label: 'Prices'),
      ]),
    );
  }
}
