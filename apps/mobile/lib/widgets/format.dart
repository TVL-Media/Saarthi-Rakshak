import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// "11:28 pm"
String clock(DateTime t) => DateFormat('h:mm a').format(t.toLocal()).toLowerCase();

/// "12 Sep 2026, 6:40 pm"
String dateTime(DateTime t) => '${DateFormat('d MMM y').format(t.toLocal())}, ${clock(t)}';

/// "just now", "3 min ago"
String ago(DateTime t, [DateTime? now]) {
  final m = (now ?? DateTime.now()).difference(t).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  final h = m ~/ 60;
  return h < 24 ? '$h h ago' : DateFormat('d MMM').format(t.toLocal());
}

/// "Good morning" / "Good afternoon" / "Good evening"
String greeting([DateTime? now]) {
  final h = (now ?? DateTime.now()).hour;
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

/// Indian mobile typed in any common form → "+91XXXXXXXXXX", or null if it is not one.
String? normaliseIndianMobile(String input) {
  final digits = input.replaceAll(RegExp(r'[^0-9+]'), '');
  final m = RegExp(r'^(?:\+91|0091|91|0)?([6-9]\d{9})$').firstMatch(digits);
  return m == null ? null : '+91${m.group(1)}';
}

/// The mobile number field (the "+91" is shown in front): digits only, at most 10. A pasted
/// "+91 98123 44521", "919812344521" or "09812344521" becomes "9812344521".
class IndianMobileFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) {
      if (digits.startsWith('0091') && digits.length == 14) {
        digits = digits.substring(4);
      } else if (digits.startsWith('91') && digits.length == 12) {
        digits = digits.substring(2);
      } else if (digits.startsWith('0') && digits.length == 11) {
        digits = digits.substring(1);
      }
    }
    if (digits.length > 10) return oldValue; // an 11th digit is not taken
    if (digits == newValue.text) return newValue; // typed as is: keep the cursor where it is
    return TextEditingValue(text: digits, selection: TextSelection.collapsed(offset: digits.length));
  }
}

/// "+919876543210" → "+91 98765 43210" (other formats unchanged).
String prettyPhone(String phone) {
  final m = RegExp(r'^\+91(\d{5})(\d{5})$').firstMatch(phone);
  return m == null ? phone : '+91 ${m[1]} ${m[2]}';
}
