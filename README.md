# raw_lib

[![CI](https://github.com/raunak-dows17/raw_lib_flutter/actions/workflows/ci.yml/badge.svg)](https://github.com/raunak-dows17/raw_lib_flutter/actions/workflows/ci.yml)
[![Publish](https://github.com/raunak-dows17/raw_lib_flutter/actions/workflows/publish.yml/badge.svg)](https://github.com/raunak-dows17/raw_lib_flutter/actions/workflows/publish.yml)

A Flutter **client SDK** and small app framework for
[`raw_lib`](https://github.com/raunak-dows17/raw_lib) Node backends — and for any
REST API that is not.

- **Rawly first.** One `POST` carries a batch of intents and returns one snapshot,
  exactly as `raw_lib/rawly` speaks it.
- **Backend-agnostic.** The same client also speaks plain REST, so the session,
  retries, cache, pagination, uploads, and error model are useful with any
  backend.
- **GetX-simple, Bloc-safe state.** `RawStore`, `RawValue`, `RawScope`, async
  commands, and a typed router ship in the same package. No global service
  locator, no `emit`-after-close crashes, no context-free navigation.
- **Every Flutter platform.** Android, iOS, web, macOS, Windows, and Linux. The
  transport core avoids `dart:io`, so client-only scripts still run with
  `dart run`.
- **One error type.** Transport failures, HTTP error envelopes, and failed
  intents all become `RawLibException` with a normalized kind, field errors, and
  a user-safe message.

```yaml
dependencies:
  raw_lib: ^2.1.0
```

```dart
import 'package:raw_lib/raw_lib.dart';

final client = RawLibClient(baseUrl: 'https://api.example.com');

// raw_lib Node backend (Rawly intents)
final snapshot = await client.rawly.query(<Intent>[
  Intent.read('User:me', key: 'me'),
  Intent.read('Stories:list', input: <String, dynamic>{'page': 1}, key: 'stories'),
]);

if (snapshot.ok('stories')) {
  print(snapshot.data<Json>('stories'));
}

// any REST backend
final health = await client.rest.getJson('/api/health');
```

Run the offline tour:

```bash
dart run example/quickstart.dart
```

---

## Contents

- [The client](#the-client)
- [Rawly](#rawly)
- [Typed endpoints and batches](#typed-endpoints-and-batches)
- [REST](#rest)
- [Sessions and auth](#sessions-and-auth)
- [Pagination](#pagination)
- [Uploads](#uploads)
- [Errors](#errors)
- [Retry, cache, and de-duplication](#retry-cache-and-de-duplication)
- [Cancellation and logging](#cancellation-and-logging)
- [App framework](#app-framework)
- [Reactive stores](#reactive-stores)
- [Scope and dependency injection](#scope-and-dependency-injection)
- [Async commands](#async-commands)
- [Typed routing](#typed-routing)
- [Widgets and app bootstrap](#widgets-and-app-bootstrap)
- [Rawly transports and notifications](#rawly-transports-and-notifications)
- [Storage](#storage)
- [Platform support](#platform-support)
- [Testing](#testing)
- [Migrating from 1.x, GetX, or Bloc](#migrating-from-1x-getx-or-bloc)
- [State framework in depth](doc/state.md)
- [Storage in depth](doc/storage.md)
- [Security model](doc/security.md)
- [Releasing and auto-publishing](doc/releasing.md)

---

## The client

`RawLibClient` is a thin facade over four pieces that share one transport:

| Member | Purpose |
|---|---|
| `client.rawly` | Rawly intent batches (`raw_lib` Node) |
| `client.rest` | Conventional JSON endpoints |
| `client.files` | Multipart uploads |
| `client.http` | The transport itself, for custom protocols |

```dart
final client = RawLibClient(
  baseUrl: 'https://api.example.com',
  rawlyPath: '/api/rawly',            // null disables Rawly
  config: const RawLibClientConfig(
    connectTimeout: Duration(seconds: 10),
    retry: RetryPolicy.standard,
    defaultHeaders: <String, String>{'x-app': 'mobile'},
  ),
  session: session,                   // optional, see below
  deviceId: 'device-uuid',            // optional, see below
);
```

`RawLibClientConfig` covers timeouts, default headers, retry policy, cache
store, logging, batch size, target validation, cookie credentials, the default
upload field, and the device-id header.

Anything more exotic goes through `client.addInterceptor(...)` (a raw Dio
interceptor) or by passing your own `Dio` instance.

## Rawly

`raw_lib` intentionally has no generic "run this query" endpoint. A client sends
declarative intents (`Resource:operation`) and the backend resolves each one
through a registered handler:

```jsonc
// POST /api/rawly
{ "intents": [ { "kind": "read", "target": "Stories:list", "input": { "page": 1 } } ] }

// 200
{ "results": { "Stories:list": { "ok": true, "data": { } } },
  "meta": { "tookMs": 4, "executed": 1, "deduped": 0 } }
```

```dart
final snapshot = await client.rawly.query(<Intent>[
  Intent.read('User:me', key: 'me'),
  Intent.read('Stories:list', input: <String, dynamic>{'page': 1}, key: 'stories'),
]);

snapshot.ok('me');                    // true
snapshot.data<Json>('me');            // decoded payload
snapshot.error('stories');            // RawLibException? for a failed intent
snapshot.failures;                    // every failure, keyed
snapshot.meta.executed;               // backend statistics
```

A failing intent never fails the batch: intent errors stay inside the snapshot,
while transport problems throw.

Targets are validated against `Resource:operation` before the request is sent
(`validateTargets`, on by default), batches are capped (`maxBatchSize`, 32 like
`raw_lib`), and the client predicts snapshot keys with the same rules the
backend uses (`assignIntentKeys`).

## Typed endpoints and batches

Declare one `RawlyEndpoint` per backend target and you get typed input, typed
output, and optional caching:

```dart
class StoryPage {
  const StoryPage({required this.items, required this.page});

  factory StoryPage.fromJson(Object? json) { /* ... */ }

  final List<Json> items;
  final int page;
}

const storiesList = RawlyEndpoint<int, StoryPage>(
  target: 'Stories:list',
  encode: (page) => <String, dynamic>{'page': page},
  decode: StoryPage.fromJson,
);

final result = await client.rawly.call(storiesList, input: 2);

switch (result) {
  case IntentSuccess(:final data):
    print('page ${data.page}');
  case IntentFailure(:final error):
    print(error.toUserMessage());
}
```

For a whole screen, use a typed batch. Each `add` returns a handle, and every
handle knows its snapshot key:

```dart
final batch = client.rawly.batch()
  ..add(userMe, key: 'me')
  ..add(storiesList, input: 1);

final snapshot = await batch.execute();

final me = batch.result(batch.add(userMe, key: 'me'), snapshot);
```

## REST

`client.rest` handles ordinary endpoints with the same session, retry, cache,
and error behaviour:

```dart
final story = await client.rest.get<Story>(
  '/api/stories/42',
  decode: Story.fromJson,
);

final created = await client.rest.post<Story>(
  '/api/stories',
  body: <String, dynamic>{'title': 'A new story'},
  decode: Story.fromJson,
);

final json = await client.rest.getJson('/api/health');
```

Typed routes keep path parameters honest:

```dart
const storyById = RestEndpoint<Story>(
  method: HttpMethod.get,
  pathTemplate: '/api/stories/{id}',
  decode: Story.fromJson,
);

final story = await client.rest.call(storyById, pathParams: <String, String>{'id': id});
```

## Sessions and auth

`SessionManager` owns tokens, persistence, refresh, and auth state. The transport
asks it for a bearer token and refreshes once on `401`, so every client built on
`raw_lib` gets auth for free.

```dart
final session = client.createSession<AuthUser>(
  store: MySecureTokenStore(),      // your TokenStore implementation
  decodeUser: AuthUser.fromJson,
  paths: const AuthPaths(
    login: '/api/auth/login',
    refresh: '/api/auth/refresh',
    logout: '/api/auth/logout',
    me: '/api/auth/me',
  ),
);

await session.restore();            // once at startup
await session.login(email: email, password: password);

session.state;                      // SessionState: status, user, tokens
session.states;                     // Stream<SessionState<TUser>> for UI gating
```

- Refresh is **single-flight**: concurrent `401`s trigger exactly one exchange.
- A rejected refresh token signs the session out; a network failure keeps it, so
  the next call can retry.
- A device id is generated once, persisted, and sent as `x-device-id` for
  session fingerprinting.
- `session.adopt(response)` stores a session you obtained elsewhere.
- `session.logout()` revokes the refresh token (best effort) and clears storage.

Storage is a `TokenStore`. The core ships `MemoryTokenStore`; implement the
interface with `flutter_secure_storage` in the app:

```dart
class SecureTokenStore implements TokenStore {
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> clear() => _storage.deleteAll();
}
```

Already own your auth? Implement `SessionProvider` (or pass a
`SessionManager` without an `AuthApi`) and the transport will use it.

Backends that authenticate with cookies set `withCredentials: true`; on web the
browser handles them, and on mobile you can send them yourself through
`headers`.

## Pagination

```dart
final paginator = Paginator<Story>.page((page) async {
  final result = await client.rawly.call(storiesList, input: page);
  return PageResult<Story>(
    items: result.data.items,
    page: page,
    hasMore: page < result.data.totalPages,
  );
});

await paginator.loadFirst();
await paginator.loadMore();
await paginator.refresh();
await paginator.retry();

paginator.state;   // items, isLoading, isLoadingMore, hasMore, error
paginator.states;  // broadcast stream for StreamBuilder / Riverpod / Bloc
```

`Paginator.cursor` covers cursor-based backends, and
`PageResult.fromJsonObjects` parses common REST shapes (`items` plus a `page`,
`meta`, or `pagination` object) without a custom mapper. Errors are captured in
state instead of being thrown, so a widget can render them directly.

## Uploads

Uploads take bytes, which keeps one code path for web, mobile, and desktop:

```dart
final asset = await client.files.uploadJson(
  path: '/api/media/uploads',
  bytes: bytes,
  filename: 'cover.png',
  query: <String, dynamic>{'kind': 'cover'},
  onProgress: (progress) => print(progress.fraction),
);
```

The content type is inferred from the filename when you do not pass one, which
matters for backends that filter by MIME type. On non-web platforms,
`package:raw_lib/io.dart` adds `uploadFile(file: File(...))`.

## Errors

Everything throws `RawLibException`:

```dart
try {
  await client.rawly.call(storiesList, input: 1);
} on RawLibException catch (error) {
  error.code;            // raw backend code, e.g. 'VALIDATION_FAILED'
  error.kind;            // normalized RawLibErrorKind
  error.statusCode;      // when it came from a response
  error.requestId;       // from x-request-id
  error.fieldErrors;     // List<FieldError> for form UIs
  error.isRetryable;
  error.toUserMessage(); // safe to render
}
```

It understands the `raw_lib` error envelope (`{ error: { code, message, details } }`),
Rawly intent errors (`{ code, message, details }`), plain status codes, and
unknown codes from other backends — which are preserved verbatim in `code`.

## Retry, cache, and de-duplication

```dart
final client = RawLibClient(
  baseUrl: 'https://api.example.com',
  config: RawLibClientConfig(
    retry: const RetryPolicy(maxAttempts: 3),   // exponential backoff, Retry-After aware
    cache: MemoryCacheStore(),                  // or your own CacheStore
    dedupe: true,                               // share identical in-flight reads
  ),
);
```

- Retries and de-duplication only apply to **idempotent** requests: REST
  `GET`/`HEAD`, and Rawly batches where every intent is a `read`. A write is
  never repeated.
- Caching is opt-in per call (`cacheTtl`) and user-scoped by default, so signing
  out never serves another account's cached data.
- `bypassCache: true` forces a fresh round trip.

## Cancellation and logging

```dart
final token = RawLibCancelToken();
final future = client.rawly.query(intents, cancelToken: token);
token.cancel('user navigated away');

final client = RawLibClient(
  baseUrl: 'https://api.example.com',
  config: RawLibClientConfig(
    enableLogging: true,
    logger: const ConsoleRawLibLogger(),      // or your own RawLibLogger
  ),
);
```

Logs redact `Authorization`, cookies, and token/password fields.

## App framework

2.1 adds the parts GetX makes easy and Bloc makes reliable, without the failure
modes of either:

| Problem | This package |
|---|---|
| GetX DI is a global hashmap; `Get.find` fails at runtime. | `RawScope` is a tree with typed keys, constructor injection, child scopes, test overrides, cycle detection, and useful errors. |
| GetX lifecycle is implicit and leaks. | The scope owns what it creates. Stores get `onInit`, `onReady`, `onDispose`, `mounted`, reverse-order disposal, and auto-cancelled workers/commands. |
| GetX `Obx` misses conditional reads; `Obx` vs `update()` is two models. | One primitive: `Readable<T>`. `RawBuilder` re-tracks dependencies on every build, so `if` branches are safe. |
| Bloc crashes with “Cannot emit new states after calling close.” | `RawStateStore.emit` is guarded: debug assert, release no-op, observer event. Commands check lifecycle automatically. |
| Bloc silently dedupes equal states. | `RawStateStore` notifies equal states by default; `RawValue` exposes `equals` and `distinct: false`. |
| Bloc state explosion and boilerplate. | `RawAsync<T>` covers idle/loading/data/error. Plain `RawValue` fields cover simple screens. |
| Bloc has no DI and verbose async transformers. | `RawScope` is built in. `RawCommand` has restartable, sequential, and droppable modes, run tokens, stale-result guards, and cancellation. |
| GetX context-free navigation is a footgun. | Typed routes, guards, redirects, deep links, and `RawNav.of(context)`. Services use an app-owned `RawMessenger`. |

Everything below is available from the main import:

```dart
import 'package:raw_lib/raw_lib.dart';
```

For client-only Dart scripts and servers, import `package:raw_lib/client.dart`
instead; it does not pull in Flutter. The deeper architecture notes and design
rules are in [doc/state.md](doc/state.md).

## Reactive stores

```dart
class CounterStore extends RawStore {
  final count = 0.obs;
  late final doubled = computed(() => count.value * 2);

  void increment() => count.update((value) => value + 1);
}
```

```dart
RawBuilder(
  builder: (context) {
    final counter = RawScopeProvider.of(context).read<CounterStore>();
    return Text('${counter.doubled.value}');
  },
)
```

- `RawValue<T>` is writable and reactive; `Readable<T>` is the read-only view.
- `RawComputed<T>` is lazy, cached, and re-tracks conditional dependencies.
- `RawTransaction.run(() { ... })` batches a group of writes into one update.
- `RawStateStore<S>` is the Cubit-like option when a screen needs an explicit
  state machine.
- Workers (`ever`, `once`, `debounce`, `interval`) are owned by the store and
  cancelled with it.

## Scope and dependency injection

```dart
final scope = RawScope.root()
  ..put(RawLibClient(baseUrl: 'https://api.example.com'))
  ..putLazy<CounterStore>((_) => CounterStore())
  ..putLazy<StoriesStore>(
    (scope) => StoriesStore(scope.read<RawLibClient>()),
  );

final counter = scope.read<CounterStore>();
```

- Child scopes shadow parents; parent singletons survive child disposal.
- Lazy factories are created once and detect cycles.
- `RawKey<T>` gives explicit, typed keys when two instances share a type.
- `RawScope.test()` is isolated; there is no `Get.reset()` equivalent because
  there is no global registry.
- `RawScopeProvider` creates and disposes a feature scope in Flutter, and
  `RawRoute.bind` does the same per route.

## Async commands

```dart
class StoriesStore extends RawStore {
  StoriesStore(this.client);

  final RawLibClient client;
  final state = RawAsyncValue<StoryPage>();

  late final load = command<StoryPage>(
    state: state,
    mode: RawCommandMode.restartable,
  );

  Future<void> fetch(int page) {
    return load.runWith((token) async {
      final result = await client.rawly.call(
        storiesList,
        input: page,
        cancelToken: token.toLibCancelToken(),
      );
      return result.unwrap();
    });
  }
}
```

```dart
RawAsyncBuilder<StoryPage>(
  value: store.state,
  idle: (context) => const SizedBox.shrink(),
  loading: (context, previous) => const CircularProgressIndicator(),
  data: (context, page) => StoryList(page.items),
  error: (context, error, stack, previous) => ErrorView(error),
)
```

- `RawAsync<T>` is `RawIdle`, `RawLoading`, `RawLoaded`, or `RawFailed`.
- A newer run supersedes an older one; stale results are dropped.
- Errors are captured in state, not thrown at the widget.
- `cancel()` returns to the last successful data or idle.

## Typed routing

Dynamic segments use the same `/:id` shape as go_router:

```dart
final router = RawRouter(
  routes: <RawRoute>[
    RawRoute(
      path: '/',
      builder: (context, match) => const HomePage(),
    ),
    RawRoute(
      path: '/stories/:id',
      bind: (scope) {
        scope.putLazy<StoryStore>(
          (scope) => StoryStore(scope.read<RawLibClient>()),
        );
      },
      builder: (context, match) => StoryPage(id: match.params['id']!),
    ),
    RawRoute(
      path: '/files/*',
      builder: (context, match) => FilesPage(path: match.params['*']!),
    ),
  ],
  guard: (match) => session.isAuthenticated ? null : '/login',
);
```

- Static routes win over `:parameter` routes, which win over `*` wildcards.
- `match.params` holds `:id`; `match.query` holds query parameters.
- `RawRoute.pathFor({'id': '42'}, query: {'tab': 'comments'})` builds
  `/stories/42?tab=comments`.
- Guards and redirects are async-aware and loop-capped.
- `RawRoute.bind` creates a route scope that is disposed when the page is
  popped.
- Navigate with `RawNav.of(context).push('/stories/42')`, `.replace`, `.go`, or
  `.pop`.

## Widgets and app bootstrap

| Widget | Purpose |
|---|---|
| `RawScopeProvider` | Create/provide a scope. |
| `RawBuilder` | Rebuild on any reactive read inside the builder. |
| `RawSelector` | Rebuild only when the selected value changes. |
| `RawAsyncBuilder` | Render idle/loading/data/error branches. |
| `RawListener` | Side effects after a value change, without rebuilding. |
| `RawApp` | `MaterialApp.router` + root scope + router + messenger. |

```dart
final scope = RawScope.root()
  ..put(RawLibClient(baseUrl: 'https://api.example.com'));

void main() {
  runApp(
    RawApp(
      scope: scope,
      router: router,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
    ),
  );
}
```

`RawApp` registers `RawRouter` and an app-owned `RawMessenger` in the scope.
Services can show snackbars and dialogs without a global navigator static:

```dart
final messenger = scope.read<RawMessenger>();
messenger.showSnackBar(const SnackBar(content: Text('Saved')));
```

## Rawly transports and notifications

The HTTP client remains in `raw_lib.dart`; live transports are in `rawly.dart`:

```dart
import 'package:raw_lib/rawly.dart';

final socket = RawSocketClient(
  config: RawSocketConfig(
    url: Uri.parse('wss://api.example.com/rawly'),
    heartbeatInterval: const Duration(seconds: 20),
    ticket: () async => session.ticket(),
  ),
);

await socket.connect();
final snapshot = await socket.query(<Intent>[Intent.read('User:me')]);

for await (final event in socket.subscribe(<Intent>[
  Intent.stream('Orders:watch'),
])) {
  print(event.data);
}
```

- WebSocket works on Android, iOS, web, macOS, Windows, and Linux through
  `web_socket_channel`.
- Requests correlate by id; streams resubscribe after reconnect; heartbeats close stale
  connections.
- `RawSseClient` covers SSE and notification replay with the same wire events.
- In-flight requests are capped by `maxQueue`. A paused stream that buffers more than
  `maxBufferedEvents` is unsubscribed with `RATE_LIMITED` instead of growing the heap.
- `auth` sends a `hello` frame after every connect, which is how raw TCP/TLS authenticates.

On platforms with `dart:io`, `RawTcpClient` is the same client over raw TCP or TLS:

```dart
import 'package:raw_lib/rawly_io.dart';

final tcp = RawTcpClient(
  config: RawSocketConfig(
    url: Uri.parse('tls://api.example.com:9443'),
    auth: () async => <String, dynamic>{
      'accessToken': await session.accessToken(),
    },
  ),
  options: const RawTcpOptions(
    framing: RawTcpFraming.lengthPrefixed,
  ),
);
```

Both `ndjson` and `length-prefixed` framing are supported and must match the server. TLS
verification is on by default; `allowInsecureTls` exists for local development only. Web
apps cannot open raw sockets, so use WebSocket or SSE there.

Notifications use the same socket, SSE, or TCP transport:

```dart
import 'package:raw_lib/notifications.dart';

final center = RawNotificationCenter(
  transport: RawSocketNotificationTransport(
    client: socket,
    channels: const <String>['user:42'],
    ownsClient: true,
  ),
  store: MemoryNotificationStore(),
);

await center.connect();
center.unreadCount.value;
```

`RawNotificationCenter` dedupes, sorts, persists through a `RawNotificationStore`, marks read and
acknowledges, and can call a `RawLocalNotificationPresenter` for OS notifications. On connect it
resumes replay from the newest persisted cursor, so reconnects do not duplicate the inbox. Webhooks
are server-to-server; the Flutter app consumes WebSocket/SSE/TCP pushes and uses APNs/FCM for
background delivery.

## Storage

Typed document storage with one API and three backends. The memory backend
ships everywhere; SQLite/SQLCipher is native; IndexedDB is web-only and
encrypted.

```dart
import 'package:raw_lib/storage.dart';

final store = await MemoryDocumentStore.open();
final users = store.collection<User>(
  'users',
  codec: RawCodec<User>(
    encode: (user) => user.toJson(),
    decode: User.fromJson,
  ),
  indexes: <RawIndex>[RawIndex(<String>['email'], unique: true)],
  ttl: const Duration(days: 30),
);

await users.put('u1', user);              // upsert
final one = await users.get('u1');
final admins = await users.query(
  RawQuery(
    where: RawWhere.eq('role', 'admin') & RawWhere.gt('age', 18),
    orderBy: <RawOrder>[RawOrder.desc('createdAt')],
    limit: 20,
  ),
);
await users.delete('u1');
```

Supported filters: `eq`, `ne`, `gt`, `gte`, `lt`, `lte`, `inList`,
`notInList`, `contains`, `startsWith`, `endsWith`, `isNull`, `isNotNull`,
`exists`, `and`, `or`, `not`, with dotted paths such as `profile.city`.
Limits are capped per collection (`maxQueryLimit`, 1000 by default) and
documents are bounded at 1 MiB by the native and web backends.

**Transactions** are atomic, support nesting, and roll back inner work without
discarding the outer transaction:

```dart
await store.transaction((tx) async {
  final scoped = tx.collection<User>('users');
  await scoped.put('u1', first);
  await scoped.put('u2', second);
});
```

**Watch** returns the current result and re-emits after every committed change:

```dart
final subscription = users
    .watch(RawQuery(where: RawWhere.eq('role', 'admin')))
    .listen((documents) => print(documents.length));
```

**Migrations** run in order and record the schema version:

```dart
final store = await MemoryDocumentStore.open(
  options: RawStorageOptions(
    version: 2,
    migrations: <RawMigration>[
      RawMigration(2, (tx) async {
        final users = tx.collection<Json>('users');
        await users.put('seed', <String, dynamic>{'role': 'admin'});
      }),
    ],
  ),
);
```

### SQLite and SQLCipher

```dart
import 'package:raw_lib/storage_sqlite.dart';

final store = await RawSqliteDocumentStore.open(
  '$supportDir/rawly.db',
  cipherKey: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
);
```

Add `sqlcipher_flutter_libs` to the app to link SQLCipher (or
`sqlite3_flutter_libs` for an explicitly plaintext development database).
Without SQLCipher a cipher key fails closed with `CIPHER_UNAVAILABLE`; it never
silently writes plaintext. `RawSqliteOptions(allowPlaintext: true)` is the
explicit development override. SQL is always parameterized, field paths are
validated, and `trusted_schema` is disabled where the SQLite build supports it.

### Encrypted web storage

```dart
import 'package:raw_lib/storage_web.dart';

final store = await RawWebDocumentStore.open(
  'app',
  key: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
);
```

Web documents are AES-256-GCM encrypted with the collection and id bound as
associated data, so ciphertext cannot be moved between documents. A key-check
record detects the wrong key at open. Collection names, ids, and timestamps stay
in plaintext because IndexedDB needs them for ordering and TTL. Field filters
run in Dart after decryption.

Keys are never written to the store. Keep them in platform secure storage, do
not log them, and wipe the database on logout:

```dart
await users.clear();      // or iterate every collection
```

Rotate a key without losing data:

```dart
await sqliteStore.rekey(newKey);   // PRAGMA rekey, SQLCipher only
await webStore.rekey(newKey);      // re-encrypts IndexedDB in one transaction
```

SQLite refuses to open without a key unless `allowPlaintext: true` is explicit,
and a key without SQLCipher fails with `CIPHER_UNAVAILABLE`. Web storage always
requires a key and binds ciphertext to `collection:id` with AES-GCM associated
data. See [`doc/storage.md`](doc/storage.md) for the full contract and
[`doc/security.md`](doc/security.md) for the threat model, adversarial tests,
and known limitations.

## Platform support

| Platform | HTTP | Uploads | Live transports | Storage | Auth |
|---|---|---|---|---|---|
| Android / iOS | Dio IO adapter | bytes, or `io.dart` `File` | WebSocket, SSE, TCP/TLS | memory, SQLite/SQLCipher | bearer + secure storage |
| Web | Dio browser adapter | bytes | WebSocket, SSE | memory, encrypted IndexedDB | bearer, or cookies with `withCredentials` |
| macOS / Windows / Linux | Dio IO adapter | bytes, or `io.dart` `File` | WebSocket, SSE, TCP/TLS | memory, SQLite/SQLCipher | bearer |

No platform plugins are required. The package itself is Flutter-first (it
depends on the Flutter SDK for `RawApp` and the widgets), but the transport
entry point `package:raw_lib/client.dart` imports neither Flutter nor
`dart:io`. That is why `example/quickstart.dart` still runs with
`dart run`. `package:raw_lib/io.dart`, `package:raw_lib/rawly_io.dart`, and
`package:raw_lib/storage_sqlite.dart` are the native surfaces; import them only
on mobile and desktop. `package:raw_lib/storage_web.dart` is the only storage
entry point that uses IndexedDB.

Tests run with `flutter test`.

## Testing

`package:raw_lib/testing.dart` ships a mock Dio adapter, fixtures, and a
one-liner client. State tests can use `RawScope.test`, `RawRecorder`, and the
same `expect` calls as the rest of the suite:

```dart
import 'package:raw_lib/testing.dart';

final client = mockRawLibClient((request) {
  expect(request.json?['intents'], hasLength(1));
  return jsonResponse(rawlySnapshotJson(results: <String, Object?>{
    'Stories:list': intentOk(<String, dynamic>{'items': <Object>[]}),
  }));
});
```

`MemoryTokenStore`, `FakeSession`-style `SessionProvider`s, and error envelopes
are all available, and `MockHttpAdapter` records every request for assertions.

## Migrating from 1.x, GetX, or Bloc

1.x spoke a different protocol (a single RawQL envelope endpoint). 2.0 speaks
Rawly and REST, and 2.1 adds the app framework. See [MIGRATION.md](MIGRATION.md)
for the 1.x mapping and the GetX/Bloc cheat sheets.

## License

MIT
