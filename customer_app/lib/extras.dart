import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'data.dart';
import 'live.dart';
import 'main.dart';

Future<String?> locationLink(BuildContext context) async {
  try {
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) throw Exception();
    final at = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 20));
    return 'https://maps.google.com/?q=${at.latitude},${at.longitude}';
  } catch (_) {
    if (context.mounted) toast(context, 'Location nahi mili. GPS aur permission check karen.');
    return null;
  }
}

Future<bool> attempt(BuildContext context, Future<void> Function() job, String done) async {
  try {
    await job();
    await store.refresh();
    if (context.mounted) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, '$e'.replaceFirst('Exception: ', ''));
    return false;
  }
}

void reorder(BuildContext context, J o) {
  final s = o['serviceDetails'], v = o['transportDetails'], d = o['deliveryDetails'];
  final kind = s != null ? 'service' : v != null ? 'transport' : 'delivery';
  final list = s != null ? store.services : store.vehicles;
  final id = s?['serviceId'] ?? v?['vehicleId'];
  final found = list.where((x) => x['id'] == id);
  if (kind != 'delivery' && found.isEmpty) return toast(context, 'Ye ab available nahi.');
  go(context, Booking(kind: kind, item: kind == 'delivery' ? const {} : found.first, prefill: {
    'address': o['deliveryAddress'],
    'what': s?['issueDescription'] ?? v?['cargoDescription'] ?? d?['itemName'],
    'extra': s?['scheduledTimeSlot'] ?? v?['pickupLocation'] ?? d?['storeName'],
    'num': v?['estimatedDistanceKm'] ?? d?['estimatedBudget'],
  }));
}

void showDetails(BuildContext page, J o) {
  final online = apiUrl.isNotEmpty && store.token != null;
  final base = '/api/app/me/orders/${o['id']}';
  showModalBottomSheet(
    context: page,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      void run(String path, J body, String done) {
        Navigator.pop(sheet);
        attempt(page, () => store.send(path, body), done);
      }

      return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${o['id']}', style: big(22)),
        SelectableText('${o['deliveryAddress']}\nTotal: Rs ${o['pricing']?['total']} (cash)'),
        for (final e in (o['timeline'] as List? ?? []))
          ListTile(leading: const Icon(Icons.check_circle, color: orange), title: Text('${e['label'] ?? e['status']}')),
        for (final q in (o['extraWork'] as List? ?? []))
          Card(color: peach, child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
            Text('Extra kaam: ${q['description']}  Rs ${q['amount']}  (${q['status']})'),
            if (online && q['status'] == 'pending')
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                for (final c in [('reject', 'Radd'), ('approve', 'Manzoor')])
                  TextButton(child: Text(c.$2), onPressed: () => run('/api/orders/${o['id']}/extra-work/${q['id']}/respond', {'decision': c.$1}, 'Jawab bhej diya')),
              ]),
          ]))),
        if (online && o['assignedProviderId'] != null && liveStatuses.contains(o['status']))
          FilledButton.icon(icon: const Icon(Icons.map), label: const Text('Rider ki live location'),
              onPressed: () { Navigator.pop(sheet); go(page, LiveMap(orderId: '${o['id']}')); }),
        const SizedBox(height: 8),
        if (o['assignedProviderPhone'] != null)
          FilledButton.icon(icon: const Icon(Icons.call), label: Text('${o['assignedProviderName']} ko call karen'),
              onPressed: () => launchUrl(Uri.parse('tel:${o['assignedProviderPhone']}'))),
        if (online && o['status'] == 'completed' && o['review'] == null) ...[
          const Text('Rating den'),
          Wrap(children: [
            for (var i = 1; i <= 5; i++)
              IconButton(icon: const Icon(Icons.star_rounded, color: orange), tooltip: '$i', onPressed: () => run('$base/review', {'rating': i}, 'Shukriya! $i star')),
          ]),
        ],
        if (online && o['status'] == 'pending' && o['assignedProviderId'] == null)
          TextButton(onPressed: () => run('$base/cancel', {}, 'Order cancel ho gaya'), child: const Text('Order cancel karen')),
        OutlinedButton(onPressed: () { Navigator.pop(sheet); reorder(page, o); }, child: const Text('Dobara order karen')),
      ])));
    },
  );
}

class EditProfile extends StatefulWidget {
  const EditProfile({super.key});
  @override
  State<EditProfile> createState() => _EditProfile();
}

class _EditProfile extends State<EditProfile> {
  late final t = {for (final k in ['name', 'phone', 'address']) k: TextEditingController(text: '${store.user[k] ?? ''}')};
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          for (final e in {'name': 'Naam', 'phone': 'Phone', 'address': 'Address'}.entries)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: t[e.key], decoration: InputDecoration(labelText: e.value))),
          FilledButton(child: const Text('Save'), onPressed: () async {
            final ok = await attempt(context, () => store.saveProfile({for (final e in t.entries) e.key: e.value.text}), 'Save ho gaya');
            if (ok && context.mounted) Navigator.pop(context);
          }),
        ]),
      );
}

class Forgot extends StatefulWidget {
  const Forgot({super.key});
  @override
  State<Forgot> createState() => _Forgot();
}

class _Forgot extends State<Forgot> {
  final email = TextEditingController(), code = TextEditingController(), pass = TextEditingController();
  bool sent = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Password reset')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: email, decoration: const InputDecoration(labelText: 'Email')),
          if (sent) ...[
            const SizedBox(height: 12),
            TextField(controller: code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Email wala code')),
            const SizedBox(height: 12),
            TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Naya password')),
          ],
          const SizedBox(height: 16),
          FilledButton(child: Text(sent ? 'Password badlen' : 'Code bhejen'), onPressed: () async {
            final ok = await attempt(context,
                () => store.send(sent ? '/api/app/reset' : '/api/app/forgot', {'email': email.text, 'code': code.text, 'password': pass.text}),
                sent ? 'Password badal gaya, login karen' : 'Account hua to code email par aaye ga');
            if (!ok || !context.mounted) return;
            if (sent) {
              Navigator.pop(context);
            } else {
              setState(() => sent = true);
            }
          }),
        ]),
      );
}
