/// SQLite and SQLCipher storage for mobile and desktop.
///
/// This entry point links native SQLite. Never import it from a web build.
/// Use `package:raw_lib/storage.dart` for the backend-neutral API and
/// `package:raw_lib/storage_web.dart` on the web.
///
/// Add `sqlcipher_flutter_libs` to the app to enable encryption, then open the
/// store with a [RawStorageKey]. Without SQLCipher a key fails closed with
/// `CIPHER_UNAVAILABLE`.
library;

export 'src/storage/core.dart';
export 'src/storage/sqlite.dart';
