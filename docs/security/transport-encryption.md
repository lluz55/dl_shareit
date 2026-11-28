# Transport encryption proposal

Status: implemented (Option A) in branch sec/tls; see CHANGELOG.md. Not yet done: persistent pin store with changed-fingerprint warning, mTLS. Priority: High.

## Problem

`LocalShareServer` speaks plain HTTP/WebSocket on the LAN. Anyone on the same
network can read files, text and the session token, and can mount an active
MITM. The 4-digit PIN is displayed to the user but is not cryptographically
bound to the channel, so it does not authenticate anything by itself.

## Options

### A. Self-signed TLS with certificate pinning at pairing

Each device generates a long-lived self-signed certificate (or per-session).
The fingerprint (SHA-256) is exchanged during pairing and pinned.

- Pros: standard stack (`SecurityContext`, `HttpServer.bindSecure`), streaming
  and resume (Content-Range) keep working unchanged, no custom crypto.
- Cons: the first contact is unauthenticated (TOFU) unless the fingerprint is
  verified out-of-band; WebSocket pairing itself happens before pinning, so the
  PIN/fingerprint exchange needs a verification step. Dart's `dart:io` needs a
  `badCertificateCallback` that checks the pinned fingerprint; certificate
  generation needs a package (e.g. `basic_utils`/`pointycastle`).

### B. PAKE (SPAKE2/OPAQUE-style) from the PIN + AEAD payload

Derive a shared key from the PIN with a PAKE, then encrypt messages and file
chunks with an AEAD (XChaCha20-Poly1305 / AES-GCM).

- Pros: the PIN authenticates the channel, so no TOFU window; resistant to
  offline guessing of a short PIN.
- Cons: custom framing for chunks and resume (per-chunk nonces, counters),
  Dart PAKE support is thin, so more crypto glue to write and audit.

## Recommendation: Option A, with PIN-bound fingerprint confirmation

TLS with pinned certificates gives the least custom crypto and keeps the
upload/resume code intact. To close the TOFU gap, bind the PIN to the
fingerprints: both sides display/compute a short authentication string
(SAS = a few digits of SHA-256(fingerprintA || fingerprintB))
and the receiver confirms it in the pairing prompt, like Bluetooth numeric
comparison.

## Steps

1. Generate an ECDSA P-256 self-signed certificate per device at first launch;
   store the key in platform secure storage (flutter_secure_storage), keep the
   SHA-256 fingerprint in the device identity / mDNS or UDP announcement.
2. Serve everything with `HttpServer.bindSecure` (WSS for pairing). Keep a
   plain `/identity` only if needed for discovery, exposing nothing sensitive.
3. Client connects with a `SecurityContext` that trusts nothing by default and
   a `badCertificateCallback` accepting only the expected fingerprint (from
   discovery on first contact, from the pinned store afterwards).
4. During pairing show the SAS (derived from both fingerprints) on both
   devices; the receiver accepts only if it matches. Pin the peer fingerprint
   on accept; a changed fingerprint for a known peer triggers a hard warning.
5. Bind the session token to the TLS channel (token issued only inside the TLS
   session; still compare in constant time).
6. Remove the cleartext listener; add a version field so old clients get a
   clear "update required" message instead of a silent downgrade.
7. Tests: loopback TLS with correct/incorrect pinned fingerprint, downgrade
   refusal, resume over TLS.
