import 'dart:async';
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
import 'package:sarthi_rakshak/api/phase2_api.dart';
import 'package:sarthi_rakshak/screens/vault/evidence_screens.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/state/vault_session.dart';
import 'package:sarthi_rakshak/theme.dart';

import 'api_client_test.dart' as fixtures;

/// A photo not uploaded yet could not be deleted from Mere Saboot, and could still be shared.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late List<String> calls;
  late Completer<void> storage;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vaultdel');
    addTearDown(() => tmp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    VaultSession.testAuth = (_) async => true;
    calls = [];
    storage = Completer<void>();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      final a = (c.arguments as Map?) ?? const {};
      switch (c.method) {
        case 'vaultUnlock' || 'vaultNewKey':
          return base64Encode(List.filled(32, 7));
        case 'vaultEncrypt':
          return 'L${a['plain']}';
        case 'vaultDecrypt':
          return (a['locked'] as String).substring(1);
        case 'vaultEncryptFile' || 'vaultDecryptFile':
          File(a['output'] as String).writeAsBytesSync(List.filled(64, 1));
          return {'sha256': 'a' * 64, 'size': 64};
      }
      return null;
    });
  });

  Future<AppState> openVault() async {
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.host == 'storage') {
          await storage.future;
          return http.Response('', 200);
        }
        if (req.url.path.endsWith('/upload') || req.url.path.contains('upload')) {
          return http.Response(jsonEncode({'key': 'k', 'uploadUrl': 'http://storage/put', 'headers': <String, String>{}}), 200);
        }
        return http.Response('', 204);
      }),
    )..token = 't';
    final state = AppState(api: api)..me = Me.fromJson(fixtures.me);
    expect(await state.vault.unlock(), isTrue);
    return state;
  }

  test('An item not uploaded yet is deleted from the phone, with its opened copy, and never uploaded', () async {
    final state = await openVault();
    final photo = File('${tmp.path}/p.jpg')..writeAsBytesSync([1]);
    final id = await state.vault.addFile(path: photo.path, kind: 'photo', details: ItemDetails(fileName: 'p.jpg'), deleteSource: true);
    for (var i = 0; i < 100 && !calls.contains('PUT /put'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(calls, contains('PUT /put')); // the upload is running
    final item = (await state.vault.pendingItem(id))!;
    final opened = await state.vault.openFile(item);
    expect(File(opened).existsSync(), isTrue);
    final shared = File('${tmp.path}/share_plus/$id.jpg')..createSync(recursive: true);

    await state.vault.deleteItem(item);

    expect(await state.vault.pending(), isEmpty);
    expect(File(opened).existsSync(), isFalse);
    expect(shared.existsSync(), isFalse);
    final left = tmp.listSync(recursive: true).whereType<File>().where((f) => f.path.contains(id));
    expect(left, isEmpty);
    expect(calls.where((c) => c.startsWith('DELETE')), isEmpty); // the server does not know it

    storage.complete(); // the running upload finishes: the item must not come back
    while (state.vault.isUploading(id)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(calls, isNot(contains('POST /v1/vault/items')));
  });

  EvidenceItem uploaded(Duration lock) => EvidenceItem.fromJson({
        'id': 'e1', 'kind': 'photo', 'incidentId': null, 'lockedFileKey': 'L', 'lockedDetails': 'L${base64Encode(utf8.encode('{}'))}',
        'sha256': 'a' * 64, 'capturedAt': '2026-09-01T00:00:00Z', 'receivedAt': '2026-09-01T00:00:00Z', 'sizeBytes': 64,
        'hasFile': true, 'hidden': false, 'deleteLockedUntil': DateTime.now().add(lock).toUtc().toIso8601String(),
      });

  test('An uploaded item is deleted on the server', () async {
    final state = await openVault();
    await state.vault.deleteItem(uploaded(const Duration(days: -1)));
    expect(calls, contains('DELETE /v1/vault/items/e1'));
  });

  testWidgets('A protected item says clearly that it was not deleted', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final state = (await t.runAsync(openVault))!;
    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: EvidenceItemScreen(item: uploaded(const Duration(days: 80)), incidents: const [], incidentDetails: const {})),
    ));
    await t.pump();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(find.text('Not deleted'), findsOneWidget);
    expect(find.text('Hide it'), findsOneWidget);
    expect(calls.where((c) => c.startsWith('DELETE')), isEmpty);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    state.vault.lock();
    await t.pumpWidget(const SizedBox());
  });
}
