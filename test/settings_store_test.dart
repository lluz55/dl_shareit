import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dl_shareit/services/settings_store.dart';

import 'package:path/path.dart' as p;

void main() {
  test('SettingsStore reads and writes settings correctly', () async {
    final tempDir = Directory.systemTemp.createTempSync('dl_shareit_test');
    try {
      final store = SettingsStore(
        appName: 'dl_shareit_test_theme',
        storagePath: p.join(tempDir.path, 'settings.json'),
      );

      // Initially, settings should be empty
      final initial = await store.readSettings();
      expect(initial, isEmpty);

      // Save some settings
      await store.saveSettings(themeMode: 'dark', useDynamicColor: false);
      await store.saveDeviceName('Desk Phone');

      // Read back
      final updated = await store.readSettings();
      expect(updated['themeMode'], equals('dark'));
      expect(updated['useDynamicColor'], isFalse);
      expect(updated['deviceName'], equals('Desk Phone'));

      // Save other settings
      await store.saveSettings(themeMode: 'light', useDynamicColor: true);

      // Read back again
      final updated2 = await store.readSettings();
      expect(updated2['themeMode'], equals('light'));
      expect(updated2['useDynamicColor'], isTrue);
      expect(updated2['deviceName'], equals('Desk Phone'));
    } finally {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });
}
