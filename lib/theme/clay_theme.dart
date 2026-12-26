import 'package:material_ui/material_ui.dart';

/// Colour palette for the claymorphism look, built around #5D3BD7.
class ClayColors {
  ClayColors._();

  static const Color primary = Color(0xFF5D3BD7);
  static const Color primaryDark = Color(0xFF4327AE);
  static const Color primaryLight = Color(0xFF8E73F2);
  static const Color primarySoft = Color(0xFFECE7FD);

  static const Color background = Color(0xFFF4F2F8);
  static const Color surface = Color(0xFFFCFBFE);
  static const Color surfaceHigh = Color(0xFFFFFFFF);

  static const Color textPrimary = Color(0xFF1F1B2D);
  static const Color textSecondary = Color(0xFF615C74);
  static const Color textMuted = Color(0xFF9A95AB);

  static const Color danger = Color(0xFFE5486B);
  static const Color success = Color(0xFF2FB98A);
  static const Color warning = Color(0xFFF2A93B);

  /// Pastel accents for categories / file types.
  static const Color pink = Color(0xFFDB6A98);
  static const Color orange = Color(0xFFE08A4E);
  static const Color teal = Color(0xFF2EA597);
  static const Color blue = Color(0xFF4E7BDB);
  static const Color green = Color(0xFF48A35A);
  static const Color amber = Color(0xFFD3A12A);
  static const Color red = Color(0xFFD95A57);
  static const Color slate = Color(0xFF8A87A8);

  /// Hairline used for dividers and outlines.
  static const Color line = Color(0xFFE7E3EF);

  /// Shadow tint used for the outer clay drop shadow.
  static Color shadowFor(Color base) => Color.lerp(base, const Color(0xFF2A1680), 0.55)!.withValues(alpha: 0.30);
}

ThemeData buildClayTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: ClayColors.primary,
    primary: ClayColors.primary,
    surface: ClayColors.background,
    brightness: Brightness.light,
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: ClayColors.background,
    splashFactory: InkSparkle.splashFactory,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: ClayColors.textPrimary, displayColor: ClayColors.textPrimary),
    appBarTheme: const AppBarTheme(
      backgroundColor: ClayColors.background,
      foregroundColor: ClayColors.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: ClayColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: Colors.transparent, elevation: 0),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ClayColors.textPrimary,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ClayColors.background,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.white : ClayColors.textMuted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? ClayColors.primary : ClayColors.primarySoft,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    // Android: follow the finger on the back gesture (predictive back);
    // elsewhere a soft fade-through.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: ClayColors.primary,
      linearTrackColor: ClayColors.primarySoft,
    ),
  );
}
