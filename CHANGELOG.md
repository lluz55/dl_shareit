# Changelog

## Unreleased

### Security / BREAKING

- All transfers now use TLS (`HttpServer.bindSecure`, `wss://`/`https://`) with a
  persistent per-device self-signed ECDSA P-256 certificate. Peers pin the
  certificate's SHA-256 fingerprint (announced via mDNS `fp=`); any other
  certificate is rejected.
- Pairing shows a 6-digit confirmation code derived from both fingerprints on
  both devices; accept only if they match.
- **No backward compatibility:** the cleartext listener is gone, the protocol
  version is now `2`, and `usesCleartextTraffic` was removed from the Android
  manifest. Sender and receiver must both be upgraded; v1 peers are not
  discovered and cannot connect.
- CLI: direct addresses must be given as `host:port/<cert-sha256>`.
