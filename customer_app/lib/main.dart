import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'data.dart';
import 'extras.dart';
import 'push.dart';

const orange = Color(0xFFFF6A13), ink = Color(0xFF2B1A10), peach = Color(0xFFFFF1E7);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await setupPush();
  void sync() => pushTopic(store.token == null ? null : 'user-${store.user['id']}');
  store.addListener(sync);
  await store.init();
  sync();
  runApp(MaterialApp(
    title: 'Khanewal Connect',
    scaffoldMessengerKey: messenger,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: orange, primary: orange, surface: Colors.white),
      scaffoldBackgroundColor: Colors.white,
      inputDecorationTheme: const InputDecorationTheme(filled: true, fillColor: peach,
          border: OutlineInputBorder(borderSide: BorderSide.none, borderRadius: BorderRadius.all(Radius.circular(16)))),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54))),
    ),
    builder: (context, child) => ColoredBox(
          color: peach,
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640),
              child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: child!))),
        ),
    home: const Shell(),
  ));
}

TextStyle big(double s, [Color c = ink]) => TextStyle(fontSize: s, fontWeight: FontWeight.w800, color: c, height: 1.15);
void go(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));
void toast(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  int tab = 0;
  late final Timer timer = Timer.periodic(const Duration(seconds: 30), (_) => store.refresh());
  @override
  void initState() {
    super.initState();
    timer.isActive;
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => Scaffold(
          // const na lagayen: warna login/refresh ke baad screen update nahi hoti
          body: [Home(), Orders(), Account()][tab], // ignore: prefer_const_constructors
          floatingActionButton: tab != 0 ? null : FloatingActionButton.extended(
              backgroundColor: ink, foregroundColor: Colors.white,
              icon: const Icon(Icons.chat), label: const Text('WhatsApp'),
              onPressed: () => launchUrl(Uri.parse('https://wa.me/923084541241'), mode: LaunchMode.externalApplication)),
          bottomNavigationBar: NavigationBar(
            backgroundColor: Colors.white,
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_rounded), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.receipt_long_rounded), label: 'Orders'),
              NavigationDestination(icon: Icon(Icons.person_rounded), label: 'Account'),
            ],
          ),
        ),
      );
}

class Home extends StatelessWidget {
  const Home({super.key});
  Widget tile(IconData i, String t, String sub, VoidCallback tap) => Card(
        color: peach, elevation: 0, margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(contentPadding: const EdgeInsets.all(12),
            leading: CircleAvatar(radius: 28, backgroundColor: orange, child: Icon(i, color: Colors.white)),
            title: Text(t, style: big(17)), subtitle: Text(sub), trailing: const Icon(Icons.chevron_right), onTap: tap),
      );

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: store.refresh,
        child: ListView(padding: const EdgeInsets.only(bottom: 90), children: [
          Container(
            padding: const EdgeInsets.fromLTRB(24, 64, 24, 36),
            decoration: const BoxDecoration(color: orange, borderRadius: BorderRadius.only(bottomLeft: Radius.circular(80))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Assalam o Alaikum ${store.user['name'] ?? ''}', style: const TextStyle(color: Colors.white)),
              const SizedBox(height: 8),
              Text('Aaj kya kaam\nkarwana hai?', style: big(32, Colors.white)),
            ]),
          ),
          Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            tile(Icons.shopping_bag, 'Saman mangwayen', 'Dukaan se ghar tak', () => go(context, const Booking(kind: 'delivery'))),
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Ghar ki services', style: big(20))),
            for (final s in store.services)
              tile(Icons.handyman, s['name'], 'Rs ${s['basePrice']} se', () => go(context, Booking(kind: 'service', item: s))),
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Gaari book karen', style: big(20))),
            for (final v in store.vehicles)
              tile(Icons.local_shipping, v['name'], 'Rs ${v['baseFare']} se', () => go(context, Booking(kind: 'transport', item: v))),
          ])),
        ]),
      );
}

class Booking extends StatefulWidget {
  final String kind;
  final J item, prefill;
  const Booking({super.key, required this.kind, this.item = const {}, this.prefill = const {}});
  @override
  State<Booking> createState() => _Booking();
}

class _Booking extends State<Booking> {
  final form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> t = {
    for (final k in ['name', 'phone', 'address', 'what', 'extra', 'num'])
      k: TextEditingController(text: '${widget.prefill[k] ?? store.user[k] ?? ''}')
  };
  bool flag = false, busy = false;
  String v(String k) => t[k]!.text.trim();

  Widget field(String k, String label, {bool number = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
            controller: t[k],
            keyboardType: number ? TextInputType.number : k == 'phone' ? TextInputType.phone : null,
            decoration: InputDecoration(labelText: label),
            onChanged: (_) => setState(() {}),
            validator: (x) => (x ?? '').trim().isEmpty ? '$label likhen'
                : number && (num.tryParse(x!.trim()) ?? -1) < 0 ? 'Sahi number likhen' : null),
      );

  J get pricing {
    final i = widget.item;
    num base, fee, amount = 0, helper = 0, platform = 0;
    if (widget.kind == 'delivery') {
      base = flag ? 350 : 220;
      fee = 150;
      amount = n(v('num'));
      platform = 50;
    } else if (widget.kind == 'service') {
      base = n(i['basePrice']);
      fee = n(i['equipmentFee'], 350) + (flag ? n(i['urgentDispatchFee']) : 0);
    } else {
      base = n(i['baseFare']);
      fee = n(v('num')) * n(i['perKmRate']);
      helper = flag ? n(i['helperRate'], 500) : 0;
      platform = 150;
    }
    return {'baseFee': base, 'serviceOrDeliveryFee': fee, 'itemOrDistanceBudget': amount, 'helperFee': helper,
        'platformFee': platform, 'total': base + fee + amount + helper + platform};
  }

  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    final k = widget.kind, i = widget.item;
    final J d = k == 'delivery'
        ? {'itemName': v('what'), 'estimatedBudget': n(v('num')), 'storeName': v('extra'), 'pickupAddress': v('extra'),
            'deliveryAddress': v('address'), 'notes': '', 'isUrgent': flag}
        : k == 'service'
            ? {'serviceId': i['id'], 'serviceName': i['name'], 'category': i['category'] ?? '', 'issueDescription': v('what'),
                'selectedIssues': [], 'scheduledDate': DateTime.now().toIso8601String().substring(0, 10),
                'scheduledTimeSlot': v('extra'), 'serviceAddress': v('address'), 'urgentDispatch': flag,
                'urgentFee': flag ? n(i['urgentDispatchFee']) : 0}
            : {'vehicleId': i['id'], 'vehicleName': i['name'], 'pickupLocation': v('extra'), 'dropoffLocation': v('address'),
                'estimatedDistanceKm': n(v('num')), 'cargoDescription': v('what'), 'loadWeightKg': 0,
                'needsHelper': flag, 'helperCount': flag ? 1 : 0};
    try {
      await store.place(
          {'delivery': 'custom_delivery', 'service': 'home_services', 'transport': 'transport_cargo'}[k]!,
          {'delivery': 'deliveryDetails', 'service': 'serviceDetails', 'transport': 'transportDetails'}[k]!,
          d, pricing, v('name'), v('phone'), v('address'));
      if (!mounted) return;
      toast(context, 'Order lag gaya! Orders tab mein dekhen.');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      toast(context, '$e'.replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    return Scaffold(
      appBar: AppBar(title: Text(widget.item['name'] ?? 'Saman mangwayen')),
      body: Form(key: form, child: ListView(padding: const EdgeInsets.all(20), children: [
        field('what', k == 'delivery' ? 'Kya chahiye?' : k == 'service' ? 'Masla kya hai?' : 'Kya saman hai?'),
        field('extra', k == 'delivery' ? 'Dukaan ka naam' : k == 'service' ? 'Kis waqt ayen?' : 'Saman kahan se uthana hai?'),
        if (k != 'service') field('num', k == 'delivery' ? 'Saman ka andaza (Rs)' : 'Fasla (km)', number: true),
        field('name', 'Aap ka naam'),
        field('phone', 'Phone number'),
        field('address', k == 'transport' ? 'Kahan pohanchana hai?' : 'Ghar ka address'),
        Wrap(spacing: 8, children: [
          for (final a in store.addresses) ActionChip(label: Text(a, overflow: TextOverflow.ellipsis), onPressed: () => setState(() => t['address']!.text = a)),
          ActionChip(avatar: const Icon(Icons.my_location), label: const Text('Meri location lagayen'),
              onPressed: () async {
                final link = await locationLink(context);
                if (link != null && mounted) setState(() => t['address']!.text = '${v('address')} $link'.trim());
              }),
        ]),
        if (k != 'service' || n(widget.item['urgentDispatchFee']) > 0)
          SwitchListTile(value: flag, onChanged: (x) => setState(() => flag = x),
              title: Text(k == 'transport' ? 'Helper chahiye' : 'Urgent')),
        const SizedBox(height: 12),
        Text('Total: Rs ${pricing['total']}', style: big(26, orange)),
        const Text('Payment: cash on delivery'),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: Text(busy ? 'Bhej rahe hain…' : 'Order karen')),
      ])),
    );
  }
}

class Orders extends StatelessWidget {
  const Orders({super.key});
  static const steps = ['pending', 'assigned', 'on_the_way', 'work_started', 'completed'];
  @override
  Widget build(BuildContext context) => SafeArea(child: RefreshIndicator(
        onRefresh: store.refresh,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Aap ke orders', style: big(26)),
          if (store.orders.isEmpty) const Padding(padding: EdgeInsets.only(top: 40), child: Text('Abhi koi order nahi. Home se pehla order karen.')),
          for (final o in store.orders)
            Card(color: peach, elevation: 0, clipBehavior: Clip.antiAlias, child: InkWell(onTap: () => showDetails(context, o), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(o['serviceDetails']?['serviceName'] ?? o['transportDetails']?['vehicleName'] ?? o['deliveryDetails']?['itemName'] ?? 'Order', style: big(17)),
              Text('${o['id']}  Rs ${o['pricing']?['total']}'),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: (steps.indexOf(o['status']) + 1) / steps.length, minHeight: 8, borderRadius: BorderRadius.circular(8)),
              const SizedBox(height: 6),
              Text('${o['status']}'.replaceAll('_', ' ')),
            ])))),
        ]),
      ));
}

class Account extends StatefulWidget {
  const Account({super.key});
  @override
  State<Account> createState() => _Account();
}

class _Account extends State<Account> {
  final id = TextEditingController(), pass = TextEditingController(), name = TextEditingController(), phone = TextEditingController();
  bool isNew = false;
  @override
  Widget build(BuildContext context) => SafeArea(child: ListView(padding: const EdgeInsets.all(24), children: [
        Text('Account', style: big(26)),
        const SizedBox(height: 16),
        if (store.token != null) ...[
          Text('${store.user['name']}\n${store.user['phone'] ?? ''}'),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => go(context, const EditProfile()), child: const Text('Profile edit karen')),
          TextButton(onPressed: store.logout, child: const Text('Logout')),
        ] else if (apiUrl.isEmpty)
          const Text('Demo mode: orders sirf is phone mein save hote hain. Server connect karne ke liye API_URL ke sath build karen.')
        else ...[
          if (isNew) ...[
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Naam')),
            const SizedBox(height: 12),
            TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone')),
            const SizedBox(height: 12),
          ],
          TextField(controller: id, decoration: InputDecoration(labelText: isNew ? 'Email' : 'Email ya phone')),
          const SizedBox(height: 12),
          TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 16),
          FilledButton(child: Text(isNew ? 'Account banayen' : 'Login'), onPressed: () async {
            try {
              isNew
                  ? await store.register({'name': name.text, 'email': id.text, 'phone': phone.text, 'password': pass.text})
                  : await store.login(id.text, pass.text);
            } catch (e) {
              if (context.mounted) toast(context, '$e'.replaceFirst('Exception: ', ''));
            }
          }),
          TextButton(onPressed: () => go(context, const Forgot()), child: const Text('Password bhool gaye?')),
          TextButton(onPressed: () => setState(() => isNew = !isNew), child: Text(isNew ? 'Pehle se account hai? Login' : 'Naya account banayen')),
        ],
      ]));
}
