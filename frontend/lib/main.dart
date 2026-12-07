import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/map_home_screen.dart';
import 'screens/registration_screen.dart';
import 'services/api_client.dart';
import 'services/notification_service.dart';
import 'theme/app_theme.dart';
import 'widgets/pahadi_maps_logo.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PahadiMapsApp());
}

class PahadiMapsApp extends StatefulWidget {
  const PahadiMapsApp({super.key});

  @override
  State<PahadiMapsApp> createState() => _PahadiMapsAppState();
}

class _PahadiMapsAppState extends State<PahadiMapsApp> {
  final _api = ApiClient();
  late final NotificationService _notifications = NotificationService(_api);
  // Hold on to this while the first screen decides where to send us.
  late final Future<UserSession?> _restoredSession = _api.restoreSession();
  UserSession? _session;
  var _restored = false;

  @override
  void initState() {
    super.initState();
    unawaited(_notifications.initialize());
  }

  void _onRegistered(UserSession session) {
    setState(() {
      _session = session;
      _restored = true;
    });
    unawaited(_notifications.registerCurrentToken());
  }

  Future<void> _signOut() async {
    await _api.signOut();
    if (mounted) setState(() => _session = null);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pahadi Maps',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: _restored
          ? _session == null
              ? RegistrationScreen(api: _api, onRegistered: _onRegistered)
              : MapHomeScreen(api: _api, onSignOut: _signOut)
          : FutureBuilder<UserSession?>(
              future: _restoredSession,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Scaffold(
                    body: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const PahadiMapsLogo(height: 120),
                          const SizedBox(height: 24),
                          Text(
                            'Could not restore your session: ${snapshot.error}',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Scaffold(
                    body: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PahadiMapsLogo(height: 120),
                          SizedBox(height: 20),
                          CircularProgressIndicator(),
                        ],
                      ),
                    ),
                  );
                }
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || _restored) return;
                  setState(() {
                    _session = snapshot.data;
                    _restored = true;
                  });
                  if (snapshot.data != null) {
                    unawaited(_notifications.registerCurrentToken());
                  }
                });
                return const Scaffold(
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PahadiMapsLogo(height: 120),
                        SizedBox(height: 20),
                        CircularProgressIndicator(),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
