import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import 'cache_worker.dart';

class TelemetryService {
  TelemetryService(this._cacheWorker);

  final CacheWorker _cacheWorker;
  StreamSubscription<Position>? _subscription;

  bool get isTracking => _subscription != null;

  Future<void> start(
    Future<void> Function(Map<String, dynamic> telemetry, int cacheId)
        onPosition,
    void Function(Object error, StackTrace stackTrace) onError,
  ) async {
    if (_subscription != null) return;
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on location services to use mountain navigation.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw StateError(
          'Location permission is required for navigation and SOS.');
    }
    const uuid = Uuid();
    _subscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 5,
      ),
    ).listen((position) {
      final telemetry = <String, dynamic>{
        'eventId': uuid.v4(),
        'latitude': position.latitude,
        'longitude': position.longitude,
        'speedMps': position.speed.clamp(0, 100),
        'headingDegrees': ((position.heading % 360) + 360) % 360,
        'recordedAt': position.timestamp.toUtc().toIso8601String(),
      };
      unawaited(_storeAndSend(telemetry, onPosition).catchError(onError));
    }, onError: onError);
  }

  Future<void> _storeAndSend(
    Map<String, dynamic> telemetry,
    Future<void> Function(Map<String, dynamic> telemetry, int cacheId)
        onPosition,
  ) async {
    // Save it first, then it can be sent later if the signal drops.
    final id = await _cacheWorker.cacheTelemetry(telemetry);
    if (id is! int) {
      throw StateError('Could not save telemetry to the local cache.');
    }
    await onPosition(telemetry, id);
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
