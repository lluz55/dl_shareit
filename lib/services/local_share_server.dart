import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../models/device.dart';
import '../models/transfer.dart';

class SelectionEvent {
  SelectionEvent({required this.selector, required this.selected});
  final DeviceIdentity selector;
  final bool selected;
}

class IncomingPairingRequest {
  IncomingPairingRequest({
    required this.sessionId,
    required this.pin,
    required this.senderName,
  });

  final String sessionId;
  final String pin;
  final String senderName;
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
  LocalShareServer({required this.identity, required this.receiveDirectory});

  static const sessionTokenHeader = 'x-session-token';
  static const totalBytesHeader = 'x-total-bytes';
  static const totalSentBeforeHeader = 'x-total-sent-before';

  DeviceIdentity identity;
  final Directory receiveDirectory;
  HttpServer? _server;
  final _sessionSockets = <String, WebSocket>{};
  final _sessionTokens = <String, String>{};
  final _pairingController =
      StreamController<IncomingPairingRequest>.broadcast();
  final _textController = StreamController<ReceivedText>.broadcast();
  final _progressController = StreamController<TransferProgress>.broadcast();
  final _peerController = StreamController<DiscoveredPeer>.broadcast();
  final _selectionController = StreamController<SelectionEvent>.broadcast();

  Stream<IncomingPairingRequest> get onPairingRequest =>
      _pairingController.stream;

  Stream<ReceivedText> get onReceivedText => _textController.stream;

  Stream<TransferProgress> get onProgress => _progressController.stream;

  Stream<DiscoveredPeer> get onPeerAnnounced => _peerController.stream;

  Stream<SelectionEvent> get onSelectionChanged => _selectionController.stream;

  int get port => _server?.port ?? identity.port;

  Future<int> start({int preferredPort = 0}) async {
    await receiveDirectory.create(recursive: true);
    _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    _server!.listen(_handleRequest);
    return _server!.port;
  }

  Future<void> stop() async {
    for (final socket in _sessionSockets.values) {
      await socket.close();
    }
    _sessionSockets.clear();
    _sessionTokens.clear();
    await _server?.close(force: true);
    _server = null;
    await _pairingController.close();
    await _textController.close();
    await _progressController.close();
    await _peerController.close();
    await _selectionController.close();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.method == 'GET' && request.uri.path == '/health') {
        return _json(request, {'ok': true});
      }
      if (request.method == 'GET' && request.uri.path == '/identity') {
        return _json(request, identity.toJson()..['port'] = port);
      }
      if (request.method == 'POST' && request.uri.path == '/peers') {
        final body = await utf8.decodeStream(request);
        final data = jsonDecode(body) as Map<String, dynamic>;
        final id = data['id'] as String;
        final name = data['name'] as String;
        final port = data['port'] as int;
        final host =
            data['host'] as String? ??
            request.connectionInfo?.remoteAddress.address ??
            '127.0.0.1';

        final peerIdentity = DeviceIdentity(id: id, name: name, port: port);
        final peer = DiscoveredPeer(
          identity: peerIdentity,
          host: host,
          lastSeen: DateTime.now(),
        );
        _peerController.add(peer);
        final selected = data['selected'] as bool?;
        if (selected != null) {
          _selectionController.add(
            SelectionEvent(selector: peerIdentity, selected: selected),
          );
        }
        return _json(request, {'ok': true});
      }
      if ((request.method == 'GET' || request.method == 'HEAD') &&
          request.uri.pathSegments.length == 3 &&
          request.uri.pathSegments.first == 'sessions' &&
          request.uri.pathSegments[2] == 'files') {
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
        developer.log(
          '[LocalShareServer] Upgrading WebSocket request for Session: $sessionId',
        );
        final socket = await WebSocketTransformer.upgrade(request);
        developer.log(
          '[LocalShareServer] WebSocket upgraded for Session: $sessionId',
        );
        _sessionSockets[sessionId] = socket;
        socket.listen(
          (message) => _handlePairingMessage(sessionId, socket, message),
          onDone: () {
            developer.log(
              '[LocalShareServer] WebSocket closed for Session: $sessionId',
            );
            _sessionSockets.remove(sessionId);
          },
          onError: (Object error) {
            developer.log(
              '[LocalShareServer] WebSocket error on Session $sessionId: $error',
            );
            _sessionSockets.remove(sessionId);
          },
          cancelOnError: true,
        );
        return;
      }
      if (request.method == 'POST' &&
          request.uri.pathSegments.length == 3 &&
          request.uri.pathSegments.first == 'sessions') {
        final sessionId = request.uri.pathSegments[1];
        final action = request.uri.pathSegments[2];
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
      request.response.statusCode = HttpStatus.internalServerError;
      await _json(request, {'error': error.toString()});
    }
  }

  Future<void> _handlePairingMessage(
    String sessionId,
    WebSocket socket,
    dynamic message,
  ) async {
    developer.log(
      '[LocalShareServer] Received WebSocket message on Session $sessionId: $message',
    );
    try {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      if (data['type'] != 'pin') {
        developer.log(
          '[LocalShareServer] Unknown message type: ${data['type']}',
        );
        return;
      }

      final pin = data['pin'] as String;
      final senderName = data['senderName'] as String? ?? 'Unknown';
      developer.log(
        '[LocalShareServer] Pairing request: sender="$senderName", pin="$pin"',
      );

      final request = IncomingPairingRequest(
        sessionId: sessionId,
        pin: pin,
        senderName: senderName,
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
      developer.log('[LocalShareServer] Pairing error: $e');
      socket.add(jsonEncode({'type': 'refuse'}));
    }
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
      request.response.statusCode = HttpStatus.badRequest;
      return _json(request, {'error': 'missing file name'});
    }
    final fileSize =
        int.tryParse(sizeStr ?? '') ?? request.headers.contentLength;
    final contentRange = request.headers.value(HttpHeaders.contentRangeHeader);
    final rangeStart = _contentRangeStart(contentRange) ?? 0;
    final totalBytes =
        int.tryParse(request.headers.value(totalBytesHeader) ?? '') ?? fileSize;
    final totalSentBefore =
        int.tryParse(request.headers.value(totalSentBeforeHeader) ?? '') ??
        rangeStart;

    final sessionDir = Directory(p.join(receiveDirectory.path, sessionId));
    await sessionDir.create(recursive: true);
    final target = File(p.join(sessionDir.path, p.basename(fileName)));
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
      developer.log('[LocalShareServer] Error while writing file: $e');
      await sink.close();
      rethrow;
    }
  }

  Future<void> _fileStatus(HttpRequest request, String sessionId) async {
    final fileName = request.uri.queryParameters['name'];
    if (fileName == null || fileName.trim().isEmpty) {
      request.response.statusCode = HttpStatus.badRequest;
      return _json(request, {'error': 'missing file name'});
    }

    final sessionDir = Directory(p.join(receiveDirectory.path, sessionId));
    final target = File(p.join(sessionDir.path, p.basename(fileName)));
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
    final senderName = request.headers.value('x-sender-name') ?? 'Unknown';
    developer.log('[LocalShareServer] Incoming text upload from "$senderName"');
    final body = await utf8.decodeStream(request);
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
    return request.headers.value(sessionTokenHeader) == expected;
  }

  Future<void> _unauthorized(HttpRequest request) async {
    request.response.statusCode = HttpStatus.unauthorized;
    await _json(request, {'error': 'invalid session token'});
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
