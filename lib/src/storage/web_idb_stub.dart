import 'package:idb_shim/idb.dart';

import 'core.dart';

/// Throws on platforms without IndexedDB.
IdbFactory rawWebIdbFactory() {
  throw const RawStorageException(
    'UNSUPPORTED_CAPABILITY',
    'IndexedDB is only available on the web. Pass an IdbFactory in tests.',
  );
}
