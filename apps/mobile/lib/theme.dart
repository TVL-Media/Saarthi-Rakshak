import 'package:flutter/material.dart';

/// Colours and shapes taken from the RAKSHAK-APP Figma design (docs/design/mobile/).
class AppColors {
  static const red = Color(0xFFE0112B);
  static const redDark = Color(0xFFA80E22);
  static const redSoft = Color(0xFFFCE8EA);
  static const cream = Color(0xFFF8F4EF);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF10213B);
  static const muted = Color(0xFF5E6C80);
  static const line = Color(0xFFE9E1D8);
  static const night = Color(0xFF0B1626);
  static const green = Color(0xFF0F7B4B);
  static const greenSoft = Color(0xFFE2F3EA);
  static const amber = Color(0xFF7A4B00);
  static const amberSoft = Color(0xFFFFF0D6);
  /// Dark navy of the design (splash, onboarding, dark buttons, avatars).
  static const navy = Color(0xFF10213B);
  static const navyDeep = Color(0xFF07121F);
  static const infoSoft = Color(0xFFE6EBF3);
  static const appFont = 'Helvetica';
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: AppColors.appFont,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.red,
      primary: AppColors.red,
      surface: AppColors.cream,
      onSurface: AppColors.ink,
    ),
    scaffoldBackgroundColor: AppColors.cream,
  );
  final radius = BorderRadius.circular(20);
  return base.copyWith(
    actionIconTheme: ActionIconThemeData(
      // The design's back button: a white round button with a thin arrow.
      backButtonIconBuilder: (context) => Container(
        width: 44,
        height: 44,
        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        child: const Icon(Icons.arrow_back, size: 22, color: AppColors.ink),
      ),
      closeButtonIconBuilder: (context) => Container(
        width: 44,
        height: 44,
        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        child: const Icon(Icons.close, size: 22, color: AppColors.ink),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.cream,
      foregroundColor: AppColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 0,
      leadingWidth: 68,
      toolbarHeight: 64,
      titleTextStyle: TextStyle(color: AppColors.ink, fontSize: 22, fontWeight: FontWeight.w700),
    ),
    textTheme: base.textTheme.apply(bodyColor: AppColors.ink, displayColor: AppColors.ink),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.red,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFamily: AppColors.appFont),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.ink,
        minimumSize: const Size.fromHeight(54),
        side: const BorderSide(color: AppColors.line),
        backgroundColor: Colors.white,
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, fontFamily: AppColors.appFont),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.muted,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, fontFamily: AppColors.appFont),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.line)),
      enabledBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.line)),
      focusedBorder:
          OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: AppColors.red, width: 1.5)),
      hintStyle: const TextStyle(color: AppColors.muted),
    ),
    cardTheme: CardThemeData(
      color: AppColors.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
