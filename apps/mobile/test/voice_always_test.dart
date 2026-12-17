import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/screens/settings/sos_triggers_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// "Voice SOS works only during a journey, I want it in the background also."
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<Map<String, dynamic>> sent; // trigger settings given to the engine

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      if (c.method == 'engineConfig') {
        final t = (c.arguments as Map)['triggers'] as String?;
        if (t != null) sent.add(jsonDecode(t) as Map<String, dynamic>);
      }
      return switch (c.method) { 'voiceHasModel' => true, 'batteryOptimisationOff' => true, _ => null };
    });
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p as int: 1} : 1);
  });

  AppState makeState() => AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: MockClient((r) async {
            http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
            return switch (r.url.path) {
              '/v1/me/sos-triggers' => j({'shakeMode': 'off', 'voiceOn': true, 'driveMode': false, 'fallOn': false, 'quietCountdown': false, 'journeySosButton': true}),
              _ => http.Response('', 404),
            };
          }),
        )..token = 't',
      )..me = Me.fromJson(fixtures.me);

  Future<AppState> open(WidgetTester t, String phrase) async {
    await t.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final s = makeState();
    await s.saveVoicePhrase(phrase, 'en');
    await s.syncPhase2();
    await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: const VoiceSetupScreen())));
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('Only during journeys until the user chooses Always and agrees', (t) async {
    final s = await open(t, 'please help me');
    expect(sent.last['voiceAlways'], false);

    await t.tap(find.byKey(const Key('voice-always')));
    await t.pumpAndSettle();
    expect(find.textContaining('After a phone restart'), findsOneWidget);
    await t.tapAt(const Offset(5, 5)); // closed without agreeing
    await t.pumpAndSettle();
    expect(s.voiceAlways, false);

    await t.tap(find.byKey(const Key('voice-always')));
    await t.pumpAndSettle();
    await t.tap(find.text('Listen always'));
    await t.pumpAndSettle();
    expect(s.voiceAlways, true);
    expect(sent.last['voiceAlways'], true);
    expect(sent.last['voiceOn'], true);

    // Remembered on this phone for this account.
    final again = makeState();
    await again.syncPhase2();
    expect(again.voiceAlways, true);

    await t.tap(find.byKey(const Key('voice-journeys')));
    await t.pumpAndSettle();
    expect(sent.last['voiceAlways'], false);
  });

  testWidgets('Always needs a phrase of 3 words', (t) async {
    final s = await open(t, 'help me');
    await t.tap(find.byKey(const Key('voice-always')));
    await t.pumpAndSettle();
    expect(find.textContaining('3 to 5 words'), findsWidgets);
    expect(s.voiceAlways, false);
  });

  testWidgets('The screen says when Voice SOS cannot hear', (t) async {
    final s = await open(t, 'please help me');
    expect(find.byKey(const Key('voice-paused')), findsNothing);
    s.handleEngineEvent(EngineEvent('state', {'mode': 'idle', 'voicePaused': true}));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('voice-paused')), findsOneWidget);
  });
}
