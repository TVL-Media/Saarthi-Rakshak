// The phone's start screen (logo) stays up until the app knows which screen to open, so there is
// no second "logo and spinner" screen; a slow start still shows something after the wait.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/main.dart';
import 'package:sarthi_rakshak/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('draws once, as soon as start-up has chosen a screen', (tester) async {
    final state = AppState();
    var allowed = 0;
    showFirstScreenWhenReady(state, () => allowed++);
    expect(allowed, 0);

    state.stage = Stage.login;
    state.notifyListeners();
    expect(allowed, 1);
    await tester.pump(const Duration(seconds: 4)); // the timer must not allow a second time
    expect(allowed, 1);
  });

  testWidgets('draws anyway after the wait when start-up is slow', (tester) async {
    final state = AppState();
    var allowed = 0;
    showFirstScreenWhenReady(state, () => allowed++);
    await tester.pump(const Duration(seconds: 2));
    expect(allowed, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(allowed, 1);
  });

  test('the logo image is in the app', () async {
    final data = await rootBundle.load('assets/images/logo.png');
    expect(data.lengthInBytes, greaterThan(1000));
  });
}
