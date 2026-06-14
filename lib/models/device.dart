import 'package:uuid/uuid.dart';

const shareServiceType = '_dl-shareit._tcp.local';
const protocolVersion = '1';

class DeviceIdentity {
  DeviceIdentity({
    required this.id,
    required this.name,
    required this.port,
  });

  factory DeviceIdentity.local({required String name, required int port}) {
    return DeviceIdentity(id: const Uuid().v4(), name: name, port: port);
  }

  final String id;
  final String name;
  final int port;

  String get shortId => id.length <= 8 ? id : id.substring(0, 8);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'port': port,
        'protocol': protocolVersion,
      };

  static DeviceIdentity fromJson(Map<String, Object?> json) {
    return DeviceIdentity(
      id: json['id'] as String,
      name: json['name'] as String,
      port: json['port'] as int,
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

  Uri get baseUri => Uri(scheme: 'http', host: host, port: identity.port);

  DiscoveredPeer seenNow() {
    return DiscoveredPeer(
      identity: identity,
      host: host,
      lastSeen: DateTime.now(),
    );
  }
}
