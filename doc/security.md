# Security model

This document covers the Flutter client transports and storage backends. Node transport and webhook
security is documented in `raw_lib/doc/security.md`.

## Trust boundaries

- **Server → client transport.** A WebSocket/SSE/TCP peer can send malformed frames, oversized
  messages, events for unknown subscriptions, or a stream that never reaches a frame boundary.
- **Client app → storage.** Codecs and model code are trusted; values that reach a codec may still be
  untrusted data. Storage validates and canonicalizes everything it persists.
- **Storage key.** The key is provided by the app from platform secure storage. The storage layer
  never persists it, logs it, or includes it in errors.
- **Web metadata.** IndexedDB exposes collection names, ids, timestamps, and counts. These are not
  encrypted; treat them as public metadata.

## Transport controls

| Transport | Control |
| --- | --- |
| WebSocket | Request correlation, heartbeat, max queue, bounded paused-stream buffering, reconnect with jitter, ticket auth + `hello`, resubscribe |
| SSE | Dio transport, configurable frame buffer cap, cancel token, ticket/headers |
| TCP/TLS | NDJSON/length-prefixed frames, `maxFrameBytes`, TLS verification on by default, `allowInsecureTls` dev-only, `hello` auth, same queue/backpressure policy |
| Notifications | Dedupe by id, bounded retention, cursor resume, ack only through the transport |

## Storage controls

**Memory**

- JSON validation, canonical key order, 1 MiB document cap, validated ids/paths/limits.
- Unique indexes, TTL, nested transactions, migrations.
- Errors are local; no encryption at rest because data is ephemeral.

**SQLite / SQLCipher**

- A cipher key is required unless `allowPlaintext: true` is explicit.
- A key without SQLCipher fails with `CIPHER_UNAVAILABLE`; there is no silent downgrade.
- Wrong keys fail before schema access; `cipher_memory_security` is enabled where supported.
- `secure_delete` and `trusted_schema` are enabled where supported.
- All values are parameterized; identifiers, collection names, field paths, and index names are
  validated before quoting.
- `rekey` uses SQLCipher's `PRAGMA rekey`; plaintext stores reject it.

**Encrypted web (IndexedDB)**

- AES-256-GCM per document with a random nonce and AAD binding `collection:id`.
- A key-check record detects the wrong key at open.
- A key is required; there is no plaintext mode.
- `rekey` decrypts every record first, then rewrites all records and the key check in one IndexedDB
  transaction.
- Tampered, swapped, or truncated ciphertext fails closed with `CORRUPT`.
- Queries decrypt in Dart; no plaintext field indexes exist.

## Fixed in 2.3.0

- SSE clients cap the pre-boundary frame buffer at 1 MiB by default.
- TCP/TLS frame size is capped and malformed frames close the connection.
- Notification replay resumes from the newest persisted cursor and dedupes by id.
- Storage `rekey` for SQLCipher and encrypted web.
- Adversarial storage tests cover wrong keys, tampered ciphertext, ciphertext swapping, identifier
  and value injection attempts, rekeying, and logout wipe.
- `RawStorageKey.toString` is redacted; keys must be exactly 32 bytes.

## Known limitations

- **Key zeroization.** Dart cannot reliably wipe immutable key bytes. Limit key lifetime and avoid
  copying it; rotate with `rekey` when exposure is suspected.
- **Web metadata is plaintext.** Collection names, ids, timestamps, and counts leak. Never put
  secrets in ids or collection names.
- **Native file remnants.** With SQLCipher the database and WAL are encrypted. With
  `allowPlaintext: true`, backups, WAL, and journal files contain plaintext; do not ship that mode.
- **Single-process change stream.** `watch` and `changes` are per store instance; there is no
  multi-tab or multi-isolate change bus.
- **Web query cost.** Every query decrypts and scans the collection. Use smaller collections or a
  memory cache for very large data.
- **SQLCipher is an app dependency.** Add `sqlcipher_flutter_libs`; this package does not bundle a
  second native SQLite build.
- **`allowInsecureTls` is a development switch.** Never enable it in release builds.
- **Rate limiting and certificate pinning are not built in.** Add them at the app or proxy layer if
  required.

## CI and supply chain

- `pubspec.lock` is committed for the example app and CI uses `flutter pub get`.
- CI runs `flutter analyze --fatal-infos`, formatting, the full test suite, a pub.dev publish dry run,
  and web/native example compilation.
- Storage tests run on the VM with system SQLite and an in-memory IndexedDB factory; SQLCipher itself
  is exercised by apps that link it.
- Enable GitHub secret scanning, push protection, Dependabot alerts, and tag protection in the
  repository settings. These are account-level controls and cannot be committed as files.
