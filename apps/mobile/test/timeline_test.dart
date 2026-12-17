import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/screens/daily/daily_location_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// "Nothing is recorded in my timeline although location is allowed all the time."
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> engineCalls;
  late bool serverWorks;
  late bool enabled;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    engineCalls = [];
    serverWorks = true;
    enabled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      engineCalls.add(c);
      return c.method == 'dailySend' ? 0 : null;
    });
  });

  AppState makeState() => AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: MockClient((r) async {
            http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
            if (!serverWorks) throw http.ClientException('asleep');
            return switch (r.url.path) {
              '/v1/me/daily-tracking' => j({'enabled': enabled, 'pausedUntil': null, 'retentionDays': 30, 'consentVersion': '2026-11'}),
              '/v1/me/sos-triggers' => j({'shakeMode': 'always', 'voiceOn': false, 'driveMode': false, 'fallOn': false, 'quietCountdown': false, 'journeySosButton': true}),
              '/v1/timeline' => j({'date': '2026-12-17', 'stops': <dynamic>[], 'routes': <dynamic>[], 'pointsCount': 0}),
              _ => http.Response('', 204),
            };
          }),
        )..token = 't',
      )..me = Me.fromJson(fixtures.me);

  Future<void> open(WidgetTester t, AppState s) async {
    await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: const TimelineScreen())));
    await t.pumpAndSettle();
  }

  testWidgets('Timeline says that full-day location is off and leads to its switch', (t) async {
    await open(t, makeState());
    expect(find.textContaining('Full-day location is off'), findsOneWidget);
    await t.tap(find.byKey(const Key('timeline-turn-on')));
    await t.pumpAndSettle();
    expect(find.byType(DailyLocationScreen), findsOneWidget);
  });

  testWidgets('Timeline: waiting for permission or battery, and recording with nothing yet', (t) async {
    enabled = true;
    final s = makeState();
    await open(t, s);
    expect(find.textContaining('Recording is waiting'), findsOneWidget);

    s.handleEngineEvent(EngineEvent('state', {'mode': 'idle', 'dailyOn': true, 'dailyActive': true}));
    await t.pumpAndSettle();
    expect(find.textContaining('Recording is waiting'), findsNothing);
    expect(find.textContaining('Nothing recorded yet today'), findsOneWidget);
    expect(engineCalls.map((c) => c.method), contains('dailySend'));
  });

  test('A server that does not answer at start never switches recording off on the phone', () async {
    serverWorks = false;
    final s = makeState();
    await s.syncPhase2();
    for (final c in engineCalls.where((c) => c.method == 'engineConfig')) {
      expect((c.arguments as Map).containsKey('daily'), isFalse);
      expect((c.arguments as Map).containsKey('triggers'), isFalse);
    }

    serverWorks = true;
    enabled = true;
    engineCalls.clear();
    await s.recheckDaily();
    final sent = engineCalls.lastWhere((c) => c.method == 'engineConfig').arguments as Map;
    expect((jsonDecode(sent['daily'] as String) as Map)['enabled'], isTrue);
    expect((jsonDecode(sent['triggers'] as String) as Map)['shakeMode'], 'always');
  });
}
