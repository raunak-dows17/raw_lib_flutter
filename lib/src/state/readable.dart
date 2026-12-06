import 'package:meta/meta.dart';

import 'disposable.dart';

/// A read-only reactive value.
///
/// Reading [value] inside a [RawBuilder], [RawComputed], or [RawEffect]
/// subscribes the surrounding computation to this value.
abstract interface class Readable<T> {
  /// The current value.
  T get value;

  /// Calls [onData] whenever the value changes.
  ///
  /// Pass `fireImmediately: true` to receive the current value before the
  /// subscription starts.
  RawSubscription listen(
    void Function(T value) onData, {
    bool fireImmediately = false,
  });
}

/// A cancellable listener registration.
class RawSubscription {
  /// Creates a subscription.
  RawSubscription(this._onCancel);

  final void Function()? _onCancel;
  bool _active = true;

  /// True until [cancel] is called.
  bool get isActive => _active;

  /// Stops receiving updates.
  void cancel() {
    if (!_active) return;
    _active = false;
    _onCancel?.call();
  }
}

/// Receives dependency reads while a reactive computation is running.
abstract interface class RawTrackingContext {
  /// Records that [readable] was read.
  void track(Readable<Object?> readable);
}

RawTrackingContext? _activeTrackingContext;

/// The context currently collecting dependencies, if any.
@internal
RawTrackingContext? get rawTrackingContext => _activeTrackingContext;

/// Installs [context] and returns the previous context.
@internal
RawTrackingContext? setRawTrackingContext(RawTrackingContext? context) {
  final previous = _activeTrackingContext;
  _activeTrackingContext = context;
  return previous;
}

/// Records a dependency read for the active computation.
@internal
void trackRawDependency(Readable<Object?> readable) {
  _activeTrackingContext?.track(readable);
}

/// A base class for objects that can be read and listened to.
abstract class RawNotifier<T> implements Readable<T>, RawDisposable {
  final List<void Function(T value)> _listeners = <void Function(T value)>[];

  /// The value returned to immediate listeners without starting a new
  /// dependency read.
  @protected
  T get current;

  /// True while at least one listener is registered.
  @protected
  bool get hasListeners => _listeners.isNotEmpty;

  /// Called when the first listener is added.
  @protected
  void onListenerAdded() {}

  /// Called when the last listener is removed.
  @protected
  void onListenerRemoved() {}

  @override
  RawSubscription listen(
    void Function(T value) onData, {
    bool fireImmediately = false,
  }) {
    if (fireImmediately) onData(current);
    if (_listeners.isEmpty) onListenerAdded();
    _listeners.add(onData);
    return RawSubscription(() {
      final removed = _listeners.remove(onData);
      if (removed && _listeners.isEmpty) onListenerRemoved();
    });
  }

  /// Sends [value] to every current listener.
  @protected
  void notifyListeners(T value) {
    for (final listener in List<void Function(T value)>.of(_listeners)) {
      listener(value);
    }
  }

  @override
  void dispose() {
    _listeners.clear();
  }
}
