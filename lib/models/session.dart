import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'device.dart';
import '../services/device_certificate.dart';
import 'transfer.dart';

enum SessionState {
  discovered,
  pairingRequested,
  paired,
  transferring,
  completed,
  refused,
  error,
  canceled,
}

class PairingSession {
  PairingSession({
    required this.id,
    required this.local,
    required this.remote,
    required this.pin,
    required this.state,
    this.errorMessage,
    this.files,
    this.text,
  });

  factory PairingSession.start({
    required DeviceIdentity local,
    required DeviceIdentity remote,
    List<TransferFile>? files,
    String? text,
  }) {
    final id = const Uuid().v4();
    return PairingSession(
      id: id,
      local: local,
      remote: remote,
      pin: PairingProtocol.pinFor(
        sessionId: id,
        localId: local.id,
        remoteId: remote.id,
      ),
      state: SessionState.pairingRequested,
      files: files,
      text: text,
    );
  }

  factory PairingSession.fromJson(Map<String, Object?> json) {
    final filesJson = json['files'] as List<Object?>?;
    return PairingSession(
      id: json['id'] as String,
      local: DeviceIdentity.fromJson(
        Map<String, Object?>.from(json['local'] as Map),
      ),
      remote: DeviceIdentity.fromJson(
        Map<String, Object?>.from(json['remote'] as Map),
      ),
      pin: json['pin'] as String,
      state: SessionState.values.firstWhere(
        (state) => state.name == json['state'],
        orElse: () => SessionState.error,
      ),
      errorMessage: json['errorMessage'] as String?,
      files: filesJson
          ?.map(
            (file) =>
                TransferFile.fromJson(Map<String, Object?>.from(file as Map)),
          )
          .toList(),
      text: json['text'] as String?,
    );
  }

  final String id;
  final DeviceIdentity local;
  final DeviceIdentity remote;
  final String pin;
  final SessionState state;
  final String? errorMessage;
  final List<TransferFile>? files;
  final String? text;

  /// Confirmation code shown on both devices (null if a fingerprint is
  /// unknown, e.g. a restored legacy session).
  String? get confirmationCode {
    final a = local.fingerprint;
    final b = remote.fingerprint;
    if (a == null || b == null) return null;
    return DeviceCertificate.confirmationCode(a, b);
  }

  PairingSession transition(SessionState next, {String? message}) {
    if (!_allowedTransitions[state]!.contains(next)) {
      throw StateError('Invalid session transition: $state -> $next');
    }
    return copyWith(state: next, errorMessage: message);
  }

  PairingSession copyWith({
    SessionState? state,
    String? errorMessage,
    List<TransferFile>? files,
    String? text,
  }) {
    return PairingSession(
      id: id,
      local: local,
      remote: remote,
      pin: pin,
      state: state ?? this.state,
      errorMessage: errorMessage ?? this.errorMessage,
      files: files ?? this.files,
      text: text ?? this.text,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'local': local.toJson(),
    'remote': remote.toJson(),
    'pin': pin,
    'state': state.name,
    'errorMessage': errorMessage,
    'files': files?.map((f) => f.toJson()).toList(),
    'text': text,
  };
}

class PairingProtocol {
  static String pinFor({
    required String sessionId,
    required String localId,
    required String remoteId,
  }) {
    final ids = [localId, remoteId]..sort();
    final digest = sha256.convert(utf8.encode('$sessionId:${ids.join(':')}'));
    final value = digest.bytes
        .take(4)
        .fold<int>(0, (acc, byte) => (acc << 8) + byte);
    return (value % 1000000).toString().padLeft(6, '0');
  }

  static String randomPin([Random? random]) {
    final source = random ?? Random.secure();
    return source.nextInt(1000000).toString().padLeft(6, '0');
  }
}

const _allowedTransitions = <SessionState, Set<SessionState>>{
  SessionState.discovered: {SessionState.pairingRequested, SessionState.error},
  SessionState.pairingRequested: {
    SessionState.paired,
    SessionState.refused,
    SessionState.canceled,
    SessionState.error,
  },
  SessionState.paired: {
    SessionState.transferring,
    SessionState.canceled,
    SessionState.error,
  },
  SessionState.transferring: {
    SessionState.completed,
    SessionState.canceled,
    SessionState.error,
  },
  SessionState.completed: {},
  SessionState.refused: {},
  SessionState.error: {},
  SessionState.canceled: {},
};
