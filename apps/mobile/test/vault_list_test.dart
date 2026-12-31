import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/vault/evidence_screens.dart';
import 'package:sarthi_rakshak/screens/vault/vault_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/state/vault_session.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:sarthi_rakshak/widgets/common.dart';

import 'api_client_test.dart' as fixtures;

/// QA: "Uploaded evidence is not displayed" and "the filters do not work". One failing part used to
/// hide the whole list (and so every filter showed "Nothing here yet").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vaultlist');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {} // Windows: a file may still be open; the temp folder is cleaned later
    });
    SharedPreferences.setMockInitialValues({});
    VaultSession.testAuth = (_) async => true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      final a = (c.arguments as Map?) ?? const {};
      return switch (c.method) {
        'vaultUnlock' || 'vaultNewKey' => base64Encode(List.filled(32, 7)),
        'vaultEncrypt' => 'L${a['plain']}',
        'vaultDecrypt' => (a['locked'] as String).substring(1),
        _ => null,
      };
    });
  });
  tearDown(() => VaultSession.testAuth = null);

  Map<String, Object?> item(String id, String kind) => {
        'id': id, 'kind': kind, 'incidentId': null, 'lockedFileKey': 'L',
        'lockedDetails': 'L${base64Encode(utf8.encode('{"fileName":"$id"}'))}', 'sha256': 'a' * 64,
        'capturedAt': '2026-12-30T10:00:00Z', 'receivedAt': '2026-12-30T10:00:00Z', 'sizeBytes': 64,
        'hasFile': true, 'hidden': false, 'deleteLockedUntil': '2026-12-01T00:00:00Z',
      };

  http.Response fail() => http.Response(jsonEncode({'error': 'server_error', 'message': 'Something went wrong.'}), 500);

  Future<void> open(WidgetTester t, {required http.Response Function(String path) answer}) async {
    final api = ApiClient(baseUrl: 'http://server', client: MockClient((req) async => answer(req.url.path)))..token = 't';
    final state = AppState(api: api)..me = Me.fromJson(fixtures.me);
    expect(await t.runAsync(state.vault.unlock), isTrue);
    await t.binding.setSurfaceSize(const Size(800, 1600)); // all the filter chips on screen
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const VaultScreen())));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
    }
  }

  Future<void> filter(WidgetTester t, String label) async {
    await t.ensureVisible(find.widgetWithText(PillChoice, label));
    await t.pump();
    await t.tap(find.widgetWithText(PillChoice, label));
    await t.pump();
  }

  testWidgets('Items still show when incidents fail, an unreadable row is left out, and the filters work', (t) async {
    await open(t, answer: (path) => switch (path) {
          '/v1/vault/items' => http.Response(jsonEncode([item('p1', 'photo'), item('a1', 'audio'), {'id': 'broken'}]), 200),
          '/v1/vault/incidents' => fail(),
          '/v1/vault/usage' => http.Response(jsonEncode({'usedBytes': 128, 'limitBytes': 1 << 30, 'items': 2}), 200),
          _ => http.Response('', 204),
        });

    expect(find.byType(EvidenceRow), findsNWidgets(2));
    expect(find.textContaining('Something went wrong.'), findsOneWidget); // incidents failed: said, but the items stay

    await filter(t, 'Photos');
    expect(find.byType(EvidenceRow), findsOneWidget);
    await filter(t, 'Audio');
    expect(find.byType(EvidenceRow), findsOneWidget);
    await filter(t, 'Video');
    expect(find.byType(EvidenceRow), findsNothing);
    expect(find.text('No videos yet.'), findsOneWidget);
    await filter(t, 'All');
    expect(find.byType(EvidenceRow), findsNWidgets(2));
  });

  testWidgets('A failing usage figure hides nothing and shows no error', (t) async {
    await open(t, answer: (path) => switch (path) {
          '/v1/vault/items' => http.Response(jsonEncode([item('p1', 'photo')]), 200),
          '/v1/vault/incidents' => http.Response('[]', 200),
          '/v1/vault/usage' => fail(),
          _ => http.Response('', 204),
        });
    expect(find.byType(EvidenceRow), findsOneWidget);
    expect(find.textContaining('Something went wrong.'), findsNothing);
  });

  testWidgets('Files still on this phone show even when the server list fails, also under their filter', (t) async {
    final user = Me.fromJson(fixtures.me).id;
    File('${tmp.path}/vault_pending/$user/w1.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'id': 'w1', 'kind': 'photo', 'capturedAt': '2026-12-30T10:00:00Z', 'incidentId': null}));
    await open(t, answer: (path) => path.startsWith('/v1/vault/') ? fail() : http.Response('', 204));

    expect(find.text('Waiting to upload'), findsOneWidget);
    await filter(t, 'Photos');
    expect(find.text('Waiting to upload'), findsOneWidget);
    expect(find.byKey(const Key('vault-empty')), findsNothing); // not "nothing here" under a waiting photo
    await filter(t, 'Audio');
    expect(find.text('Waiting to upload'), findsNothing);
    expect(find.text('No audio yet.'), findsOneWidget);
  });
}
