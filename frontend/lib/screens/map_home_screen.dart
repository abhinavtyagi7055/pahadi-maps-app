import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';
import '../services/api_client.dart';
import '../services/cache_worker.dart';
import '../services/map_search_service.dart';
import '../services/telemetry_service.dart';
import '../theme/app_theme.dart';
import '../widgets/pahadi_maps_logo.dart';
import 'business_form_screen.dart';
import 'legal_screen.dart';
import 'sos_screen.dart';

const _rohtangSampleCenter = LatLng(32.3717, 77.2481);

final _developmentSamplePlaces = <Map<String, dynamic>>[
  {
    'id': 'pahadi_maps_sample_chai_kirana',
    'name': 'Chai Kirana (Sample)',
    'category': 'local_shop',
    'description':
        'Illustrative map marker only; not a real or verified business.',
    'latitude': 32.3682,
    'longitude': 77.2447,
    'isSample': true,
  },
  {
    'id': 'pahadi_maps_sample_desirajma_dhaba',
    'name': 'Desi Rajma Dhaba (Sample)',
    'category': 'dhaba',
    'description':
        'Illustrative map marker only; not a real or verified business.',
    'latitude': 32.3741,
    'longitude': 77.2526,
    'isSample': true,
  },
];

class MapHomeScreen extends StatefulWidget {
  const MapHomeScreen({
    required this.api,
    required this.onSignOut,
    super.key,
  });

  final ApiClient api;
  final VoidCallback onSignOut;

  @override
  State<MapHomeScreen> createState() => _MapHomeScreenState();
}

class _MapHomeScreenState extends State<MapHomeScreen> {
  final _cacheWorker = CacheWorker();
  final _mapSearchService = MapSearchService();
  late final TelemetryService _telemetryService =
      TelemetryService(_cacheWorker);
  final _eventCacheIds = <String, int>{};
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSubscription;
  Timer? _reconnectTimer;
  Timer? _riskClearTimer;
  MapLibreMapController? _mapController;
  Line? _routeLine;
  MapSearchResult? _destination;
  DrivingRoute? _drivingRoute;
  bool _loadingRoute = false;
  Position? _position;
  Position? _helperPosition;
  DateTime? _lastHelperPositionUpdate;
  List<Map<String, dynamic>> _businesses = const [];
  List<Map<String, dynamic>> _roads = const [];
  Map<String, dynamic>? _lastRisk;
  String? _status;
  DateTime _lastRiskAlert = DateTime.fromMillisecondsSinceEpoch(0);
  bool _tracking = false;
  bool _offline = false;
  bool _helperAvailable = false;
  bool _loadingPlaces = false;
  bool _workerReady = false;
  bool _roadSourceAdded = false;
  bool _mapStyleLoaded = false;
  bool _placesRefreshQueued = false;
  final _renderedCircles = <Circle>[];
  Timer? _placesRefreshTimer;
  LatLng? _queuedPlacesCenter;
  double? _placesLatitude;
  double? _placesLongitude;

  @override
  void initState() {
    super.initState();
    unawaited(_startWorker());
    unawaited(_loadNearbyPlaces());
  }

  Future<void> _startWorker() async {
    try {
      await _cacheWorker.start();
      if (mounted) setState(() => _workerReady = true);
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Offline cache unavailable: $error');
      }
    }
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _riskClearTimer?.cancel();
    _placesRefreshTimer?.cancel();
    unawaited(_socketSubscription?.cancel());
    unawaited(_telemetryService.stop());
    unawaited(_cacheWorker.close());
    unawaited(_channel?.sink.close());
    _mapSearchService.close();
    super.dispose();
  }

  Future<void> _loadNearbyPlaces({double? latitude, double? longitude}) async {
    final queryLatitude =
        latitude ?? _position?.latitude ?? _initialMapCenter.latitude;
    final queryLongitude =
        longitude ?? _position?.longitude ?? _initialMapCenter.longitude;
    if (_loadingPlaces) {
      _placesRefreshQueued = true;
      _queuedPlacesCenter = LatLng(queryLatitude, queryLongitude);
      return;
    }
    setState(() => _loadingPlaces = true);
    try {
      _placesLatitude = queryLatitude;
      _placesLongitude = queryLongitude;
      final results = await Future.wait([
        widget.api.fetchBusinesses(queryLatitude, queryLongitude),
        widget.api.fetchRoads(queryLatitude, queryLongitude),
      ]);
      await _cacheWorker.start();
      await _cacheWorker.cacheRoads(results[1]);
      final businesses = [
        ...results[0],
        ..._samplePlacesNear(queryLatitude, queryLongitude),
      ];
      if (mounted) {
        setState(() {
          _businesses = businesses;
          _roads = results[1];
          _status = results[1].isEmpty
              ? businesses.any((business) => business['isSample'] == true)
                  ? 'Showing sample places for map testing. No mapped rural roads are available here yet.'
                  : 'No mapped rural roads are available here yet.'
              : '${results[1].length} nearby road segments cached for offline reference.';
        });
      }
      await _renderMapData();
    } on ApiException catch (error) {
      _setDevelopmentSamplePlaces(queryLatitude, queryLongitude);
      await _loadCachedRoads(error.message);
      if (mounted) {
        setState(() {
          _status = _roads.isEmpty
              ? 'Nearby map data unavailable: ${error.message}'
              : 'Showing ${_roads.length} cached road segments. Network data unavailable.';
        });
      }
    } catch (error) {
      _setDevelopmentSamplePlaces(queryLatitude, queryLongitude);
      await _loadCachedRoads(error.toString());
      if (mounted) {
        setState(() {
          _status = _roads.isEmpty
              ? 'Nearby map data unavailable: $error'
              : 'Showing ${_roads.length} cached road segments. Network data unavailable.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingPlaces = false);
      if (_placesRefreshQueued) {
        _placesRefreshQueued = false;
        final center = _queuedPlacesCenter;
        _queuedPlacesCenter = null;
        unawaited(_loadNearbyPlaces(
          latitude: center?.latitude,
          longitude: center?.longitude,
        ));
      }
    }
  }

  List<Map<String, dynamic>> _samplePlacesNear(
    double latitude,
    double longitude,
  ) {
    if (!kDebugMode) return const [];
    return [
      for (final place in _developmentSamplePlaces)
        if (Geolocator.distanceBetween(
              latitude,
              longitude,
              (place['latitude'] as num).toDouble(),
              (place['longitude'] as num).toDouble(),
            ) <=
            20000)
          {
            ...place,
            'distanceMeters': Geolocator.distanceBetween(
              latitude,
              longitude,
              (place['latitude'] as num).toDouble(),
              (place['longitude'] as num).toDouble(),
            ),
          },
    ];
  }

  void _setDevelopmentSamplePlaces(double latitude, double longitude) {
    if (!kDebugMode || !mounted) return;
    final samples = _samplePlacesNear(latitude, longitude);
    setState(() {
      _businesses = [
        ..._businesses.where((place) => place['isSample'] != true),
        ...samples,
      ];
    });
    unawaited(_renderMapData());
  }

  Future<void> _loadCachedRoads(String cause) async {
    try {
      await _cacheWorker.start();
      final roads = await _cacheWorker.cachedRoads();
      if (!mounted || roads.isEmpty) return;
      setState(() {
        _roads = roads;
        _status =
            'Showing ${roads.length} cached road segments. Network data unavailable: $cause';
      });
      await _renderMapData();
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Offline road cache unavailable: $error');
      }
    }
  }

  Future<void> _startTracking() async {
    if (_tracking) {
      // Stop GPS, but leave the socket up if this helper is still on duty.
      await _telemetryService.stop();
      if (!_helperAvailable) _reconnectTimer?.cancel();
      if (!_helperAvailable) {
        await _socketSubscription?.cancel();
        await _channel?.sink.close();
      }
      if (mounted) {
        setState(() {
          if (!_helperAvailable) _channel = null;
          _tracking = false;
          _offline = _helperAvailable && _channel == null;
          _lastRisk = null;
          _status = 'Navigation monitoring stopped.';
        });
      }
      return;
    }
    try {
      await _cacheWorker.start();
      await _telemetryService.start(
        _handlePosition,
        (error, _) {
          if (mounted) {
            setState(
              () => _status = 'Local telemetry processing failed: $error',
            );
          }
        },
      );
      if (mounted) {
        setState(() {
          _tracking = true;
          _status = 'Navigation active. Telemetry is processed on this device.';
        });
      }
      await _connectTelemetry();
    } catch (error) {
      await _telemetryService.stop();
      if (mounted) setState(() => _status = error.toString());
    }
  }

  Future<void> _connectTelemetry() async {
    if ((!_tracking && !_helperAvailable) || !mounted) return;
    if (_channel != null && !_offline) return;
    try {
      final channel = await widget.api.connectTelemetry();
      _channel = channel;
      await channel.ready;
      if (!mounted ||
          (!_tracking && !_helperAvailable) ||
          _channel != channel) {
        await channel.sink.close();
        return;
      }
      unawaited(_socketSubscription?.cancel());
      _socketSubscription = channel.stream.listen(
        _handleSocketMessage,
        onError: (Object error, StackTrace stackTrace) {
          _onSocketDisconnected(error);
        },
        onDone: _onSocketDisconnected,
        cancelOnError: true,
      );
      if (mounted) setState(() => _offline = false);
      final helperPosition = _helperPosition;
      if (_helperAvailable && helperPosition != null) {
        await _updateHelperLocation(helperPosition, true);
      }
      await _uploadPendingTelemetry();
    } catch (error) {
      _onSocketDisconnected(error);
    }
  }

  void _onSocketDisconnected([Object? error]) {
    if ((!_tracking && !_helperAvailable) || !mounted) return;
    _channel = null;
    setState(() {
      _offline = true;
      _status = 'Connection lost. Saving navigation data locally and retrying.';
    });
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 5), _connectTelemetry);
  }

  Future<void> _handlePosition(
      Map<String, dynamic> telemetry, int cacheId) async {
    final firstPosition = _position == null;
    _position = Position(
      longitude: (telemetry['longitude'] as num).toDouble(),
      latitude: (telemetry['latitude'] as num).toDouble(),
      timestamp: DateTime.parse(telemetry['recordedAt'] as String),
      accuracy: 0,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: (telemetry['headingDegrees'] as num).toDouble(),
      headingAccuracy: 0,
      speed: (telemetry['speedMps'] as num).toDouble(),
      speedAccuracy: 0,
      isMocked: false,
    );
    if (_helperAvailable) {
      final previous = _helperPosition;
      final shouldRefresh = previous == null ||
          Geolocator.distanceBetween(
                previous.latitude,
                previous.longitude,
                _position!.latitude,
                _position!.longitude,
              ) >
              250 ||
          _lastHelperPositionUpdate == null ||
          DateTime.now().difference(_lastHelperPositionUpdate!) >
              const Duration(minutes: 1);
      if (shouldRefresh) {
        // No need to send the helper's location on every tiny GPS movement.
        _helperPosition = _position;
        _lastHelperPositionUpdate = DateTime.now();
        unawaited(_updateHelperLocation(_position!, true));
      }
    }
    if (firstPosition && mounted) {
      setState(() {});
      unawaited(_loadNearbyPlaces(
        latitude: _position!.latitude,
        longitude: _position!.longitude,
      ));
      final controller = _mapController;
      if (controller != null) {
        await controller.animateCamera(
          CameraUpdate.newLatLngZoom(
            LatLng(_position!.latitude, _position!.longitude),
            15,
          ),
        );
      }
    }
    final prediction = await _cacheWorker.predictOfflineRisk(telemetry);
    if (_offline && prediction['risk'] != 'low' && mounted) {
      _setRisk(prediction);
      _playRiskAlert();
    } else if (prediction['risk'] == 'low' && mounted && _offline) {
      _riskClearTimer?.cancel();
      setState(() => _lastRisk = null);
    }
    final channel = _channel;
    if (channel == null || _offline) return;
    _eventCacheIds[telemetry['eventId'] as String] = cacheId;
    channel.sink.add(jsonEncode(telemetry));
  }

  Future<void> _uploadPendingTelemetry() async {
    final channel = _channel;
    if (channel == null || !_workerReady) return;
    final pending = await _cacheWorker.pendingTelemetry();
    for (final entry in pending) {
      final telemetry = Map<String, dynamic>.from(entry['payload'] as Map);
      final id = entry['id'];
      if (id is! int) continue;
      _eventCacheIds[telemetry['eventId'] as String] = id;
      channel.sink.add(jsonEncode(telemetry));
    }
  }

  Future<void> _handleSocketMessage(dynamic message) async {
    final decoded = jsonDecode(message as String) as Map<String, dynamic>;
    switch (decoded['type']) {
      case 'telemetry_ack':
        final eventId = decoded['eventId'];
        if (eventId is String) {
          // Keep the cached ping until the server confirms it got there.
          final cacheId = _eventCacheIds.remove(eventId);
          if (cacheId != null) {
            await _cacheWorker.markTelemetryUploaded([cacheId]);
          }
        }
        final peers = decoded['nearbyVehicles'];
        if (peers is List<dynamic>) {
          await _cacheWorker.cachePeers([
            for (final rawPeer in peers)
              {
                ...Map<String, dynamic>.from(rawPeer as Map),
                'blindCurve':
                    rawPeer['curveRiskSource'] == 'verified_blind_curve',
                'estimatedSharpCurve':
                    rawPeer['curveRiskSource'] == 'estimated_sharp_curve',
              },
          ]);
        }
        break;
      case 'collision_risk':
        if (mounted) {
          _setRisk(Map<String, dynamic>.from(decoded));
          _playRiskAlert();
        }
        break;
      case 'sos_alert':
        await _showIncomingSos(decoded);
        break;
      case 'helper_contact_shared':
        await _showSharedContact(decoded);
        break;
      case 'error':
        if (mounted) setState(() => _status = decoded['message'] as String?);
        break;
    }
  }

  void _setRisk(Map<String, dynamic> risk) {
    _riskClearTimer?.cancel();
    setState(() => _lastRisk = risk);
    _riskClearTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _lastRisk = null);
    });
  }

  void _playRiskAlert() {
    if (DateTime.now().difference(_lastRiskAlert) <
        const Duration(seconds: 4)) {
      return;
    }
    _lastRiskAlert = DateTime.now();
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(HapticFeedback.heavyImpact());
  }

  Future<void> _onMapStyleLoaded() async {
    _mapStyleLoaded = true;
    await _renderMapData();
  }

  void _onMapIdle() {
    final camera = _mapController?.cameraPosition;
    if (camera == null || !_mapStyleLoaded) return;
    final latitude = camera.target.latitude;
    final longitude = camera.target.longitude;
    final previousLatitude = _placesLatitude;
    final previousLongitude = _placesLongitude;
    if (previousLatitude != null &&
        previousLongitude != null &&
        Geolocator.distanceBetween(
              previousLatitude,
              previousLongitude,
              latitude,
              longitude,
            ) <
            5000) {
      return;
    }
    _placesRefreshTimer?.cancel();
    _placesRefreshTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(
          _loadNearbyPlaces(latitude: latitude, longitude: longitude)),
    );
  }

  Future<void> _renderMapData() async {
    final controller = _mapController;
    if (controller == null || !_mapStyleLoaded) return;
    try {
      if (!_roadSourceAdded && _roads.isNotEmpty) {
        await controller.addGeoJsonSource('pahadi_maps_roads', {
          'type': 'FeatureCollection',
          'features': [
            for (final road in _roads)
              {
                'type': 'Feature',
                'properties': {
                  'name': road['name'],
                  'narrow': road['narrow'],
                  'blindCurve': road['blindCurve'],
                  'advisory': road['advisory'],
                },
                'geometry': road['geometry'],
              },
          ],
        });
        await controller.addLineLayer(
          'pahadi_maps_roads',
          'pahadi_maps_road_lines',
          const LineLayerProperties(
            lineColor: '#47694A',
            lineWidth: 2.5,
            lineOpacity: 0.85,
          ),
        );
        await controller.addLineLayer(
          'pahadi_maps_roads',
          'pahadi_maps_narrow_road_lines',
          const LineLayerProperties(
            lineColor: '#E68A00',
            lineWidth: 3,
            lineDasharray: [2, 1],
          ),
          filter: [
            '==',
            ['get', 'narrow'],
            true
          ],
        );
        await controller.addLineLayer(
          'pahadi_maps_roads',
          'pahadi_maps_blind_curve_lines',
          const LineLayerProperties(
            lineColor: '#C62828',
            lineWidth: 3.5,
            lineDasharray: [1, 1],
          ),
          filter: [
            '==',
            ['get', 'blindCurve'],
            true
          ],
        );
        _roadSourceAdded = true;
      }
      if (_businesses.isNotEmpty) {
        if (_renderedCircles.isNotEmpty) {
          await controller.removeCircles(_renderedCircles.toList());
          _renderedCircles.clear();
        }
        final circles = await controller.addCircles([
          for (final business in _businesses)
            CircleOptions(
              geometry: LatLng(
                (business['latitude'] as num).toDouble(),
                (business['longitude'] as num).toDouble(),
              ),
              circleRadius: 8,
              circleColor: business['isSample'] == true ? '#E68A00' : '#23452C',
              circleStrokeColor: '#FFFFFF',
              circleStrokeWidth: 2,
            ),
        ]);
        _renderedCircles.addAll(circles);
      }
    } catch (error) {
      if (mounted) setState(() => _status = 'Could not draw map data: $error');
    }
  }

  Future<void> _showIncomingSos(Map<String, dynamic> alert) async {
    if (!mounted || widget.api.session?.role != 'helper') return;
    final alertId = alert['alertId'] as String;
    final latitude = (alert['latitude'] as num).toDouble();
    final longitude = (alert['longitude'] as num).toDouble();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded,
            color: AppTheme.red, size: 36),
        title: const Text('Nearby emergency'),
        content: Text(
          'A traveler needs help ${alert['distanceMeters']} m away.\n'
          'Location: ${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              try {
                final number = await widget.api.shareContact(alertId);
                await Clipboard.setData(ClipboardData(text: number));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text(
                            'Your verified contact was shared with the traveler.')),
                  );
                }
              } catch (error) {
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('Could not share contact: $error')),
                  );
                }
              }
            },
            icon: const Icon(Icons.call_outlined),
            label: const Text('Share contact number'),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.red),
          ),
        ],
      ),
    );
  }

  Future<void> _showSharedContact(Map<String, dynamic> event) async {
    if (!mounted) return;
    final phone = event['phoneNumber'] as String;
    await Clipboard.setData(ClipboardData(text: phone));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.call, color: AppTheme.greenDark),
        title: const Text('A community helper is responding'),
        content: SelectableText('Verified contact number: $phone'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _setHelperAvailability(bool available) async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      );
      _helperPosition = position;
      _lastHelperPositionUpdate = DateTime.now();
      if (available) {
        // Helpers need a live socket to hear about nearby SOS alerts.
        if (mounted) setState(() => _helperAvailable = true);
        await _connectTelemetry();
        if (_offline || _channel == null) {
          throw StateError(
              'Stay connected to receive nearby emergency alerts.');
        }
      }
      await _updateHelperLocation(position, available);
      if (mounted) setState(() => _helperAvailable = available);
      if (!available && !_tracking) {
        _reconnectTimer?.cancel();
        await _socketSubscription?.cancel();
        await _channel?.sink.close();
        if (mounted) setState(() => _channel = null);
      }
    } catch (error) {
      if (available && mounted) setState(() => _helperAvailable = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not update helper availability: $error')),
        );
      }
    }
  }

  Future<void> _updateHelperLocation(
    Position position,
    bool available,
  ) async {
    await widget.api.updateHelperLocation(
      position.latitude,
      position.longitude,
      available,
    );
  }

  Future<void> _openBusinessForm(LatLng point) async {
    if (widget.api.session?.role != 'helper') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Local place listings are available to community helpers.')),
      );
      return;
    }
    final submitted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BusinessFormScreen(
          api: widget.api,
          latitude: point.latitude,
          longitude: point.longitude,
        ),
      ),
    );
    if (submitted == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Place added and visible to nearby travelers.')),
      );
    }
  }

  Future<void> _addBusinessAtCurrentLocation() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      );
      if (mounted) {
        await _openBusinessForm(LatLng(position.latitude, position.longitude));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not find your location: $error')),
        );
      }
    }
  }

  void _showBusinesses() {
    unawaited(_openNearbyPlaces());
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete account'),
        content: const Text(
          'This permanently removes your profile, SOS records, business listings, '
          'telemetry, and push registration.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.red),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.deleteAccount();
      widget.onSignOut();
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    }
  }

  void _openPrivacy() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Privacy and data use',
          sections: [
            'Pahadi Maps uses your phone number only for account verification and SOS contact sharing.',
            'Precise location is used for map positioning, nearby services, navigation warnings, and SOS requests only while you use the relevant features.',
            'Telemetry is retained for seven days by the default database retention job and is deleted when you delete your account.',
            'Firebase Cloud Messaging may use a device token to deliver SOS notifications. Push setup is optional and must be disabled unless Firebase and the Google privacy terms are acceptable.',
            'Map, geocoding, routing, and tile providers receive requests needed to provide their services. Configure production providers with suitable privacy terms before public release.',
            'You can delete your account and associated application data from the map menu.',
          ],
        ),
      ),
    );
  }

  Future<void> _openNearbyPlaces() async {
    final destination = await Navigator.of(context).push<MapSearchResult>(
      MaterialPageRoute(
        builder: (_) => NearbyPlacesScreen(businesses: _businesses),
      ),
    );
    if (destination != null && mounted) {
      await _selectDestination(destination);
    }
  }

  Future<void> _showPlaceSearch() async {
    final searchController = TextEditingController();
    var results = <MapSearchResult>[];
    var isSearching = false;
    String? errorMessage;
    final destination = await showModalBottomSheet<MapSearchResult>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final query = searchController.text.trim().toLowerCase();
          final localMatches = query.length < 2
              ? <MapSearchResult>[]
              : _businesses
                  .where((business) =>
                      (business['name'] as String)
                          .toLowerCase()
                          .contains(query) ||
                      (business['category'] as String)
                          .toLowerCase()
                          .contains(query))
                  .map(MapSearchResult.fromBusiness)
                  .toList();

          Future<void> search() async {
            final searchQuery = searchController.text.trim();
            if (searchQuery.length < 2) {
              setSheetState(() {
                errorMessage = 'Enter at least two characters to search.';
                results = [];
              });
              return;
            }
            setSheetState(() {
              isSearching = true;
              errorMessage = null;
            });
            try {
              final camera = _mapController?.cameraPosition?.target;
              final found = await _mapSearchService.searchPlaces(
                searchQuery,
                latitude: camera?.latitude,
                longitude: camera?.longitude,
              );
              if (sheetContext.mounted) {
                setSheetState(() {
                  results = found;
                  errorMessage = found.isEmpty
                      ? 'No OpenStreetMap places matched that search.'
                      : null;
                });
              }
            } catch (error) {
              if (sheetContext.mounted) {
                setSheetState(() => errorMessage = 'Search failed: $error');
              }
            } finally {
              if (sheetContext.mounted) {
                setSheetState(() => isSearching = false);
              }
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .72,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: searchController,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              decoration: const InputDecoration(
                                hintText: 'Search places or destinations',
                                prefixIcon: Icon(Icons.search),
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) => setSheetState(() {}),
                              onSubmitted: (_) => unawaited(search()),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Search OpenStreetMap places',
                            onPressed: isSearching ? null : search,
                            icon: const Icon(Icons.travel_explore),
                          ),
                        ],
                      ),
                    ),
                    if (isSearching) const LinearProgressIndicator(),
                    if (errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          errorMessage!,
                          style: const TextStyle(color: AppTheme.red),
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        children: [
                          if (localMatches.isNotEmpty) ...[
                            const ListTile(
                              dense: true,
                              title: Text('Nearby community places'),
                            ),
                            for (final result in localMatches)
                              ListTile(
                                leading: Icon(
                                  result.isSample
                                      ? Icons.science_outlined
                                      : Icons.storefront_outlined,
                                  color: result.isSample
                                      ? AppTheme.amber
                                      : AppTheme.greenDark,
                                ),
                                title: Text(result.name),
                                subtitle: Text(result.description),
                                onTap: () =>
                                    Navigator.pop(sheetContext, result),
                              ),
                          ],
                          if (results.isNotEmpty) ...[
                            const ListTile(
                              dense: true,
                              title: Text('OpenStreetMap search results'),
                            ),
                            for (final result in results)
                              ListTile(
                                leading: const Icon(Icons.place_outlined),
                                title: Text(result.name),
                                subtitle: Text(result.description),
                                onTap: () =>
                                    Navigator.pop(sheetContext, result),
                              ),
                          ],
                          if (query.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'Search nearby community places or search OpenStreetMap for a destination.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          if (query.isNotEmpty &&
                              localMatches.isEmpty &&
                              results.isEmpty &&
                              !isSearching &&
                              errorMessage == null)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'No matching places yet. Search OpenStreetMap for more destinations.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text(
                              'Place search and route previews need internet. '
                              'Routes are estimates, not turn-by-turn guidance.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    searchController.dispose();
    if (destination != null && mounted) {
      await _selectDestination(destination);
    }
  }

  Future<void> _selectDestination(MapSearchResult destination) async {
    final previousLine = _routeLine;
    _routeLine = null;
    _drivingRoute = null;
    if (previousLine != null) {
      await _mapController?.removeLine(previousLine);
    }
    if (!mounted) return;
    setState(() => _destination = destination);
    await _mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(destination.latitude, destination.longitude),
        13,
      ),
    );
  }

  Future<void> _previewDrivingRoute() async {
    final destination = _destination;
    if (destination == null || _loadingRoute) return;
    setState(() => _loadingRoute = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Turn on location services to preview a route.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('Location permission is required to route from here.');
      }
      final origin = _position ??
          await Geolocator.getCurrentPosition(
            locationSettings:
                const LocationSettings(accuracy: LocationAccuracy.high),
          );
      final route = await _mapSearchService.drivingRoute(
        fromLatitude: origin.latitude,
        fromLongitude: origin.longitude,
        toLatitude: destination.latitude,
        toLongitude: destination.longitude,
      );
      final controller = _mapController;
      if (controller == null || !mounted) return;
      final previousLine = _routeLine;
      if (previousLine != null) await controller.removeLine(previousLine);
      _routeLine = await controller.addLine(
        LineOptions(
          geometry: route.coordinates,
          lineColor: '#1769AA',
          lineWidth: 5,
          lineOpacity: 0.9,
        ),
      );
      if (!mounted) return;
      setState(() => _drivingRoute = route);
      final latitudes =
          route.coordinates.map((coordinate) => coordinate.latitude);
      final longitudes =
          route.coordinates.map((coordinate) => coordinate.longitude);
      await controller.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(
              latitudes.reduce((a, b) => a < b ? a : b),
              longitudes.reduce((a, b) => a < b ? a : b),
            ),
            northeast: LatLng(
              latitudes.reduce((a, b) => a > b ? a : b),
              longitudes.reduce((a, b) => a > b ? a : b),
            ),
          ),
          left: 48,
          top: 160,
          right: 48,
          bottom: 190,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not show route: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingRoute = false);
    }
  }

  Future<void> _clearDestination() async {
    final line = _routeLine;
    _routeLine = null;
    _drivingRoute = null;
    if (line != null) await _mapController?.removeLine(line);
    if (mounted) setState(() => _destination = null);
  }

  void _onMapCreated(MapLibreMapController controller) {
    _mapController = controller;
    controller.onCircleTapped.add((circle) {
      final index = _renderedCircles.indexWhere((item) => item.id == circle.id);
      if (index >= 0 && index < _businesses.length) {
        unawaited(
          _selectDestination(MapSearchResult.fromBusiness(_businesses[index])),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isHelper = widget.api.session?.role == 'helper';
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PahadiMapsLogo(height: 28, showName: false),
            SizedBox(width: 8),
            Text(
              'Pahadi Maps',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Search destinations',
            onPressed: _showPlaceSearch,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            tooltip: 'Nearby local places',
            onPressed: _showBusinesses,
            icon: const Icon(Icons.storefront_outlined),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'business') {
                unawaited(_addBusinessAtCurrentLocation());
              } else if (value == 'signout') {
                widget.onSignOut();
              } else if (value == 'delete') {
                unawaited(_deleteAccount());
              } else if (value == 'privacy') {
                _openPrivacy();
              }
            },
            itemBuilder: (context) => [
              if (isHelper)
                const PopupMenuItem(
                  value: 'business',
                  child: Text('Add a place at my location'),
                ),
              const PopupMenuItem(value: 'signout', child: Text('Sign out')),
              const PopupMenuItem(
                value: 'privacy',
                child: Text('Privacy and data use'),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete account and data'),
              ),
            ],
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: AppConfig.mapStyleUrl.isEmpty
                ? const _MapSetupArtwork()
                : MapLibreMap(
                    styleString: AppConfig.mapStyleUrl,
                    initialCameraPosition: CameraPosition(
                      target: _initialMapCenter,
                      zoom: 10,
                    ),
                    myLocationEnabled: _position != null,
                    compassEnabled: true,
                    onMapCreated: _onMapCreated,
                    onStyleLoadedCallback: _onMapStyleLoaded,
                    trackCameraPosition: true,
                    onCameraIdle: _onMapIdle,
                    onMapClick: (_, point) {
                      if (isHelper) unawaited(_openBusinessForm(point));
                    },
                  ),
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Column(
              children: [
                if (_status != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Icon(
                            _offline
                                ? Icons.cloud_off_outlined
                                : Icons.route_outlined,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(_status!)),
                          if (_loadingPlaces)
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_lastRisk != null)
                  Card(
                    color: _lastRisk!['risk'] == 'high'
                        ? const Color(0xFFFFE2DF)
                        : const Color(0xFFFFF0C2),
                    child: ListTile(
                      leading: Icon(
                        Icons.warning_amber_rounded,
                        color: _lastRisk!['risk'] == 'high'
                            ? AppTheme.red
                            : Colors.brown,
                      ),
                      title: Text(
                        _lastRisk!['test'] == true
                            ? 'TEST: Simulated collision warning'
                            : _lastRisk!['curveRiskSource'] ==
                                    'estimated_sharp_curve'
                                ? 'Estimated sharp-curve collision risk'
                                : _lastRisk!['curveRiskSource'] ==
                                        'verified_blind_curve'
                                    ? 'Blind-curve collision risk'
                                    : _lastRisk!['source'] == 'offline_estimate'
                                        ? 'Offline vehicle-position estimate'
                                        : 'Vehicle collision risk',
                      ),
                      subtitle: Text(
                        _lastRisk!['test'] == true
                            ? 'TEST ONLY. No real collision is occurring.'
                            : _lastRisk!['curveRiskSource'] ==
                                    'estimated_sharp_curve'
                                ? 'Curve estimated from road shape, not a verified blindspot. Slow down.'
                                : _lastRisk!['curveRiskSource'] ==
                                        'verified_blind_curve'
                                    ? 'Blind curve. Slow down and proceed carefully.'
                                    : 'Slow down and proceed carefully.',
                      ),
                    ),
                  ),
                if (_roads.any(
                  (road) => (road['advisory'] as String?)?.isNotEmpty == true,
                ))
                  Card(
                    color: const Color(0xFFFFF0C2),
                    child: ExpansionTile(
                      leading: const Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.brown,
                      ),
                      title: const Text('Seasonal road advisories'),
                      children: [
                        for (final road in _roads)
                          if ((road['advisory'] as String?)?.isNotEmpty == true)
                            ListTile(
                              dense: true,
                              title: Text(
                                road['name'] as String? ?? 'Mountain road',
                              ),
                              subtitle: Text(road['advisory'] as String),
                            ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            right: 14,
            bottom: _destination == null ? 20 : 176,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (isHelper)
                  SizedBox(
                    width: 260,
                    child: Card(
                      child: SwitchListTile(
                        title: const Text('Available to help'),
                        value: _helperAvailable,
                        onChanged: _setHelperAvailability,
                      ),
                    ),
                  ),
                FilledButton.tonalIcon(
                  onPressed: _workerReady ? _startTracking : null,
                  icon:
                      Icon(_tracking ? Icons.pause : Icons.navigation_outlined),
                  label: Text(
                    _tracking
                        ? 'Stop safety tracking'
                        : 'Start safety tracking',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                        builder: (_) => SosScreen(api: widget.api)),
                  ),
                  icon: const Icon(Icons.sos, color: Colors.white),
                  label:
                      const Text('SOS', style: TextStyle(color: Colors.white)),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.red,
                    minimumSize: const Size(140, 54),
                  ),
                ),
              ],
            ),
          ),
          if (_destination != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 16,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                  child: Row(
                    children: [
                      const Icon(Icons.place, color: AppTheme.greenDark),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _destination!.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              _drivingRoute == null
                                  ? _destination!.description
                                  : '${(_drivingRoute!.distanceMeters / 1000).toStringAsFixed(1)} km · '
                                      '${(_drivingRoute!.durationSeconds / 60).round()} min estimate · route preview only',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonalIcon(
                        onPressed: _loadingRoute ? null : _previewDrivingRoute,
                        icon: _loadingRoute
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                _drivingRoute == null
                                    ? Icons.directions
                                    : Icons.refresh,
                              ),
                        label:
                            Text(_drivingRoute == null ? 'Route' : 'Refresh'),
                      ),
                      IconButton(
                        tooltip: 'Clear destination',
                        onPressed: _clearDestination,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (AppConfig.mapStyleUrl.isEmpty)
            const Positioned(
              left: 14,
              right: 14,
              bottom: 20,
              child: IgnorePointer(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 130),
                  child: Text(
                    'Configure MAP_STYLE_URL with your MapLibre vector style to enable the interactive map.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: isHelper
          ? FloatingActionButton.small(
              tooltip: 'Add a rural business at your location',
              onPressed: _addBusinessAtCurrentLocation,
              child: const Icon(Icons.add_location_alt_outlined),
            )
          : null,
    );
  }
}

class NearbyPlacesScreen extends StatefulWidget {
  const NearbyPlacesScreen({
    required this.businesses,
    super.key,
  });

  final List<Map<String, dynamic>> businesses;

  @override
  State<NearbyPlacesScreen> createState() => _NearbyPlacesScreenState();
}

class _NearbyPlacesScreenState extends State<NearbyPlacesScreen> {
  static const _categories = {
    'all': 'All',
    'dhaba': 'Dhabas',
    'local_shop': 'Local shops',
    'mechanic': 'Mechanics',
    'homestay': 'Homestays',
    'medical_shop': 'Medical shops',
  };

  String _selectedCategory = 'all';

  @override
  Widget build(BuildContext context) {
    final filtered = _selectedCategory == 'all'
        ? widget.businesses
        : widget.businesses
            .where((business) => business['category'] == _selectedCategory)
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nearby local places'),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ListTile(
              title: Text('Community recommendations'),
              subtitle: Text(
                'Community-submitted places; details are not independently verified.',
              ),
            ),
            if (filtered.any((business) => business['isSample'] == true))
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Sample markers are for testing only and do not represent real or verified businesses.',
                  style: TextStyle(
                    color: Colors.deepOrange,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final category in _categories.entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text(category.value),
                        selected: _selectedCategory == category.key,
                        onSelected: (_) => setState(
                          () => _selectedCategory = category.key,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const Center(
                      child: Text('No local places match this filter.'),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final business = filtered[index];
                        final category = _categories[business['category']] ??
                            business['category'] as String;
                        final distance =
                            (business['distanceMeters'] as num?)?.round();
                        return ListTile(
                          onTap: () => Navigator.pop(
                            context,
                            MapSearchResult.fromBusiness(business),
                          ),
                          leading: Icon(
                            business['isSample'] == true
                                ? Icons.science_outlined
                                : Icons.storefront_outlined,
                            color: business['isSample'] == true
                                ? AppTheme.amber
                                : AppTheme.greenDark,
                          ),
                          title: Text(business['name'] as String),
                          subtitle: Text(
                            '$category'
                            '${distance == null ? '' : ' · $distance m away'}'
                            '${business['isSample'] == true ? ' · SAMPLE ONLY' : ''}',
                          ),
                          trailing: business['phoneNumber'] == null
                              ? null
                              : const Icon(Icons.phone_outlined),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

LatLng get _initialMapCenter =>
    kDebugMode ? _rohtangSampleCenter : const LatLng(31.1048, 77.1734);

class _MapSetupArtwork extends StatelessWidget {
  const _MapSetupArtwork();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppTheme.green,
      child: CustomPaint(
        painter: _MountainRoadPainter(),
        child: Center(
          child: Card(
            margin: EdgeInsets.all(48),
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'Mountain roads and local place markers will appear here when your MapLibre style is configured.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MountainRoadPainter extends CustomPainter {
  const _MountainRoadPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final ridge = Paint()
      ..color = const Color(0xFFB5D79B)
      ..style = PaintingStyle.fill;
    final ridgePath = Path()
      ..moveTo(0, size.height * .42)
      ..lineTo(size.width * .23, size.height * .18)
      ..lineTo(size.width * .4, size.height * .39)
      ..lineTo(size.width * .63, size.height * .12)
      ..lineTo(size.width, size.height * .4)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(ridgePath, ridge);

    final road = Paint()
      ..color = const Color(0xFFF9F7E8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20
      ..strokeCap = StrokeCap.round;
    final roadPath = Path()
      ..moveTo(size.width * .95, size.height * .8)
      ..cubicTo(
        size.width * .7,
        size.height * .75,
        size.width * .75,
        size.height * .54,
        size.width * .46,
        size.height * .58,
      )
      ..cubicTo(
        size.width * .2,
        size.height * .62,
        size.width * .38,
        size.height * .42,
        size.width * .08,
        size.height * .45,
      );
    canvas.drawPath(roadPath, road);
    road
      ..color = const Color(0xFF61764F)
      ..strokeWidth = 2;
    canvas.drawPath(roadPath, road);
  }

  @override
  bool shouldRepaint(covariant _MountainRoadPainter oldDelegate) => false;
}
