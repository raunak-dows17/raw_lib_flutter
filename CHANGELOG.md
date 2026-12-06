# Changelog

## 2.3.0

Typed, reactive document storage with memory, SQLite/SQLCipher, and encrypted
IndexedDB backends.

### Added

- **Document store API** (`storage.dart`): `RawDocumentStore`, `RawCollection`,
  `RawCodec`, `RawQuery`, `RawWhere`, `RawOrder`, `RawIndex`, `RawMigration`,
  `RawStorageOptions`, and `RawStorageKey`.
- **Memory backend** (`MemoryDocumentStore`): typed CRUD, nested-field filters,
  ordering, limit/offset, unique indexes, TTL, transactions with nested
  rollbacks, migrations, and `watch` streams.
- **SQLite backend** (`storage_sqlite.dart`): one table per collection,
  parameterized JSON1 queries, unique indexes, TTL, savepoint-backed nested
  transactions, watch streams, and schema versions. Plaintext is refused unless
  `allowPlaintext` is explicit; a key fails closed with `CIPHER_UNAVAILABLE`
  when SQLCipher is not linked.
- **Web backend** (`storage_web.dart`): encrypted IndexedDB with AES-256-GCM,
  associated data binding each document to its collection and id, a key-check
  record for wrong-key detection, buffered transactions, TTL, unique indexes,
  migrations, and watch streams. The key is required and never persisted.
- **Docs and examples**: `doc/storage.md`, a README storage section, and
  `example/storage_memory.dart`.

### Security

- Storage keys are exactly 32 bytes and redact themselves in `toString`.
- SQLite refuses to open without a key unless `allowPlaintext: true` is
  explicit; a key without SQLCipher fails with `CIPHER_UNAVAILABLE`.
- SQLite enables `secure_delete` and disables `trusted_schema` where supported.
- Web storage requires a key and binds ciphertext to `collection:id` with
  AES-GCM associated data; tampered or swapped records fail with `CORRUPT`.
- `rekey` re-encrypts SQLCipher and encrypted IndexedDB stores; plaintext SQLite
  rejects it.
- SSE clients cap the frame buffer at 1 MiB by default.
- Adversarial tests cover wrong keys, tampering, ciphertext swapping, identifier
  and value injection, rekeying, and logout wipe.

### Changed

- `raw_lib.dart` exports the backend-neutral storage API and the memory
  backend. Platform backends stay in focused entry points so web builds never
  import `dart:io` or native SQLite.
- `sqlite3`, `cryptography`, and `idb_shim` dependencies.

## 2.2.0

Rawly transports, live sockets, and notification management.

### Added

- **Rawly wire protocol** (`rawly.dart`, `src/rawly/protocol.dart`): versioned requests,
  responses, stream events, notification subscriptions, and correlation ids.
- **`RawSocketClient`** (`src/rawly/socket_client.dart`): WebSocket client with request/response
  correlation, stream subscriptions, heartbeat, reconnect with jittered backoff, ticket auth,
  `hello` authentication, resubscribe after reconnect, bounded in-flight requests (`maxQueue`),
  bounded paused-stream buffering (`maxBufferedEvents`), and a `MemoryRawSocketConnection` for
  tests.
- **`RawTcpClient`** (`src/rawly/tcp_client.dart`): the same client over raw TCP or TLS, with
  NDJSON or length-prefixed framing, frame-size limits, certificate verification by default, and a
  `rawly_io.dart` entry point for `dart:io` platforms.
- **`RawSseClient`** (`src/rawly/sse_client.dart`): Dio-based SSE client for stream and
  notification subscriptions.
- **Notification management** (`notifications.dart`): `RawNotification`, `RawNotificationCenter`,
  `RawSocketNotificationTransport`, `RawSseNotificationTransport`, local notification presenter
  interface, persistent store interface, dedupe, unread counts, read/ack, max retention, and
  cursor resume from the newest persisted notification.
- `web_socket_channel` dependency for cross-platform WebSocket support.

### Changed

- `raw_lib.dart` also exports the Rawly protocol, socket client, SSE client, and notifications.
- `rawly.dart` and `notifications.dart` are focused entry points; `rawly_io.dart` adds TCP/TLS.
- `RawNotificationTransport.connect` accepts the resume cursor, and notification subscriptions
  resubscribe after a reconnect from the last received cursor.

## 2.1.0

The app framework: a GetX-simple, Bloc-safe state layer, DI container, async
commands, and typed router in the same package.

### Added

- `RawValue<T>` / `Readable<T>` / `RawComputed<T>` / `RawEffect` /
  `RawTransaction` — reactive state with dynamic dependency tracking, lazy
  computed values, batched notifications, and `.obs` extensions.
- `RawScope` / `RawKey<T>` — hierarchical dependency injection with typed keys,
  lazy singletons, factories, child scopes, cycle detection, test overrides, and
  reverse-order async disposal. No global service locator.
- `RawStore` / `RawStateStore<S>` — lifecycle hooks (`onInit`, `onReady`,
  `onDispose`), `mounted`, owned values/computeds, workers, commands, and
  subscriptions.
- `RawAsync<T>` / `RawAsyncValue<T>` — idle/loading/loaded/failed states with
  previous-data retention.
- `RawCommand<T>` — restartable, sequential, and droppable async commands with
  run tokens, stale-result guards, cancellation, and guarded emits.
- `RawWorker` — `ever`, `once`, `debounce`, and `interval`.
- `RawObserver` / `RawLoggingObserver` — store lifecycle, state transitions,
  value changes, command transitions, dropped emits, and errors.
- `RawAction` / `dispatch` — optional Bloc-style event traceability.
- `RawScopeProvider`, `RawBuilder`, `RawSelector`, `RawAsyncBuilder`,
  `RawListener`, `RawApp`, and `RawMessenger` — Flutter bindings.
- `RawRouter`, `RawRoute`, `RawRoutePattern`, `RawRouterDelegate`,
  `RawRouteInformationParser`, and `RawNav` — typed routing with dynamic
  `/:id` parameters, optional trailing `:id?`, `*` wildcards, query parameters,
  guards, redirects, deep links, back-button handling, and route-scoped stores.
- `RawEndpointStore`, `RawPagedStore`, and `RawSessionStore` — reactive wrappers
  around the existing `RawlyEndpoint`, `Paginator`, and `SessionManager`.
- `package:raw_lib/client.dart` — transport-only entry point for Dart scripts
  and servers without Flutter.
- `doc/state.md` — architecture, loophole fixes, and usage.
- CI/CD: tag-triggered pub.dev publishing with OIDC, GitHub releases,
  Dependabot, and a manual `workflow_dispatch` packaging test.

### Changed

- The package is now Flutter-first and depends on the Flutter SDK. Tests run
  with `flutter test` instead of `dart test`.
- `package:raw_lib/raw_lib.dart` exports the client, state layer, router, and
  widgets. `package:raw_lib/state.dart` is a focused app-framework entry point.
- `package:raw_lib/testing.dart` and `package:raw_lib/io.dart` export the
  transport-only surface so their scripts still run without Flutter.

### Design notes

- Same-state emits in `RawStateStore` notify by default; `RawValue` exposes
  `equals` and `distinct: false` for control.
- `emit` after disposal is a debug assertion and a release no-op, not a crash.
- Conditional reads are re-tracked on every `RawBuilder` build.
- Navigation requires a `BuildContext`; there is no global navigator static.

## 2.0.0

Complete rewrite as a `raw_lib` v2 client SDK.

### Breaking

- Removed the 1.x RawQL envelope client (`RawLibClient.call`, `RawQlRequest`,
  `RawQlResponse`, `RawQlResponseData`, `PaginationController`,
  `PaginationState`, and the filter/pipeline request models). 1.x targeted a
  single generic query endpoint that `raw_lib` v2 deliberately does not expose.
- `RawLibClient` is now constructed with a `baseUrl` plus optional `rawlyPath`,
  `config`, `dio`, `session`, and `deviceId`; it exposes `rawly`, `rest`,
  `files`, and `http`.
- Uploads take `Uint8List` bytes instead of `dart:io` `File`. Use
  `package:raw_lib/io.dart` for `File` helpers on non-web platforms.
- Dropped the `flutter_secure_storage`, `shared_preferences`, `path`, and `args`
  dependencies. Storage is now a `TokenStore` you implement in the app.
- The core library no longer imports `dart:io` or Flutter, so it is web-safe and
  testable with `dart test`.

### Added

- `RawlyClient` with `query`, `execute`, `call` (typed `RawlyEndpoint`),
  `callTarget`, and typed `RawlyBatch` handles; snapshot keys are predicted with
  the same rules `raw_lib` uses.
- `RestClient` with `get`/`post`/`put`/`patch`/`delete`, `getJson`/`postJson`,
  `sendJson`, `raw`, and typed `RestEndpoint` routes with `{param}` templates.
- `SessionManager` with single-flight refresh, `restore`, `login`, `register`,
  `logout`, `adopt`, `me`, a `SessionState` stream, and a persisted device id
  sent as `x-device-id`.
- `AuthApi`/`RestAuthApi` with configurable `AuthPaths`, request encoders, and
  response decoders, so non-`raw_lib` auth endpoints work too.
- `RawLibHttp` transport: bearer auth, device id, retries with `Retry-After`
  support, single-flight de-duplication, opt-in TTL cache with user scoping,
  cancellation, and redacted logging.
- `UploadClient` with multipart uploads, inferred content types, progress, and
  multi-file support.
- `Paginator` with page and cursor fetchers, a state stream, retry, and reset.
- `RawLibException` as the single error type, with normalized kinds, parsed
  field errors, retryability, and `toUserMessage()`.
- `package:raw_lib/testing.dart` with `MockHttpAdapter`, `mockRawLibClient`, and
  Rawly/auth/error fixtures.
- `example/quickstart.dart` (offline, runnable) and `example/io_upload.dart`.

### Changed

- Requires Dart `>=3.5.0` and `dio ^5.7.0`.
- Pagination state no longer depends on Flutter's `ChangeNotifier`; use the
  `states` stream with `StreamBuilder`, Riverpod, or Bloc.
