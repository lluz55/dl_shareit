import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/transfer.dart';
import 'device_certificate.dart';

class IncomingPairingRequest {
  IncomingPairingRequest({
    required this.sessionId,
    required this.pin,
    required this.senderName,
    required this.confirmationCode,
  });

  final String sessionId;
  final String pin;
  final String senderName;

  /// Short code derived from both certificate fingerprints. The sender shows
  /// the same value; the user must only accept if both match.
  final String confirmationCode;
  final _completer = Completer<bool>();

  void accept() {
    if (!_completer.isCompleted) _completer.complete(true);
  }

  void refuse() {
    if (!_completer.isCompleted) _completer.complete(false);
  }

  Future<bool> get decision => _completer.future;
}

class LocalShareServer {
  LocalShareServer({
    required this.identity,
    required this.receiveDirectory,
    required this.certificate,
    this.maxUploadBytes = defaultMaxUploadBytes,
  });

  static const sessionTokenHeader = 'x-session-token';
  static const totalBytesHeader = 'x-total-bytes';
  static const totalSentBeforeHeader = 'x-total-sent-before';

  static const defaultMaxUploadBytes = 4 * 1024 * 1024 * 1024;
  static const maxPendingPairings = 3;
  static const maxKnownPeers = 256;
  static const maxSenderNameLength = 64;
  static const maxTextBytes = 1024 * 1024;
  static const maxPairingAttemptsPerWindow = 5;
  static const pairingWindow = Duration(minutes: 1);
  static final _sessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
  static final _unsafeNameChars = RegExp(
    r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]',
  );

  /// Maximum accepted size for a single uploaded file.
  final int maxUploadBytes;

  /// TLS identity served by this device (self-signed, pinned by peers).
  final DeviceCertificate certificate;

  DeviceIdentity identity;
  final Directory receiveDirectory;
  HttpServer? _server;
  final _sessionSockets = <String, WebSocket>{};
  final _sessionTokens = <String, String>{};
  final _knownPeerIds = <String>{};
  final _pairingAttempts = <String, List<DateTime>>{};
  var _pendingPairings = 0;
  final _pairingController =
      StreamController<IncomingPairingRequest>.broadcast();
  final _textController = StreamController<ReceivedText>.broadcast();
  final _progressController = StreamController<TransferProgress>.broadcast();
  final _peerController = StreamController<DiscoveredPeer>.broadcast();

  Stream<IncomingPairingRequest> get onPairingRequest =>
      _pairingController.stream;

  Stream<ReceivedText> get onReceivedText => _textController.stream;

  Stream<TransferProgress> get onProgress => _progressController.stream;

  Stream<DiscoveredPeer> get onPeerAnnounced => _peerController.stream;

  int get port => _server?.port ?? identity.port;

  static bool isValidSessionId(String id) => _sessionIdPattern.hasMatch(id);

  /// Strips control/bidi characters and truncates a peer-supplied name.
  static String sanitizeName(String? raw, {String fallback = 'Unknown'}) {
    final cleaned = (raw ?? '').replaceAll(_unsafeNameChars, '').trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned.length > maxSenderNameLength
        ? cleaned.substring(0, maxSenderNameLength)
        : cleaned;
  }

  /// Constant-time string comparison (time independent of match position).
  static bool constantTimeEquals(String a, String b) {
    final x = utf8.encode(a);
    final y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < x.length; i++) {
      diff |= x[i] ^ (i < y.length ? y[i] : 0);
    }
    return diff == 0;
  }

  Future<int> start({int preferredPort = 0}) async {
    await receiveDirectory.create(recursive: true);
    _server = await HttpServer.bindSecure(
      InternetAddress.anyIPv4,
      preferredPort,
      certificate.serverContext(),
    );
    _server!.listen(_handleRequest);
    return _server!.port;
  }

  Future<void> stop() async {
    for (final socket in _sessionSockets.values) {
      await socket.close();
    }
    _sessionSockets.clear();
    _sessionTokens.clear();
    _knownPeerIds.clear();
    _pairingAttempts.clear();
    await _server?.close(force: true);
    _server = null;
    await _pairingController.close();
    await _textController.close();
    await _progressController.close();
    await _peerController.close();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method == 'GET' && request.uri.path == '/health') {
        return _json(request, {'ok': true});
      }
      if (request.method == 'GET' && request.uri.path == '/identity') {
        return _json(
          request,
          (identity.toJson()
            ..['port'] = port
            ..['fp'] = certificate.fingerprint),
        );
      }
      if (request.method == 'POST' && request.uri.path == '/peers') {
        final body = await utf8.decodeStream(
          request.timeout(const Duration(seconds: 5)),
        );
        if (body.length > 4096) return _fail(request, HttpStatus.badRequest);
        final data = jsonDecode(body) as Map<String, dynamic>;
        final id = data['id'];
        final rawName = data['name'];
        final peerPort = data['port'];
        final peerFp = data['fp'];
        if (id is! String ||
            id.isEmpty ||
            id.length > 128 ||
            rawName is! String ||
            peerPort is! int ||
            peerPort < 1 ||
            peerPort > 65535 ||
            !DeviceCertificate.isValidFingerprint(
              peerFp is String ? peerFp : null,
            )) {
          return _fail(request, HttpStatus.badRequest);
        }
        // Never trust a body-supplied host; use the actual remote address.
        final host = request.connectionInfo?.remoteAddress.address;
        if (host == null) return _fail(request, HttpStatus.badRequest);
        if (!_knownPeerIds.contains(id) &&
            _knownPeerIds.length >= maxKnownPeers) {
          return _fail(request, HttpStatus.tooManyRequests);
        }
        _knownPeerIds.add(id);

        final peer = DiscoveredPeer(
          identity: DeviceIdentity(
            id: id,
            name: sanitizeName(rawName),
            port: peerPort,
            fingerprint: peerFp is String ? peerFp : null,
          ),
          host: host,
          lastSeen: DateTime.now(),
        );
        _peerController.add(peer);
        return _json(request, {'ok': true});
      }
      if ((request.method == 'GET' || request.method == 'HEAD') &&
          request.uri.pathSegments.length == 3 &&
          request.uri.pathSegments.first == 'sessions' &&
          request.uri.pathSegments[2] == 'files') {
        if (!isValidSessionId(request.uri.pathSegments[1])) {
          return _fail(request, HttpStatus.badRequest);
        }
        if (!_isAuthorized(request, request.uri.pathSegments[1])) {
          return _unauthorized(request);
        }
        return _fileStatus(request, request.uri.pathSegments[1]);
      }
      developer.log(
        '[LocalShareServer] Received request: ${request.method} ${request.uri.path}',
      );
      if (request.uri.pathSegments.length == 2 &&
          request.uri.pathSegments.first == 'sessions' &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final sessionId = request.uri.pathSegments[1];
        if (!isValidSessionId(sessionId)) {
          return _fail(request, HttpStatus.badRequest);
        }
        if (_sessionSockets.containsKey(sessionId)) {
          return _fail(request, HttpStatus.conflict);
        }
        if (!_allowPairingAttempt(request)) {
          return _fail(request, HttpStatus.tooManyRequests);
        }
        developer.log(
          '[LocalShareServer] Upgrading WebSocket request for Session: $sessionId',
        );
        final socket = await WebSocketTransformer.upgrade(request);
        _sessionSockets[sessionId] = socket;
        socket.listen(
          (message) => _handlePairingMessage(sessionId, socket, message),
          onDone: () {
            developer.log(
              '[LocalShareServer] WebSocket closed for Session: $sessionId',
            );
            if (identical(_sessionSockets[sessionId], socket)) {
              _sessionSockets.remove(sessionId);
            }
          },
        );
        return;
      }
      if (request.method == 'POST' &&
          request.uri.pathSegments.length == 3 &&
          request.uri.pathSegments.first == 'sessions') {
        final sessionId = request.uri.pathSegments[1];
        final action = request.uri.pathSegments[2];
        if (!isValidSessionId(sessionId)) {
          return _fail(request, HttpStatus.badRequest);
        }
        developer.log(
          '[LocalShareServer] Session action request: $action for Session: $sessionId',
        );
        if (action == 'files' || action == 'text') {
          if (!_isAuthorized(request, sessionId)) {
            return _unauthorized(request);
          }
        }
        if (action == 'files') return _receiveFile(request, sessionId);
        if (action == 'text') return _receiveText(request, sessionId);
      }
      developer.log(
        '[LocalShareServer] Route not found: ${request.method} ${request.uri.path}',
      );
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (error, stack) {
      developer.log(
        '[LocalShareServer] Error in _handleRequest: $error\n$stack',
      );
      try {
        await _fail(request, HttpStatus.internalServerError);
      } catch (_) {}
    }
  }

  bool _allowPairingAttempt(HttpRequest request) {
    final ip = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    final now = DateTime.now();
    final attempts = (_pairingAttempts[ip] ??= [])
      ..removeWhere((t) => now.difference(t) > pairingWindow);
    if (attempts.length >= maxPairingAttemptsPerWindow) return false;
    attempts.add(now);
    if (_pairingAttempts.length > 1024) {
      _pairingAttempts.removeWhere(
        (_, v) => v.every((t) => now.difference(t) > pairingWindow),
      );
    }
    return true;
  }

  Future<void> _handlePairingMessage(
    String sessionId,
    WebSocket socket,
    dynamic message,
  ) async {
    developer.log(
      '[LocalShareServer] Received WebSocket message on Session $sessionId',
    );
    var counted = false;
    try {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      if (data['type'] != 'pin') {
        developer.log(
          '[LocalShareServer] Unknown message type: ${data['type']}',
        );
        return;
      }

      final pin = data['pin'];
      if (pin is! String || pin.isEmpty || pin.length > 16) {
        socket.add(jsonEncode({'type': 'refuse'}));
        return;
      }
      if (_pendingPairings >= maxPendingPairings) {
        socket.add(jsonEncode({'type': 'refuse'}));
        return;
      }
      _pendingPairings++;
      counted = true;
      final clientFp = data['clientFp'];
      if (clientFp is! String ||
          !DeviceCertificate.isValidFingerprint(clientFp)) {
        socket.add(jsonEncode({'type': 'refuse'}));
        return;
      }
      final senderName = sanitizeName(data['senderName'] as String?);
      // Never log the PIN.
      developer.log('[LocalShareServer] Pairing request from "$senderName"');

      final request = IncomingPairingRequest(
        sessionId: sessionId,
        pin: pin,
        senderName: senderName,
        confirmationCode: DeviceCertificate.confirmationCode(
          certificate.fingerprint,
          clientFp,
        ),
      );
      _pairingController.add(request);

      final accepted = await request.decision;
      developer.log('[LocalShareServer] Pairing decision: $accepted');
      if (accepted) {
        final token = _newSessionToken();
        _sessionTokens[sessionId] = token;
        socket.add(jsonEncode({'type': 'accept', 'token': token}));
      } else {
        _sessionTokens.remove(sessionId);
        socket.add(jsonEncode({'type': 'refuse'}));
      }
    } catch (e) {
      developer.log('[LocalShareServer] Pairing error: ${e.runtimeType}');
      socket.add(jsonEncode({'type': 'refuse'}));
    } finally {
      if (counted) _pendingPairings--;
    }
  }

  /// Resolves the destination for [fileName] inside the session directory, or
  /// null if the session id or resulting path would escape [receiveDirectory].
  File? _safeTarget(String sessionId, String fileName) {
    if (!isValidSessionId(sessionId)) return null;
    final base = p.basename(fileName);
    if (base.isEmpty || base == '.' || base == '..') return null;
    final root = p.canonicalize(receiveDirectory.absolute.path);
    final sessionPath = p.canonicalize(p.join(root, sessionId));
    final targetPath = p.canonicalize(p.join(sessionPath, base));
    if (!p.isWithin(root, sessionPath) ||
        !p.isWithin(sessionPath, targetPath)) {
      return null;
    }
    return File(targetPath);
  }

  Future<void> _receiveFile(HttpRequest request, String sessionId) async {
    final fileName = request.uri.queryParameters['name'];
    final sizeStr = request.uri.queryParameters['size'];
    developer.log(
      '[LocalShareServer] Incoming file upload: name="$fileName", size="$sizeStr"',
    );
    if (fileName == null || fileName.trim().isEmpty) {
      developer.log(
        '[LocalShareServer] File upload rejected: missing file name',
      );
      return _fail(request, HttpStatus.badRequest);
    }
    final fileSize =
        int.tryParse(sizeStr ?? '') ?? request.headers.contentLength;
    if (fileSize < 0 || fileSize > maxUploadBytes) {
      return _fail(request, HttpStatus.requestEntityTooLarge);
    }
    final contentRange = request.headers.value(HttpHeaders.contentRangeHeader);
    final rangeStart = _contentRangeStart(contentRange) ?? 0;
    final totalBytes =
        int.tryParse(request.headers.value(totalBytesHeader) ?? '') ?? fileSize;
    final totalSentBefore =
        int.tryParse(request.headers.value(totalSentBeforeHeader) ?? '') ??
        rangeStart;

    final target = _safeTarget(sessionId, fileName);
    if (target == null) return _fail(request, HttpStatus.badRequest);
    await target.parent.create(recursive: true);
    final part = File('${target.path}.part');
    final existingPartBytes = await part.exists() ? await part.length() : 0;
    if (rangeStart != existingPartBytes) {
      request.response.statusCode = HttpStatus.conflict;
      return _json(request, {
        'error': 'resume offset mismatch',
        'expectedOffset': existingPartBytes,
        'receivedOffset': rangeStart,
      });
    }
    developer.log(
      '[LocalShareServer] Writing file to absolute path: ${part.absolute.path}',
    );

    final sink = part.openWrite(
      mode: rangeStart == 0 ? FileMode.write : FileMode.append,
    );
    var bytes = rangeStart;
    var totalSent = totalSentBefore;

    _progressController.add(
      TransferProgress(
        fileName: fileName,
        sentBytes: rangeStart,
        fileBytes: fileSize,
        totalSentBytes: totalSent,
        totalBytes: totalBytes,
        sessionId: sessionId,
      ),
    );

    try {
      await for (final chunk in request) {
        bytes += chunk.length;
        if (bytes > maxUploadBytes) {
          await sink.close();
          if (await part.exists()) await part.delete();
          return _fail(request, HttpStatus.requestEntityTooLarge);
        }
        totalSent += chunk.length;
        sink.add(chunk);
        _progressController.add(
          TransferProgress(
            fileName: fileName,
            sentBytes: bytes,
            fileBytes: fileSize,
            totalSentBytes: totalSent,
            totalBytes: totalBytes,
            sessionId: sessionId,
          ),
        );
      }
      await sink.close();
      if (bytes >= fileSize) {
        if (await target.exists()) await target.delete();
        await part.rename(target.path);
      }
      developer.log(
        '[LocalShareServer] File successfully written! Total bytes: $bytes. Path: ${target.absolute.path}',
      );
      await _json(request, {
        'ok': true,
        'bytes': bytes,
        'complete': bytes >= fileSize,
        'path': target.path,
      });
    } catch (e) {
      developer.log(
        '[LocalShareServer] Error while writing file: ${e.runtimeType}',
      );
      await sink.close();
      rethrow;
    }
  }

  Future<void> _fileStatus(HttpRequest request, String sessionId) async {
    final fileName = request.uri.queryParameters['name'];
    if (fileName == null || fileName.trim().isEmpty) {
      return _fail(request, HttpStatus.badRequest);
    }

    final target = _safeTarget(sessionId, fileName);
    if (target == null) return _fail(request, HttpStatus.badRequest);
    final part = File('${target.path}.part');
    final complete = await target.exists();
    final receivedBytes = complete
        ? await target.length()
        : (await part.exists() ? await part.length() : 0);

    request.response.headers.set('x-received-bytes', receivedBytes);
    request.response.headers.set('x-complete', complete);
    if (request.method == 'HEAD') {
      await request.response.close();
      return;
    }
    await _json(request, {
      'ok': true,
      'receivedBytes': receivedBytes,
      'complete': complete,
    });
  }

  int? _contentRangeStart(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^bytes\s+(\d+)-\d+/\d+$').firstMatch(value);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<void> _receiveText(HttpRequest request, String sessionId) async {
    final senderName = sanitizeName(request.headers.value('x-sender-name'));
    developer.log('[LocalShareServer] Incoming text upload from "$senderName"');
    if (request.headers.contentLength > maxTextBytes) {
      return _fail(request, HttpStatus.requestEntityTooLarge);
    }
    final bodyBytes = <int>[];
    await for (final chunk in request) {
      bodyBytes.addAll(chunk);
      if (bodyBytes.length > maxTextBytes) {
        return _fail(request, HttpStatus.requestEntityTooLarge);
      }
    }
    final body = utf8.decode(bodyBytes, allowMalformed: true);
    developer.log(
      '[LocalShareServer] Text body received (${body.length} chars)',
    );
    _textController.add(
      ReceivedText(sessionId: sessionId, senderName: senderName, text: body),
    );
    await _json(request, {'ok': true});
  }

  bool _isAuthorized(HttpRequest request, String sessionId) {
    final expected = _sessionTokens[sessionId];
    if (expected == null) return false;
    final provided = request.headers.value(sessionTokenHeader);
    if (provided == null) return false;
    return constantTimeEquals(provided, expected);
  }

  Future<void> _unauthorized(HttpRequest request) async {
    request.response.statusCode = HttpStatus.unauthorized;
    await _json(request, {'error': 'invalid session token'});
  }

  Future<void> _fail(HttpRequest request, int status) async {
    request.response.statusCode = status;
    await _json(request, {'error': 'request failed'});
  }

  String _newSessionToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<void> _json(HttpRequest request, Map<String, Object?> payload) async {
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(payload));
    await request.response.close();
  }
}
