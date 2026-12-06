import 'dart:async';

/// Something with a lifecycle that can be released.
///
/// `dispose` may be synchronous (returning `void`) or asynchronous.
abstract interface class RawDisposable {
  /// Releases resources held by this object.
  FutureOr<void> dispose();
}
