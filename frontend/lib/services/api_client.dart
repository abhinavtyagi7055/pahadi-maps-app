import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class UserSession {
  const UserSession({
    required this.token,
    required this.id,
    required this.role,
    required this.name,
  });

  final String token;
  final String id;
  final String role;
  final String name;

  factory UserSession.fromJson(Map<String, dynamic> json) {
    return UserSession(
      token: json['token'] as String,
      id: json['user']['id'] as String,
      role: json['user']['role'] as String,
      name: json['user']['name'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'token': token,
        'user': {'id': id, 'role': role, 'name': name},
      };

  factory UserSession.restore(String value) {
    return UserSession.fromJson(jsonDecode(value) as Map<String, dynamic>);
  }
}

class ApiClient {
  ApiClient({http.Client? client, FlutterSecureStorage? storage})
      : _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage();

  final http.Client _client;
  final FlutterSecureStorage _storage;
  UserSession? session;

  Uri _uri(String path, [Map<String, String>? query]) {
    return Uri.parse('${AppConfig.apiBaseUrl}$path')
        .replace(queryParameters: query);
  }

  Future<UserSession?> restoreSession() async {
    final saved = await _storage.read(key: 'session');
    if (saved == null) return null;
    try {
      session = UserSession.restore(saved);
      return session;
    } on FormatException {
      await _storage.delete(key: 'session');
      return null;
    } on TypeError {
      await _storage.delete(key: 'session');
      return null;
    }
  }

  Future<UserSession> register({
    required String name,
    required String phoneNumber,
    required String role,
    required String phoneVerificationCode,
  }) async {
    final data = await _request(
      'POST',
      '/v1/auth/register',
      body: {
        'name': name,
        'phoneNumber': phoneNumber,
        'role': role,
        'phoneVerificationCode': phoneVerificationCode,
      },
    );
    session = UserSession.fromJson(data);
    await _storage.write(key: 'session', value: jsonEncode(session!.toJson()));
    return session!;
  }

  Future<UserSession> login({
    required String phoneNumber,
    required String phoneVerificationCode,
  }) async {
    final data = await _request(
      'POST',
      '/v1/auth/login',
      body: {
        'phoneNumber': phoneNumber,
        'phoneVerificationCode': phoneVerificationCode,
      },
    );
    session = UserSession.fromJson(data);
    await _storage.write(key: 'session', value: jsonEncode(session!.toJson()));
    return session!;
  }

  Future<String?> requestPhoneVerification(String phoneNumber) async {
    final result = await _request(
      'POST',
      '/v1/auth/phone-verification',
      body: {'phoneNumber': phoneNumber},
    );
    return result['developmentCode'] as String?;
  }

  Future<List<Map<String, dynamic>>> fetchBusinesses(
    double latitude,
    double longitude,
  ) async {
    final data = await _get('/v1/businesses', {
      'latitude': '$latitude',
      'longitude': '$longitude',
    });
    return (data['businesses'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> fetchRoads(
    double latitude,
    double longitude,
  ) async {
    final data = await _get('/v1/roads/nearby', {
      'latitude': '$latitude',
      'longitude': '$longitude',
    });
    return (data['roads'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> createBusiness(
      Map<String, dynamic> business) async {
    return _post('/v1/businesses', business);
  }

  Future<Map<String, dynamic>> createSos(
    double latitude,
    double longitude,
  ) async {
    return _post('/v1/sos', {'latitude': latitude, 'longitude': longitude});
  }

  Future<String> shareContact(String alertId) async {
    final result = await _post('/v1/sos/$alertId/share-contact', const {});
    return result['phoneNumber'] as String;
  }

  Future<void> resolveSos(String alertId) async {
    await _request('POST', '/v1/sos/$alertId/resolve');
  }

  Future<void> updateHelperLocation(
    double latitude,
    double longitude,
    bool available,
  ) async {
    await _request('POST', '/v1/helpers/location', body: {
      'latitude': latitude,
      'longitude': longitude,
      'available': available,
    });
  }

  Future<Map<String, dynamic>> getSos(String alertId) {
    return _get('/v1/sos/$alertId', const {});
  }

  Future<WebSocketChannel> connectTelemetry() async {
    final user = session;
    if (user == null) {
      throw const ApiException('Sign in to connect telemetry');
    }
    // The socket only needs a short-lived ticket, not the login token in its URL.
    final result = await _post('/v1/telemetry/ticket', const {});
    final base = Uri.parse(AppConfig.apiBaseUrl);
    final socketUri = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '/v1/telemetry',
      queryParameters: {'ticket': result['ticket'] as String},
    );
    return WebSocketChannel.connect(socketUri);
  }

  Future<void> signOut() async {
    session = null;
    await _storage.delete(key: 'session');
  }

  Future<void> registerPushToken(String token,
      {String platform = 'android'}) async {
    await _post('/v1/push/token', {'token': token, 'platform': platform});
  }

  Future<void> deleteAccount() async {
    await _request('DELETE', '/v1/account');
    await signOut();
  }

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> query,
  ) async {
    return _request('GET', path, query: query);
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    return _request('POST', path, body: body);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, dynamic>? body,
  }) async {
    final user = session;
    final headers = <String, String>{
      'content-type': 'application/json',
      if (user != null) 'authorization': 'Bearer ${user.token}',
    };
    final uri = _uri(path, query.isEmpty ? null : query);
    final request = switch (method) {
      'GET' => _client.get(uri, headers: headers),
      'POST' => _client.post(
          uri,
          headers: headers,
          body: jsonEncode(body ?? const {}),
        ),
      'DELETE' => _client.delete(uri, headers: headers),
      _ =>
        throw ArgumentError.value(method, 'method', 'Unsupported HTTP method'),
    };
    final http.Response response;
    try {
      // Don't leave a screen waiting forever if the service is down.
      response = await request.timeout(const Duration(seconds: 12));
    } on http.ClientException {
      throw const ApiException(
        'Could not connect to the Pahadi Maps service. Check that the backend '
        'and database are running, then try again.',
      );
    } on TimeoutException {
      throw const ApiException(
        'The Pahadi Maps service took too long to respond. Please try again.',
      );
    }
    if (response.statusCode == 204) return const {};
    return _decodeResponse(response);
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = response.body.trim();
        if (message.isNotEmpty && !message.startsWith('<')) {
          throw ApiException(
            message.length <= 240 ? message : '${message.substring(0, 237)}...',
            statusCode: response.statusCode,
          );
        }
        throw ApiException(
          'The Pahadi Maps service returned HTTP ${response.statusCode}. Please try again.',
          statusCode: response.statusCode,
        );
      }
      throw ApiException(
        'The server returned an unreadable response.',
        statusCode: response.statusCode,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw ApiException(
        'The server returned an invalid response.',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        decoded['error'] as String? ?? 'Request failed.',
        statusCode: response.statusCode,
      );
    }
    return decoded;
  }
}
