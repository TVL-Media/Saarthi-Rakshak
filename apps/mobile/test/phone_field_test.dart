import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/widgets/format.dart';

/// The mobile number fields (login, sign up, add guardian) take a 10-digit number only.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String typeInto(String before, String after) => IndianMobileFormatter()
      .formatEditUpdate(TextEditingValue(text: before), TextEditingValue(text: after))
      .text;

  test('no 11th digit, no letters or symbols', () {
    expect(typeInto('9812344521', '98123445211'), '9812344521');
    expect(typeInto('', '98a1-2'), '9812');
  });

  test('a pasted number with +91, 91, 0091 or 0 in front becomes its 10 digits', () {
    for (final pasted in ['+91 98123 44521', '919812344521', '0091 98123 44521', '09812344521', '98123-44521']) {
      expect(typeInto('', pasted), '9812344521', reason: pasted);
    }
    expect(typeInto('', '8855083014915888'), ''); // the long number from the bug report is refused
  });

  testWidgets('a field with it stops at 10 digits', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: TextField(controller: c, inputFormatters: [IndianMobileFormatter()])),
    ));
    await t.enterText(find.byType(TextField), '9812344521');
    await t.enterText(find.byType(TextField), '98123445215888');
    expect(c.text, '9812344521');
  });
}
