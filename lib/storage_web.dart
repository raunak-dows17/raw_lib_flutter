/// Encrypted IndexedDB storage for the web.
///
/// The backend requires a [RawStorageKey] and never writes a plaintext document
/// body. Metadata (collection, id, timestamps) is stored in plaintext so
/// IndexedDB can order and prune records.
///
/// ```dart
/// final store = await RawWebDocumentStore.open(
///   'app',
///   key: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
/// );
/// ```
library;

export 'package:idb_shim/idb.dart' show IdbFactory;

export 'src/storage/core.dart';
export 'src/storage/web.dart';
