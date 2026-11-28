import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:multicast_dns/multicast_dns.dart';

import '../models/device.dart';
import 'device_certificate.dart';

Future<NetworkInterface?> _findPhysicalInterface() async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );

    final virtualPattern = RegExp(
      r'^(docker|vbox|virbr|br-|tun|tap|wg|veth|tailscale|lo|dummy|sdwan|vpn|ppp|ham|zerotier|zt|vmnet|vnic|vboxnet|anyconnect|utun|cni|flannel|kube|rmnet|ccmni|p2p|wlan-p2p)',
      caseSensitive: false,
    );

    final physicalPattern = RegExp(
      r'^(wlan|wlp|wls|wl|eth|en|eno|ens|enp|ap|softap|ethernet|wi-fi)',
      caseSensitive: false,
    );

    // 1. Try to find a physical interface (matching physicalPattern and not matching virtualPattern)
    for (final interface in interfaces) {
      if (virtualPattern.hasMatch(interface.name)) {
        continue;
      }
      if (physicalPattern.hasMatch(interface.name)) {
        if (interface.addresses.any((addr) => !addr.isLoopback)) {
          return interface;
        }
      }
    }

    // 2. Try to find any real interface (not matching the virtual pattern)
    for (final interface in interfaces) {
      if (virtualPattern.hasMatch(interface.name)) {
        continue;
      }
      if (interface.addresses.any((addr) => !addr.isLoopback)) {
        return interface;
      }
    }

    // 3. Fallback: try any non-loopback interface
    for (final interface in interfaces) {
      if (interface.addresses.any((addr) => !addr.isLoopback)) {
        return interface;
      }
    }
  } catch (_) {}
  return null;
}

class DiscoveryService {
  DiscoveryService({
    MDnsClient? client,
    Future<void> Function()? acquireMulticastLock,
    Future<void> Function()? releaseMulticastLock,
  }) : _client = client,
       _acquireMulticastLock = acquireMulticastLock,
       _releaseMulticastLock = releaseMulticastLock;

  final MDnsClient? _client;
  final Future<void> Function()? _acquireMulticastLock;
  final Future<void> Function()? _releaseMulticastLock;
  final _peers = <String, DiscoveredPeer>{};

  Stream<List<DiscoveredPeer>> scan({
    Duration timeout = const Duration(seconds: 4),
  }) async* {
    if (Platform.isAndroid) {
      await _acquireMulticastLock?.call();
    }
    final client = _client ?? MDnsClient();
    try {
      final interface = await _findPhysicalInterface();
      await client.start(
        interfacesFactory: (InternetAddressType type) async {
          if (interface != null) {
            try {
              final list = await NetworkInterface.list(
                includeLinkLocal: false,
                type: type,
              );
              final matches = list
                  .where((i) => i.name == interface.name)
                  .toList();
              if (matches.isNotEmpty) {
                return matches;
              }
            } catch (_) {}
            return [interface];
          }
          return NetworkInterface.list(includeLinkLocal: false, type: type);
        },
      );
      final ptrRecords = client.lookup<PtrResourceRecord>(
        ResourceRecordQuery.serverPointer(shareServiceType),
      );

      await for (final ptr in ptrRecords.timeout(
        timeout,
        onTimeout: (sink) => sink.close(),
      )) {
        await _resolve(ptr.domainName, client);
        yield peers;
      }
    } finally {
      client.stop();
      if (Platform.isAndroid) {
        await _releaseMulticastLock?.call();
      }
    }
  }

  List<DiscoveredPeer> get peers {
    final values = _peers.values.toList()
      ..sort((a, b) => a.identity.name.compareTo(b.identity.name));
    return values;
  }

  Future<void> _resolve(String domainName, MDnsClient client) async {
    String? host;
    int? port;
    final txt = <String, String>{};

    await for (final srv
        in client
            .lookup<SrvResourceRecord>(ResourceRecordQuery.service(domainName))
            .timeout(
              const Duration(seconds: 1),
              onTimeout: (sink) => sink.close(),
            )) {
      port = srv.port;
      await for (final ip
          in client
              .lookup<IPAddressResourceRecord>(
                ResourceRecordQuery.addressIPv4(srv.target),
              )
              .timeout(
                const Duration(seconds: 1),
                onTimeout: (sink) => sink.close(),
              )) {
        host = ip.address.address;
      }
    }

    await for (final record
        in client
            .lookup<TxtResourceRecord>(ResourceRecordQuery.text(domainName))
            .timeout(
              const Duration(seconds: 1),
              onTimeout: (sink) => sink.close(),
            )) {
      for (final entry in record.text.split('\n')) {
        final index = entry.indexOf('=');
        if (index > 0) {
          txt[entry.substring(0, index)] = entry.substring(index + 1);
        }
      }
    }

    final id = txt['id'];
    final name = txt['name'];
    final fingerprint = txt['fp'];
    // Peers without a valid certificate fingerprint (protocol < 2) cannot be
    // reached over pinned TLS and are ignored.
    if (id == null ||
        name == null ||
        host == null ||
        port == null ||
        txt['protocol'] != protocolVersion ||
        !DeviceCertificate.isValidFingerprint(fingerprint)) {
      return;
    }

    _peers[id] = DiscoveredPeer(
      identity: DeviceIdentity(
        id: id,
        name: name,
        port: port,
        fingerprint: fingerprint,
      ),
      host: host,
      lastSeen: DateTime.now(),
    );
  }

  void stop() {
    _client?.stop();
  }
}

class MdnsAdvertisement {
  MdnsAdvertisement(
    this.identity, {
    Future<void> Function()? acquireMulticastLock,
    Future<void> Function()? releaseMulticastLock,
  }) : _acquireMulticastLock = acquireMulticastLock,
       _releaseMulticastLock = releaseMulticastLock;

  final DeviceIdentity identity;
  final Future<void> Function()? _acquireMulticastLock;
  final Future<void> Function()? _releaseMulticastLock;
  RawDatagramSocket? _socket;
  Timer? _announcementTimer;
  InternetAddress? _address;
  String? _hostName;
  static final _mdnsAddress = InternetAddress('224.0.0.251');
  static const _mdnsPort = 5353;
  static const _ttl = 120;

  Future<void> start() async {
    if (!Platform.isLinux && !Platform.isAndroid) {
      throw UnsupportedError(
        'mDNS advertisement is only planned for Android/Linux',
      );
    }
    if (identity.port == 0) {
      throw StateError(
        'Cannot advertise a service before the HTTP port is known.',
      );
    }

    if (Platform.isAndroid) {
      await _acquireMulticastLock?.call();
    }

    final interface = await _findPhysicalInterface();
    _address =
        interface?.addresses.firstWhere((addr) => !addr.isLoopback) ??
        InternetAddress.loopbackIPv4;
    _hostName = _dnsLabel('${identity.name}-${identity.shortId}');
    _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      _mdnsPort,
      reuseAddress: true,
      reusePort: true,
      ttl: 255,
    );
    _socket!
      ..broadcastEnabled = true
      ..multicastLoopback = true
      ..joinMulticast(_mdnsAddress, interface)
      ..listen(_handleSocketEvent);

    _sendAnnouncement();
    _announcementTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _sendAnnouncement(),
    );
  }

  Future<void> stop() async {
    _announcementTimer?.cancel();
    _announcementTimer = null;
    _socket?.close();
    _socket = null;
    if (Platform.isAndroid) {
      await _releaseMulticastLock?.call();
    }
  }

  void _handleSocketEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) {
      return;
    }
    final datagram = _socket?.receive();
    if (datagram == null || !_shouldAnswer(datagram.data)) {
      return;
    }
    _sendAnnouncement();
  }

  bool _shouldAnswer(Uint8List packet) {
    final questions = _MdnsQuestion.decode(packet);
    if (questions.isEmpty) {
      return false;
    }
    final instanceName = _instanceName;
    final hostName = _qualifiedHostName;
    return questions.any((question) {
      if (question.type == _DnsType.ptr && question.name == shareServiceType) {
        return true;
      }
      if ((question.type == _DnsType.srv || question.type == _DnsType.txt) &&
          question.name == instanceName) {
        return true;
      }
      return question.type == _DnsType.a && question.name == hostName;
    });
  }

  void _sendAnnouncement() {
    final socket = _socket;
    final address = _address;
    if (socket == null || address == null) {
      return;
    }
    final packet = _MdnsResponseBuilder()
      ..ptr(shareServiceType, _instanceName, ttl: _ttl)
      ..srv(_instanceName, _qualifiedHostName, identity.port, ttl: _ttl)
      ..txt(_instanceName, [
        'id=${identity.id}',
        'name=${identity.name}',
        'protocol=$protocolVersion',
        if (identity.fingerprint != null) 'fp=${identity.fingerprint}',
      ], ttl: _ttl)
      ..a(_qualifiedHostName, address, ttl: _ttl);
    socket.send(packet.build(), _mdnsAddress, _mdnsPort);
  }

  String get _instanceName =>
      '${_dnsLabel(identity.name)}-${identity.shortId}.$shareServiceType';

  String get _qualifiedHostName =>
      '${_hostName ?? _dnsLabel(identity.name)}.local';

  String _dnsLabel(String value) {
    final label = value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    return label.isEmpty ? 'dl-shareit' : label;
  }
}

class _DnsType {
  static const a = 1;
  static const ptr = 12;
  static const txt = 16;
  static const srv = 33;
}

class _MdnsQuestion {
  _MdnsQuestion(this.name, this.type);

  final String name;
  final int type;

  static List<_MdnsQuestion> decode(Uint8List packet) {
    if (packet.length < 12) {
      return const [];
    }
    final data = ByteData.view(
      packet.buffer,
      packet.offsetInBytes,
      packet.lengthInBytes,
    );
    final questionCount = data.getUint16(4);
    var offset = 12;
    final questions = <_MdnsQuestion>[];
    try {
      for (var i = 0; i < questionCount; i++) {
        final name = _readName(packet, offset);
        offset = name.nextOffset;
        if (offset + 4 > packet.length) {
          return questions;
        }
        final type = data.getUint16(offset);
        offset += 4;
        questions.add(_MdnsQuestion(name.value, type));
      }
    } on RangeError {
      return questions;
    }
    return questions;
  }
}

class _MdnsResponseBuilder {
  final _records = <_DnsRecord>[];

  void ptr(String name, String domainName, {required int ttl}) {
    _records.add(_DnsRecord(name, _DnsType.ptr, ttl, _encodeName(domainName)));
  }

  void srv(String name, String target, int port, {required int ttl}) {
    final targetBytes = _encodeName(target);
    final data = BytesBuilder()
      ..add(Uint8List(4))
      ..add(_uint16(port))
      ..add(targetBytes);
    _records.add(
      _DnsRecord(name, _DnsType.srv, ttl, data.toBytes(), flushCache: true),
    );
  }

  void txt(String name, List<String> values, {required int ttl}) {
    final data = BytesBuilder();
    for (final value in values) {
      final bytes = Uint8List.fromList(utf8.encode(value));
      data
        ..addByte(bytes.length)
        ..add(bytes);
    }
    _records.add(
      _DnsRecord(name, _DnsType.txt, ttl, data.toBytes(), flushCache: true),
    );
  }

  void a(String name, InternetAddress address, {required int ttl}) {
    _records.add(
      _DnsRecord(
        name,
        _DnsType.a,
        ttl,
        Uint8List.fromList(address.rawAddress),
        flushCache: true,
      ),
    );
  }

  Uint8List build() {
    final data = BytesBuilder();
    data
      ..add(_uint16(0))
      ..add(_uint16(0x8400))
      ..add(_uint16(0))
      ..add(_uint16(_records.length))
      ..add(_uint16(0))
      ..add(_uint16(0));
    for (final record in _records) {
      data
        ..add(_encodeName(record.name))
        ..add(_uint16(record.type))
        ..add(_uint16(record.flushCache ? 0x8001 : 1))
        ..add(_uint32(record.ttl))
        ..add(_uint16(record.data.length))
        ..add(record.data);
    }
    return data.toBytes();
  }
}

class _DnsRecord {
  _DnsRecord(
    this.name,
    this.type,
    this.ttl,
    this.data, {
    this.flushCache = false,
  });

  final String name;
  final int type;
  final int ttl;
  final Uint8List data;
  final bool flushCache;
}

class _DnsName {
  _DnsName(this.value, this.nextOffset);

  final String value;
  final int nextOffset;
}

_DnsName _readName(Uint8List packet, int offset) {
  final labels = <String>[];
  var nextOffset = offset;
  while (offset < packet.length) {
    final length = packet[offset++];
    if (length == 0) {
      nextOffset = offset;
      break;
    }
    if ((length & 0xc0) == 0xc0) {
      nextOffset = offset + 1;
      break;
    }
    labels.add(String.fromCharCodes(packet.sublist(offset, offset + length)));
    offset += length;
    nextOffset = offset;
  }
  return _DnsName(labels.join('.'), nextOffset);
}

Uint8List _encodeName(String name) {
  final builder = BytesBuilder();
  for (final label in name.split('.').where((part) => part.isNotEmpty)) {
    final bytes = Uint8List.fromList(utf8.encode(label));
    builder
      ..addByte(bytes.length)
      ..add(bytes);
  }
  builder.addByte(0);
  return builder.toBytes();
}

Uint8List _uint16(int value) {
  final data = Uint8List(2);
  ByteData.view(data.buffer).setUint16(0, value);
  return data;
}

Uint8List _uint32(int value) {
  final data = Uint8List(4);
  ByteData.view(data.buffer).setUint32(0, value);
  return data;
}
