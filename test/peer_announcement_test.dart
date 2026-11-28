import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:dl_shareit/models/device.dart';
import 'package:dl_shareit/services/local_share_server.dart';
import 'package:dl_shareit/services/transfer_client.dart';
import 'tls_test_helpers.dart';

void main() {
  test(
    'announced peer is detected and added correctly via HTTP server',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'dl-shareit-test-peers-',
      );
      final receiveDir = Directory(p.join(temp.path, 'received'));
      final receiverIdentity = DeviceIdentity(
        id: 'receiver-id',
        name: 'Receiver Device',
        port: 0,
      );
      final cert = newTestCertificate();
      final server = LocalShareServer(
        certificate: cert,
        identity: receiverIdentity,
        receiveDirectory: receiveDir,
      );
      final port = await server.start();

      try {
        final announcedPeers = <DiscoveredPeer>[];
        server.onPeerAnnounced.listen(announcedPeers.add);

        final senderIdentity = DeviceIdentity(
          id: 'sender-id',
          name: 'Sender Device',
          port: 8080,
          fingerprint: testClientFingerprint,
        );
        final client = TransferClient();

        await client.announce(
          peerFingerprint: cert.fingerprint,
          peerBaseUri: Uri(scheme: 'https', host: '127.0.0.1', port: port),
          localIdentity: senderIdentity,
          localHost: '127.0.0.1',
        );

        // Wait a moment for connection & parsing
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(announcedPeers, hasLength(1));
        expect(announcedPeers.first.identity.id, 'sender-id');
        expect(announcedPeers.first.identity.name, 'Sender Device');
        expect(announcedPeers.first.identity.port, 8080);
        expect(announcedPeers.first.host, '127.0.0.1');
      } finally {
        await server.stop();
        if (temp.existsSync()) {
          temp.deleteSync(recursive: true);
        }
      }
    },
  );
}
