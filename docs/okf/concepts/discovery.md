---
type: Concept
title: "Discovery"
description: "Hand-rolled mDNS peer discovery and advertisement, without a DNS-SD server dependency."
tags: [mdns, networking, discovery]
related: [transfer_protocol]
timestamp: 2026-07-04T00:00:00Z
---

## What It Is

Devices find each other via mDNS (`_dl_shareit._tcp` style service type,
`shareServiceType` constant). `DiscoveryService` is a *client* using the
`multicast_dns` package. `MdnsAdvertisement` is a hand-written mDNS *responder* — it
builds and parses raw mDNS packets itself (PTR/SRV/TXT/A records) rather than using a
library, because it needs to answer queries as a service, not just query for them.

## Fontes de código

- `lib/services/discovery_service.dart` — `DiscoveryService.scan()` (client) and
  `MdnsAdvertisement` (responder), plus `_findPhysicalInterface()`
- `lib/models/device.dart` — `DeviceIdentity`, `DiscoveredPeer`, `shareServiceType`,
  `protocolVersion`

## Ordem de processamento (scan)

1. On Android, acquire the multicast lock before starting (required by the OS to
   receive multicast traffic on Wi-Fi).
2. `_findPhysicalInterface()` picks a real network interface, preferring
   `wlan/eth/en*`-style names and explicitly excluding virtual ones
   (docker/vbox/tailscale/tun/wg/veth/etc. — see the regex lists).
3. Query PTR records for `shareServiceType`, then resolve each result's SRV (host:port)
   and TXT (`id`, `name`, `protocol`) records with a 1s timeout per lookup.
4. A peer is only added if `id`, `name`, `host`, and `port` are all present.
5. Release the multicast lock (Android) in `finally`, regardless of outcome.

## Erros comuns de agente

- Relying on the default interface list without filtering — VPNs/containers on the
  dev machine (docker0, tailscale0, wg0) will otherwise be picked over the real Wi-Fi
  interface, and discovery silently fails on the wrong subnet.
- Forgetting the Android multicast lock — mDNS packets are dropped by the Wi-Fi driver
  without it, with no exception thrown.
- `MdnsAdvertisement.start()` throws `UnsupportedError` on platforms other than
  Linux/Android by design — don't add silent fallbacks for other platforms.
- The responder answers PTR/SRV/TXT/A queries directly by parsing the incoming
  question section (`_shouldAnswer`) — it is not a general mDNS stack; extending it to
  answer other record types requires touching `_MdnsQuestion.decode` and
  `_MdnsResponseBuilder` together.

## References

- [[transfer_protocol]]
