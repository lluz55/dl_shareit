---
type: Index
title: "dl_shareit — OKF Index"
description: "Index of concepts for the dl_shareit LAN file-sharing app (Flutter + Dart CLI)."
timestamp: 2026-07-04T00:00:00Z
---

# dl_shareit Knowledge Base

`dl_shareit` shares files over the local network (Android/Linux) via mDNS discovery
and a raw HTTP+WebSocket protocol. The Flutter app and the standalone Dart CLI
(`bin/dl_shareit_cli.dart`) are two front-ends over the same `lib/services/` and
`lib/models/` code — they share config at `~/.config/dl_shareit/settings.json` and are
wire-compatible with each other.

## Concepts
| Concept | Type | Description |
|---|---|---|
| [Discovery](concepts/discovery.md) | Concept | mDNS peer discovery/advertisement, hand-rolled without a DNS-SD server |
| [Transfer protocol](concepts/transfer_protocol.md) | Concept | Pairing over WebSocket, session tokens, resumable HTTP file upload |
| [Development workflow](concepts/development_workflow.md) | Concept | Nix environment, versioning discipline, CLI vs Flutter app |

## Task → Concept Map

| I'm working on… | Read |
|---|---|
| Peer scanning, network interface selection, mDNS TTL/records | `discovery` |
| Pairing PIN flow, session tokens, resumable transfer, `/sessions/*` endpoints | `transfer_protocol` |
| Nix shell, build/test commands, version/tag alignment | `development_workflow` |

## Phase backlog

`docs/tasks/01..11-*.md` are phase specs (objective, dependencies, checklist,
acceptance criteria) written before implementation — there is no `docs/tasks/index.md`
yet aggregating their status. Before starting new work, skim the relevant phase file's
checklist; most early phases (01-05) are fully checked off, later ones
(06 go-relay, 08 QR pairing, 09 foreground service) are still open per their checklists.

## Golden Rule

The CLI and the Flutter app are **wire-compatible peers**, not just two UIs over one
binary — any protocol change in `lib/services/local_share_server.dart` or
`transfer_client.dart` must keep both front-ends interoperable, since a real use case
is CLI → Flutter and Flutter → CLI transfers.
