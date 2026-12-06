import 'readable.dart';
import 'value.dart';

/// Receives lifecycle and state events from the state framework.
///
/// Attach one observer to a root [RawScope] to trace an app without a global
/// static. All callbacks are optional.
class RawObserver {
  /// Creates an observer.
  const RawObserver();

  /// A store was created and attached to a scope.
  void onStoreCreated(Object store) {}

  /// A store received its first `onReady` callback.
  void onStoreReady(Object store) {}

  /// A store was disposed.
  void onStoreDisposed(Object store) {}

  /// A [RawStateStore] emitted a state.
  void onStateChanged(Object store, Object? state) {}

  /// A reactive value changed.
  void onValueChanged(
    Readable<Object?> value,
    Object? previous,
    Object? next,
  ) {}

  /// A command moved to a new async state.
  void onCommandStateChanged(Object command, Object? state) {}

  /// An emit or guarded action was dropped because its store was disposed.
  void onDroppedEmit(Object store, Object? state) {}

  /// An asynchronous operation failed.
  void onError(Object? store, Object error, StackTrace stackTrace) {}

  /// A store received a [RawAction].
  void onAction(Object store, Object action) {}
}

/// A development observer that logs lifecycle and state transitions.
///
/// Values are redacted by default. Do not enable [verbose] in production if
/// values may contain personal or secret data.
class RawLoggingObserver extends RawObserver {
  /// Creates a logging observer.
  const RawLoggingObserver({
    this.verbose = false,
    this.redactValues = true,
    this.logName = 'raw_lib.state',
  });

  /// Logs values in addition to type transitions.
  final bool verbose;

  /// Replaces values with `<redacted>` in logs.
  final bool redactValues;

  /// Logger name passed to `dart:developer`.
  final String logName;

  void _log(String message) {
    // ignore: avoid_print
    print('[$logName] $message');
  }

  String _valueLabel(Readable<Object?> value) {
    if (value is RawValue<Object?>) {
      return value.debugName ?? value.runtimeType.toString();
    }
    return value.runtimeType.toString();
  }

  @override
  void onStoreCreated(Object store) {
    _log('${store.runtimeType} created');
  }

  @override
  void onStoreReady(Object store) {
    _log('${store.runtimeType} ready');
  }

  @override
  void onStoreDisposed(Object store) {
    _log('${store.runtimeType} disposed');
  }

  @override
  void onStateChanged(Object store, Object? state) {
    final detail = verbose ? ': $state' : '';
    _log('${store.runtimeType} → ${state.runtimeType}$detail');
  }

  @override
  void onValueChanged(
    Readable<Object?> value,
    Object? previous,
    Object? next,
  ) {
    final label = _valueLabel(value);
    if (redactValues) {
      _log('$label changed');
    } else {
      _log('$label: $previous → $next');
    }
  }

  @override
  void onCommandStateChanged(Object command, Object? state) {
    _log('${command.runtimeType} → ${state.runtimeType}');
  }

  @override
  void onDroppedEmit(Object store, Object? state) {
    _log(
        '${store.runtimeType} dropped emit after dispose: ${state.runtimeType}');
  }

  @override
  void onError(Object? store, Object error, StackTrace stackTrace) {
    _log('${store?.runtimeType ?? 'raw_lib'} error: $error');
  }

  @override
  void onAction(Object store, Object action) {
    _log('${store.runtimeType} action: ${action.runtimeType}');
  }
}
