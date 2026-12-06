import 'readable.dart';

/// A cancellation signal passed to [RawCommand] bodies.
class RawCancellationToken {
  bool _cancelled = false;
  Object? _reason;
  final List<void Function(Object? reason)> _listeners =
      <void Function(Object? reason)>[];

  /// True once [cancel] has been called.
  bool get isCancelled => _cancelled;

  /// Why the token was cancelled, if a reason was given.
  Object? get reason => _reason;

  /// Cancels the token and notifies listeners once.
  void cancel([Object? reason]) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    final listeners = List<void Function(Object? reason)>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener(reason);
    }
  }

  /// Registers [onCancel]. Calls it immediately when already cancelled.
  RawSubscription onCancel(void Function(Object? reason) onCancel) {
    if (_cancelled) {
      onCancel(_reason);
      return RawSubscription(() {});
    }
    _listeners.add(onCancel);
    return RawSubscription(() => _listeners.remove(onCancel));
  }

  /// Throws [RawCancelledException] when the token is cancelled.
  void throwIfCancelled() {
    if (_cancelled) throw RawCancelledException(_reason);
  }
}

/// Thrown by code that checks [RawCancellationToken.throwIfCancelled].
class RawCancelledException implements Exception {
  /// Creates a cancellation exception.
  const RawCancelledException([this.reason]);

  /// Why the operation was cancelled.
  final Object? reason;

  @override
  String toString() {
    final suffix = reason == null ? '' : ': $reason';
    return 'RawCancelledException$suffix';
  }
}
