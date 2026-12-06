# Storage

`raw_lib` ships a typed document store with one API and three backends:

| Entry point | Backend | Platforms |
|---|---|---|
| `package:raw_lib/storage.dart` | memory | everywhere |
| `package:raw_lib/storage_sqlite.dart` | SQLite or SQLCipher | Android, iOS, macOS, Windows, Linux |
| `package:raw_lib/storage_web.dart` | AES-GCM + IndexedDB | web |

The goal is “sqflite, but document-shaped and harder to misuse”: typed
collections, validated queries, migrations, transactions, TTL, and reactive
watches without writing SQL or locking yourself into one platform.

## Contents

- [Quick start](#quick-start)
- [Documents and codecs](#documents-and-codecs)
- [Queries](#queries)
- [Indexes](#indexes)
- [TTL](#ttl)
- [Transactions](#transactions)
- [Watch](#watch)
- [Migrations](#migrations)
- [SQLite and SQLCipher](#sqlite-and-sqlcipher)
- [Encrypted web storage](#encrypted-web-storage)
- [Security model](#security-model)
- [Backend differences](#backend-differences)

---

## Quick start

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
final loaded = await users.get('u1');
final page = await users.query(
  RawQuery(
    where: RawWhere.eq('role', 'admin'),
    orderBy: <RawOrder>[RawOrder.asc('name')],
    limit: 20,
  ),
);

await store.close();
```

Collections are registered lazily on first use. The same name always returns
the same typed handle; registering it with a different codec type throws
`CONFLICT`.

## Documents and codecs

A document is a JSON object. `RawCodec<T>` converts between `T` and JSON:

```dart
const userCodec = RawCodec<User>(
  encode: (user) => user.toJson(),
  decode: User.fromJson,
);
```

Encoding is validated and normalized before it reaches a backend:

- the encoded value must be a JSON object, not a scalar or list;
- every nested value must be JSON-safe;
- object keys are sorted recursively, so equal objects compare equally in every
  backend;
- the encoded document is capped at 1 MiB by the native and web backends.

Document ids are separate from the body. They must be 1–256 printable
characters; use `add()` to generate a random UUID.

Each result carries metadata:

```dart
final document = await users.get('u1');
document!.id;          // 'u1'
document.value;        // User
document.createdAt;    // first write
document.updatedAt;    // last write
document.expiresAt;    // TTL deadline, or null
```

Updates preserve `createdAt` and refresh `updatedAt`.

## Queries

`RawQuery` combines a filter, ordering, limit, and offset:

```dart
final query = RawQuery(
  where: RawWhere.eq('status', 'active') &
      RawWhere.inList('role', <String>['admin', 'editor']) &
      RawWhere.contains('tags', 'mobile'),
  orderBy: <RawOrder>[RawOrder.desc('updatedAt')],
  limit: 50,
  offset: 100,
);
```

Filters use dotted paths for nested objects (`profile.city`). Available
operators:

| Operator | Meaning |
|---|---|
| `eq` / `ne` | scalar or deep object equality |
| `gt` / `gte` / `lt` / `lte` | numbers and strings |
| `inList` / `notInList` | membership |
| `contains` | string substring, list element, or object key |
| `startsWith` / `endsWith` | strings |
| `isNull` / `isNotNull` | null or missing |
| `exists` | present, even when null |
| `and` / `or` / `not` | composition (also `&`, `or`, `.not()`) |

`and`, `or`, and `not` are methods on `RawWhere`; `&` and `|` are shorthands.

Limits are validated against the collection's `maxQueryLimit` (1000 by
default). Negative offsets, oversized limits, reserved field names
(`__proto__`, `constructor`, `prototype`), and invalid path segments throw
`VALIDATION_FAILED` before any backend runs.

## Indexes

```dart
final users = store.collection<User>(
  'users',
  codec: userCodec,
  indexes: <RawIndex>[
    RawIndex(<String>['email'], unique: true),
    RawIndex(<String>['role', 'updatedAt']),
  ],
);
```

SQLite creates real indexes on `json_extract(doc, '$.field')`. The memory
backend enforces unique indexes and scans for non-unique ones. The web backend
enforces unique indexes in Dart and ignores non-unique declarations because
encrypted values cannot be indexed server-side.

Unique checks treat `null` as “not comparable”, matching SQLite: multiple
documents may omit a nullable unique field, but two non-null duplicates fail
with `CONFLICT`.

## TTL

Set a default per collection or override it per write:

```dart
final sessions = store.collection<Json>(
  'sessions',
  codec: rawJsonCodec,
  ttl: const Duration(hours: 24),
);

await sessions.put('s1', json);                         // 24h
await sessions.put('s2', json, ttl: const Duration(minutes: 5));
```

Expired documents are invisible to `get`, `query`, and `watch`. Call
`purgeExpired()` to reclaim space and emit `expired` changes. `clear()` removes
everything in a collection and emits a `clear` change.

TTL uses the store clock. Tests can pass a deterministic clock to
`MemoryDocumentStore.open`, `RawSqliteOptions`, or `RawWebDocumentStore.open`.

## Transactions

```dart
await store.transaction((tx) async {
  final users = tx.collection<User>('users');
  await users.put('u1', first);
  await users.put('u2', second);
});
```

- Operations on `tx.collection(...)` are part of the transaction.
- A `collection` handle created before the transaction can also be used inside
  it on SQLite and web; memory requires the transaction handle.
- Nested transactions use savepoints (SQLite) or snapshots (memory/web). An
  inner rollback leaves the outer transaction alive.
- Changes are emitted only after the outermost commit.
- Public operations from outside a transaction either wait for it (web) or fail
  fast with `VALIDATION_FAILED` (memory/SQLite) so dirty reads cannot slip in.

`tx.execute(sql, params)` is SQLite-only. Memory and web throw
`UNSUPPORTED_CAPABILITY`.

## Watch

```dart
final subscription = users
    .watch(RawQuery(where: RawWhere.eq('role', 'admin')))
    .listen((documents) => setState(() => admins = documents));

await subscription.cancel();
```

`watch` evaluates the query immediately and then after every committed change
to that collection. Results are deduplicated by id, value, and update time, so
unrelated writes do not cause rebuild storms. Changes are local to the store
instance; cross-isolate or multi-tab synchronization is not included.

Use `collection.changes` for a raw stream of `put`, `delete`, `expired`, and
`clear` events.

## Migrations

```dart
final store = await RawSqliteDocumentStore.open(
  path,
  cipherKey: key,
  options: RawStorageOptions(
    version: 3,
    onCreate: (tx) async {
      final settings = tx.collection<Json>('settings');
      await settings.put('defaults', <String, dynamic>{'theme': 'system'});
    },
    migrations: <RawMigration>[
      RawMigration(2, (tx) async {
        final users = tx.collection<Json>('users');
        await users.put('seed', <String, dynamic>{'role': 'admin'});
      }),
      RawMigration(3, (tx) async {
        // Backfills, renames, or cleanup.
      }),
    ],
  ),
);
```

Rules:

- Version starts at 1. `onCreate` runs once on a new database.
- Migrations must be strictly increasing and end at `version`.
- Each migration runs in a transaction; a failure aborts the open.
- Opening a newer database with an older app throws `MIGRATION_FAILED`.
- Migrations may use `tx.collection(...)` to read and write documents, and
  `tx.execute(...)` on SQLite for custom SQL.

## SQLite and SQLCipher

```dart
import 'package:raw_lib/storage_sqlite.dart';

final store = await RawSqliteDocumentStore.open(
  '$supportDir/rawly.db',
  cipherKey: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
  sqliteOptions: const RawSqliteOptions(readOnly: false),
);
```

Add `sqlcipher_flutter_libs` to the app. It replaces the bundled SQLite with
SQLCipher on Android, iOS, macOS, Windows, and Linux. For an explicitly
plaintext database, add `sqlite3_flutter_libs` instead; do not add both.

Security behavior:

- A key without SQLCipher fails with `CIPHER_UNAVAILABLE`; there is no silent
  plaintext fallback.
- A wrong key fails with `INVALID_KEY` before any schema is read.
- `allowPlaintext: true` is the explicit development override; the default
  refuses to open without a key.
- SQL is always parameterized. Field names are validated and never interpolated
  from user input.
- `trusted_schema` is disabled where supported.
- `cipher_memory_security` is enabled on SQLCipher builds that support it.

Schema layout:

- one table per collection: `raw_collection_<name>`;
- columns `id`, `doc`, `created_at`, `updated_at`, `expires_at`;
- a `raw_meta` table stores the schema version.

`sqlite3.open` uses the platform library. In tests, `:memory:` works with
`RawSqliteOptions(allowPlaintext: true)`; encryption tests are skipped unless
SQLCipher is linked.

## Encrypted web storage

```dart
import 'package:raw_lib/storage_web.dart';

final store = await RawWebDocumentStore.open(
  'app',
  key: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
);
```

- AES-256-GCM per document with a random 96-bit nonce.
- Additional authenticated data binds the ciphertext to `collection:id`, so a
  document cannot be moved to another id or collection.
- A `key_check` record detects a wrong key at open before any document is
  decrypted.
- The key is required; there is no plaintext mode.
- V1 ciphertext format: `v1.<base64url(nonce | ciphertext | mac)>`.

What is not encrypted: database name, collection name, document id, timestamps,
TTL deadline, and document count. IndexedDB needs those for keying, ordering,
and pruning. Do not put secrets in ids or collection names.

Queries run in Dart after decryption. This is correct and simple, but it is not
an index-backed query engine: each query scans the collection. Use smaller
collections or memory caches for very large datasets.

Transactions buffer encrypted writes and commit them in one IndexedDB
readwrite transaction. Nested transactions use snapshots. Reads inside the
transaction see buffered writes.

## Security model

**Keys**

- A `RawStorageKey` is exactly 32 bytes and redacts itself in `toString`.
- The storage layer never persists, logs, or returns the key.
- Keep keys in `flutter_secure_storage` (or the platform keystore/keychain).
- Rotate with `store.rekey(newKey)`. SQLite uses `PRAGMA rekey` (SQLCipher only);
  web decrypts every record first, then rewrites all records and the key check in
  one transaction. Plaintext SQLite rejects rekeying.
- Wipe app data on logout: `clear()` every collection and delete the database.

**Inputs**

- Collection names, ids, field paths, TTLs, limits, and offsets are validated
  before use.
- Reserved prototype keys are rejected.
- Documents are JSON-validated and size-capped.
- SQL uses parameters; web filters are values, not strings.

**Fail closed**

- SQLite refuses to open without a key unless plaintext is explicitly allowed.
- A requested key without SQLCipher is an error, not a downgrade.
- Web requires a key.
- Wrong keys, failed authentication, corrupt rows, and invalid ciphertext throw
  instead of returning partial data.

**Known limitations**

- SQLite metadata is inside the encrypted database; web metadata is not.
- Non-unique indexes are not used by the web backend.
- Changes are per store instance; there is no multi-tab or multi-isolate change
  bus yet.
- The SQLCipher native library is an app dependency; this package does not bundle
  a second SQLite build.
- `tx.execute` is SQLite-only.

## Backend differences

| Feature | Memory | SQLite | Web |
|---|---|---|---|
| Typed CRUD | yes | yes | yes |
| Nested-field queries | yes | yes (JSON1) | yes (Dart) |
| Unique indexes | yes | yes | yes |
| Non-unique indexes | ignored | real SQL index | ignored |
| Transactions | snapshots | savepoints | buffered overlay |
| TTL | yes | yes | yes |
| Watch | yes | yes | yes |
| Migrations | yes | yes | yes |
| Rekey | no | SQLCipher only | yes |
| Encryption | none | SQLCipher | AES-256-GCM |
| Query cost | in-memory scan | indexed SQL | decrypt + scan |
| Max document | 1 MiB | 1 MiB | 1 MiB |
| Persistence | no | yes | yes |

Choose:

- **memory** for tests, previews, caches, and ephemeral screens;
- **SQLite/SQLCipher** for mobile and desktop app data;
- **encrypted IndexedDB** for web app data that must not sit in plaintext.
