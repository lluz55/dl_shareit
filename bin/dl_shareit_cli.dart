import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../lib/models/device.dart';
import '../lib/models/session.dart';
import '../lib/models/transfer.dart';
import '../lib/services/device_certificate.dart';
import '../lib/services/discovery_service.dart';
import '../lib/services/local_share_server.dart';
import '../lib/services/settings_store.dart';
import '../lib/services/transfer_client.dart';

const _appName = 'dl_shareit';

// Resolve settings path from XDG/HOME env, same as the Flutter app fallback.
String _settingsPath() {
  final configHome = Platform.environment['XDG_CONFIG_HOME'];
  final home = Platform.environment['HOME'];
  if (configHome != null && configHome.isNotEmpty) {
    return p.join(configHome, _appName, 'settings.json');
  }
  if (home != null && home.isNotEmpty) {
    return p.join(home, '.config', _appName, 'settings.json');
  }
  return p.join(Directory.systemTemp.path, _appName, 'settings.json');
}

String _receiveDir() {
  final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
  return p.join(home, 'Downloads', _appName);
}

// Persistent TLS identity (key file mode 0600) next to the settings file.
Future<DeviceCertificate> _loadCertificate() => DeviceCertificateStore(
  Directory(p.dirname(_settingsPath())),
).loadOrCreate();

// Parses "host:port/<sha256-fingerprint>" (fingerprint required: the CLI never
// trusts an unpinned certificate).
DiscoveredPeer? _parseDirect(String query) {
  final slash = query.indexOf('/');
  final addr = slash < 0 ? query : query.substring(0, slash);
  final fp = slash < 0 ? null : query.substring(slash + 1).toLowerCase();
  final colonIdx = addr.lastIndexOf(':');
  if (colonIdx <= 0) return null;
  final host = addr.substring(0, colonIdx);
  final port = int.tryParse(addr.substring(colonIdx + 1));
  if (port == null) return null;
  if (!DeviceCertificate.isValidFingerprint(fp)) {
    stderr.writeln(
      'Direct addresses must pin the peer certificate: host:port/<sha256 hex>',
    );
    exit(1);
  }
  return DiscoveredPeer(
    identity: DeviceIdentity(
      id: 'direct',
      name: host,
      port: port,
      fingerprint: fp,
    ),
    host: host,
    lastSeen: DateTime.now(),
  );
}

Future<DeviceIdentity> _loadIdentity(DeviceCertificate certificate) async {
  final store = SettingsStore(storagePath: _settingsPath());
  final settings = await store.readSettings();
  final name = (settings['deviceName'] as String?)?.trim();
  final fallback = Platform.localHostname.isEmpty
      ? 'DL ShareIt CLI'
      : Platform.localHostname;
  return DeviceIdentity.local(
    name: name ?? fallback,
    port: 0,
    fingerprint: certificate.fingerprint,
  );
}

Future<List<DiscoveredPeer>> _scan({
  Duration timeout = const Duration(seconds: 4),
}) async {
  final discovery = DiscoveryService();
  List<DiscoveredPeer> last = [];
  await for (final peers in discovery.scan(timeout: timeout)) {
    last = peers;
  }
  return last;
}

DiscoveredPeer? _resolvePeer(List<DiscoveredPeer> peers, String query) {
  final direct = _parseDirect(query);
  if (direct != null) return direct;
  // name or short-id match (case-insensitive substring)
  final q = query.toLowerCase();
  final matches = peers.where((p) {
    return p.identity.name.toLowerCase().contains(q) ||
        p.identity.shortId.toLowerCase().startsWith(q);
  }).toList();
  if (matches.length == 1) return matches.first;
  if (matches.length > 1) return null; // ambiguous
  return null;
}

void _printProgress(TransferProgress progress) {
  final pct = (progress.totalRatio * 100).toStringAsFixed(0).padLeft(3);
  final barWidth = 20;
  final filled = (progress.totalRatio * barWidth).round();
  final bar = '${'█' * filled}${'░' * (barWidth - filled)}';
  stdout.write('\r  [$bar] $pct%  ');
}

// ── commands ────────────────────────────────────────────────────────────────

Future<void> cmdInfo() async {
  final certificate = await _loadCertificate();
  final identity = await _loadIdentity(certificate);
  final settingsPath = _settingsPath();
  final receiveDir = _receiveDir();
  print('Device name : ${identity.name}');
  print('Device ID   : ${identity.id}');
  print('Fingerprint : ${certificate.fingerprint}');
  print('Settings    : $settingsPath');
  print('Receive dir : $receiveDir');
}

Future<void> cmdScan() async {
  stdout.writeln('Scanning for 4 seconds...');
  final peers = await _scan();
  if (peers.isEmpty) {
    print('No peers found.');
    return;
  }
  for (var i = 0; i < peers.length; i++) {
    final peer = peers[i];
    print(
      '  [$i] ${peer.identity.name.padRight(20)} ${peer.host}:${peer.identity.port}  (id: ${peer.identity.shortId})',
    );
  }
  print('Found ${peers.length} peer(s).');
}

Future<void> cmdSend(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('Usage: dl_shareit_cli send <peer> <file1> [file2...]');
    exit(1);
  }
  final peerQuery = args[0];
  final filePaths = args.sublist(1);

  // Validate files
  final files = <TransferFile>[];
  for (final path in filePaths) {
    final file = File(path);
    if (!await file.exists()) {
      stderr.writeln('File not found: $path');
      exit(1);
    }
    files.add(TransferFile.fromFile(file));
  }

  DiscoveredPeer? peer;

  // Try direct host:port/<fingerprint> resolution first
  peer = _parseDirect(peerQuery);

  if (peer == null) {
    stdout.writeln('Scanning for peers...');
    final peers = await _scan();
    final matches = peers.where((p) {
      final q = peerQuery.toLowerCase();
      return p.identity.name.toLowerCase().contains(q) ||
          p.identity.shortId.toLowerCase().startsWith(q);
    }).toList();

    if (matches.isEmpty) {
      stderr.writeln('No peer found matching "$peerQuery".');
      exit(1);
    }
    if (matches.length > 1) {
      stderr.writeln('Ambiguous peer "$peerQuery". Matches:');
      for (final m in matches) {
        stderr.writeln('  ${m.identity.name} (${m.host}:${m.identity.port})');
      }
      exit(1);
    }
    peer = matches.first;
  }

  stdout.writeln(
    'Found: ${peer.identity.name} (${peer.host}:${peer.identity.port})',
  );

  final certificate = await _loadCertificate();
  final identity = await _loadIdentity(certificate);
  final session = PairingSession.start(
    local: identity,
    remote: peer.identity,
    files: files,
  );

  stdout.writeln('PIN: ${session.pin}  — confirm on the receiver\'s screen');
  stdout.writeln(
    'Confirmation code: ${session.confirmationCode}  (must match the receiver)',
  );

  final client = TransferClient();
  var progressPrinted = false;
  try {
    await client.send(
      peerBaseUri: peer.baseUri,
      peerFingerprint: peer.identity.fingerprint!,
      localFingerprint: certificate.fingerprint,
      sessionId: session.id,
      pin: session.pin,
      senderName: identity.name,
      files: files,
      onProgress: (progress) {
        progressPrinted = true;
        _printProgress(progress);
      },
    );
    if (progressPrinted) stdout.writeln();
    print('Done.');
  } on Exception catch (e) {
    if (progressPrinted) stdout.writeln();
    stderr.writeln('Transfer failed: $e');
    exit(1);
  }
}

Future<void> cmdReceive() async {
  final certificate = await _loadCertificate();
  final identity = await _loadIdentity(certificate);
  final receiveDir = Directory(_receiveDir());

  final server = LocalShareServer(
    identity: identity,
    receiveDirectory: receiveDir,
    certificate: certificate,
  );
  final port = await server.start();
  final advertisedIdentity = DeviceIdentity(
    id: identity.id,
    name: identity.name,
    port: port,
    fingerprint: certificate.fingerprint,
  );
  final advertisement = MdnsAdvertisement(advertisedIdentity);
  await advertisement.start();

  stdout.writeln('Listening on port $port, announced as "${identity.name}"');
  stdout.writeln('Certificate fingerprint: ${certificate.fingerprint}');
  stdout.writeln('Files will be saved to: ${receiveDir.path}');
  stdout.writeln('Press Ctrl+C to stop.\n');

  ProcessSignal.sigint.watch().listen((_) async {
    stdout.writeln('\nShutting down...');
    await advertisement.stop();
    await server.stop();
    exit(0);
  });

  // Handle incoming text messages
  server.onReceivedText.listen((msg) {
    print('\n[Text from ${msg.senderName}]: ${msg.text}');
  });

  // Handle progress updates
  final lastProgressBySession = <String, TransferProgress>{};
  server.onProgress.listen((progress) {
    if (progress.sessionId != null) {
      lastProgressBySession[progress.sessionId!] = progress;
    }
    _printProgress(progress);
    if (progress.totalRatio >= 1.0) {
      stdout.writeln();
      print(
        'Done! Saved to: ${receiveDir.path}/${progress.sessionId ?? ''}/${progress.fileName}',
      );
    }
  });

  // Handle pairing requests interactively
  await for (final request in server.onPairingRequest) {
    stdout.write(
      '\nIncoming from ${request.senderName} — Code: ${request.confirmationCode}  PIN: ${request.pin}\nAccept? [Y/n]: ',
    );
    final answer = stdin.readLineSync()?.trim().toLowerCase() ?? '';
    if (answer == 'n' || answer == 'no') {
      request.refuse();
      print('Refused.');
    } else {
      request.accept();
      print('Accepted. Waiting for transfer...');
    }
  }
}

// ── main ────────────────────────────────────────────────────────────────────

void main(List<String> argv) async {
  final parser = ArgParser()
    ..addCommand('scan')
    ..addCommand('info')
    ..addCommand('send')
    ..addCommand('receive');

  ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    _printUsage();
    exit(1);
  }

  final command = results.command?.name;
  switch (command) {
    case 'info':
      await cmdInfo();
    case 'scan':
      await cmdScan();
    case 'send':
      await cmdSend(results.command!.rest);
    case 'receive':
      await cmdReceive();
    default:
      _printUsage();
      exit(1);
  }
}

void _printUsage() {
  stderr.writeln('''
dl_shareit CLI — share files over LAN

Usage:
  dart run bin/dl_shareit_cli.dart <command> [args]

Commands:
  scan                       Discover peers on the LAN
  info                       Show this device's identity and paths
  send <peer> <file...>      Send files to a peer (by name, short-id, or host:port/<cert-sha256>)
  receive                    Start receive server and accept incoming transfers
''');
}
