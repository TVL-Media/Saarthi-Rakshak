import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

/// One phone, two accounts: a slow answer for the first account must never land in the second.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cached = <Object?>[];

  setUp(() {
    cached.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('sarthi/engine'),
      (c) async {
        if (c.method == 'cacheGuardians') cached.add((c.arguments as Map)['guardians']);
        return null;
      },
    );
  });

  Map<String, dynamic> guardian(String id, String name) =>
      {'id': id, 'name': name, 'relation': null, 'phoneMasked': '+91 98xx xx0001', 'phone': '+919800000001', 'status': 'pending'};

  test("a slow guardian list from the colleague's session is dropped after switching account", () async {
    final colleagueAnswer = Completer<void>();
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        final who = req.headers['authorization'];
        if (req.url.path != '/v1/guardians') return http.Response('[]', 200);
        if (who == 'Bearer colleague') {
          await colleagueAnswer.future; // the server is slow (e.g. waking up)
          return http.Response(jsonEncode([guardian('g1', 'Manju'), guardian('g2', 'Loki')]), 200);
        }
        return http.Response(jsonEncode([guardian('g9', 'Asha')]), 200);
      }),
    )..token = 'colleague';
    final state = AppState(api: api)..me = Me.fromJson(fixtures.me);

    final slow = state.refreshGuardians(quiet: true);
    // Log out, and in as the owner of the phone.
    api.token = 'owner';
    await state.refreshGuardians(quiet: true);
    colleagueAnswer.complete();
    await slow;

    expect(state.guardians.map((g) => g.name), ['Asha']);
    expect(cached, hasLength(1)); // the offline-SMS list was saved only for the owner
  });

  test('the client refuses an answer for a session that ended while it was on its way', () async {
    final answer = Completer<void>();
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        await answer.future;
        return http.Response(jsonEncode(fixtures.me), 200);
      }),
    )..token = 'old';
    final call = api.me();
    api.token = null; // logged out
    answer.complete();
    await expectLater(call, throwsA(isA<ApiException>().having((e) => e.code, 'code', 'session_changed')));
  });
}
