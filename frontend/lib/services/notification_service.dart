import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api_client.dart';

@pragma('vm:entry-point')
Future<void> firebaseBackgroundMessageHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

class NotificationService {
  NotificationService(this.api);

  final ApiClient api;
  final _localNotifications = FlutterLocalNotificationsPlugin();

  Future<void> initialize() async {
    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await Permission.notification.request();

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessageHandler);
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      FirebaseMessaging.instance.onRegistered.listen((token) {
        unawaited(api.registerPushToken(token));
      });
      await FirebaseMessaging.instance.register();
      FirebaseMessaging.onMessage.listen(_showRemoteMessage);
    } on FirebaseException {
      // Local builds may not have Firebase set up yet.
    } catch (_) {
      // A push hiccup shouldn't stop the map from opening.
    }
  }

  Future<void> _showRemoteMessage(RemoteMessage message) async {
    final notification = message.notification;
    await _localNotifications.show(
      id: notification.hashCode,
      title: notification?.title ?? 'Pahadi Maps',
      body: notification?.body ?? 'You have a new safety update.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'pahadi_safety',
          'Pahadi Maps safety',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }
}
