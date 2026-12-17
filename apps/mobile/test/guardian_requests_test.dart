import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/guardians/guardians_screen.dart';
import 'package:sarthi_rakshak/screens/home/home_screen.dart';
import 'package:sarthi_rakshak/screens/notifications/notifications_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// A guardian who missed the notification still finds the request in the app until they answer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Map<String, dynamic>> waiting;
  late List<String> answered;
  late bool oldServer;

  setUp(() {
    waiting = [
      {'id': 'r1', 'fromName': 'Priya Sharma', 'invitedAt': '2026-12-10T10:00:00Z'},
    ];
    answered = [];
    oldServer = false;
    SharedPreferences.setMockInitialValues({});
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'),
        (c) async => c.method == 'batteryOptimisationOff' ? true : null);
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (c) async => 1);
  });

  http.Response notFound() =>
      http.Response(jsonEncode({'error': 'not_found', 'message': 'This request was already answered or taken back.'}), 404);

  AppState makeState() => AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: MockClient((req) async {
            final path = req.url.path;
            if (path == '/v1/guardian-requests') {
              return oldServer ? notFound() : http.Response(jsonEncode(waiting), 200);
            }
            if (path.startsWith('/v1/guardian-requests/')) {
              if (waiting.isEmpty) return notFound();
              answered.add(path);
              waiting = [];
              return http.Response('', 204);
            }
            if (path == '/v1/guardians' || path == '/v1/places') return http.Response('[]', 200);
            if (path == '/v1/me') return http.Response(jsonEncode(fixtures.me), 200);
            return http.Response('', 204);
          }),
        )..token = 't',
      )
        ..me = Me.fromJson(fixtures.me)
        ..stage = Stage.home;

  const asked = 'Priya Sharma asked you to be their guardian';

  Future<void> open(WidgetTester t, AppState s, Widget page) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: page)));
    await t.pumpAndSettle();
  }

  testWidgets('Home shows it with the bell dot; Accept answers it and it goes away', (t) async {
    await open(t, makeState(), Scaffold(body: HomeScreen(onOpenTab: (_) {})));
    expect(find.text(asked), findsOneWidget);
    expect(find.byKey(const Key('unread-dot')), findsOneWidget);

    await t.tap(find.text('Accept'));
    await t.pumpAndSettle();
    expect(answered, ['/v1/guardian-requests/r1/accept']);
    expect(find.text(asked), findsNothing);
    expect(find.byKey(const Key('unread-dot')), findsNothing);
    expect(find.text('You are now a guardian of Priya Sharma.'), findsOneWidget);
  });

  testWidgets('A new user sees it on the first Guardians step; Decline asks first', (t) async {
    await open(t, makeState(), const GuardiansScreen(setupStep: true));
    await t.tap(find.text('Decline'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(answered, isEmpty);
    expect(find.text(asked), findsOneWidget);

    await t.tap(find.text('Decline'));
    await t.pumpAndSettle();
    await t.tap(find.text('Decline').last);
    await t.pumpAndSettle();
    expect(answered, ['/v1/guardian-requests/r1/decline']);
    expect(find.text(asked), findsNothing);
  });

  testWidgets('Notifications shows it too; one already answered by the link goes away', (t) async {
    await open(t, makeState(), const NotificationsScreen());
    expect(find.text(asked), findsOneWidget);
    waiting = [];
    await t.tap(find.text('Accept'));
    await t.pumpAndSettle();
    expect(find.text(asked), findsNothing);
    expect(find.text('This request was already answered or taken back.'), findsOneWidget);
  });

  testWidgets('An older server without requests: Home opens as before', (t) async {
    oldServer = true;
    await open(t, makeState(), Scaffold(body: HomeScreen(onOpenTab: (_) {})));
    expect(find.text(asked), findsNothing);
    expect(find.text('Start journey'), findsOneWidget);
  });
}
