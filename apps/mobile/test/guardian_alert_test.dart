import 'package:flutter_test/flutter_test.dart';
import 'package:sarthi_rakshak/screens/notifications/notifications_screen.dart';

void main() {
  group('Guardian alert push (we are someone\'s guardian)', () {
    test('gives the invite or live-map link to open', () {
      expect(
        guardianAlertLink({'type': 'guardian_alert', 'kind': 'sos', 'url': 'https://g.example.in/l/abc123'}),
        Uri.parse('https://g.example.in/l/abc123'),
      );
      expect(
        guardianAlertLink({'type': 'guardian_alert', 'kind': 'invite', 'url': 'http://localhost:5175/i/xyz'}),
        Uri.parse('http://localhost:5175/i/xyz'),
      );
    });

    test('opens nothing for other notifications, a missing link or a non-web link', () {
      expect(guardianAlertLink({'type': 'plan_status', 'url': 'https://g.example.in/l/abc'}), isNull);
      expect(guardianAlertLink({'type': 'guardian_alert', 'kind': 'safe'}), isNull);
      expect(guardianAlertLink({'type': 'guardian_alert', 'url': 'tel:112'}), isNull);
      expect(guardianAlertLink({'type': 'guardian_alert', 'url': 'javascript:alert(1)'}), isNull);
    });
  });
}
