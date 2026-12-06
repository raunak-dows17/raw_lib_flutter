# raw_lib example tour

This package is a Flutter client for [raw_lib](https://www.npmjs.com/package/raw_lib)
Rawly backends and ordinary REST APIs. Everything below is in the package today.

Runnable, offline scripts live next to this file:

- [`quickstart.dart`](quickstart.dart) — sessions, Rawly, typed endpoints, pagination, uploads, cache, and errors with a mock adapter.
- [`state_app.dart`](state_app.dart) — reactive state, computed values, commands, and dependency injection without a global locator.
- [`io_upload.dart`](io_upload.dart) — upload a file from disk on mobile and desktop.

```bash
dart run example/quickstart.dart
```

## 1. One client, four protocols

```dart
import 'package:raw_lib/raw_lib.dart';

final client = RawLibClient(
  baseUrl: 'https://api.example.com',
  rawlyPath: '/api/rawly',
  session: session,
);

// REST
final profile = await client.rest.get<Profile>('/me', decode: Profile.fromJson);

// Rawly intent batch: one round trip for a whole screen
final snapshot = await client.rawly.query(<Intent>[
  Intent.read('User:me', key: 'me'),
  Intent.read('Stories:list', input: <String, dynamic>{'page': 1}, key: 'stories'),
]);

// Uploads
await client.files.uploadBytes(
  path: '/api/media',
  bytes: bytes,
  filename: 'cover.jpg',
);

// Raw transport, for anything custom
final response = await client.http.send(
  const RawLibRequest(method: HttpMethod.get, path: '/health'),
);
```

## 2. Live streams over WebSocket, SSE, or TCP

The HTTP client stays in `raw_lib.dart`; live transports are separate so web
builds never pull in `dart:io`.

```dart
import 'package:raw_lib/rawly.dart';

final socket = RawSocketClient(
  config: RawSocketConfig(
    url: Uri.parse('wss://api.example.com/rawly'),
    ticket: () async => session.ticket(),
    auth: () async => <String, dynamic>{
      'accessToken': await session.accessToken(),
    },
  ),
);

await socket.connect();
final snapshot = await socket.query(<Intent>[Intent.read('User:me')]);

await for (final event in socket.subscribe(<Intent>[
  Intent.stream('Orders:watch'),
])) {
  print(event.data);
}
```

The same `query` / `subscribe` calls work over SSE (`RawSseClient`) and, on
mobile and desktop, raw TCP or TLS:

```dart
import 'package:raw_lib/rawly_io.dart';

final tcp = RawTcpClient(
  config: RawSocketConfig(
    url: Uri.parse('tls://api.example.com:9443'),
    auth: () async => <String, dynamic>{'accessToken': await session.accessToken()},
  ),
  options: const RawTcpOptions(framing: RawTcpFraming.lengthPrefixed),
);
```

## 3. Notifications with unread state

```dart
import 'package:raw_lib/notifications.dart';

final center = RawNotificationCenter(
  transport: RawSocketNotificationTransport(
    client: socket,
    channels: <String>['user:$userId'],
  ),
  store: MemoryNotificationStore(),
);

await center.connect();
center.unreadCount.value;       // badge
center.notifications.value;     // inbox
await center.markRead(<String>['n_1']);
```

The center dedupes by id, persists through any `RawNotificationStore`,
acknowledges reads, resumes replay from the newest cursor, and can call a
`RawLocalNotificationPresenter` for OS notifications.

## 4. Typed storage on every platform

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
);

await users.put('u1', user);
final admins = await users.query(
  RawQuery(
    where: RawWhere.eq('role', 'admin'),
    orderBy: <RawOrder>[RawOrder.asc('name')],
    limit: 20,
  ),
);

final subscription = users.watch().listen((documents) {
  print(documents.length);
});

await store.transaction((tx) async {
  await tx.collection<User>('users').put('u2', otherUser);
});
```

On mobile and desktop use `package:raw_lib/storage_sqlite.dart` with SQLCipher:

```dart
final store = await RawSqliteDocumentStore.open(
  '$supportDir/rawly.db',
  cipherKey: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
);
```

On the web use `package:raw_lib/storage_web.dart`; documents are AES-GCM
encrypted in IndexedDB and a key is required. See
[`doc/storage.md`](../doc/storage.md) for transactions, TTL, migrations, watch
streams, and the security model.

## 5. Reactive state without a global container

```dart
import 'package:raw_lib/raw_lib.dart';

class CounterStore extends RawStore {
  final count = RawValue<int>(0, debugName: 'count');
  late final doubled = RawComputed<int>(() => count.value * 2);

  void increment() => count.value++;
}

final scope = RawScope();
final store = scope.put(CounterStore());
```

`RawValue`/`Readable` notify only on change, `RawComputed` tracks dependencies,
and `RawScope` owns disposal. `RawBuilder`, `RawSelector`, and `RawListener`
wire the same state into widgets.

## 6. Typed router

```dart
final router = RawRouter(
  routes: <RawRoute>[
    RawRoute(path: '/', builder: (context) => const HomePage()),
    RawRoute(path: '/users/:id', builder: (context) {
      final id = RawNav.param(context, 'id');
      return UserPage(id: id!);
    }),
  ],
);
```

## Where to go next

- [README](../README.md) — the full API, platform support, and design notes.
- [State framework](../doc/state.md) — architecture and loophole fixes.
- [Storage](../doc/storage.md) — backends, queries, transactions, and encryption.
- [Releasing](../doc/releasing.md) — CI, tags, and pub.dev publishing.
