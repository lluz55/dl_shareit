import 'package:uuid/uuid.dart';

const shareServiceType = '_dl-shareit._tcp.local';

/// Wire protocol version. 2 = pinned TLS only (no cleartext listener).
const protocolVersion = '2';

class DeviceIdentity {
  DeviceIdentity({
    required this.id,
    required this.name,
    required this.port,
    this.fingerprint,
  });

  factory DeviceIdentity.local({
    required String name,
    required int port,
    String? fingerprint,
  }) {
    return DeviceIdentity(
      id: const Uuid().v4(),
      name: name,
      port: port,
      fingerprint: fingerprint,
    );
  }

  final String id;
  final String name;
  final int port;

  /// Lower-case hex SHA-256 of the device's TLS certificate (DER).
  final String? fingerprint;

  String get shortId => id.length <= 8 ? id : id.substring(0, 8);

  DeviceIdentity copyWith({String? name, int? port, String? fingerprint}) {
    return DeviceIdentity(
      id: id,
      name: name ?? this.name,
      port: port ?? this.port,
      fingerprint: fingerprint ?? this.fingerprint,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'port': port,
    'protocol': protocolVersion,
    if (fingerprint != null) 'fp': fingerprint,
  };

  static DeviceIdentity fromJson(Map<String, Object?> json) {
    return DeviceIdentity(
      id: json['id'] as String,
      name: json['name'] as String,
      port: json['port'] as int,
      fingerprint: json['fp'] as String?,
    );
  }
}

class DiscoveredPeer {
  DiscoveredPeer({
    required this.identity,
    required this.host,
    required this.lastSeen,
  });

  final DeviceIdentity identity;
  final String host;
  final DateTime lastSeen;

  Uri get baseUri => Uri(scheme: 'https', host: host, port: identity.port);

  DiscoveredPeer seenNow() {
    return DiscoveredPeer(
      identity: identity,
      host: host,
      lastSeen: DateTime.now(),
    );
  }
}
