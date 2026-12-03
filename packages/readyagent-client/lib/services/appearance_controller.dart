import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local appearance; independent of conversations and account sessions.
class AppearanceController extends ValueNotifier<ThemeMode> {
  AppearanceController() : super(ThemeMode.light);

  static final instance = AppearanceController();
  static const preferenceKey = 'appearance.theme_mode';
  SharedPreferences? _preferences;

  Future<void> initialize() async {
    _preferences = await SharedPreferences.getInstance();
    value = _preferences!.getString(preferenceKey) == 'dark'
        ? ThemeMode.dark
        : ThemeMode.light;
  }

  Future<void> select(ThemeMode mode) async {
    if (mode == value) return;
    _preferences ??= await SharedPreferences.getInstance();
    if (await _preferences!.setString(preferenceKey, mode.name)) value = mode;
  }
}
