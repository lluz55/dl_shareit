import 'dart:io';

import 'package:dl_shareit/services/device_certificate.dart';

/// Generating a P-256 key is cheap, but share certs across a test file.
DeviceCertificate newTestCertificate() => DeviceCertificate.generate();

/// Fixed, valid-looking fingerprint for a "client" that never really connects.
final testClientFingerprint = 'ab' * 32;

Future<WebSocket> connectPinnedWs(
  int port,
  String path,
  HttpClient pinnedClient,
) =>
    WebSocket.connect('wss://127.0.0.1:$port$path', customClient: pinnedClient);
