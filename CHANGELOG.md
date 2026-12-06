# Changelog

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
