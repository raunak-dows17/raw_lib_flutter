/// Typed, reactive document storage.
///
/// The memory backend is available everywhere. Platform backends live in
/// focused entry points so they never reach the wrong build:
///
/// - `package:raw_lib/storage_sqlite.dart` — SQLite/SQLCipher on mobile and
///   desktop.
/// - `package:raw_lib/storage_web.dart` — encrypted IndexedDB on the web.
///
/// ```dart
/// final store = await MemoryDocumentStore.open();
/// final users = store.collection<User>(
///   'users',
///   codec: userCodec,
///   indexes: <RawIndex>[RawIndex(<String>['email'], unique: true)],
/// );
///
/// await users.put('u1', user);
/// final page = await users.query(
///   RawQuery(
///     where: RawWhere.eq('role', 'admin'),
///     orderBy: <RawOrder>[RawOrder.desc('createdAt')],
///     limit: 20,
///   ),
/// );
/// ```
library;

export 'src/storage/core.dart';
export 'src/storage/memory.dart';
