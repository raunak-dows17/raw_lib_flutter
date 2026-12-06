import 'package:idb_shim/idb_browser.dart';

import 'core.dart';

/// The browser IndexedDB factory.
///
/// Unlike `idbFactoryBrowser`, this never falls back to an in-memory database:
/// silently losing persistence is worse than failing the open.
IdbFactory rawWebIdbFactory() {
  if (!idbFactoryNativeSupported) {
    throw const RawStorageException(
      'UNSUPPORTED_CAPABILITY',
      'IndexedDB is not available in this browser',
    );
  }
  return idbFactoryNative;
}
