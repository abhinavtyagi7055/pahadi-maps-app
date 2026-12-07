import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pahadi_maps/screens/business_form_screen.dart';
import 'package:pahadi_maps/screens/map_home_screen.dart';
import 'package:pahadi_maps/screens/registration_screen.dart';
import 'package:pahadi_maps/services/api_client.dart';
import 'package:pahadi_maps/services/map_search_service.dart';
import 'package:pahadi_maps/theme/app_theme.dart';

void main() {
  testWidgets('adding a place publishes immediately and omits blank phone',
      (tester) async {
    Map<String, dynamic>? submitted;
    await tester.pumpWidget(
      MaterialApp(
        home: BusinessFormScreen(
          api: ApiClient(
            client: MockClient((request) async {
              submitted = jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response(
                '{"status":"published"}',
                201,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
          latitude: 32.37,
          longitude: 77.24,
        ),
      ),
    );

    await tester.enterText(find.byType(TextFormField).at(0), 'Mountain Cafe');
    expect(find.text('Add place'), findsOneWidget);
    expect(
      find.textContaining('appear to nearby travelers immediately'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Add place'));
    await tester.tap(find.text('Add place'));
    await tester.pumpAndSettle();

    expect(submitted, isNotNull);
    expect(submitted!.containsKey('phoneNumber'), isFalse);
    expect(submitted!['name'], 'Mountain Cafe');
  });

  test('Pahadi Maps uses the mountain-safety green palette', () {
    expect(AppTheme.green, const Color(0xFFD9F2BB));
    expect(AppTheme.red, const Color(0xFFC62828));
  });

  testWidgets('registration screen names the application consistently',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RegistrationScreen(
          api: ApiClient(
            client:
                MockClient((_) async => throw StateError('Unexpected request')),
          ),
          onRegistered: (_) {},
        ),
      ),
    );

    expect(find.text('Pahadi Maps'), findsOneWidget);
    await tester.tap(find.text('Traveler'));
    await tester.pumpAndSettle();
    expect(find.text('Local community helper'), findsOneWidget);
    expect(find.text('Send verification code'), findsOneWidget);
  });

  testWidgets('existing users can switch to phone OTP sign-in', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RegistrationScreen(
          api: ApiClient(
            client: MockClient((request) async {
              expect(request.url.path, '/v1/auth/phone-verification');
              return http.Response(
                '{"status":"verification_sent","developmentCode":"123456"}',
                202,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
          onRegistered: (_) {},
        ),
      ),
    );

    await tester.ensureVisible(find.text('Already registered? Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Already registered? Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to your account'), findsOneWidget);
    expect(find.text('Your name'), findsNothing);
    expect(find.text('How will you use Pahadi Maps?'), findsNothing);
    expect(find.text('Phone number'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, '+911234567890');
    await tester.ensureVisible(find.text('Send verification code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send verification code'));
    await tester.pump();
    expect(
      find.text('Development OTP (no SMS sent): 123456'),
      findsOneWidget,
    );
    expect(find.text('New to Pahadi Maps? Create an account'), findsOneWidget);
  });

  testWidgets('nearby places page filters and returns a selected destination',
      (tester) async {
    MapSearchResult? selectedPlace;
    final businesses = [
      {
        'id': 'sample-chai-kirana',
        'name': 'Chai Kirana (Sample)',
        'category': 'local_shop',
        'latitude': 32.3682,
        'longitude': 77.2447,
        'distanceMeters': 450,
        'isSample': true,
      },
      {
        'id': 'sample-rajma-dhaba',
        'name': 'Desi Rajma Dhaba (Sample)',
        'category': 'dhaba',
        'latitude': 32.3741,
        'longitude': 77.2526,
        'distanceMeters': 620,
        'isSample': true,
      },
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  selectedPlace =
                      await Navigator.of(context).push<MapSearchResult>(
                    MaterialPageRoute(
                      builder: (_) =>
                          NearbyPlacesScreen(businesses: businesses),
                    ),
                  );
                },
                child: const Text('Open nearby places'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open nearby places'));
    await tester.pumpAndSettle();
    expect(find.text('Chai Kirana (Sample)'), findsOneWidget);
    expect(find.text('Desi Rajma Dhaba (Sample)'), findsOneWidget);

    await tester.tap(find.text('Dhabas'));
    await tester.pumpAndSettle();
    expect(find.text('Chai Kirana (Sample)'), findsNothing);
    expect(find.text('Desi Rajma Dhaba (Sample)'), findsOneWidget);

    await tester.tap(find.text('Desi Rajma Dhaba (Sample)'));
    await tester.pumpAndSettle();
    expect(selectedPlace?.name, 'Desi Rajma Dhaba (Sample)');
    expect(selectedPlace?.latitude, 32.3741);
  });

  testWidgets('registration displays a development OTP without sending SMS',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RegistrationScreen(
          api: ApiClient(
            client: MockClient((request) async {
              expect(request.url.path, '/v1/auth/phone-verification');
              return http.Response(
                '{"status":"verification_sent","developmentCode":"123456"}',
                202,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
          onRegistered: (_) {},
        ),
      ),
    );
    await tester.enterText(find.byType(TextFormField).at(1), '+911234567890');
    await tester.ensureVisible(find.text('Send verification code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send verification code'));
    await tester.pump();

    expect(
      find.text('Development OTP (no SMS sent): 123456'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      '123456',
    );
  });

  test('registration reports an actionable error when the backend is offline',
      () async {
    final api = ApiClient(
      client: MockClient((_) async => throw http.ClientException('offline')),
    );

    await expectLater(
      api.register(
        name: 'Traveler',
        phoneNumber: '+911234567890',
        role: 'traveler',
        phoneVerificationCode: '123456',
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          contains('backend and database are running'),
        ),
      ),
    );
  });

  test('phone verification surfaces a readable rate-limit response', () async {
    final api = ApiClient(
      client: MockClient((_) async => http.Response(
            'Too many requests, please try again later.',
            429,
            headers: {'content-type': 'text/plain'},
          )),
    );

    await expectLater(
      api.requestPhoneVerification('+911234567890'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.statusCode, 'statusCode', 429)
            .having(
              (error) => error.message,
              'message',
              contains('Too many requests'),
            ),
      ),
    );
  });

  test('sign-in sends the existing account OTP to the login endpoint',
      () async {
    final api = ApiClient(
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/v1/auth/login');
        expect(request.headers['content-type'], 'application/json');
        expect(
          request.body,
          '{"phoneNumber":"+911234567890","phoneVerificationCode":"123456"}',
        );
        return http.Response(
          '{"error":"No Pahadi Maps account was found for this phone number. Register first."}',
          404,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    await expectLater(
      api.login(
        phoneNumber: '+911234567890',
        phoneVerificationCode: '123456',
      ),
      throwsA(isA<ApiException>().having(
        (error) => error.message,
        'message',
        contains('Register first'),
      )),
    );
  });

  test('place search parses OpenStreetMap place results', () async {
    final service = MapSearchService(
      client: MockClient((request) async {
        expect(request.url.host, 'photon.komoot.io');
        expect(request.url.queryParameters['q'], 'Rohtang');
        return http.Response(
          '{"features":[{"properties":{"name":"Rohtang Pass","city":"Manali","state":"Himachal Pradesh","type":"locality"},"geometry":{"coordinates":[77.2481,32.3717]}}]}',
          200,
        );
      }),
    );

    final results = await service.searchPlaces('Rohtang');

    expect(results, hasLength(1));
    expect(results.single.name, 'Rohtang Pass');
    expect(results.single.latitude, 32.3717);
    expect(results.single.longitude, 77.2481);
    expect(results.single.description, contains('Manali'));
  });

  test('driving route parses routed geometry and trip estimates', () async {
    final service = MapSearchService(
      client: MockClient((request) async {
        expect(request.url.host, 'router.project-osrm.org');
        expect(request.url.path, contains('77.1734,31.1048;77.2481,32.3717'));
        return http.Response(
          '{"code":"Ok","routes":[{"distance":12345,"duration":2345,"geometry":{"type":"LineString","coordinates":[[77.1734,31.1048],[77.2,31.8],[77.2481,32.3717]]}}]}',
          200,
        );
      }),
    );

    final route = await service.drivingRoute(
      fromLatitude: 31.1048,
      fromLongitude: 77.1734,
      toLatitude: 32.3717,
      toLongitude: 77.2481,
    );

    expect(route.coordinates, hasLength(3));
    expect(route.coordinates.first.latitude, 31.1048);
    expect(route.coordinates.last.longitude, closeTo(77.2481, 1e-9));
    expect(route.distanceMeters, 12345);
    expect(route.durationSeconds, 2345);
  });

  test('driving route reports when no mapped route exists', () async {
    final service = MapSearchService(
      client: MockClient(
          (_) async => http.Response('{"code":"NoRoute","routes":[]}', 200)),
    );

    await expectLater(
      service.drivingRoute(
        fromLatitude: 31.1048,
        fromLongitude: 77.1734,
        toLatitude: 32.3717,
        toLongitude: 77.2481,
      ),
      throwsA(isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('No mapped driving route'),
      )),
    );
  });
}
