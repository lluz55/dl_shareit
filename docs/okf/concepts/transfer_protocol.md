---
type: Concept
title: "Transfer protocol"
description: "Pairing over WebSocket, session tokens, and resumable HTTP file/text upload."
tags: [http, websocket, protocol]
related: [discovery]
timestamp: 2026-07-04T00:00:00Z
---

## What It Is

`LocalShareServer` (receiver) and `TransferClient` (sender) speak a small custom
protocol over one `HttpServer`: pairing happens on a WebSocket, then the accepted
session's file/text uploads happen over plain HTTP POST, authorized by a per-session
token header.

## Fontes de código

- `lib/services/local_share_server.dart` — server-side routes and session state
- `lib/services/transfer_client.dart` — client-side sender
- `lib/models/session.dart`, `lib/models/transfer.dart` — session/progress models

## Modelo de dados / Endpoints

| Route | Method | Purpose |
|---|---|---|
| `/health` | GET | liveness check |
| `/identity` | GET | this device's `DeviceIdentity` + live port |
| `/peers` | POST | peer announces itself / reports selection state |
| `/sessions/{id}` | WS upgrade | pairing handshake |
| `/sessions/{id}/files` | POST | upload a file (resumable) |
| `/sessions/{id}/files` | GET/HEAD | query received-bytes / completeness (`/status`-style, same path) |
| `/sessions/{id}/text` | POST | send a text message |

Headers: `x-session-token` (auth), `x-total-bytes`, `x-total-sent-before` (aggregate
progress across a multi-file session), `Content-Range: bytes start-end/total` (resume
offset).

## Ordem de processamento (pairing → transfer)

1. Sender opens a WebSocket to `/sessions/{sessionId}`.
2. Sender sends `{"type": "pin", "pin": "...", "senderName": "..."}`.
3. Server surfaces an `IncomingPairingRequest` via `onPairingRequest`; a human accepts
   or refuses (`request.accept()`/`refuse()`).
4. On accept, server generates a random 32-byte session token
   (`base64Url`, no padding) and sends `{"type": "accept", "token": "..."}`; on refuse,
   sends `{"type": "refuse"}` and never stores a token for that session.
5. All subsequent `files`/`text` POSTs for that session must carry
   `x-session-token: <token>` — checked by `_isAuthorized`, else `401`.
6. File upload: server compares the `Content-Range` start offset against the existing
   `.part` file's length; **mismatch → `409 Conflict`** with the expected offset (this
   is how resume is negotiated — the client is expected to retry with the corrected
   offset). Matching offset appends to (or creates) the `.part` file.
7. When received bytes reach the declared file size, `.part` is atomically renamed to
   the final filename (existing target deleted first).

## Erros comuns de agente

- Treating `/sessions/{id}/files` GET/HEAD as a different endpoint from the POST
  upload — it's the same path, disambiguated by HTTP method, used for resume-offset
  polling before/after a transfer.
- Skipping the `409` resume-offset contract when adding new upload paths — the offset
  check (`rangeStart != existingPartBytes`) is what makes resume safe against
  double-writes or gaps; don't just append blindly.
- Adding a new session action without adding it to the `_isAuthorized` gate in
  `_handleRequest` — currently only `files` and `text` require a token; a new action
  silently allowed through would be unauthenticated.
- Assuming `totalBytes`/`totalSentBytes` are computed server-side — they come from
  client-supplied headers (`x-total-bytes`, `x-total-sent-before`) for aggregate
  multi-file progress; the server only tracks per-file `bytes`.
- Forgetting `WebSocketTransformer.isUpgradeRequest(request)` check before upgrading —
  the same path shape (`/sessions/{id}`) could otherwise conflict with a future
  non-WS route under `sessions/`.

## References

- [[discovery]]
- `docs/tasks/04-file-transfer.md`, `docs/tasks/10-transfer-resume.md`,
  `docs/tasks/03-pairing-session.md`
