import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:dl_shareit/models/device.dart';
import 'package:dl_shareit/models/transfer.dart';
import 'package:dl_shareit/services/device_certificate.dart';
import 'package:dl_shareit/services/local_share_server.dart';
import 'package:dl_shareit/services/transfer_client.dart';
import 'tls_test_helpers.dart';

void main() {
  test('sends multiple files to a local receiver', () async {
    final temp = await Directory.systemTemp.createTemp('dl-shareit-test-');
    final receiveDir = Directory(p.join(temp.path, 'received'));
    final sourceA = File(p.join(temp.path, 'a.txt'))
      ..writeAsStringSync('alpha');
    final sourceB = File(p.join(temp.path, 'b.txt'))..writeAsStringSync('beta');
    final identity = DeviceIdentity(id: 'receiver', name: 'Receiver', port: 0);
    final cert = newTestCertificate();
    final server = LocalShareServer(
      identity: identity,
      receiveDirectory: receiveDir,
      certificate: cert,
    );
    final port = await server.start();

    try {
      server.onPairingRequest.listen((req) => req.accept());

      final files = [
        TransferFile.fromFile(sourceA),
        TransferFile.fromFile(sourceB),
      ];
      final progress = <TransferProgress>[];
      await TransferClient().send(
        peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
        peerFingerprint: cert.fingerprint,
        localFingerprint: testClientFingerprint,
        sessionId: 'session-test',
        pin: '000000',
        senderName: 'Test Sender',
        files: files,
        onProgress: progress.add,
      );

      expect(
        File(
          p.join(receiveDir.path, 'session-test', 'a.txt'),
        ).readAsStringSync(),
        'alpha',
      );
      expect(
        File(
          p.join(receiveDir.path, 'session-test', 'b.txt'),
        ).readAsStringSync(),
        'beta',
      );
      expect(progress.last.totalRatio, 1);
    } finally {
      await server.stop();
      await temp.delete(recursive: true);
    }
  });

  test('resumes upload from partial receiver file', () async {
    final temp = await Directory.systemTemp.createTemp(
      'dl-shareit-resume-test-',
    );
    final receiveDir = Directory(p.join(temp.path, 'received'));
    final source = File(p.join(temp.path, 'a.txt'))..writeAsStringSync('alpha');
    final sessionDir = Directory(p.join(receiveDir.path, 'session-resume'))
      ..createSync(recursive: true);
    File(p.join(sessionDir.path, 'a.txt.part')).writeAsStringSync('al');
    final identity = DeviceIdentity(id: 'receiver', name: 'Receiver', port: 0);
    final cert = newTestCertificate();
    final server = LocalShareServer(
      identity: identity,
      receiveDirectory: receiveDir,
      certificate: cert,
    );
    final port = await server.start();

    try {
      server.onPairingRequest.listen((req) => req.accept());

      final progress = <TransferProgress>[];
      await TransferClient().send(
        peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
        peerFingerprint: cert.fingerprint,
        localFingerprint: testClientFingerprint,
        sessionId: 'session-resume',
        pin: '000000',
        senderName: 'Test Sender',
        files: [TransferFile.fromFile(source)],
        onProgress: progress.add,
      );

      expect(
        File(
          p.join(receiveDir.path, 'session-resume', 'a.txt'),
        ).readAsStringSync(),
        'alpha',
      );
      expect(File(p.join(sessionDir.path, 'a.txt.part')).existsSync(), isFalse);
      expect(progress.first.sentBytes, greaterThanOrEqualTo(2));
      expect(progress.last.totalRatio, 1);
    } finally {
      await server.stop();
      await temp.delete(recursive: true);
    }
  });

  test('rejects file upload without accepted session token', () async {
    final temp = await Directory.systemTemp.createTemp('dl-shareit-auth-test-');
    final receiveDir = Directory(p.join(temp.path, 'received'));
    final identity = DeviceIdentity(id: 'receiver', name: 'Receiver', port: 0);
    final cert = newTestCertificate();
    final server = LocalShareServer(
      identity: identity,
      receiveDirectory: receiveDir,
      certificate: cert,
    );
    final port = await server.start();
    final client = DeviceCertificate.pinnedClient(cert.fingerprint);

    try {
      final uri = Uri(
        scheme: 'https',
        host: '127.0.0.1',
        port: port,
        path: '/sessions/session-auth/files',
        queryParameters: {'name': 'a.txt', 'size': '5'},
      );
      final request = await client.postUrl(uri);
      request.write('alpha');
      final response = await request.close();
      await response.drain<void>();

      expect(response.statusCode, HttpStatus.unauthorized);
      expect(
        File(p.join(receiveDir.path, 'session-auth', 'a.txt')).existsSync(),
        isFalse,
      );
    } finally {
      client.close(force: true);
      await server.stop();
      await temp.delete(recursive: true);
    }
  });

  test(
    'rejects resume upload when requested offset differs from part file',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'dl-shareit-resume-conflict-test-',
      );
      final receiveDir = Directory(p.join(temp.path, 'received'));
      final sessionDir = Directory(p.join(receiveDir.path, 'session-conflict'))
        ..createSync(recursive: true);
      final part = File(p.join(sessionDir.path, 'a.txt.part'))
        ..writeAsStringSync('al');
      final identity = DeviceIdentity(
        id: 'receiver',
        name: 'Receiver',
        port: 0,
      );
      final cert = newTestCertificate();
      final server = LocalShareServer(
        identity: identity,
        receiveDirectory: receiveDir,
        certificate: cert,
      );
      final port = await server.start();
      final client = DeviceCertificate.pinnedClient(cert.fingerprint);

      try {
        server.onPairingRequest.listen((req) => req.accept());
        final token = await _pairForToken(port, 'session-conflict', client);
        final uri = Uri(
          scheme: 'https',
          host: '127.0.0.1',
          port: port,
          path: '/sessions/session-conflict/files',
          queryParameters: {'name': 'a.txt', 'size': '5'},
        );
        final request = await client.postUrl(uri);
        request.headers.set(LocalShareServer.sessionTokenHeader, token);
        request.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-4/5');
        request.write('alpha');
        final response = await request.close();
        await response.drain<void>();

        expect(response.statusCode, HttpStatus.conflict);
        expect(part.readAsStringSync(), 'al');
        expect(File(p.join(sessionDir.path, 'a.txt')).existsSync(), isFalse);
      } finally {
        client.close(force: true);
        await server.stop();
        await temp.delete(recursive: true);
      }
    },
  );
}

Future<String> _pairForToken(
  int port,
  String sessionId,
  HttpClient client,
) async {
  final socket = await connectPinnedWs(port, '/sessions/$sessionId', client);
  try {
    socket.add(
      jsonEncode({
        'type': 'pin',
        'pin': '000000',
        'senderName': 'Test Sender',
        'clientFp': testClientFingerprint,
      }),
    );
    final raw = await socket.first.timeout(const Duration(seconds: 5));
    final data = jsonDecode(raw as String) as Map<String, dynamic>;
    expect(data['type'], 'accept');
    return data['token'] as String;
  } finally {
    await socket.close();
  }
}
