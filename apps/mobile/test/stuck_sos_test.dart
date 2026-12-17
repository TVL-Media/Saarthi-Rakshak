import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/history/history_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

/// An SOS the server still has as active while the phone's engine runs none could not be stopped.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String status;
  late bool offline;
  late String? running;
  late List<String> ended;
  late List<MethodCall> engineCalls;

  setUp(() {
    status = 'active';
    offline = false;
    running = null;
    ended = [];
    engineCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('sarthi/engine'),
      (c) async {
        engineCalls.add(c);
        return c.method == 'getState' ? {'mode': running == null ? 'idle' : 'sos', 'sosId': running} : null;
      },
    );
  });

  Map<String, dynamic> sos() => {
        'id': 's1', 'trigger': 'button', 'isTest': false, 'status': status,
        'startedAt': '2026-12-15T11:45:00Z', 'endedAt': null, 'guardians': <dynamic>[],
      };

  AppState makeState() => AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: MockClient((req) async {
            http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
            if (req.url.path.endsWith('/end')) {
              if (offline) throw http.ClientException('offline');
              ended.add(req.url.path);
              status = 'ended';
              return j(sos());
            }
            if (req.url.path == '/v1/sos/active') return status == 'active' ? j(sos()) : http.Response('', 204);
            return j({'item': {...sos(), 'type': 'sos', 'destinationLabel': null}, 'timeline': <dynamic>[], 'clips': <dynamic>[]});
          }),
        )..token = 't',
      );

  Future<void> openAndStop(WidgetTester t, AppState state) async {
    final item = HistoryItem.ofSos(Sos.fromJson(sos()));
    await t.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: HistoryDetailScreen(item: item))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('stop-sos')));
    await t.pumpAndSettle();
    await t.tap(find.text('I’m safe'));
    await t.pumpAndSettle();
  }

  testWidgets('History stops an SOS the phone is not running', (t) async {
    final state = makeState();
    await state.checkOpenSos();
    expect(state.openSos?.id, 's1');

    await openAndStop(t, state);

    expect(ended, ['/v1/sos/s1/end']);
    expect(find.text('Ended safe'), findsOneWidget);
    expect(find.byKey(const Key('stop-sos')), findsNothing);
    expect(state.openSos, isNull);
  });

  testWidgets('No internet: it is not shown as stopped, and can be tried again', (t) async {
    offline = true;
    await openAndStop(t, makeState());
    expect(find.text('SOS stopped.'), findsNothing);
    expect(find.text('Active now'), findsOneWidget);
    expect(find.byKey(const Key('stop-sos')), findsOneWidget);
  });

  testWidgets('An SOS this phone is running is ended through the engine, also offline', (t) async {
    offline = true;
    running = 's1';
    await openAndStop(t, makeState());
    final end = engineCalls.singleWhere((c) => c.method == 'endSos');
    expect((end.arguments as Map)['sosId'], 's1');
  });
}
