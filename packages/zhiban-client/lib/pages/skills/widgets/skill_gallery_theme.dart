import 'package:flutter/material.dart';

/// Palette for the approved gallery; dark mode retains the application's scheme.
ThemeData skillGalleryTheme(ThemeData base) {
  if (base.brightness == Brightness.dark) {
    return base.copyWith(textTheme: base.textTheme.apply(
      fontFamily: 'Arial',
      fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei', 'sans-serif'],
    ));
  }
  final scheme = base.colorScheme.copyWith(
    primary: const Color(0xFF0055FF),
    onPrimary: Colors.white,
    surface: Colors.white,
    surfaceContainerLow: const Color(0xFFEDF2F8),
    surfaceContainerLowest: const Color(0xFFF8FAFF),
    primaryContainer: const Color(0xFFEAF4FF),
    secondaryContainer: const Color(0xFFE3EFFF),
    onSurface: const Color(0xFF111827),
    onSurfaceVariant: const Color(0xFF475569),
    outlineVariant: const Color(0xFFD5DDEB),
  );
  final typography = base.textTheme.apply(
    fontFamily: 'Arial',
    fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei', 'sans-serif'],
  );
  return base.copyWith(
    textTheme: typography,
    colorScheme: scheme,
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      hintStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: scheme.onSurfaceVariant.withValues(alpha: .45)),
    ),
  );
}

/// Gallery copy uses neutral tracking; Material body tracking spreads short names.
const skillGalleryTextStyle = TextStyle(
  fontFamily: 'Arial',
  fontFamilyFallback: ['PingFang SC', 'Microsoft YaHei', 'sans-serif'],
  letterSpacing: 0,
  fontWeight: FontWeight.w400,
);
