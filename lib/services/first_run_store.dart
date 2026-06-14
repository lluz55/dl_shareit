import 'dart:io';

import 'package:path/path.dart' as p;

class FirstRunStore {
  FirstRunStore({String appName = 'dl_shareit'}) : _appName = appName;

  final String _appName;

  Future<bool> shouldShowTutorial() async {
    final marker = await _markerFile();
    return !marker.existsSync();
  }

  Future<void> markTutorialSeen() async {
    final marker = await _markerFile();
    await marker.parent.create(recursive: true);
    await marker.writeAsString(DateTime.now().toIso8601String());
  }

  Future<File> _markerFile() async {
    final configHome = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'];

    if (Platform.isLinux && configHome != null && configHome.isNotEmpty) {
      return File(p.join(configHome, _appName, 'tutorial-seen'));
    }
    if (home != null && home.isNotEmpty) {
      return File(p.join(home, '.config', _appName, 'tutorial-seen'));
    }
    return File(p.join(Directory.systemTemp.path, _appName, 'tutorial-seen'));
  }
}
