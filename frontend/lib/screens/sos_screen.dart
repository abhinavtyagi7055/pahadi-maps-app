import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';

class SosScreen extends StatefulWidget {
  const SosScreen({required this.api, super.key});

  final ApiClient api;

  @override
  State<SosScreen> createState() => _SosScreenState();
}

class _SosScreenState extends State<SosScreen> {
  var _sending = false;
  String? _alertId;
  String? _error;
  int _notifiedHelpers = 0;
  List<String> _sharedContacts = const [];
  Timer? _contactRefresh;

  Future<void> _sendSos() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError(
            'Location permission is needed to share your SOS location.');
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Turn on location services before sending an SOS.');
      }
      // Get a fresh fix here instead of using wherever the map was last centered.
      final position = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      );
      final result =
          await widget.api.createSos(position.latitude, position.longitude);
      if (mounted) {
        setState(() {
          _alertId = result['alertId'] as String;
          _notifiedHelpers = result['notifiedHelpers'] as int? ?? 0;
        });
        unawaited(_refreshContacts());
        // A helper might respond after the first check, so keep checking for a bit.
        _contactRefresh = Timer.periodic(
          const Duration(seconds: 10),
          (_) => unawaited(_refreshContacts()),
        );
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _refreshContacts() async {
    final alertId = _alertId;
    if (alertId == null) return;
    try {
      final response = await widget.api.getSos(alertId);
      final alert = response['alert'] as Map<String, dynamic>;
      final helpers = alert['helpers'] as List<dynamic>? ?? const [];
      final numbers = [
        for (final helper in helpers.cast<Map<String, dynamic>>())
          if (helper['phoneNumber'] is String) helper['phoneNumber'] as String,
      ];
      if (mounted) setState(() => _sharedContacts = numbers.toSet().toList());
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) {
        setState(
            () => _error = 'Could not refresh emergency responses: $error');
      }
    }
  }

  Future<void> _resolve() async {
    final alertId = _alertId;
    if (alertId == null) return;
    try {
      await widget.api.resolveSos(alertId);
      _contactRefresh?.cancel();
      if (mounted) {
        setState(() {
          _alertId = null;
          _sharedContacts = const [];
        });
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _contactRefresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _alertId != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Emergency SOS')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.health_and_safety_outlined, size: 52),
              const SizedBox(height: 12),
              Text(
                active ? 'SOS sent' : 'Need urgent help?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              Text(
                active
                    ? 'Your location has been sent to available, verified community helpers '
                        'within 10 km. $_notifiedHelpers helpers were notified. Keep this screen '
                        'open while contact responses are checked.'
                    : 'One tap shares your current location with available, verified '
                        'community helpers within 10 km.',
                textAlign: TextAlign.center,
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.red)),
              ],
              if (_sharedContacts.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text(
                  'Verified community helper contacts',
                  style: TextStyle(fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                for (final number in _sharedContacts)
                  Card(
                    child: ListTile(
                      leading:
                          const Icon(Icons.call, color: AppTheme.greenDark),
                      title: SelectableText(number),
                    ),
                  ),
              ],
              const Spacer(),
              if (active)
                OutlinedButton.icon(
                  onPressed: _resolve,
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Resolve emergency'),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                )
              else
                FilledButton.icon(
                  onPressed: _sending ? null : _sendSos,
                  icon: const Icon(Icons.sos, color: Colors.white),
                  label: Text(_sending
                      ? 'Sending your location…'
                      : 'Send emergency SOS'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.red,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 64),
                  ),
                ),
              const SizedBox(height: 14),
              const Text(
                'If you are in immediate danger, also contact local emergency services. '
                'Pahadi Maps does not replace emergency responders.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
