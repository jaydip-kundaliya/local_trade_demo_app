import 'dart:ui' show FontVariation;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

abstract final class AppTypography {
  static bool _pulseFontLoaded = false;

  /// The optional font setup step provides a local variable font asset.
  /// Runtime font downloads are disabled so the demo works offline.
  static Future<void> initialize() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    try {
      final loader = FontLoader('SpaceGrotesk');
      loader.addFont(rootBundle.load('packages/core_ui/assets/fonts/SpaceGrotesk-Variable.ttf'));
      await loader.load();
      _pulseFontLoaded = true;
    } catch (_) {
      _pulseFontLoaded = false;
    }
  }

  static TextTheme textTheme({
    required Brightness brightness,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final base = ThemeData(brightness: brightness).textTheme;
    final spaceGrotesk = (_pulseFontLoaded
      ? base.apply(fontFamily: 'SpaceGrotesk')
      : base).apply(bodyColor: textPrimary, displayColor: textPrimary);

    TextStyle style(
      TextStyle? source, {
      required double size,
      required FontWeight weight,
      required double height,
      required double letterSpacing,
      Color? color,
    }) {
      return source!.copyWith(
        color: color ?? textPrimary,
        fontSize: size,
        fontWeight: weight,
        fontVariations: _pulseFontLoaded ? [FontVariation('wght', ((weight.index + 1) * 100).toDouble())] : null,
        height: height,
        letterSpacing: letterSpacing,
      );
    }

    return spaceGrotesk.copyWith(
      displayLarge: style(
        spaceGrotesk.displayLarge,
        size: 32,
        weight: FontWeight.w600,
        height: 1.2,
        letterSpacing: -0.5,
      ),
      displayMedium: style(
        spaceGrotesk.displayMedium,
        size: 28,
        weight: FontWeight.w600,
        height: 1.22,
        letterSpacing: -0.4,
      ),
      displaySmall: style(
        spaceGrotesk.displaySmall,
        size: 24,
        weight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.3,
      ),
      headlineLarge: style(
        spaceGrotesk.headlineLarge,
        size: 22,
        weight: FontWeight.w600,
        height: 1.28,
        letterSpacing: -0.2,
      ),
      headlineMedium: style(
        spaceGrotesk.headlineMedium,
        size: 20,
        weight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.15,
      ),
      headlineSmall: style(
        spaceGrotesk.headlineSmall,
        size: 18,
        weight: FontWeight.w600,
        height: 1.35,
        letterSpacing: -0.1,
      ),
      titleLarge: style(
        spaceGrotesk.titleLarge,
        size: 20,
        weight: FontWeight.w600,
        height: 1.3,
        letterSpacing: 0,
      ),
      titleMedium: style(
        spaceGrotesk.titleMedium,
        size: 14,
        weight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0,
      ),
      titleSmall: style(
        spaceGrotesk.titleSmall,
        size: 13,
        weight: FontWeight.w600,
        height: 1.4,
        letterSpacing: 0.05,
      ),
      bodyLarge: style(
        spaceGrotesk.bodyLarge,
        size: 14,
        weight: FontWeight.w400,
        height: 1.5,
        letterSpacing: 0,
      ),
      bodyMedium: style(
        spaceGrotesk.bodyMedium,
        size: 13,
        weight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0.05,
      ),
      bodySmall: style(
        spaceGrotesk.bodySmall,
        size: 12,
        weight: FontWeight.w400,
        height: 1.4,
        letterSpacing: 0.1,
        color: textSecondary,
      ),
      labelLarge: style(
        spaceGrotesk.labelLarge,
        size: 13,
        weight: FontWeight.w600,
        height: 1.38,
        letterSpacing: 0.1,
      ),
      labelMedium: style(
        spaceGrotesk.labelMedium,
        size: 12,
        weight: FontWeight.w500,
        height: 1.35,
        letterSpacing: 0.15,
      ),
      labelSmall: style(
        spaceGrotesk.labelSmall,
        size: 11,
        weight: FontWeight.w500,
        height: 1.35,
        letterSpacing: 0.2,
        color: textSecondary,
      ),
    );
  }
}
