import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

const _key = String.fromEnvironment('FIREBASE_API_KEY');
const _app = String.fromEnvironment('FIREBASE_APP_ID');
final messenger = GlobalKey<ScaffoldMessengerState>();
bool _ready = false;
String? _topic;

// Firebase set na ho to app aam tareeqe se chalti rehti hai
Future<void> setupPush() async {
  if (_key.isEmpty || _app.isEmpty) return;
  try {
    await Firebase.initializeApp(options: const FirebaseOptions(apiKey: _key, appId: _app,
        messagingSenderId: String.fromEnvironment('FIREBASE_SENDER_ID'), projectId: String.fromEnvironment('FIREBASE_PROJECT_ID')));
    FirebaseMessaging.onMessage.listen((m) => messenger.currentState?.showSnackBar(
        SnackBar(content: Text('${m.notification?.title ?? ''}\n${m.notification?.body ?? ''}'))));
    _ready = true;
  } catch (e) {
    debugPrint('push: $e');
  }
}

/// topic null = logout
Future<void> pushTopic(String? topic) async {
  if (!_ready || topic == _topic) return;
  try {
    final fm = FirebaseMessaging.instance;
    if (_topic != null) await fm.unsubscribeFromTopic(_topic!);
    if (topic != null) {
      await fm.requestPermission();
      await fm.subscribeToTopic(topic);
    }
    _topic = topic;
  } catch (e) {
    debugPrint('push: $e');
  }
}
