/// Batches reactive notifications so a group of writes produces one update.
///
/// ```dart
/// RawTransaction.run(() {
///   first.value = 1;
///   second.value = 2;
/// });
/// ```
///
/// Each notifier is flushed at most once per transaction. Nested transactions
/// flush when the outermost one ends. Transactions are synchronous; do not
/// `await` inside one.
class RawTransaction {
  RawTransaction._();

  static int _depth = 0;
  static final List<void Function()> _pending = <void Function()>[];
  static final Set<Object> _pendingKeys = <Object>{};

  /// True while a transaction is open.
  static bool get isBatching => _depth > 0;

  /// Runs [action] and flushes notifications when the outermost transaction
  /// closes.
  static void run(void Function() action) {
    _depth++;
    try {
      action();
    } finally {
      _depth--;
      if (_depth == 0) _flush();
    }
  }

  /// Queues [notification] for [key], or runs it immediately outside a
  /// transaction.
  static void schedule(Object key, void Function() notification) {
    if (_depth == 0) {
      notification();
      return;
    }
    if (_pendingKeys.add(key)) _pending.add(notification);
  }

  /// Flushes any queued notifications. Does nothing inside a transaction.
  static void flush() {
    if (_depth == 0) _flush();
  }

  static void _flush() {
    if (_pending.isEmpty) return;

    final pending = List<void Function()>.of(_pending);
    _pending.clear();
    _pendingKeys.clear();

    Object? firstError;
    StackTrace? firstStack;
    for (final notification in pending) {
      try {
        notification();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStack ??= stackTrace;
      }
    }

    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStack!);
    }
  }
}
