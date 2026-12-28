import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/maps_service.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/guardians/guardians_screen.dart';
import 'package:sarthi_rakshak/screens/journey/start_journey_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

import 'api_client_test.dart' as fixtures;

// "Plan Your Journey": the estimate follows the travel mode. Guardians: a pending invite can be
// shared by any app (no real SMS company is connected yet).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Travel mode', () {
    test('walk and bus / metro have their own Google mode; the rest go by road', () {
      expect(googleTravelMode('walk'), 'WALK');
      expect(googleTravelMode('bus'), 'TRANSIT');
      expect(googleTravelMode('own_vehicle'), 'TWO_WHEELER');
      for (final m in ['cab', 'auto', null]) {
        expect(googleTravelMode(m), 'DRIVE');
      }
      expect(travelModeWords('WALK'), 'walking');
      expect(travelModeWords('TRANSIT'), 'by public transport');
      expect(travelModeWords('TWO_WHEELER'), 'by bike');
      expect(travelModeWords('DRIVE'), 'by road');
    });

    test('the route request asks Google for the chosen mode', () async {
      final sent = <String>[];
      final google = MockClient((req) async {
        sent.add((jsonDecode(req.body) as Map)['travelMode'] as String);
        return http.Response(
            jsonEncode({
              'routes': [
                {'duration': '1500s', 'distanceMeters': 1800, 'polyline': {'encodedPolyline': 'abc'}},
              ],
            }),
            200);
      });
      final maps = MapsService(client: google, apiKey: 'key');
      final to = Place(lat: 28.5, lng: 77.4, label: 'Office');
      final walk = await maps.route(28.6, 77.3, to, mode: 'WALK');
      await maps.route(28.6, 77.3, to);
      expect(sent, ['WALK', 'DRIVE']);
      expect(walk!.duration, const Duration(minutes: 25));
      expect(walk.distanceM, 1800);
    });
  });

  group('Share invite link', () {
    final serverCalls = <String>[];
    final shared = <MethodCall>[];

    AppState makeState(List<Map<String, dynamic>> guardians) {
      final api = ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          serverCalls.add('${req.method} ${req.url.path}');
          return switch (req.url.path) {
            '/v1/guardians' => http.Response(jsonEncode(guardians), 200),
            '/v1/places' => http.Response('[]', 200),
            '/v1/guardians/g1/invite-link' => http.Response(
                jsonEncode({'link': 'http://gw/i/abc', 'text': 'Hi Ravi, Priya added you. Accept or decline: http://gw/i/abc'}),
                200),
            _ => http.Response('', 204),
          };
        }),
      )..token = 't';
      return AppState(api: api)
        ..me = Me.fromJson(fixtures.me)
        ..guardians = guardians.map(Guardian.fromJson).toList()
        ..stage = Stage.home;
    }

    Map<String, dynamic> guardian(String status) =>
        {'id': 'g1', 'name': 'Ravi', 'relation': null, 'phoneMasked': '+91 98xx xx4521', 'phone': '+919812344521', 'status': status};

    Widget host(AppState s, Widget child) =>
        AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: child));

    setUp(() {
      serverCalls.clear();
      shared.clear();
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async => null);
      m.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/share'), (c) async {
        shared.add(c);
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
    });

    testWidgets('a pending guardian: the menu shares the invite words with the link', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(makeState([guardian('pending')]), const GuardiansScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('share-invite-link')));
      await tester.pumpAndSettle();
      expect(serverCalls, contains('POST /v1/guardians/g1/invite-link'));
      expect(shared, hasLength(1));
      expect((shared.single.arguments as Map)['text'], contains('http://gw/i/abc'));
    });

    testWidgets('an accepted guardian has no "Share invite link"', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(host(makeState([guardian('accepted')]), const GuardiansScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      expect(find.text('Share invite link'), findsNothing);
    });

    testWidgets('Plan Your Journey with no accepted guardian offers "Share invite link"', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
          host(makeState([guardian('pending')]), StartJourneyScreen(maps: MapsService(apiKey: '', deviceGeocoder: false))));
      await tester.pumpAndSettle();
      expect(find.text('At least one guardian must accept your invite first.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('share-invite')));
      await tester.pumpAndSettle();
      expect(find.byType(GuardiansScreen), findsOneWidget);
    });
  });
}
