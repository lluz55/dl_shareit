import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import '../models/device.dart';
import '../models/transfer.dart';

typedef ProgressCallback = void Function(TransferProgress progress);

class TransferClient {
  static const chunkSize = 4 * 1024 * 1024;

  Future<void> send({
    required Uri peerBaseUri,
    required String sessionId,
    required String pin,
    required String senderName,
    List<TransferFile> files = const [],
    String? text,
    ProgressCallback? onProgress,
  }) async {
    log('[TransferClient] Starting send to $peerBaseUri (Session: $sessionId)');
    try {
      await _checkHealth(peerBaseUri);
      final token = await _pair(peerBaseUri, sessionId, pin, senderName);
      if (text != null && text.isNotEmpty) {
        await _postText(peerBaseUri, sessionId, text, senderName, token);
      }
      if (files.isNotEmpty) {
        await _upload(peerBaseUri, sessionId, files, token, onProgress);
      }
      log(
        '[TransferClient] Send completed successfully for Session: $sessionId',
      );
    } catch (e, stack) {
      log('[TransferClient] Error during send: $e\n$stack');
      rethrow;
    }
  }

  Future<void> _checkHealth(Uri peerBaseUri) async {
    final uri = peerBaseUri.replace(path: '/health');
    log('[TransferClient] Checking server health at $uri');
    final client = HttpClient();
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      final response = await request
          .close()
          .timeout(const Duration(seconds: 5));
      await response.drain<void>();
      log('[TransferClient] Health check OK (HTTP ${response.statusCode})');
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Server at $uri returned HTTP ${response.statusCode}',
        );
      }
    } on TimeoutException {
      throw Exception(
        'Server at $uri did not respond within 5s — '
        'check that the receiver app is open and on the same network',
      );
    } catch (e) {
      log('[TransferClient] Health check failed: $e');
      throw Exception('Cannot reach server at $peerBaseUri: $e');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _pair(
    Uri peerBaseUri,
    String sessionId,
    String pin,
    String senderName,
  ) async {
    final wsUri = peerBaseUri.replace(
      scheme: 'ws',
      path: '/sessions/$sessionId',
    );
    log('[TransferClient] Connecting to WebSocket for pairing: $wsUri');
    WebSocket ws;
    try {
      ws = await WebSocket.connect(wsUri.toString()).timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw TimeoutException(
          'WebSocket connection to $wsUri timed out after 10s',
        ),
      );
    } on TimeoutException catch (e) {
      log('[TransferClient] WebSocket connect timed out: $e');
      throw Exception('Could not connect to receiver at $wsUri: $e');
    } catch (e) {
      log('[TransferClient] WebSocket connect failed: $e');
      throw Exception('Could not connect to receiver at $wsUri: $e');
    }
    log('[TransferClient] WebSocket connected to $wsUri');
    try {
      log('[TransferClient] Sending pairing PIN: $pin');
      ws.add(jsonEncode({'type': 'pin', 'pin': pin, 'senderName': senderName}));
      final raw = await ws.first.timeout(
        const Duration(seconds: 90),
        onTimeout: () => throw TimeoutException(
          'No pairing response after 90s — receiver did not accept/refuse',
        ),
      );
      final data = jsonDecode(raw as String) as Map<String, dynamic>;
      log('[TransferClient] Received pairing response: ${data['type']}');
      if (data['type'] != 'accept') {
        throw Exception('Transfer refused by receiver');
      }
      final token = data['token'] as String?;
      if (token == null || token.isEmpty) {
        throw Exception('Receiver accepted without a session token');
      }
      return token;
    } catch (e) {
      log('[TransferClient] Pairing failed: $e');
      rethrow;
    } finally {
      await ws.close();
    }
  }

  Future<void> _postText(
    Uri peerBaseUri,
    String sessionId,
    String text,
    String senderName,
    String token,
  ) async {
    final client = HttpClient();
    try {
      final uri = peerBaseUri.replace(path: '/sessions/$sessionId/text');
      log('[TransferClient] Posting text to $uri (${text.length} chars)');
      final request = await client.postUrl(uri);
      request.headers.set(LocalShareServerHeaders.sessionToken, token);
      request.headers.set('x-sender-name', senderName);
      request.headers.contentType = ContentType.text;
      request.write(text);
      final response = await request.close();
      log('[TransferClient] Text post HTTP response: ${response.statusCode}');
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Text send failed with HTTP ${response.statusCode}',
          uri: uri,
        );
      }
      await response.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _upload(
    Uri peerBaseUri,
    String sessionId,
    List<TransferFile> files,
    String token,
    ProgressCallback? onProgress,
  ) async {
    final totalBytes = files.fold<int>(0, (sum, file) => sum + file.size);
    var totalSent = 0;
    final client = HttpClient();

    log(
      '[TransferClient] Starting upload of ${files.length} files ($totalBytes bytes total)',
    );
    try {
      for (final file in files) {
        var offset = await _remoteOffset(
          client,
          peerBaseUri,
          sessionId,
          file,
          token,
        );
        if (offset > file.size) offset = 0;
        totalSent += offset;
        if (offset == file.size) {
          onProgress?.call(
            TransferProgress(
              fileName: file.name,
              sentBytes: file.size,
              fileBytes: file.size,
              totalSentBytes: totalSent,
              totalBytes: totalBytes,
            ),
          );
          continue;
        }
        var fileSent = offset;
        while (fileSent < file.size) {
          final endExclusive = (fileSent + chunkSize).clamp(0, file.size);
          final chunkLength = endExclusive - fileSent;
          final requestUri = peerBaseUri.replace(
            path: '/sessions/$sessionId/files',
            queryParameters: {'name': file.name, 'size': file.size.toString()},
          );
          log(
            '[TransferClient] Uploading file: ${file.name} (${file.size} bytes) to $requestUri',
          );
          final request = await client.postUrl(requestUri);
          request.contentLength = chunkLength;
          request.headers.set(LocalShareServerHeaders.sessionToken, token);
          request.headers.set(
            LocalShareServerHeaders.totalBytes,
            totalBytes.toString(),
          );
          request.headers.set(
            LocalShareServerHeaders.totalSentBefore,
            totalSent.toString(),
          );
          request.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $fileSent-${endExclusive - 1}/${file.size}',
          );

          final previousFileSent = fileSent;
          final stream = File(file.path)
              .openRead(fileSent, endExclusive)
              .transform<List<int>>(
                StreamTransformer<List<int>, List<int>>.fromHandlers(
                  handleData: (chunk, sink) {
                    fileSent += chunk.length;
                    totalSent += chunk.length;
                    onProgress?.call(
                      TransferProgress(
                        fileName: file.name,
                        sentBytes: fileSent,
                        fileBytes: file.size,
                        totalSentBytes: totalSent,
                        totalBytes: totalBytes,
                      ),
                    );
                    sink.add(chunk);
                  },
                ),
              );
          await request.addStream(stream);
          final response = await request.close();
          log(
            '[TransferClient] Upload HTTP response for ${file.name}: ${response.statusCode}',
          );
          if (response.statusCode < 200 || response.statusCode >= 300) {
            fileSent = previousFileSent;
            throw HttpException(
              'Upload failed with HTTP ${response.statusCode}',
              uri: requestUri,
            );
          }
          await response.drain<void>();
        }
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _remoteOffset(
    HttpClient client,
    Uri peerBaseUri,
    String sessionId,
    TransferFile file,
    String token,
  ) async {
    final uri = peerBaseUri.replace(
      path: '/sessions/$sessionId/files',
      queryParameters: {'name': file.name, 'size': file.size.toString()},
    );
    try {
      final request = await client.headUrl(uri);
      request.headers.set(LocalShareServerHeaders.sessionToken, token);
      final response = await request.close();
      final value = response.headers.value('x-received-bytes');
      await response.drain<void>();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return int.tryParse(value ?? '') ?? 0;
      }
    } catch (_) {
      return 0;
    }
    return 0;
  }

  Future<void> announce({
    required Uri peerBaseUri,
    required DeviceIdentity localIdentity,
    String? localHost,
    bool? selected,
  }) async {
    final client = HttpClient();
    try {
      final uri = peerBaseUri.replace(path: '/peers');
      log('[TransferClient] Announcing local identity to $uri (selected: $selected)');
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      final payload = localIdentity.toJson();
      if (localHost != null) {
        payload['host'] = localHost;
      }
      if (selected != null) {
        payload['selected'] = selected;
      }
      request.write(jsonEncode(payload));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>();
    } catch (e) {
      log('[TransferClient] Announcement failed: $e');
    } finally {
      client.close(force: true);
    }
  }
}

class LocalShareServerHeaders {
  const LocalShareServerHeaders._();

  static const sessionToken = 'x-session-token';
  static const totalBytes = 'x-total-bytes';
  static const totalSentBefore = 'x-total-sent-before';
}
