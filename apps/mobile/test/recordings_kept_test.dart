import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Old recordings are being lost": the engine deletes them only with the account.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> cleared;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cleared = [];
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      if (c.method == 'clearSession') cleared.add(c);
      return null;
    });
  });

  AppState makeState() => AppState(
        api: ApiClient(
          baseUrl: 'http://server',
          client: MockClient((r) async => r.url.path == '/v1/me'
              ? http.Response('{"error":"not_logged_in","message":"Please log in again."}', 401,
                  headers: {'content-type': 'application/json'})
              : http.Response('', 204)),
        )..token = 't',
      );

  test('a session that the server ended keeps the recordings', () async {
    final s = makeState();
    await s.refreshMe();
    await pumpEventQueue();
    expect(s.stage, Stage.login);
    expect(cleared, isNotEmpty);
    expect(cleared.every((c) => (c.arguments as Map)['accountDeleted'] == false), isTrue);
  });

  test('logging out keeps them too; deleting the account does not', () async {
    await makeState().logout();
    expect((cleared.single.arguments as Map)['accountDeleted'], false);
    cleared.clear();
    final s = makeState();
    await s.accountDeleted();
    expect((cleared.single.arguments as Map)['accountDeleted'], true);
    expect(s.stage, Stage.welcome);
  });
}
