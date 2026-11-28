import 'dart:convert';
import 'dart:io';

import 'package:dl_shareit/models/device.dart';
import 'package:dl_shareit/models/transfer.dart';
import 'package:dl_shareit/services/device_certificate.dart';
import 'package:dl_shareit/services/local_share_server.dart';
import 'package:dl_shareit/services/transfer_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late DeviceCertificate serverCert;
  late DeviceCertificate otherCert;
  late LocalShareServer server;
  late int port;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dl-shareit-tls-');
    serverCert = DeviceCertificate.generate();
    otherCert = DeviceCertificate.generate();
    server = LocalShareServer(
      identity: DeviceIdentity(id: 'receiver', name: 'Receiver', port: 0),
      receiveDirectory: Directory(p.join(temp.path, 'received')),
      certificate: serverCert,
    );
    port = await server.start();
  });

  tearDown(() async {
    await server.stop();
    await temp.delete(recursive: true);
  });

  Future<int> getHealth(HttpClient client) async {
    final req = await client.getUrl(
      Uri.parse('https://127.0.0.1:$port/health'),
    );
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  }

  group('fingerprint pinning', () {
    test('accepts the pinned certificate', () async {
      final client = DeviceCertificate.pinnedClient(serverCert.fingerprint);
      addTearDown(() => client.close(force: true));
      expect(await getHealth(client), 200);
    });

    test('rejects a different pinned fingerprint', () async {
      final client = DeviceCertificate.pinnedClient(otherCert.fingerprint);
      addTearDown(() => client.close(force: true));
      await expectLater(getHealth(client), throwsA(isA<HandshakeException>()));
    });

    test('rejects malformed pins and a default client', () async {
      for (final bad in ['', 'zz', 'ab' * 31]) {
        final client = DeviceCertificate.pinnedClient(bad);
        addTearDown(() => client.close(force: true));
        await expectLater(
          getHealth(client),
          throwsA(isA<HandshakeException>()),
          reason: 'pin "$bad"',
        );
      }
      final plain = HttpClient();
      addTearDown(() => plain.close(force: true));
      await expectLater(getHealth(plain), throwsA(isA<HandshakeException>()));
    });

    test('cleartext HTTP is refused (no downgrade)', () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await expectLater(() async {
        final req = await client
            .getUrl(Uri.parse('http://127.0.0.1:$port/health'))
            .timeout(const Duration(seconds: 5));
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) return;
        throw HttpException('status ${res.statusCode}');
      }(), throwsA(anything));
    });

    test('transfer client refuses a server with the wrong pin', () async {
      server.onPairingRequest.listen((r) => r.accept());
      await expectLater(
        TransferClient().send(
          peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
          peerFingerprint: otherCert.fingerprint,
          localFingerprint: otherCert.fingerprint,
          sessionId: 'session-badpin',
          pin: '000000',
          senderName: 'Sender',
          text: 'secret',
        ),
        throwsA(anything),
      );
    });
  });

  group('confirmation code', () {
    test('is symmetric, 6 digits and changes with either fingerprint', () {
      final a = serverCert.fingerprint;
      final b = otherCert.fingerprint;
      final code = DeviceCertificate.confirmationCode(a, b);
      expect(code, matches(RegExp(r'^\d{3} \d{3}$')));
      expect(DeviceCertificate.confirmationCode(b, a), code);
      final c = DeviceCertificate.generate().fingerprint;
      expect(DeviceCertificate.confirmationCode(a, c), isNot(code));
    });

    test('receiver and sender display the same code', () async {
      final sender = DeviceCertificate.generate();
      final requests = <IncomingPairingRequest>[];
      server.onPairingRequest.listen((r) {
        requests.add(r);
        r.accept();
      });
      await TransferClient().send(
        peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
        peerFingerprint: serverCert.fingerprint,
        localFingerprint: sender.fingerprint,
        sessionId: 'session-code',
        pin: '000000',
        senderName: 'Sender',
        text: 'hi',
      );
      expect(
        requests.single.confirmationCode,
        DeviceCertificate.confirmationCode(
          sender.fingerprint,
          serverCert.fingerprint,
        ),
      );
    });

    test('pairing without a valid client fingerprint is refused', () async {
      final client = DeviceCertificate.pinnedClient(serverCert.fingerprint);
      addTearDown(() => client.close(force: true));
      final ws = await WebSocket.connect(
        'wss://127.0.0.1:$port/sessions/no-fingerprint',
        customClient: client,
      );
      ws.add(jsonEncode({'type': 'pin', 'pin': '000000', 'senderName': 'x'}));
      final reply = jsonDecode(await ws.first as String) as Map;
      expect(reply['type'], 'refuse');
      await ws.close();
    });
  });

  group('certificate store', () {
    test('persists the identity and restricts the key file', () async {
      final dir = Directory(p.join(temp.path, 'support'));
      final first = await DeviceCertificateStore(dir).loadOrCreate();
      final second = await DeviceCertificateStore(dir).loadOrCreate();
      expect(second.fingerprint, first.fingerprint);
      if (!Platform.isWindows) {
        final mode = File(p.join(dir.path, 'device_key.pem')).statSync().mode;
        expect(mode & 0x1ff, 384); // 0600
      }
    });
  });

  test('end-to-end transfer over TLS (files + text)', () async {
    final source = File(p.join(temp.path, 'a.txt'))
      ..writeAsStringSync('alpha-over-tls');
    final sender = DeviceCertificate.generate();
    final texts = <ReceivedText>[];
    server.onReceivedText.listen(texts.add);
    server.onPairingRequest.listen((r) => r.accept());

    final progress = <TransferProgress>[];
    await TransferClient().send(
      peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
      peerFingerprint: serverCert.fingerprint,
      localFingerprint: sender.fingerprint,
      sessionId: 'session-e2e',
      pin: '000000',
      senderName: 'Sender',
      files: [TransferFile.fromFile(source)],
      text: 'hello',
      onProgress: progress.add,
    );

    expect(
      File(
        p.join(temp.path, 'received', 'session-e2e', 'a.txt'),
      ).readAsStringSync(),
      'alpha-over-tls',
    );
    expect(progress.last.totalRatio, 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(texts.single.text, 'hello');
  });
}
