import 'dart:io';

import 'package:dl_shareit/models/transfer.dart';
import 'package:dl_shareit/services/history_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('HistoryService persists previous messages queue', () async {
    final tempDir = Directory.systemTemp.createTempSync('dl_shareit_history');
    try {
      final store = HistoryService(
        appName: 'dl_shareit_test_history',
        storagePath: p.join(tempDir.path, 'history.json'),
      );
      final message = MessageRecord(
        sessionId: 'session-1',
        senderName: 'Notebook',
        text: 'hello',
        receivedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );

      await store.write(sessions: {}, progresses: {}, messages: [message]);

      final snapshot = await store.read();
      expect(snapshot.sessions, isEmpty);
      expect(snapshot.progresses, isEmpty);
      expect(snapshot.messages, hasLength(1));
      expect(snapshot.messages.single.senderName, 'Notebook');
      expect(snapshot.messages.single.text, 'hello');
      expect(snapshot.messages.single.receivedAt, message.receivedAt);
    } finally {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });
}
