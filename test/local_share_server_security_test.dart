import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:dl_shareit/models/device.dart';
import 'package:dl_shareit/services/device_certificate.dart';
import 'tls_test_helpers.dart';
import 'package:dl_shareit/services/local_share_server.dart';

void main() {
  late Directory temp;
  late LocalShareServer server;
  late int port;
  late HttpClient client;
  late DeviceCertificate cert;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dl-shareit-sec-');
    cert = newTestCertificate();
    server = LocalShareServer(
      certificate: cert,
      identity: DeviceIdentity(id: 'r', name: 'R', port: 0),
      receiveDirectory: Directory(p.join(temp.path, 'received')),
      maxUploadBytes: 1024,
    );
    port = await server.start();
    client = DeviceCertificate.pinnedClient(cert.fingerprint);
  });

  tearDown(() async {
    client.close(force: true);
    await server.stop();
    await temp.delete(recursive: true);
  });

  Future<int> post(
    String path, {
    String body = '',
    Map<String, String>? h,
  }) async {
    final req = await client.postUrl(Uri.parse('https://127.0.0.1:$port$path'));
    h?.forEach(req.headers.set);
    req.write(body);
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  }

  Future<String> pair(String sessionId) async {
    final ws = await connectPinnedWs(port, '/sessions/$sessionId', client);
    ws.add(
      jsonEncode({
        'type': 'pin',
        'pin': '1234',
        'senderName': 'x',
        'clientFp': testClientFingerprint,
      }),
    );
    final msg = jsonDecode(await ws.first as String) as Map<String, dynamic>;
    return msg['token'] as String;
  }

  group('session id validation', () {
    test('validator', () {
      expect(LocalShareServer.isValidSessionId('abcdefgh'), isTrue);
      expect(
        LocalShareServer.isValidSessionId(
          '123e4567-e89b-42d3-a456-426614174000',
        ),
        isTrue,
      );
      for (final bad in [
        'short',
        '..',
        '../../etc',
        'a/b/c/d/e/f',
        'ab cdefgh',
        'a' * 65,
      ]) {
        expect(LocalShareServer.isValidSessionId(bad), isFalse, reason: bad);
      }
    });

    test('HTTP rejects invalid ids (traversal)', () async {
      expect(await post('/sessions/..%2F..%2Fevil/files?name=a&size=1'), 400);
      expect(await post('/sessions/short/text'), 400);
      final req = await client.getUrl(
        Uri.parse('https://127.0.0.1:$port/sessions/..%2F..%2Fx/files?name=a'),
      );
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 400);
    });

    test('WebSocket rejects invalid id', () async {
      await expectLater(
        connectPinnedWs(port, '/sessions/bad', client),
        throwsA(isA<WebSocketException>()),
      );
    });

    test('file name traversal stays inside session dir', () async {
      server.onPairingRequest.listen((r) => r.accept());
      final token = await pair('session-0001');
      for (final name in ['..', '../../evil.txt', '/etc/passwd']) {
        await post(
          '/sessions/session-0001/files?name=${Uri.encodeComponent(name)}&size=4',
          body: 'data',
          h: {LocalShareServer.sessionTokenHeader: token},
        );
      }
      expect(File(p.join(temp.path, 'evil.txt')).existsSync(), isFalse);
      expect(
        File(p.join(temp.path, 'received', 'evil.txt')).existsSync(),
        isFalse,
      );
      expect(File('/etc/passwd.part').existsSync(), isFalse);
    });
  });

  group('peers', () {
    test('uses remote address and validates port', () async {
      final peers = <DiscoveredPeerLike>[];
      final sub = server.onPeerAnnounced.listen(
        (p) => peers.add(DiscoveredPeerLike(p.host, p.identity.port)),
      );
      expect(
        await post(
          '/peers',
          body: jsonEncode({
            'id': 'a',
            'name': 'A',
            'port': 99999,
            'host': '6.6.6.6',
          }),
        ),
        400,
      );
      expect(
        await post(
          '/peers',
          body: jsonEncode({
            'id': 'a',
            'name': 'A',
            'port': 5000,
            'host': '6.6.6.6',
            'fp': testClientFingerprint,
          }),
        ),
        200,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peers.single.host, '127.0.0.1');
      await sub.cancel();
    });

    test('caps number of peers', () async {
      var last = 0;
      for (var i = 0; i <= LocalShareServer.maxKnownPeers; i++) {
        last = await post(
          '/peers',
          body: jsonEncode({
            'id': 'p$i',
            'name': 'n',
            'port': 5000,
            'fp': testClientFingerprint,
          }),
        );
      }
      expect(last, 429);
    });
  });

  group('websocket pairing', () {
    test('rejects duplicate active session id', () async {
      final ws = await connectPinnedWs(port, '/sessions/dup-session', client);
      await expectLater(
        connectPinnedWs(port, '/sessions/dup-session', client),
        throwsA(isA<WebSocketException>()),
      );
      await ws.close();
    });

    test('rate limits per IP', () async {
      final sockets = <WebSocket>[];
      for (var i = 0; i < LocalShareServer.maxPairingAttemptsPerWindow; i++) {
        sockets.add(
          await connectPinnedWs(port, '/sessions/rate-limit-$i', client),
        );
      }
      await expectLater(
        connectPinnedWs(port, '/sessions/rate-limit-x', client),
        throwsA(isA<WebSocketException>()),
      );
      for (final s in sockets) {
        await s.close();
      }
    });

    test('caps pending prompts and sanitizes sender name', () async {
      final seen = <IncomingPairingRequest>[];
      server.onPairingRequest.listen(seen.add);
      final sockets = <WebSocket>[];
      final replies = <Future<dynamic>>[];
      for (var i = 0; i < 4; i++) {
        final ws = await connectPinnedWs(port, '/sessions/pending-$i', client);
        sockets.add(ws);
        replies.add(ws.first);
        ws.add(
          jsonEncode({
            'type': 'pin',
            'pin': '1234',
            'senderName': '\u202Eevil\n${'x' * 200}',
            'clientFp': testClientFingerprint,
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(seen.length, LocalShareServer.maxPendingPairings);
      expect(
        seen.first.senderName.length,
        LocalShareServer.maxSenderNameLength,
      );
      expect(seen.first.senderName.contains('\u202E'), isFalse);
      expect(seen.first.senderName.contains('\n'), isFalse);
      // The 4th is refused immediately.
      expect(jsonDecode(await replies[3] as String)['type'], 'refuse');
      for (final r in seen) {
        r.refuse();
      }
      for (final s in sockets) {
        await s.close();
      }
    });
  });

  group('auth and errors', () {
    test('constantTimeEquals', () {
      expect(LocalShareServer.constantTimeEquals('abc', 'abc'), isTrue);
      expect(LocalShareServer.constantTimeEquals('abc', 'abd'), isFalse);
      expect(LocalShareServer.constantTimeEquals('abc', 'abcd'), isFalse);
      expect(LocalShareServer.constantTimeEquals('', 'a'), isFalse);
      expect(LocalShareServer.constantTimeEquals('', ''), isTrue);
    });

    test('wrong token rejected', () async {
      server.onPairingRequest.listen((r) => r.accept());
      await pair('auth-session');
      expect(
        await post(
          '/sessions/auth-session/text',
          body: 'hi',
          h: {LocalShareServer.sessionTokenHeader: 'nope'},
        ),
        401,
      );
    });

    test('errors are generic', () async {
      final req = await client.postUrl(
        Uri.parse('https://127.0.0.1:$port/peers'),
      );
      req.write('not json{{');
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      expect(res.statusCode, 500);
      expect(body, '{"error":"request failed"}');
    });

    test('oversize upload rejected', () async {
      server.onPairingRequest.listen((r) => r.accept());
      final token = await pair('big-session');
      expect(
        await post(
          '/sessions/big-session/files?name=a.bin&size=999999',
          body: 'x',
          h: {LocalShareServer.sessionTokenHeader: token},
        ),
        413,
      );
    });
  });
}

class DiscoveredPeerLike {
  DiscoveredPeerLike(this.host, this.port);
  final String host;
  final int port;
}
