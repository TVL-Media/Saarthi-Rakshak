import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/maps_service.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/help/guides.dart';
import 'package:sarthi_rakshak/screens/journey/start_journey_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

// Journey: the travel icons show a time each, the last travel mode is selected, stops can be added;
// the home guides open their own page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final googleBodies = <Map<String, dynamic>>[];

  AppState makeState() {
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async => switch (req.url.path) {
            '/v1/guardians' => http.Response('[]', 200),
            '/v1/places' => http.Response(
                jsonEncode([
                  {'id': 'p1', 'label': 'other', 'name': 'Gym', 'address': 'Sector 62', 'lat': 28.62, 'lng': 77.36},
                ]),
                200),
            _ => http.Response('', 204),
          }),
    )..token = 't';
    return AppState(api: api)
      ..me = Me.fromJson(fixtures.me)
      ..stage = Stage.home;
  }

  MapsService makeMaps() => MapsService(
        apiKey: 'key',
        deviceGeocoder: false,
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          googleBodies.add(body);
          final secs = switch (body['travelMode']) { 'WALK' => 3600, 'TRANSIT' => 2700, _ => 1200 };
          return http.Response(
              jsonEncode({
                'routes': [
                  {'duration': '${secs}s', 'distanceMeters': 5000, 'polyline': {'encodedPolyline': ''}},
                ],
              }),
              200);
        }),
      );

  Widget host(Widget child) => AppScope(state: makeState(), child: MaterialApp(theme: buildTheme(), home: child));

  setUp(() {
    googleBodies.clear();
    SharedPreferences.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async => null);
    for (final name in ['flutter.baseflow.com/geolocator_android', 'flutter.baseflow.com/geolocator']) {
      m.setMockMethodCallHandler(MethodChannel(name), (call) async => switch (call.method) {
            'isLocationServiceEnabled' => true,
            'checkPermission' || 'requestPermission' => 2,
            'getCurrentPosition' || 'getLastKnownPosition' => {
                'latitude': 28.57,
                'longitude': 77.32,
                'timestamp': DateTime.now().millisecondsSinceEpoch,
                'accuracy': 10.0,
                'altitude': 0.0,
                'heading': 0.0,
                'speed': 0.0,
                'speed_accuracy': 0.0,
                'altitude_accuracy': 0.0,
                'heading_accuracy': 0.0,
                'is_mocked': false,
              },
            _ => null,
          });
    }
  });

  testWidgets('every travel icon shows a time; Walk is selected first; the choice is remembered', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final office = SavedPlace(id: 'o', label: 'work', name: 'Work', address: null, lat: 28.5, lng: 77.4);
    await tester.pumpWidget(host(StartJourneyScreen(preset: office, maps: makeMaps())));
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Walk');
    expect(find.text('1h'), findsOneWidget); // walking
    expect(find.text('45 min'), findsOneWidget); // bus / metro
    expect(find.text('20 min'), findsNWidgets(3)); // cab, auto and own vehicle go by road

    await tester.tap(find.byKey(const Key('mode-cab')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Cab');
    // Tapping the chosen one again keeps it chosen.
    await tester.tap(find.byKey(const Key('mode-cab')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Cab');
    expect((await SharedPreferences.getInstance()).getString('last_travel_mode'), 'cab');

    // Opened again: the last one used is selected.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(StartJourneyScreen(maps: makeMaps())));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Cab');
  });

  testWidgets('a stop can be added, goes into the route, and can be removed', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final office = SavedPlace(id: 'o', label: 'work', name: 'Work', address: null, lat: 28.5, lng: 77.4);
    await tester.pumpWidget(host(StartJourneyScreen(preset: office, maps: makeMaps())));
    await tester.pumpAndSettle();
    expect(googleBodies.every((b) => b['intermediates'] == null), isTrue);

    await tester.tap(find.byKey(const Key('add-stop')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gym'));
    await tester.pumpAndSettle();
    expect(find.text('Stop 1'), findsOneWidget);
    expect(googleBodies.any((b) => b['intermediates'] != null && b['travelMode'] == 'DRIVE'), isTrue);

    await tester.tap(find.byKey(const Key('remove-stop-0')));
    await tester.pumpAndSettle();
    expect(find.text('Stop 1'), findsNothing);
  });

  testWidgets('each guide opens its own page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final g in guides) {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: GuideScreen(g)));
      await tester.pumpAndSettle();
      expect(find.text(g.title), findsOneWidget);
      expect(find.text(g.steps.first.$1), findsOneWidget);
    }
    expect(guides.map((g) => g.meta), ['2 min read', '1 min read', '2 min read']);
  });
}
