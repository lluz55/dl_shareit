import 'package:flutter/material.dart';

import 'settings_store.dart';

class ThemeEngine extends ChangeNotifier {
  ThemeEngine(this._store);

  final SettingsStore _store;

  ThemeMode _themeMode = ThemeMode.system;
  bool _useDynamicColor = true;
  String _colorTheme = 'indigo';

  ThemeMode get themeMode => _themeMode;
  bool get useDynamicColor => _useDynamicColor;
  String get colorTheme => _colorTheme;

  Future<void> loadSettings() async {
    final settings = await _store.readSettings();
    final themeModeStr = settings['themeMode'] as String?;
    final useDynamicColorVal = settings['useDynamicColor'] as bool?;
    final colorThemeVal = settings['colorTheme'] as String?;

    if (themeModeStr != null) {
      _themeMode = ThemeMode.values.firstWhere(
        (e) => e.name == themeModeStr,
        orElse: () => ThemeMode.system,
      );
    }
    if (useDynamicColorVal != null) {
      _useDynamicColor = useDynamicColorVal;
    }
    if (colorThemeVal != null) {
      _colorTheme = colorThemeVal;
    }
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) {
    _themeMode = mode;
    notifyListeners();
    _persist();
  }

  void toggleDynamicColor() {
    _useDynamicColor = !_useDynamicColor;
    notifyListeners();
    _persist();
  }

  void setColorTheme(String id) {
    _colorTheme = id;
    notifyListeners();
    _persist();
  }

  void _persist() {
    _store.saveSettings(
      themeMode: _themeMode.name,
      useDynamicColor: _useDynamicColor,
      colorTheme: _colorTheme,
    );
  }
}
