import 'package:flutter/material.dart';

/// Brand tokens shared by the app and the generated icon artwork
/// (see tool/generate_icons.py).
abstract final class Brand {
  static const Color primary = Color(0xFF6D58FF);
  static const Color primaryDeep = Color(0xFF4B37E0);
  static const Color violet = Color(0xFF9C7BFF);
  static const Color accent = Color(0xFFFF6FA5);

  static const Color darkBackground = Color(0xFF08071A);
  static const Color darkSurface = Color(0xFF15122B);
  static const Color darkSurfaceHigh = Color(0xFF211D3E);

  static const Color lightBackground = Color(0xFFF7F5FF);
  static const Color lightSurface = Color(0xFFFFFFFF);

  static const LinearGradient primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF8B76FF), Color(0xFF6D58FF), Color(0xFF4B37E0)],
  );

  static const LinearGradient heroGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF7C63FF), Color(0xFF4B37E0)],
  );

  static const LinearGradient logoGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF6D58FF), Color(0xFF523DE8), Color(0xFF2B1994)],
  );
}

abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;

    final scheme =
        ColorScheme.fromSeed(
          seedColor: Brand.primary,
          brightness: brightness,
        ).copyWith(
          primary: isDark ? const Color(0xFF9C8BFF) : Brand.primaryDeep,
          onPrimary: Colors.white,
          primaryContainer: isDark
              ? const Color(0xFF2A2258)
              : const Color(0xFFEDE9FF),
          onPrimaryContainer: isDark
              ? const Color(0xFFE7E1FF)
              : const Color(0xFF221A55),
          secondary: isDark ? const Color(0xFFFF8FB6) : const Color(0xFFD64A7C),
          onSecondary: Colors.white,
          secondaryContainer: isDark
              ? const Color(0xFF43203A)
              : const Color(0xFFFFE3EC),
          onSecondaryContainer: isDark
              ? const Color(0xFFFFD9E5)
              : const Color(0xFF4A0F26),
          surface: isDark ? Brand.darkBackground : Brand.lightBackground,
          onSurface: isDark ? const Color(0xFFF3F1FF) : const Color(0xFF161330),
          surfaceContainerLowest: isDark
              ? const Color(0xFF060510)
              : const Color(0xFFFFFFFF),
          surfaceContainerLow: isDark
              ? Brand.darkSurface
              : const Color(0xFFFFFFFF),
          surfaceContainer: isDark
              ? const Color(0xFF1A1734)
              : const Color(0xFFF3F0FF),
          surfaceContainerHigh: isDark
              ? Brand.darkSurfaceHigh
              : const Color(0xFFECE7FF),
          surfaceContainerHighest: isDark
              ? const Color(0xFF2A2450)
              : const Color(0xFFE3DDFF),
          onSurfaceVariant: isDark
              ? const Color(0xFFA9A2CC)
              : const Color(0xFF635C86),
          outline: isDark ? const Color(0xFF4C4478) : const Color(0xFFC9C2E8),
          outlineVariant: isDark
              ? const Color(0xFF322B57)
              : const Color(0xFFE4DFF6),
        );

    final textTheme = _textTheme(scheme, isDark);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Manrope',
      scaffoldBackgroundColor: scheme.surface,
      textTheme: textTheme,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: isDark ? Brand.darkSurface : Colors.white,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 54),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: scheme.outline.withValues(alpha: 0.5)),
          textStyle: textTheme.labelLarge,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          textStyle: textTheme.labelLarge,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : const Color(0xFFF4F1FF),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 18,
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
        ),
        labelStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        helperStyle: textTheme.bodySmall,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : scheme.outlineVariant,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: isDark ? 0.6 : 1),
        thickness: 1,
        space: 1,
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        side: BorderSide(color: scheme.outline, width: 1.6),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : scheme.surfaceContainerHighest,
        linearMinHeight: 5,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF2A2450)
            : const Color(0xFF221A55),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? Brand.darkSurface : Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark ? Brand.darkSurface : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: scheme.secondary,
        textColor: Colors.white,
      ),
    );
  }

  static TextTheme _textTheme(ColorScheme scheme, bool isDark) {
    final base =
        ThemeData(brightness: isDark ? Brightness.dark : Brightness.light)
            .textTheme
            .apply(
              fontFamily: 'Manrope',
              bodyColor: scheme.onSurface,
              displayColor: scheme.onSurface,
            );

    return base.copyWith(
      displaySmall: base.displaySmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -1.6,
        height: 1.08,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -1.1,
        height: 1.12,
      ),
      headlineSmall: base.headlineSmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
        height: 1.18,
      ),
      titleLarge: base.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleMedium: base.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleSmall: base.titleSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.1,
      ),
      bodyLarge: base.bodyLarge?.copyWith(height: 1.4, letterSpacing: -0.1),
      bodyMedium: base.bodyMedium?.copyWith(height: 1.45, letterSpacing: -0.1),
      bodySmall: base.bodySmall?.copyWith(
        height: 1.45,
        color: scheme.onSurfaceVariant,
      ),
      labelLarge: base.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
      labelSmall: base.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
