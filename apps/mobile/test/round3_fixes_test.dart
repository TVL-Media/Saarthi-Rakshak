import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/screens/notifications/notifications_screen.dart';
import 'package:sarthi_rakshak/screens/vault/evidence_screens.dart';

void main() {
  test('A notification text with a live-map link gives a link to open', () {
    final l = noticeLink('Anjali started a journey. Follow: https://saarthi-rakshak.onrender.com/l/abc_DEF-1.');
    expect(l, isNotNull);
    expect(l!.$1, 'Open live map');
    expect(l.$2, 'https://saarthi-rakshak.onrender.com/l/abc_DEF-1');
    expect(noticeLink('Accept: https://x.example/i/AbC')!.$1, 'Open invite');
    expect(noticeLink('Anjali is safe.'), isNull);
  });

  test('Details phone number: 10 digits, or + and a country code', () {
    final f = PhoneDetailFormatter();
    TextEditingValue t(String s) => TextEditingValue(text: s);
    expect(f.formatEditUpdate(t('9876'), t('98765 43210')).text, '9876543210');
    expect(f.formatEditUpdate(t('9876543210'), t('98765432101')).text, '9876543210');
    expect(f.formatEditUpdate(t(''), t('abc')).text, '');
    expect(f.formatEditUpdate(t('+4420'), t('+44 20 7946 0958')).text, '+442079460958');
  });
}
