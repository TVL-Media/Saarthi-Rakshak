import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/screens/help/guides.dart';
import 'package:sarthi_rakshak/screens/home/home_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// QA bug: the "Stay safe, wherever you are" tiles all opened Journey (the running journey, when one
/// was on). Each now opens its own page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async => c.method == 'batteryOptimisationOff' ? true : null);
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (c) async => 1);
  });

  AppState makeState({String? journeyId}) {
    final s = AppState(
      api: ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          final path = req.url.path;
          if (path == '/v1/guardians' || path == '/v1/places' || path == '/v1/guardian-requests') return http.Response('[]', 200);
          if (path == '/v1/me') return http.Response(jsonEncode(fixtures.me), 200);
          return http.Response('', 204);
        }),
      )..token = 't',
    )
      ..me = Me.fromJson(fixtures.me)
      ..stage = Stage.home;
    if (journeyId != null) s.engineState = EngineState({'journeyId': journeyId});
    return s;
  }

  Future<void> openHome(WidgetTester t, AppState s) async {
    t.view.physicalSize = const Size(1440, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: Scaffold(body: HomeScreen(onOpenTab: (_) {})))));
    await t.pumpAndSettle();
  }

  Future<void> tapTile(WidgetTester t, String title) async {
    final tile = find.text(title);
    await t.ensureVisible(tile);
    await t.pumpAndSettle();
    await t.tap(tile, warnIfMissed: false); // the tile's ink layer lies over its label and takes the tap
    await t.pumpAndSettle();
  }

  const expected = {
    'Night safety': ('Waiting alone at night', 'Start a journey'),
    'Travel': ('Travelling by metro or bus', 'Start a public transport journey'),
    'Cabs': ('Check the door of a cab', 'Start a cab journey'),
    'Walking alone': ('Walking alone', 'Start a walking journey'),
    'Safe places': ('Finding a safe place', null),
    'Emergency': ('In an emergency', null),
  };

  for (final MapEntry(key: tile, value: (title, action)) in expected.entries) {
    testWidgets('"$tile" opens its own page, not Journey', (t) async {
      await openHome(t, makeState());
      await tapTile(t, tile);
      expect(find.byType(GuideScreen), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const Key('guide-title'))).data, title);
      if (action == null) {
        expect(find.byKey(const Key('guide-action')), findsNothing);
      } else {
        expect(find.widgetWithText(FilledButton, action), findsOneWidget);
      }
    });
  }

  testWidgets('With a journey running, a travel tile still opens its page and offers "Open your journey"', (t) async {
    await openHome(t, makeState(journeyId: 'j1'));
    await tapTile(t, 'Cabs');
    expect(find.byType(GuideScreen), findsOneWidget);
    expect(find.text('Journey in progress'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Open your journey'), findsOneWidget);
  });
}
