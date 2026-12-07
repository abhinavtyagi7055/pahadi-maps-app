import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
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
  Future<void>? _initialization;
  String? _registeredToken;
  var _firebaseReady = false;
  var _registrationRequested = false;

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await Permission.notification.request();

    try {
      await Firebase.initializeApp();
      _firebaseReady = true;
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundMessageHandler);
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      FirebaseMessaging.instance.onRegistered.listen((token) {
        _registeredToken = token;
        if (api.session != null) unawaited(_registerToken(token));
      });
      FirebaseMessaging.onMessage.listen(_showRemoteMessage);
    } on FirebaseException {
      // Local builds may not have Firebase set up yet.
    } catch (_) {
      // A push hiccup shouldn't stop the map from opening.
    }
  }

  Future<void> registerCurrentToken() async {
    await initialize();
    if (!_firebaseReady || api.session == null) return;
    final token = _registeredToken;
    if (token != null) {
      await _registerToken(token);
      return;
    }
    if (_registrationRequested) return;
    _registrationRequested = true;
    try {
      await FirebaseMessaging.instance.register();
    } catch (error, stackTrace) {
      _registrationRequested = false;
      _reportRegistrationError(error, stackTrace);
    }
  }

  Future<void> _registerToken(String token) async {
    try {
      await api.registerPushToken(token);
    } catch (error, stackTrace) {
      _reportRegistrationError(error, stackTrace);
    }
  }

  void _reportRegistrationError(Object error, StackTrace stackTrace) {
    FlutterError.reportError(FlutterErrorDetails(
      exception: error,
      stack: stackTrace,
      context: ErrorDescription('while registering the Firebase push token'),
    ));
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
