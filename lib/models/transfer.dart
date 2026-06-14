import 'dart:io';

import 'package:path/path.dart' as p;

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class TransferFile {
  TransferFile({required this.path, required this.name, required this.size});

  factory TransferFile.fromFile(File file) {
    return TransferFile(
      path: file.path,
      name: p.basename(file.path),
      size: file.lengthSync(),
    );
  }

  factory TransferFile.fromJson(Map<String, Object?> json) {
    return TransferFile(
      path: json['path'] as String,
      name: json['name'] as String,
      size: json['size'] as int,
    );
  }

  final String path;
  final String name;
  final int size;

  Map<String, Object?> toJson() => {'path': path, 'name': name, 'size': size};
}

class TransferProgress {
  const TransferProgress({
    required this.fileName,
    required this.sentBytes,
    required this.fileBytes,
    required this.totalSentBytes,
    required this.totalBytes,
    this.sessionId,
  });

  final String fileName;
  final int sentBytes;
  final int fileBytes;
  final int totalSentBytes;
  final int totalBytes;
  final String? sessionId;

  double get fileRatio => fileBytes == 0 ? 1 : sentBytes / fileBytes;

  double get totalRatio => totalBytes == 0 ? 1 : totalSentBytes / totalBytes;

  Map<String, Object?> toJson() => {
    'fileName': fileName,
    'sentBytes': sentBytes,
    'fileBytes': fileBytes,
    'totalSentBytes': totalSentBytes,
    'totalBytes': totalBytes,
    'sessionId': sessionId,
  };

  static TransferProgress fromJson(Map<String, Object?> json) {
    return TransferProgress(
      fileName: json['fileName'] as String,
      sentBytes: json['sentBytes'] as int,
      fileBytes: json['fileBytes'] as int,
      totalSentBytes: json['totalSentBytes'] as int,
      totalBytes: json['totalBytes'] as int,
      sessionId: json['sessionId'] as String?,
    );
  }
}

class ReceivedText {
  const ReceivedText({
    required this.sessionId,
    required this.senderName,
    required this.text,
  });

  final String sessionId;
  final String senderName;
  final String text;
}

class MessageRecord {
  const MessageRecord({
    required this.sessionId,
    required this.senderName,
    required this.text,
    required this.receivedAt,
  });

  factory MessageRecord.fromReceivedText(ReceivedText received) {
    return MessageRecord(
      sessionId: received.sessionId,
      senderName: received.senderName,
      text: received.text,
      receivedAt: DateTime.now(),
    );
  }

  factory MessageRecord.fromJson(Map<String, Object?> json) {
    return MessageRecord(
      sessionId: json['sessionId'] as String,
      senderName: json['senderName'] as String,
      text: json['text'] as String,
      receivedAt: DateTime.parse(json['receivedAt'] as String),
    );
  }

  final String sessionId;
  final String senderName;
  final String text;
  final DateTime receivedAt;

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'senderName': senderName,
    'text': text,
    'receivedAt': receivedAt.toIso8601String(),
  };
}
