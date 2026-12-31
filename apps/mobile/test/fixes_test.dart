import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/fakecall/fake_call_screen.dart';
import 'package:sarthi_rakshak/screens/home/shell.dart';
import 'package:sarthi_rakshak/screens/legal/legal_screen.dart';
import 'package:sarthi_rakshak/screens/notifications/notifications_screen.dart';
import 'package:sarthi_rakshak/screens/settings/settings_screen.dart';
import 'package:sarthi_rakshak/screens/sos/sos_countdown_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

final engineCalls = <MethodCall>[];
var fullScreenAllowed = true;

http.Client server({bool placesFail = false}) => MockClient((req) async {
  final path = req.url.path;
  if (path == '/v1/places') {
    return placesFail
        ? http.Response(jsonEncode({'error': 'server_error', 'message': 'Something went wrong.'}), 500)
        : http.Response('[]', 200);
  }
  if (path == '/v1/guardians') return http.Response('[]', 200);
  if (path == '/v1/me') return http.Response(jsonEncode(fixtures.me), 200);
  if (path == '/v1/history') return http.Response(jsonEncode({'items': [], 'nextCursor': null}), 200);
  return http.Response('', 204);
});

AppState makeState({bool placesFail = false}) =>
    AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: server(placesFail: placesFail),
        )..token = 't',
      )
      ..me = Me.fromJson(fixtures.me)
      ..stage = Stage.home;

Widget host(AppState s, Widget child) => AppScope(
  state: s,
  child: MaterialApp(theme: buildTheme(), home: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    engineCalls.clear();
    fullScreenAllowed = true;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (call) async {
      engineCalls.add(call);
      return switch (call.method) {
        'getState' => {'mode': 'idle'},
        'batteryOptimisationOff' => true,
        'canFullScreenCall' => fullScreenAllowed,
        _ => null,
      };
    });
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (c) async => 1);
  });

  /// A phone-sized screen, so the whole Fake Call page fits without scrolling.
  void phoneScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> openCall(WidgetTester tester) async {
    await tester.pumpWidget(
      host(
        makeState(),
        Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => const IncomingCallScreen(caller: 'Mom'))),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(engineCalls.map((c) => c.method), contains('startRingtone'));
  }

  testWidgets('Fake call: Decline stops the ringtone', (tester) async {
    await openCall(tester);
    await tester.tap(find.byIcon(Icons.call_end));
    await tester.pumpAndSettle();
    expect(find.byType(IncomingCallScreen), findsNothing);
    expect(engineCalls.where((c) => c.method == 'stopRingtone'), isNotEmpty);
    // Nothing starts it again.
    expect(engineCalls.lastIndexWhere((c) => c.method == 'startRingtone'),
        lessThan(engineCalls.lastIndexWhere((c) => c.method == 'stopRingtone')));
  });

  testWidgets('Bug 11: the call screen stays over the lock screen while open, shows "Call in progress" once answered, '
      'and gives the lock screen back when it closes', (tester) async {
    phoneScreen(tester);
    await openCall(tester);
    List<Map<dynamic, dynamic>> screenCalls() =>
        [for (final c in engineCalls.where((c) => c.method == 'fakeCallScreen')) c.arguments as Map];
    expect(screenCalls().single, {'open': true, 'caller': 'Mom', 'answeredAt': null});

    await tester.tap(find.byIcon(Icons.call));
    await tester.pump();
    expect(screenCalls().last['open'], isTrue);
    expect(screenCalls().last['answeredAt'], isA<int>());

    await tester.tap(find.byKey(const Key('end-call')));
    await tester.pumpAndSettle();
    expect(screenCalls().last['open'], isFalse);
  });

  testWidgets('Bug 11: full-screen calls not allowed (Android 14+): offers the setting before scheduling', (tester) async {
    phoneScreen(tester);
    fullScreenAllowed = false;
    await tester.pumpWidget(host(makeState(), const FakeCallScreen()));
    await tester.tap(find.text('Start fake call'));
    await tester.pumpAndSettle();
    expect(find.text('Show the call on your lock screen'), findsOneWidget);

    await tester.tap(find.byKey(const Key('fullscreen-settings')));
    await tester.pumpAndSettle();
    expect(engineCalls.map((c) => c.method), contains('openFullScreenCallSettings'));
    expect(engineCalls.map((c) => c.method), isNot(contains('scheduleFakeCall')));

    // "Not now" still schedules it (it then rings as a notification).
    await tester.tap(find.text('Start fake call'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fullscreen-not-now')));
    await tester.pumpAndSettle();
    expect(engineCalls.map((c) => c.method), contains('scheduleFakeCall'));
  });

  testWidgets('Fake call: a delay is scheduled in the native engine, so it rings with the app in the background',
      (tester) async {
    phoneScreen(tester);
    await tester.pumpWidget(host(makeState(), const FakeCallScreen()));
    await tester.tap(find.byKey(const Key('delay-30')));
    await tester.pump();
    await tester.tap(find.text('Start fake call'));
    await tester.pumpAndSettle();
    final call = engineCalls.singleWhere((c) => c.method == 'scheduleFakeCall');
    expect(call.arguments, {'caller': 'Mom', 'delaySeconds': 30});
    expect(find.byType(IncomingCallScreen), findsNothing); // the engine opens it when due
  });

  testWidgets('Fake call: the call screen stops the call notification before it rings itself', (tester) async {
    await openCall(tester);
    final methods = engineCalls.map((c) => c.method).toList();
    expect(methods.indexOf('cancelFakeCall'), lessThan(methods.indexOf('startRingtone')));
  });

  testWidgets('Fake call: Answer on the notification opens a call in progress, without ringing', (tester) async {
    await tester.pumpWidget(host(makeState(), const IncomingCallScreen(caller: 'Mom', answered: true)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('00:02'), findsOneWidget);
    expect(find.byKey(const Key('end-call')), findsOneWidget);
    expect(engineCalls.map((c) => c.method), isNot(contains('startRingtone')));
    await tester.pumpWidget(const SizedBox()); // closes the screen (stops its timer)
  });

  testWidgets('Fake call: Answer shows the phone-style call buttons; they change only on screen', (tester) async {
    phoneScreen(tester);
    await openCall(tester);
    await tester.tap(find.byIcon(Icons.call));
    await tester.pump();
    for (final label in ['Mute', 'Keypad', 'Speaker', 'Add call', 'Video call', 'Hold']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.byKey(const Key('call-Hold')));
    await tester.pump();
    expect(find.text('On hold'), findsOneWidget);
    await tester.tap(find.byKey(const Key('call-Keypad')));
    await tester.pump();
    await tester.tap(find.text('1'));
    await tester.tap(find.text('2'));
    await tester.pump();
    expect(find.text('12'), findsOneWidget);
    await tester.tap(find.text('Hide'));
    await tester.pump();
    expect(find.text('Mute'), findsOneWidget);
    await tester.tap(find.byKey(const Key('end-call')));
    await tester.pumpAndSettle();
    expect(find.byType(IncomingCallScreen), findsNothing);
  });

  testWidgets('Fake call: Back (closing the screen any other way) also stops the ringtone', (tester) async {
    await openCall(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.pop();
    await tester.pumpAndSettle();
    expect(engineCalls.where((c) => c.method == 'stopRingtone'), isNotEmpty);
  });

  test(
    'Logging out and in again: a late "not logged in" answer for the old session does not end the new one',
    () async {
      var ended = 0;
      final api = ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          if (req.headers['Authorization'] == 'Bearer old') {
            await Future<void>.delayed(const Duration(milliseconds: 20)); // answers after the new login
            return http.Response(jsonEncode({'error': 'not_logged_in', 'message': 'Please log in again.'}), 401);
          }
          return http.Response(jsonEncode(fixtures.me), 200);
        }),
      )..onSessionEnded = () => ended++;

      api.token = 'old';
      final late = api.me().catchError((_) => Me.fromJson(fixtures.me));
      api.token = 'new'; // logged in again before the old answer came
      await late;
      expect(ended, 0);

      // A "not logged in" for the session in use still ends it.
      api.token = 'old';
      await api.me().catchError((_) => Me.fromJson(fixtures.me));
      expect(ended, 1);
    },
  );

  testWidgets('Back on another tab goes to Home instead of closing the app', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(host(makeState(), const Shell()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Safety setup'), findsOneWidget);

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue); // the app stays open
    expect(find.text('Search places, help'), findsOneWidget); // on Home
  });

  testWidgets('SOS countdown vibrates when it starts and every second', (tester) async {
    await tester.pumpWidget(host(makeState(), const SosCountdownScreen(trigger: 'button')));
    expect(engineCalls.where((c) => c.method == 'vibrate'), hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(engineCalls.where((c) => c.method == 'vibrate'), hasLength(3));
    await tester.tap(find.text('Cancel, I’m safe'));
    await tester.pump(const Duration(seconds: 2));
    expect(engineCalls.where((c) => c.method == 'vibrate'), hasLength(3)); // stops when cancelled
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Privacy Policy and Terms open inside the app', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(host(makeState(), const SettingsScreen()));
    await tester.pumpAndSettle();
    // Settings is longer since Phase 2: scroll down to the About rows.
    await tester.ensureVisible(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(find.byType(LegalScreen), findsOneWidget);
    expect(find.text('Who we are'), findsOneWidget);
    Navigator.of(tester.element(find.byType(LegalScreen))).pop();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Terms and Conditions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terms and Conditions'));
    await tester.pumpAndSettle();
    expect(find.text('About these terms'), findsOneWidget);
  });

  testWidgets('Saved places: a server error shows Try again instead of spinning forever', (tester) async {
    await tester.pumpWidget(host(makeState(placesFail: true), const SavedPlacesScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('places-retry')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  group('Short server blips', () {
    setUp(() => ApiClient.retryDelay = Duration.zero);
    tearDown(() => ApiClient.retryDelay = const Duration(seconds: 2));

    test('a read is tried once more and then works (no error on screen)', () async {
      var calls = 0;
      final api = ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          calls++;
          return calls == 1 ? http.Response('<html>Bad Gateway</html>', 502) : http.Response('[]', 200);
        }),
      )..token = 't';
      expect(await api.places(), isEmpty);
      expect(calls, 2);
    });

    test('a save is never repeated (nothing done twice)', () async {
      var calls = 0;
      final api = ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          calls++;
          return http.Response('', 503);
        }),
      )..token = 't';
      await expectLater(api.savePlace('home', 'Home', 28.6, 77.3), throwsA(isA<ApiException>()));
      expect(calls, 1);
    });

    test('still failing after the second try: a clear message', () async {
      var calls = 0;
      final api = ApiClient(
        baseUrl: 'http://server',
        client: MockClient((req) async {
          calls++;
          return http.Response('', 503);
        }),
      )..token = 't';
      try {
        await api.places();
        fail('no error');
      } on ApiException catch (e) {
        expect(e.message, 'The server is starting or busy. Please try again in a minute.');
      }
      expect(calls, 2);
    });
  });

  testWidgets('The bell opens Notifications (not History) and clears the unread dot', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = makeState();
    await state.addNotice('Reena Sharma is coming to help', 'She opened your live location.', type: 'guardian_status');
    await tester.pumpWidget(host(state, const Shell()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unread-dot')), findsOneWidget);

    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.text('Reena Sharma is coming to help'), findsOneWidget);
    expect(find.text('No SOS or journeys yet'), findsNothing); // not the History tab

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unread-dot')), findsNothing);
    expect(find.text('Search places, help'), findsOneWidget); // still on Home
  });

  test('Notifications are kept on the phone and removed at logout', () async {
    final state = makeState();
    await state.addNotice('Check-in missed', 'Your guardians were told.', type: 'checkin_no_reply');
    await state.addNotice('Check-in missed', 'Your guardians were told.', type: 'checkin_no_reply'); // duplicate
    expect(state.notices.length, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('notices_${state.me!.id}'), contains('Check-in missed'));
    await state.logout();
    expect(state.notices, isEmpty);
    expect(prefs.getString('notices_${fixtures.me['id']}'), isNull);
  });
}
