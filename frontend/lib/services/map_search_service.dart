import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

class MapSearchResult {
  const MapSearchResult({
    required this.name,
    required this.description,
    required this.latitude,
    required this.longitude,
    this.businessId,
    this.isSample = false,
  });

  final String name;
  final String description;
  final double latitude;
  final double longitude;
  final String? businessId;
  final bool isSample;

  factory MapSearchResult.fromBusiness(Map<String, dynamic> business) {
    return MapSearchResult(
      name: business['name'] as String,
      description: business['isSample'] == true
          ? 'Development sample · not a real or verified business'
          : 'Community place',
      latitude: (business['latitude'] as num).toDouble(),
      longitude: (business['longitude'] as num).toDouble(),
      businessId: business['id'] as String?,
      isSample: business['isSample'] == true,
    );
  }
}

class DrivingRoute {
  const DrivingRoute({
    required this.coordinates,
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final List<LatLng> coordinates;
  final double distanceMeters;
  final double durationSeconds;
}

class MapSearchService {
  MapSearchService({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  void close() {
    if (_ownsClient) _client.close();
  }

  Future<List<MapSearchResult>> searchPlaces(
    String query, {
    double? latitude,
    double? longitude,
  }) async {
    final text = query.trim();
    if (text.length < 2) return const [];

    final uri = Uri.https('photon.komoot.io', '/api/', {
      'q': text,
      'limit': '8',
      if (latitude != null) 'lat': latitude.toString(),
      if (longitude != null) 'lon': longitude.toString(),
    });
    final response = await _client.get(uri).timeout(
          const Duration(seconds: 15),
        );
    if (response.statusCode != 200) {
      throw StateError(
        'Place search is unavailable (HTTP ${response.statusCode}).',
      );
    }

    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final features = payload['features'] as List<dynamic>? ?? const [];
    return [
      for (final feature in features)
        if (feature is Map<String, dynamic>) _resultFromFeature(feature),
    ];
  }

  MapSearchResult _resultFromFeature(Map<String, dynamic> feature) {
    final props = feature['properties'] as Map<String, dynamic>;
    final coords = (feature['geometry'] as Map<String, dynamic>)['coordinates']
        as List<dynamic>;
    if (coords.length < 2) {
      throw const FormatException('Place search returned invalid coordinates.');
    }
    final placeName = props['name'] as String? ??
        props['street'] as String? ??
        props['city'] as String? ??
        'Unnamed place';
    final area = [
      props['city'],
      props['state'],
      props['country'],
    ].whereType<String>().where((part) => part.isNotEmpty).toSet().join(', ');
    final kind = props['type'] as String?;
    final info = [
      if (area.isNotEmpty) area,
      if (kind != null && kind.isNotEmpty) kind,
      'OpenStreetMap',
    ].join(' · ');

    return MapSearchResult(
      name: placeName,
      description: info,
      // Photon gives us [longitude, latitude], so keep the order straight.
      longitude: (coords[0] as num).toDouble(),
      latitude: (coords[1] as num).toDouble(),
    );
  }

  Future<DrivingRoute> drivingRoute({
    required double fromLatitude,
    required double fromLongitude,
    required double toLatitude,
    required double toLongitude,
  }) async {
    final uri = Uri.https(
      'router.project-osrm.org',
      '/route/v1/driving/'
          '$fromLongitude,$fromLatitude;$toLongitude,$toLatitude',
      {'overview': 'full', 'geometries': 'geojson'},
    );
    final response = await _client.get(uri).timeout(
          const Duration(seconds: 20),
        );
    if (response.statusCode != 200) {
      throw StateError(
        'Driving route is unavailable (HTTP ${response.statusCode}).',
      );
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final routes = payload['routes'] as List<dynamic>? ?? const [];
    if (payload['code'] != 'Ok' || routes.isEmpty) {
      throw StateError(
        'No mapped driving route was found for this destination.',
      );
    }
    final route = routes.first as Map<String, dynamic>;
    final geometry = route['geometry'] as Map<String, dynamic>;
    final points = geometry['coordinates'] as List<dynamic>;
    if (points.length < 2) {
      throw const FormatException('Driving route returned invalid geometry.');
    }
    return DrivingRoute(
      coordinates: [
        for (final point in points)
          LatLng(
            (point[1] as num).toDouble(),
            (point[0] as num).toDouble(),
          ),
      ],
      distanceMeters: (route['distance'] as num).toDouble(),
      durationSeconds: (route['duration'] as num).toDouble(),
    );
  }
}
