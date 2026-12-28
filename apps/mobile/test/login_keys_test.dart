import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/screens/auth/login_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

// Sign up: the keyboard's action key is Next on the name, and Done on the number once all is filled.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sign up: Next on the name; the number shows Next, then Done when everything is filled', (tester) async {
    final state = AppState(api: ApiClient(baseUrl: 'http://server'));
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const LoginScreen(signUp: true))));
    await tester.pump();

    TextInputAction action(String key) => tester.widget<TextField>(find.byKey(Key(key))).textInputAction!;
    expect(action('name'), TextInputAction.next);
    expect(action('phone'), TextInputAction.next);

    await tester.enterText(find.byKey(const Key('name')), 'Anjali Sharma');
    await tester.enterText(find.byKey(const Key('phone')), '9876543210');
    await tester.pump();
    expect(action('phone'), TextInputAction.done);

    // Number wiped again: back to Next.
    await tester.enterText(find.byKey(const Key('phone')), '98765');
    await tester.pump();
    expect(action('phone'), TextInputAction.next);
  });
}
