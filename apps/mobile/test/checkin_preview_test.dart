import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/main.dart';
import 'package:sarthi_rakshak/screens/journey/checkin_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> engineCalls;
  late Future<http.Response> Function() server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    engineCalls = [];
    server = () async => http.Response(jsonEncode({'message': 'x'}), 500);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      engineCalls.add(c.method);
      return null;
    });
  });

  Future<AppState> start(WidgetTester t) async {
    final s = AppState(
      api: ApiClient(
        baseUrl: 'http://server',
        client: MockClient((r) => server()),
      )..token = 't',
    )
      ..me = Me.fromJson(fixtures.me)
      ..stage = Stage.loading;
    await t.pumpWidget(SarthiApp(state: s));
    await t.pump();
    return s;
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  void preview(AppState s) => s.handleEngineEvent(EngineEvent('checkin', {'reason': 'stopped', 'preview': true}));

  testWidgets('Preview check-in opens every time and never quiets the real ones', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    addTearDown(t.view.reset);
    final s = await start(t);
    for (final answer in ['I’m fine', 'Stuck in traffic', 'I need help']) {
      preview(s);
      await settle(t);
      expect(find.textContaining('PREVIEW'), findsOneWidget);
      await t.tap(find.text(answer));
      await settle(t);
      expect(find.byType(CheckinScreen), findsNothing);
    }
    expect(engineCalls, isNot(contains('checkinAnswered')));
    expect(engineCalls, isNot(contains('startSos')));
  });

  testWidgets('"I need help" starts the SOS at once, even if the server never answers', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    addTearDown(t.view.reset);
    server = () => Completer<http.Response>().future;
    final s = await start(t);
    s.handleEngineEvent(EngineEvent('checkin', {'reason': 'stopped', 'checkinId': 'c1', 'journeyId': 'j1'}));
    await settle(t);
    await t.tap(find.text('I need help'));
    await t.pump();
    expect(engineCalls, contains('startSos'));
    await t.pumpWidget(const Placeholder());
    await t.pump(const Duration(minutes: 2)); // lets request timeouts end
  });

  testWidgets('A real check-in replaces an open preview', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    addTearDown(t.view.reset);
    final s = await start(t);
    preview(s);
    await settle(t);
    s.handleEngineEvent(EngineEvent('checkin', {'reason': 'stopped', 'checkinId': 'c1', 'journeyId': 'j1'}));
    await settle(t);
    expect(find.byType(CheckinScreen), findsOneWidget);
    expect(find.textContaining('PREVIEW'), findsNothing);
  });
}
