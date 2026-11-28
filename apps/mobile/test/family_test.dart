import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/engine/family_bridge.dart';

void main() {
  test('iPhone never shows screen time, gaming or website protection as available', () {
    final c = familyCapabilities('ios');
    for (final k in ['screenTime', 'gamingLimits', 'websiteProtection']) {
      expect(c[k]!.available, false, reason: k);
      expect(c[k]!.note, contains('Apple'));
    }
    expect(c['sos']!.available, true);
    expect(c['safeMeetings']!.available, true);
  });

  test('Android has every family feature', () {
    expect(familyCapabilities('android').values.every((c) => c.available), true);
  });
}
