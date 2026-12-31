import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/home/following_card.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/state/follow_links.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

final now = DateTime(2026, 12, 31, 12);

AppNotice alert(String body, int minutesAgo, {String title = 'Journey started'}) =>
    AppNotice(title: title, body: body, type: 'guardian_alert', at: now.subtract(Duration(minutes: minutesAgo)));

const journey = 'Anjali started a journey to Sector 18, arriving 11:01 am. Follow: https://g.example.in/l/abc123';
const sos = 'SOS from Anjali on Sarthi Rakshak (button). See their live location: https://g.example.in/l/sos999 If you can\'t reach them, call 112.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Live maps a guardian can open again', () {
    test('A journey alert gives its live map, newest first', () {
      final f = liveFollows([
        alert(journey, 30),
        alert('Ravi Kumar started a journey to Office, arriving 9:00 am. Follow: https://g.example.in/l/ravi1', 5),
      ], now);
      expect(f.map((e) => e.who), ['Ravi Kumar', 'Anjali']);
      expect(f.last.url, 'https://g.example.in/l/abc123');
      expect(f.last.sos, isFalse);
    });

    test('It goes away when the journey ends or the person reached safely', () {
      expect(liveFollows([alert(journey, 30), alert('Anjali reached Sector 18 safely.', 2, title: 'Reached safely')], now), isEmpty);
      expect(liveFollows([alert(journey, 30), alert('Anjali ended the journey to Sector 18.', 2, title: 'Journey ended')], now), isEmpty);
    });

    test('An SOS replaces the journey link and stays an SOS until they are safe', () {
      final f = liveFollows([
        alert(journey, 30),
        alert(sos, 10, title: 'SOS alert'),
        alert("We lost contact with Anjali's phone. Last location at 11:50 am: https://g.example.in/l/sos999", 3, title: 'Lost contact'),
      ], now);
      expect(f.single.sos, isTrue);
      expect(f.single.url, 'https://g.example.in/l/sos999');
      expect(liveFollows([alert(sos, 10), alert('Anjali is safe and has ended the SOS on Sarthi Rakshak.', 1)], now), isEmpty);
    });

    test('Old alerts, invites and other notices give nothing', () {
      expect(liveFollows([alert(journey, 13 * 60)], now), isEmpty);
      expect(liveFollows([alert('Priya added you as a guardian. Open: https://g.example.in/i/inv1', 1, title: 'Guardian invite')], now), isEmpty);
      expect(liveFollows([AppNotice(title: 'Journey started', body: journey, type: 'guardian_status', at: now)], now), isEmpty);
    });
  });

  testWidgets('Home shows "Following now" with the live map, and nothing when no one shares', (tester) async {
    final state = AppState();
    state.notices = [AppNotice(title: 'Journey started', body: journey, type: 'guardian_alert', at: DateTime.now())];
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: FollowingCard()))));
    expect(find.text('Following now'), findsOneWidget);
    expect(find.byKey(const Key('follow-Anjali')), findsOneWidget);
    expect(find.text('Open live map'), findsOneWidget);

    state.notices = const [];
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: FollowingCard(key: Key('b'))))));
    expect(find.text('Following now'), findsNothing);
  });

  test('A guardian alert that came while the app was closed is added when the app opens', () async {
    SharedPreferences.setMockInitialValues({});
    await AppState.queueNotice('Journey started', journey, type: 'guardian_alert', at: DateTime.now());
    final state = AppState()..me = Me.fromJson(fixtures.me);
    await state.takePendingNotices();
    expect(state.notices.single.body, journey);
    await state.takePendingNotices(); // taken once only
    expect(state.notices, hasLength(1));
  });

  test('SOS settings that failed to load at login are asked for again (Voice SOS stays on)', () async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async => null);
    final before = AppState.phase2RetryDelays;
    AppState.phase2RetryDelays = const [Duration(milliseconds: 50)];
    addTearDown(() => AppState.phase2RetryDelays = before);
    var asleep = true;
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://server',
        client: MockClient((r) async {
          if (r.url.path == '/v1/me/sos-triggers') {
            if (asleep) return http.Response(jsonEncode({'message': 'waking up'}), 503);
            return http.Response(jsonEncode({'voiceOn': true, 'shakeMode': 'off', 'driveMode': false, 'fallOn': false, 'quietCountdown': false, 'journeySosButton': true}), 200);
          }
          return http.Response(jsonEncode({'message': 'x'}), 500);
        }),
      )..token = 't',
    )..me = Me.fromJson(fixtures.me);
    await state.syncPhase2();
    expect(state.triggers.voiceOn, isFalse);
    asleep = false;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(state.triggers.voiceOn, isTrue);
  });
}
