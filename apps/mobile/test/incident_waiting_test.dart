import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/api/phase2_api.dart';
import 'package:sarthi_rakshak/screens/vault/evidence_screens.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/state/vault_session.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// A recording made inside an incident showed up only in Mere Saboot's general list until it was
/// uploaded, and the incident said "No items yet".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late bool storageWorks;
  var serverWorks = true;
  late List<Map<String, dynamic>> saved;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VaultSession.testAuth = (_) async => true;
    tmp = Directory.systemTemp.createTempSync('incident');
    addTearDown(() => tmp.deleteSync(recursive: true));
    storageWorks = false;
    saved = [];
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
        case 'vaultEncryptFile':
          File(a['output'] as String).writeAsBytesSync(List.filled(64, 1));
          return {'sha256': 'a' * 64, 'size': 64};
      }
      return null;
    });
  });

  String lock(Map<String, Object?> j) => 'L${base64Encode(utf8.encode(jsonEncode(j)))}';
  Map<String, dynamic> incident(String id, String title) => {
        'id': id, 'kind': 'blackmail', 'lockedDetails': lock({'title': title, 'date': '2026-12-14T04:19:00Z', 'description': ''}),
        'sosId': null, 'itemsCount': 0, 'createdAt': '2026-12-14T04:19:00Z', 'updatedAt': '2026-12-14T04:19:00Z',
      };

  Future<AppState> openVault() async {
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
        if (!serverWorks) throw http.ClientException('no route');
        if (req.url.host == 'storage') {
          if (!storageWorks) throw http.ClientException('refused');
          return http.Response('', 200);
        }
        if (req.url.path.contains('upload')) return j({'key': 'k', 'uploadUrl': 'http://storage/put', 'headers': <String, String>{}});
        if (req.url.path == '/v1/vault/items' && req.method == 'POST') {
          final item = {
            ...jsonDecode(req.body) as Map<String, dynamic>,
            'receivedAt': '2026-12-17T05:00:00Z', 'hasFile': true, 'hidden': false, 'deleteLockedUntil': '2027-03-17T05:00:00Z',
          };
          saved.add(item);
          return j(item);
        }
        if (req.url.path == '/v1/vault/items') return j(saved);
        if (req.url.path == '/v1/vault/incidents') return j([incident('i1', 'Blackmail by colleague')]);
        return http.Response('', 204);
      }),
    )..token = 't';
    final state = AppState(api: api)..me = Me.fromJson(fixtures.me);
    expect(await state.vault.unlock(), isTrue);
    return state;
  }

  Future<void> idle(VaultSession v, String id) async {
    while (v.isUploading(id)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<String> record(AppState state, {String? incidentId}) async {
    final f = File('${tmp.path}/r.m4a')..writeAsBytesSync([1]);
    final id = await state.vault.addFile(path: f.path, kind: 'audio', details: ItemDetails(fileName: 'Recording.m4a'), incidentId: incidentId);
    await idle(state.vault, id);
    return id;
  }

  testWidgets('A recording made in an incident shows there at once, and stays after the upload', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final state = (await t.runAsync(openVault))!;
    final id = (await t.runAsync(() => record(state, incidentId: 'i1')))!;
    final i = Incident.fromJson(incident('i1', 'Blackmail by colleague'));
    final details = IncidentDetails(title: 'Blackmail by colleague', date: DateTime(2026, 12, 14));
    await t.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: IncidentScreen(incident: i, details: details, all: const [], incidents: [i], incidentDetails: {'i1': details}),
      ),
    ));
    Future<void> settle() async {
      for (var n = 0; n < 10; n++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(find.text('Recording.m4a'), findsOneWidget);
    expect(find.textContaining('Waiting to upload'), findsOneWidget);
    expect(find.textContaining('No items yet'), findsNothing);
    final report = t.widget<FilledButton>(find.ancestor(of: find.text('Make a report'), matching: find.bySubtype<FilledButton>()));
    expect(report.onPressed, isNotNull);

    storageWorks = true;
    await t.runAsync(state.vault.retryUploads);
    await settle();
    expect(saved.single['id'], id);
    expect(saved.single['incidentId'], 'i1');
    expect(find.text('Recording.m4a'), findsOneWidget); // once, not twice
    expect(find.textContaining('Waiting to upload'), findsNothing);
    await t.pumpWidget(const SizedBox());
    state.vault.lock();
  });

  test('The storage not answering is never called "no internet"', () async {
    final state = await openVault();
    final id = await record(state);
    expect(state.vault.uploadErrors[id], VaultSession.storageDown);
    expect(await state.vault.pending(), hasLength(1)); // still safe on the phone

    serverWorks = false;
    addTearDown(() => serverWorks = true);
    await state.vault.retryUploads();
    expect(state.vault.uploadErrors[id], VaultSession.serverUnreachable);

    serverWorks = storageWorks = true;
    await state.vault.retryUploads();
    expect(state.vault.uploadErrors, isEmpty);
    expect(await state.vault.pending(), isEmpty);
    state.vault.lock();
  });

  test('A waiting recording can be moved to an incident and get a note before it is uploaded', () async {
    final state = await openVault();
    final id = await record(state);
    expect(await state.vault.pendingOf('i1'), isEmpty);

    var item = (await state.vault.pendingItem(id))!;
    item = await state.vault.updateItem(item, {'incidentId': 'i1'});
    item = await state.vault.updateItem(item, {'lockedDetails': await state.vault.lockJson(ItemDetails(note: 'threat').toJson())});
    expect((await state.vault.pendingOf('i1')).single.id, id);
    expect((await state.vault.details(item)).note, 'threat');

    storageWorks = true;
    await state.vault.retryUploads();
    expect(saved.single['incidentId'], 'i1');
    expect(saved.single['lockedDetails'], item.lockedDetails);
    state.vault.lock();
  });
}
