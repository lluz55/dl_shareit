import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A device's long-lived self-signed ECDSA P-256 TLS identity.
class DeviceCertificate {
  DeviceCertificate({required this.certificatePem, required this.privateKeyPem})
    : fingerprint = fingerprintOfPem(certificatePem);

  /// Generates a fresh self-signed certificate valid for ~10 years.
  factory DeviceCertificate.generate({String commonName = 'dl_shareit'}) {
    final pair = CryptoUtils.generateEcKeyPair();
    final privateKey = pair.privateKey as ECPrivateKey;
    final publicKey = pair.publicKey as ECPublicKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': commonName},
      privateKey,
      publicKey,
    );
    final random = Random.secure();
    final serial = BigInt.parse(
      List.generate(
        8,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
      radix: 16,
    );
    final cert = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      3650,
      serialNumber: (serial + BigInt.one).toString(),
      notBefore: DateTime.now().toUtc().subtract(const Duration(days: 1)),
    );
    return DeviceCertificate(
      certificatePem: cert,
      privateKeyPem: CryptoUtils.encodeEcPrivateKeyToPem(privateKey),
    );
  }

  final String certificatePem;
  final String privateKeyPem;

  /// Lower-case hex SHA-256 of the DER certificate.
  final String fingerprint;

  /// A context that serves this certificate and trusts no roots.
  SecurityContext serverContext() {
    return SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(certificatePem))
      ..usePrivateKeyBytes(utf8.encode(privateKeyPem));
  }

  static String fingerprintOfPem(String pem) =>
      fingerprintOfDer(CryptoUtils.getBytesFromPEMString(pem));

  static String fingerprintOfDer(List<int> der) =>
      sha256.convert(der).toString();

  static final _fingerprintPattern = RegExp(r'^[0-9a-f]{64}$');

  static bool isValidFingerprint(String? value) =>
      value != null && _fingerprintPattern.hasMatch(value);

  /// Six-digit confirmation code ("123 456") derived from both fingerprints.
  /// Order independent, so both devices display the same value; a MITM that
  /// substitutes either certificate makes the two displayed codes differ.
  static String confirmationCode(String fingerprintA, String fingerprintB) {
    final sorted = [fingerprintA.toLowerCase(), fingerprintB.toLowerCase()]
      ..sort();
    final digest = sha256.convert(
      utf8.encode('dl_shareit-sas-v1:${sorted.join(':')}'),
    );
    final value = digest.bytes
        .take(4)
        .fold<int>(0, (acc, byte) => (acc << 8) + byte);
    final digits = (value % 1000000).toString().padLeft(6, '0');
    return '${digits.substring(0, 3)} ${digits.substring(3)}';
  }

  /// Builds an [HttpClient] that trusts nothing except a server certificate
  /// whose SHA-256 fingerprint equals [pinnedFingerprint].
  static HttpClient pinnedClient(String pinnedFingerprint) {
    final pinned = pinnedFingerprint.toLowerCase();
    final client = HttpClient(
      context: SecurityContext(withTrustedRoots: false),
    );
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) {
          return isValidFingerprint(pinned) &&
              _constantTimeEquals(fingerprintOfDer(cert.der), pinned);
        };
    return client;
  }

  static bool _constantTimeEquals(String a, String b) {
    final x = utf8.encode(a);
    final y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < x.length; i++) {
      diff |= x[i] ^ (i < y.length ? y[i] : 0);
    }
    return diff == 0;
  }
}

/// Loads or creates the persistent [DeviceCertificate] in [directory].
///
/// The private key file is written with mode 0600 on desktop platforms. On
/// Android the directory is the app-private support directory (sandboxed per
/// app UID), which is the practical equivalent without native secure storage.
class DeviceCertificateStore {
  DeviceCertificateStore(this.directory);

  final Directory directory;

  File get _certFile => File(p.join(directory.path, 'device_cert.pem'));
  File get _keyFile => File(p.join(directory.path, 'device_key.pem'));

  Future<DeviceCertificate> loadOrCreate() async {
    if (await _certFile.exists() && await _keyFile.exists()) {
      try {
        final cert = DeviceCertificate(
          certificatePem: await _certFile.readAsString(),
          privateKeyPem: await _keyFile.readAsString(),
        );
        cert.serverContext(); // validates the pair parses
        return cert;
      } catch (_) {
        // Corrupt material: fall through and regenerate.
      }
    }
    final cert = DeviceCertificate.generate();
    await directory.create(recursive: true);
    await _writePrivate(_keyFile, cert.privateKeyPem);
    await _certFile.writeAsString(cert.certificatePem, flush: true);
    return cert;
  }

  Future<void> _writePrivate(File file, String contents) async {
    // Create empty, restrict, then write so the key never exists world-readable.
    await file.writeAsBytes(const <int>[], flush: true);
    if (!Platform.isWindows) {
      final result = await Process.run('chmod', ['600', file.path]);
      if (result.exitCode != 0) {
        await file.delete();
        throw FileSystemException('Could not restrict key file', file.path);
      }
    }
    await file.writeAsBytes(
      Uint8List.fromList(utf8.encode(contents)),
      flush: true,
    );
  }
}
