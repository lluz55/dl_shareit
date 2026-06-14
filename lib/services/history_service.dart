import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/session.dart';
import '../models/transfer.dart';

class HistorySnapshot {
  const HistorySnapshot({
    required this.sessions,
    required this.progresses,
    required this.messages,
  });

  final Map<String, PairingSession> sessions;
  final Map<String, TransferProgress?> progresses;
  final List<MessageRecord> messages;
}

class HistoryService {
  HistoryService({String appName = 'dl_shareit', String? storagePath})
    : _appName = appName,
      _storagePath = storagePath;

  final String _appName;
  final String? _storagePath;

  Future<File> _historyFile() async {
    if (_storagePath != null) {
      return File(_storagePath);
    }
    try {
      final directory = await getApplicationSupportDirectory();
      return File(p.join(directory.path, 'history.json'));
    } catch (_) {
      final configHome = Platform.environment['XDG_CONFIG_HOME'];
      final home = Platform.environment['HOME'];
      if (Platform.isLinux && configHome != null && configHome.isNotEmpty) {
        return File(p.join(configHome, _appName, 'history.json'));
      }
      if (home != null && home.isNotEmpty) {
        return File(p.join(home, '.config', _appName, 'history.json'));
      }
      return File(p.join(Directory.systemTemp.path, _appName, 'history.json'));
    }
  }

  Future<HistorySnapshot> read() async {
    try {
      final file = await _historyFile();
      if (!await file.exists()) {
        return const HistorySnapshot(
          sessions: {},
          progresses: {},
          messages: [],
        );
      }
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final sessions = <String, PairingSession>{};
      final progresses = <String, TransferProgress?>{};
      final messages = <MessageRecord>[];

      final rawSessions = data['sessions'] as Map<String, dynamic>? ?? {};
      for (final entry in rawSessions.entries) {
        sessions[entry.key] = PairingSession.fromJson(
          Map<String, Object?>.from(entry.value as Map),
        );
      }

      final rawProgresses = data['progresses'] as Map<String, dynamic>? ?? {};
      for (final entry in rawProgresses.entries) {
        final value = entry.value;
        progresses[entry.key] = value == null
            ? null
            : TransferProgress.fromJson(
                Map<String, Object?>.from(value as Map),
              );
      }

      final rawMessages = data['messages'] as List<dynamic>? ?? [];
      for (final value in rawMessages) {
        messages.add(
          MessageRecord.fromJson(Map<String, Object?>.from(value as Map)),
        );
      }

      return HistorySnapshot(
        sessions: sessions,
        progresses: progresses,
        messages: messages,
      );
    } catch (_) {
      return const HistorySnapshot(sessions: {}, progresses: {}, messages: []);
    }
  }

  Future<void> write({
    required Map<String, PairingSession> sessions,
    required Map<String, TransferProgress?> progresses,
    List<MessageRecord> messages = const [],
  }) async {
    final file = await _historyFile();
    await file.parent.create(recursive: true);
    final data = {
      'sessions': {
        for (final entry in sessions.entries) entry.key: entry.value.toJson(),
      },
      'progresses': {
        for (final entry in progresses.entries)
          entry.key: entry.value?.toJson(),
      },
      'messages': messages.map((message) => message.toJson()).toList(),
    };
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(data), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await temp.rename(file.path);
  }

  Future<void> clear() async {
    final file = await _historyFile();
    if (await file.exists()) {
      await file.delete();
    }
  }
}
