import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

class SettingsStore {
  SettingsStore({
    String appName = 'dl_shareit',
    String? storagePath,
    Future<String?> Function()? resolveAppSupportDir,
  })  : _appName = appName,
        _storagePath = storagePath,
        _resolveAppSupportDir = resolveAppSupportDir;

  final String _appName;
  final String? _storagePath;
  final Future<String?> Function()? _resolveAppSupportDir;

  Future<File> _settingsFile() async {
    if (_storagePath != null) {
      return File(_storagePath);
    }
    try {
      final dir = await _resolveAppSupportDir?.call();
      if (dir != null) {
        return File(p.join(dir, 'settings.json'));
      }
    } catch (_) {}
    final configHome = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'];
    if (Platform.isLinux && configHome != null && configHome.isNotEmpty) {
      return File(p.join(configHome, _appName, 'settings.json'));
    }
    if (home != null && home.isNotEmpty) {
      return File(p.join(home, '.config', _appName, 'settings.json'));
    }
    return File(p.join(Directory.systemTemp.path, _appName, 'settings.json'));
  }

  Future<Map<String, dynamic>> readSettings() async {
    try {
      final file = await _settingsFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        return json.decode(content) as Map<String, dynamic>;
      }
    } catch (_) {
      // Ignore read errors and return default empty map
    }
    return {};
  }

  Future<void> saveSettings({
    required String themeMode,
    required bool useDynamicColor,
    String? colorTheme,
    String? deviceName,
  }) async {
    try {
      final file = await _settingsFile();
      await file.parent.create(recursive: true);
      final data = await readSettings();
      data['themeMode'] = themeMode;
      data['useDynamicColor'] = useDynamicColor;
      if (colorTheme != null) {
        data['colorTheme'] = colorTheme;
      }
      if (deviceName != null) {
        data['deviceName'] = deviceName;
      }
      await file.writeAsString(json.encode(data));
    } catch (_) {
      // Ignore write errors
    }
  }

  Future<void> saveDeviceName(String deviceName) async {
    try {
      final file = await _settingsFile();
      await file.parent.create(recursive: true);
      final data = await readSettings();
      data['deviceName'] = deviceName;
      await file.writeAsString(json.encode(data));
    } catch (_) {
      // Ignore write errors
    }
  }
}
