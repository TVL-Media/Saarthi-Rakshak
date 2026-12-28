import 'package:flutter/widgets.dart';

/// Text sizes for a phone. The screens were first drawn with large sizes; every size above 12 is
/// brought down a little (the bigger the text, the more), so headings and body text sit well on a
/// phone screen. Small text stays as it is so it stays readable. The user's own font-size setting
/// still counts: it is kept between 0.9 and 1.0 times.
class PhoneTextScaler extends TextScaler {
  const PhoneTextScaler(this.system);

  /// The user's phone font setting (already kept between 0.9 and 1.0).
  final double system;

  @override
  double scale(double fontSize) {
    final phone = fontSize <= 12 ? fontSize : 12 + (fontSize - 12) * 0.75;
    return phone * system;
  }

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => scale(16) / 16;

  @override
  bool operator ==(Object other) => other is PhoneTextScaler && other.system == system;

  @override
  int get hashCode => system.hashCode;
}
