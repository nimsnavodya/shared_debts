import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'features/notifications/data/push_notification_service.dart';
import 'firebase_options.dart';

Future<void> _initializeFirebase() async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const SharedDebtsApp(
      initializeApp: _initializeFirebase,
    ),
  );
}
