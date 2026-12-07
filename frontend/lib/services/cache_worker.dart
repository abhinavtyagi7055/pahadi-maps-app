import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class CacheWorker {
  CacheWorker();

  Isolate? _isolate;
  SendPort? _commands;
  Future<void>? _starting;
  final ReceivePort _responses = ReceivePort();
  final Map<int, Completer<Object?>> _waiting = {};
  var _nextId = 0;

  Future<void> start() {
    if (_commands != null) return Future<void>.value();
    return _starting ??= _start();
  }

  Future<void> _start() async {
    try {
      final directory = await getApplicationSupportDirectory();
      // Keep SQLite work off the UI isolate so GPS updates don't freeze the map.
      _isolate = await Isolate.spawn(
        _cacheWorkerEntry,
        _WorkerConfig(
          _responses.sendPort,
          path.join(directory.path, 'pahadi_maps_cache.sqlite'),
        ),
      );
      _responses.listen((message) {
        if (message is SendPort) {
          _commands = message;
          return;
        }
        if (message is! Map<Object?, Object?>) return;
        final id = message['id'];
        if (id is! int) return;
        final completer = _waiting.remove(id);
        if (completer == null) return;
        if (message['ok'] == true) {
          completer.complete(message['value']);
        } else {
          completer.completeError(StateError(message['error'] as String));
        }
      });
      while (_commands == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await _send('ready', const {});
    } catch (_) {
      _starting = null;
      rethrow;
    }
  }

  Future<Object?> cacheTelemetry(Map<String, dynamic> telemetry) {
    return _send('telemetry', telemetry);
  }

  Future<List<Map<String, dynamic>>> pendingTelemetry() async {
    final rows = await _send('pending', const {}) as List<dynamic>;
    return rows.cast<Map<String, dynamic>>();
  }

  Future<void> markTelemetryUploaded(List<int> ids) async {
    await _send('uploaded', ids);
  }

  Future<void> cacheRoads(List<Map<String, dynamic>> roads) async {
    await _send('roads', roads);
  }

  Future<List<Map<String, dynamic>>> cachedRoads() async {
    final roads = await _send('read_roads', const {}) as List<dynamic>;
    return roads.cast<Map<String, dynamic>>();
  }

  Future<void> cachePeers(List<Map<String, dynamic>> peers) async {
    await _send('peers', peers);
  }

  Future<Map<String, dynamic>> predictOfflineRisk(
    Map<String, dynamic> currentTelemetry,
  ) async {
    return await _send('predict', currentTelemetry) as Map<String, dynamic>;
  }

  Future<Object?> _send(String action, Object? payload) {
    final port = _commands;
    if (port == null) {
      throw StateError('Pahadi Maps cache worker has not started');
    }
    final id = _nextId++;
    final completer = Completer<Object?>();
    // Match each reply back to the Future that asked for it.
    _waiting[id] = completer;
    port.send({'id': id, 'action': action, 'payload': payload});
    return completer.future;
  }

  Future<void> close() async {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    _starting = null;
    _responses.close();
    for (final waiter in _waiting.values) {
      waiter.completeError(StateError('Cache worker closed'));
    }
    _waiting.clear();
  }
}

class _WorkerConfig {
  const _WorkerConfig(this.replyTo, this.databasePath);

  final SendPort replyTo;
  final String databasePath;
}

void _cacheWorkerEntry(_WorkerConfig config) {
  final commands = ReceivePort();
  config.replyTo.send(commands.sendPort);
  final database = sqlite3.open(config.databasePath);
  database.execute('PRAGMA journal_mode = WAL');
  database.execute('''
    CREATE TABLE IF NOT EXISTS telemetry_cache (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      payload TEXT NOT NULL,
      uploaded INTEGER NOT NULL DEFAULT 0,
      recorded_at TEXT NOT NULL
    )
  ''');
  database.execute('''
    CREATE TABLE IF NOT EXISTS road_cache (
      road_id TEXT PRIMARY KEY,
      payload TEXT NOT NULL,
      cached_at TEXT NOT NULL
    )
  ''');
  database.execute('''
    CREATE TABLE IF NOT EXISTS peer_cache (
      user_id TEXT PRIMARY KEY,
      payload TEXT NOT NULL,
      recorded_at TEXT NOT NULL
    )
  ''');
  commands.listen((message) {
    if (message is! Map<Object?, Object?>) return;
    final id = message['id'];
    if (id is! int) return;
    try {
      final payload = message['payload'];
      Object? result;
      switch (message['action']) {
        case 'ready':
          break;
        case 'telemetry':
          final telemetry = Map<String, dynamic>.from(payload! as Map);
          database.execute(
            'INSERT INTO telemetry_cache (payload, recorded_at) VALUES (?, ?)',
            [jsonEncode(telemetry), telemetry['recordedAt']],
          );
          result = database.lastInsertRowId;
          database.execute(
            'DELETE FROM telemetry_cache WHERE recorded_at < ?',
            [
              DateTime.now().subtract(const Duration(days: 3)).toIso8601String()
            ],
          );
          break;
        case 'pending':
          result = database
              .select(
                'SELECT id, payload FROM telemetry_cache WHERE uploaded = 0 ORDER BY id LIMIT 100',
              )
              .map((row) => {
                    'id': row['id'],
                    'payload': jsonDecode(row['payload'] as String),
                  })
              .toList();
          break;
        case 'uploaded':
          // Only pings the server has acknowledged get marked as sent.
          final ids = payload! as List<dynamic>;
          database.execute('BEGIN');
          for (final rowId in ids) {
            database.execute(
              'UPDATE telemetry_cache SET uploaded = 1 WHERE id = ?',
              [rowId],
            );
          }
          database.execute('COMMIT');
          break;
        case 'roads':
          for (final road in payload! as List<dynamic>) {
            final item = Map<String, dynamic>.from(road as Map);
            database.execute(
              '''INSERT INTO road_cache (road_id, payload, cached_at)
                 VALUES (?, ?, ?) ON CONFLICT(road_id) DO UPDATE SET
                 payload = excluded.payload, cached_at = excluded.cached_at''',
              [
                item['id'],
                jsonEncode(item),
                DateTime.now().toUtc().toIso8601String(),
              ],
            );
          }
          database.execute(
            '''DELETE FROM road_cache
               WHERE rowid NOT IN (
                 SELECT rowid FROM road_cache ORDER BY cached_at DESC LIMIT 5000
               )''',
          );
          database.execute(
            "DELETE FROM road_cache WHERE cached_at < ?",
            [
              DateTime.now()
                  .subtract(const Duration(days: 14))
                  .toIso8601String()
            ],
          );
          break;
        case 'read_roads':
          result = database
              .select(
                'SELECT payload FROM road_cache ORDER BY cached_at DESC LIMIT 500',
              )
              .map((row) => jsonDecode(row['payload'] as String))
              .toList();
          break;
        case 'peers':
          for (final peer in payload! as List<dynamic>) {
            final item = Map<String, dynamic>.from(peer as Map);
            database.execute(
              '''INSERT INTO peer_cache (user_id, payload, recorded_at)
                 VALUES (?, ?, ?) ON CONFLICT(user_id) DO UPDATE SET
                 payload = excluded.payload, recorded_at = excluded.recorded_at''',
              [item['userId'], jsonEncode(item), item['recordedAt']],
            );
          }
          break;
        case 'predict':
          result = _predictRisk(
              database, Map<String, dynamic>.from(payload! as Map));
          break;
        default:
          throw ArgumentError('Unknown cache worker action');
      }
      config.replyTo.send({'id': id, 'ok': true, 'value': result});
    } catch (error) {
      config.replyTo.send({'id': id, 'ok': false, 'error': error.toString()});
    }
  });
}

Map<String, dynamic> _predictRisk(
  Database database,
  Map<String, dynamic> current,
) {
  final now = DateTime.parse(current['recordedAt'] as String);
  // Old peer locations aren't useful for a warning, so only check fresh ones.
  final peers = database.select(
    "SELECT payload, recorded_at FROM peer_cache WHERE recorded_at >= ?",
    [now.subtract(const Duration(seconds: 30)).toIso8601String()],
  );
  var nearestDistance = double.infinity;
  var highRisk = false;
  var elevatedRisk = false;
  String? curveRiskSource;
  for (final row in peers) {
    final peer = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final age =
        now.difference(DateTime.parse(row['recorded_at'] as String)).inSeconds;
    if (age < 0 || age > 30) continue;
    final peerLatitude = peer['latitude'] as num;
    final peerLongitude = peer['longitude'] as num;
    final projected = _project(
      peerLatitude.toDouble(),
      peerLongitude.toDouble(),
      (peer['speedMps'] as num).toDouble(),
      (peer['headingDegrees'] as num).toDouble(),
      age.toDouble(),
    );
    final distance = _distanceMeters(
      (current['latitude'] as num).toDouble(),
      (current['longitude'] as num).toDouble(),
      projected.$1,
      projected.$2,
    );
    if (distance < nearestDistance) nearestDistance = distance;
    final currentHeading = (current['headingDegrees'] as num).toDouble();
    final peerHeading = (peer['headingDegrees'] as num).toDouble();
    final headingDifference = _headingDifference(currentHeading, peerHeading);
    final opposing = headingDifference >= 135;
    final convergingCourses = opposing || headingDifference <= 45;
    final radians = math.pi / 180;
    final latitude =
        ((current['latitude'] as num).toDouble() + projected.$1) / 2 * radians;
    final east = (projected.$2 - (current['longitude'] as num).toDouble()) *
        radians *
        6371000 *
        math.cos(latitude);
    final north = (projected.$1 - (current['latitude'] as num).toDouble()) *
        radians *
        6371000;
    final ownSpeed = (current['speedMps'] as num).toDouble();
    final peerSpeed = (peer['speedMps'] as num).toDouble();
    final closingSpeed = -(east *
                (peerSpeed * math.sin(peerHeading * radians) -
                    ownSpeed * math.sin(currentHeading * radians)) +
            north *
                (peerSpeed * math.cos(peerHeading * radians) -
                    ownSpeed * math.cos(currentHeading * radians))) /
        (distance > 0 ? distance : 1);
    final curveRiskZone =
        peer['blindCurve'] == true || peer['estimatedSharpCurve'] == true;
    if (convergingCourses && closingSpeed > 0 && distance < 500) {
      elevatedRisk = true;
    }
    if (opposing && curveRiskZone && closingSpeed > 0 && distance < 250) {
      elevatedRisk = true;
      curveRiskSource = peer['blindCurve'] == true
          ? 'verified_blind_curve'
          : 'estimated_sharp_curve';
    }
    if ((convergingCourses &&
            closingSpeed > 0 &&
            distance < 100 &&
            distance / closingSpeed < 10) ||
        (opposing &&
            curveRiskZone &&
            distance < 150 &&
            closingSpeed > 0 &&
            distance / closingSpeed < 15) ||
        (opposing && distance < 15)) {
      highRisk = true;
    }
  }
  final risk = highRisk
      ? 'high'
      : elevatedRisk
          ? 'elevated'
          : 'low';
  return {
    'risk': risk,
    'nearestCachedVehicleMeters':
        nearestDistance.isFinite ? nearestDistance : null,
    'source': 'offline_estimate',
    if (curveRiskSource != null) 'curveRiskSource': curveRiskSource,
  };
}

(double, double) _project(
  double latitude,
  double longitude,
  double speedMps,
  double headingDegrees,
  double seconds,
) {
  final radians = headingDegrees * 3.141592653589793 / 180;
  final distance = speedMps * seconds;
  final nextLatitude =
      latitude + (distance * math.cos(radians) / 6371000) * 180 / math.pi;
  final nextLongitude = longitude +
      (distance *
              math.sin(radians) /
              (6371000 * math.cos(latitude * math.pi / 180))) *
          180 /
          math.pi;
  return (nextLatitude, nextLongitude);
}

double _distanceMeters(
    double latitude1, double longitude1, double latitude2, double longitude2) {
  final radians = math.pi / 180;
  final north = (latitude2 - latitude1) * radians * 6371000;
  final east = (longitude2 - longitude1) *
      radians *
      6371000 *
      math.cos((latitude1 + latitude2) / 2 * radians);
  return math.sqrt(east * east + north * north);
}

double _headingDifference(double first, double second) {
  final difference = ((first - second + 540) % 360) - 180;
  return difference.abs();
}
