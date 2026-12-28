import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/maps_service.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/screens/help/guides.dart';
import 'package:sarthi_rakshak/screens/journey/start_journey_screen.dart';
import 'package:sarthi_rakshak/screens/settings/place_kinds.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:sarthi_rakshak/widgets/journey_bar.dart';
import 'package:sarthi_rakshak/widgets/phone_text.dart';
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
    expect(find.text('20 min'), findsNWidgets(2)); // car and bike

    await tester.tap(find.byKey(const Key('mode-cab')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Car');
    // Tapping the chosen one again keeps it chosen.
    await tester.tap(find.byKey(const Key('mode-cab')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Car');
    expect((await SharedPreferences.getInstance()).getString('last_travel_mode'), 'cab');

    // Opened again: the last one used is selected.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(StartJourneyScreen(maps: makeMaps())));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('mode-name'))).data, 'Car');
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
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Gym')));
    await tester.pumpAndSettle();
    expect(find.text('Stop 1'), findsOneWidget);
    expect(googleBodies.any((b) => b['intermediates'] != null && b['travelMode'] == 'DRIVE'), isTrue);

    // The stop is lettered A and the destination is the last row with a cross.
    expect(find.text('A'), findsOneWidget);
    expect(find.text('Destination'), findsOneWidget);

    // Dragging the stop below the destination makes it the destination (and Work the stop).
    final before = googleBodies.length;
    await tester.drag(find.byIcon(Icons.drag_indicator).first, const Offset(0, 140));
    await tester.pumpAndSettle();
    expect(googleBodies.length, greaterThan(before));
    expect(find.text('Stop 1'), findsOneWidget);
    final names = tester.widgetList<Text>(find.descendant(of: find.byKey(const Key('stops-list')), matching: find.byType(Text))).map((t) => t.data).toList();
    expect(names.indexOf('Gym'), greaterThan(names.indexOf('Work')));
    expect(names.indexOf('Destination'), greaterThan(names.indexOf('Stop 1')));

    await tester.tap(find.byKey(const Key('remove-stop-0')));
    await tester.pumpAndSettle();
    expect(find.text('Stop 1'), findsNothing);

    // The cross on the destination clears it, so another can be searched.
    await tester.tap(find.byKey(const Key('clear-destination')));
    await tester.pumpAndSettle();
    expect(find.text('Destination'), findsNothing);
    expect(find.text('Where to?'), findsOneWidget);
  });

  testWidgets('saved places sit under the destination in a side-scrolling row; the pencil opens Edit place', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(host(StartJourneyScreen(maps: makeMaps())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('saved-places-row')), findsOneWidget);
    expect(find.text('Gym'), findsOneWidget);
    expect(find.byKey(const Key('add-place-chip')), findsOneWidget);

    // Tapping the place sets the destination (a time appears on the travel icons).
    await tester.tap(find.byKey(const Key('saved-p1')));
    await tester.pumpAndSettle();
    expect(find.text('1h'), findsOneWidget);

    await tester.tap(find.byKey(const Key('edit-saved-place')));
    await tester.pumpAndSettle();
    expect(find.text('Edit place'), findsOneWidget);
    expect(find.byKey(const Key('kind-favourite')), findsOneWidget);
    expect(find.byKey(const Key('delete-place')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('place-name'))).controller!.text, 'Gym');
  });

  test('Home and Work keep their kind; others use the icon chosen on this phone', () {
    SharedPreferences.setMockInitialValues({});
    final gym = SavedPlace(id: 'p1', label: 'other', name: 'Gym', address: null, lat: 1, lng: 2);
    final home = SavedPlace(id: 'h', label: 'home', name: 'Home', address: null, lat: 1, lng: 2);
    expect(kindOfPlace(home, const {}).key, 'home');
    expect(kindOfPlace(gym, const {}).key, 'other');
    expect(kindOfPlace(gym, const {'p1': 'starred'}).key, 'starred');
  });

  test('text sizes: big ones come down a little, small ones stay, the phone setting still counts', () {
    const scaler = PhoneTextScaler(1.0);
    expect(scaler.scale(11), 11);
    expect(scaler.scale(12), 12);
    expect(scaler.scale(16), closeTo(14.6, 0.001));
    expect(scaler.scale(24), closeTo(19.8, 0.001));
    expect(const PhoneTextScaler(0.9).scale(16), closeTo(13.14, 0.001));
  });

  testWidgets('the top bar shows only while a journey or an SOS runs, and moves the page down', (tester) async {
    final state = makeState();
    state.stage = Stage.home;
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), builder: (c, child) => ActivityBar(child: child!), home: const Scaffold(body: Text('page')))));
    expect(find.byKey(const Key('journey-bar')), findsNothing);
    expect(find.byKey(const Key('sos-bar')), findsNothing);
    final top = tester.getTopLeft(find.text('page')).dy;
    state.engineState = EngineState({'mode': 'journey', 'journeyId': 'j1'});
    state.notifyListeners();
    await tester.pump();
    expect(find.byKey(const Key('journey-bar')), findsOneWidget);
    expect(find.text('Journey on'), findsOneWidget);
    expect(tester.getTopLeft(find.text('page')).dy, greaterThan(top));
    // An SOS takes over the bar.
    state.engineState = EngineState({'mode': 'sos', 'sosId': 's1', 'journeyId': 'j1'});
    state.notifyListeners();
    await tester.pump();
    expect(find.byKey(const Key('sos-bar')), findsOneWidget);
    expect(find.text('SOS is live'), findsOneWidget);
    expect(find.byKey(const Key('journey-bar')), findsNothing);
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
