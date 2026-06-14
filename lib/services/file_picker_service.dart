import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

class PickedLocalFile {
  const PickedLocalFile({
    required this.path,
    required this.name,
    required this.size,
  });

  final String path;
  final String name;
  final int size;
}

class FilePickerService {
  Future<List<PickedLocalFile>> pickFiles() async {
    try {
      return await _pickWithFlutterPlugin();
    } on MissingPluginException {
      if (Platform.isLinux) {
        return _pickWithLinuxPortalOrDialog();
      }
      rethrow;
    } catch (_) {
      if (Platform.isLinux) {
        return _pickWithLinuxPortalOrDialog();
      }
      rethrow;
    }
  }

  Future<List<PickedLocalFile>> _pickWithFlutterPlugin() async {
    final selected = await openFiles(confirmButtonText: 'Add');
    final picked = <PickedLocalFile>[];

    for (final file in selected) {
      final path = file.path;
      if (path.isEmpty) {
        continue;
      }
      picked.add(
        PickedLocalFile(
          path: path,
          name: file.name,
          size: await file.length(),
        ),
      );
    }

    return picked;
  }

  Future<List<PickedLocalFile>> _pickWithLinuxPortalOrDialog() async {
    final portalFiles = await _pickWithXdgDesktopPortal();
    if (portalFiles != null) {
      return portalFiles;
    }

    final zenity = await _runIfAvailable('zenity', [
      '--file-selection',
      '--multiple',
      '--separator=\n',
      '--title=Choose files',
    ]);
    if (zenity != null) {
      return _filesFromOutput(zenity.stdout as String);
    }

    final kdialog = await _runIfAvailable('kdialog', [
      '--getopenfilename',
      '.',
      '*',
      '--multiple',
      '--separate-output',
    ]);
    if (kdialog != null) {
      return _filesFromOutput(kdialog.stdout as String);
    }

    throw const FileSystemException(
      'No Linux file picker found. xdg-desktop-portal did not respond and zenity/kdialog were not found.',
    );
  }

  Future<List<PickedLocalFile>?> _pickWithXdgDesktopPortal() async {
    DBusClient? client;
    try {
      client = DBusClient.session();
      final token = 'dl_shareit_${DateTime.now().microsecondsSinceEpoch}';
      final response = await client.callMethod(
        destination: 'org.freedesktop.portal.Desktop',
        path: DBusObjectPath('/org/freedesktop/portal/desktop'),
        interface: 'org.freedesktop.portal.FileChooser',
        name: 'OpenFile',
        values: [
          const DBusString(''),
          const DBusString('Choose files'),
          DBusDict.stringVariant({
            'handle_token': DBusString(token),
            'multiple': const DBusBoolean(true),
            'modal': const DBusBoolean(true),
          }),
        ],
        replySignature: DBusSignature('o'),
      );
      final handle = response.returnValues.single.asObjectPath();
      final signals = DBusSignalStream(
        client,
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        path: handle,
      );
      final signal = await signals.first.timeout(const Duration(minutes: 5));
      final responseCode = signal.values[0].asUint32();
      if (responseCode != 0) {
        return const [];
      }
      final results = signal.values[1].asStringVariantDict();
      final uris = results['uris']?.asStringArray() ?? const <String>[];
      return _filesFromUris(uris);
    } catch (_) {
      return null;
    } finally {
      await client?.close();
    }
  }

  Future<ProcessResult?> _runIfAvailable(String executable, List<String> arguments) async {
    try {
      final result = await Process.run(executable, arguments);
      if (result.exitCode == 0) {
        return result;
      }
      if (result.exitCode == 1) {
        return ProcessResult(result.pid, 0, '', result.stderr);
      }
      return null;
    } on ProcessException {
      return null;
    }
  }

  Future<List<PickedLocalFile>> _filesFromOutput(String output) async {
    final paths = output
        .split('\n')
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toSet();
    final files = <PickedLocalFile>[];

    for (final path in paths) {
      final file = File(path);
      if (!file.existsSync()) {
        continue;
      }
      files.add(
        PickedLocalFile(
          path: path,
          name: file.uri.pathSegments.isEmpty ? path : file.uri.pathSegments.last,
          size: await file.length(),
        ),
      );
    }

    return files;
  }

  Future<List<PickedLocalFile>> _filesFromUris(Iterable<String> uris) async {
    final files = <PickedLocalFile>[];
    for (final uriText in uris) {
      final uri = Uri.parse(uriText);
      final path = uri.scheme == 'file' ? uri.toFilePath() : uriText;
      final file = File(path);
      if (!file.existsSync()) {
        continue;
      }
      files.add(
        PickedLocalFile(
          path: path,
          name: file.uri.pathSegments.isEmpty ? path : file.uri.pathSegments.last,
          size: await file.length(),
        ),
      );
    }
    return files;
  }
}
