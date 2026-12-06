import 'dart:async';

import 'package:meta/meta.dart';

import 'action.dart';
import 'async_value.dart';
import 'command.dart';
import 'computed.dart';
import 'disposable.dart';
import 'errors.dart';
import 'observer.dart';
import 'readable.dart';
import 'scope.dart';
import 'value.dart';
import 'worker.dart';

/// The base class for app state.
///
/// A store owns reactive values, lifecycle hooks, workers, commands, and
/// subscriptions. Create it through a [RawScope] so the scope can dispose it:
///
/// ```dart
/// final scope = RawScope.root()
///   ..putLazy<CounterStore>((_) => CounterStore());
///
/// final counter = scope.read<CounterStore>();
/// counter.count.value++;
/// ```
abstract class RawStore implements RawDisposable {
  RawScope? _scope;
  bool _initialized = false;
  bool _mounted = false;
  bool _ready = false;
  bool _disposed = false;

  final List<RawSubscription> _subscriptions = <RawSubscription>[];
  final List<RawWorker> _workers = <RawWorker>[];
  final List<RawCommand<Object?>> _commands = <RawCommand<Object?>>[];
  final List<RawDisposable> _owned = <RawDisposable>[];

  /// The scope that owns this store.
  ///
  /// Throws [RawStateException] when the store was created directly instead of
  /// through a scope.
  RawScope get scope {
    final scope = _scope;
    if (scope == null) {
      throw RawStateException(
        '$runtimeType is not attached to a RawScope. '
        'Create it through scope.put/putLazy, or call init() for a standalone '
        'test.',
      );
    }
    return scope;
  }

  /// The observer attached to the owning scope.
  RawObserver get observer => _scope?.observer ?? const RawObserver();

  /// True until [dispose] is called.
  bool get mounted => _mounted;

  /// True after [ready] has run.
  bool get isReady => _ready;

  /// Whether this store has been initialised.
  bool get isInitialized => _initialized;

  /// Called once when the store is attached to a scope.
  ///
  /// Start synchronous setup here. Kick off async work with a command.
  @protected
  void onInit() {}

  /// Called after the first frame in Flutter, or when the scope is marked
  /// ready in pure Dart tests.
  @protected
  void onReady() {}

  /// Called when the store is disposed. May be async.
  @protected
  FutureOr<void> onDispose() {}

  /// Initialises the store. The scope calls this automatically.
  void init() {
    if (_initialized) return;
    _initialized = true;
    _mounted = true;
    onInit();
  }

  /// Marks the store ready. The scope calls this automatically.
  void ready() {
    if (!_mounted || _ready) return;
    _ready = true;
    onReady();
  }

  /// Attaches this store to [scope]. Internal to the scope.
  @internal
  void attach(RawScope scope) {
    final existing = _scope;
    if (existing != null && !identical(existing, scope)) {
      throw RawScopeException.storeAlreadyAttached(runtimeType);
    }
    _scope = scope;
    init();
  }

  /// Registers [disposable] for disposal with this store.
  void own(RawDisposable disposable) {
    if (_disposed) {
      unawaited(
        Future<void>.sync(() async {
          await disposable.dispose();
        }),
      );
      return;
    }
    _owned.add(disposable);
  }

  /// Creates a reactive value owned by this store.
  RawValue<T> obs<T>(T initial, {String? name}) {
    final value = RawValue<T>(initial, debugName: name);
    own(value);
    var previous = initial;
    listen(value, (next) {
      observer.onValueChanged(value, previous, next);
      previous = next;
    });
    return value;
  }

  /// Creates a lazy computed value owned by this store.
  RawComputed<T> computed<T>(T Function() compute, {String? name}) {
    final value = RawComputed<T>(compute, debugName: name);
    own(value);
    return value;
  }

  /// Listens to [source] and cancels the subscription with this store.
  RawSubscription listen<T>(
    Readable<T> source,
    void Function(T value) onData, {
    bool fireImmediately = false,
  }) {
    final subscription = source.listen(
      onData,
      fireImmediately: fireImmediately,
    );
    _subscriptions.add(subscription);
    return subscription;
  }

  /// Listens to a [Stream] and cancels the subscription with this store.
  RawSubscription listenStream<T>(
    Stream<T> stream,
    void Function(T value) onData,
  ) {
    final subscription = stream.listen(onData);
    final raw = RawSubscription(subscription.cancel);
    _subscriptions.add(raw);
    return raw;
  }

  /// Creates an async command owned by this store.
  RawCommand<T> command<T>({
    RawCommandMode mode = RawCommandMode.restartable,
    RawAsyncValue<T>? state,
    String? name,
  }) {
    final command = RawCommand<T>(
      mode: mode,
      state: state,
      observer: observer,
      owner: this,
      debugName: name,
    );
    _commands.add(command);
    return command;
  }

  /// Runs [action] on every change of [source].
  RawWorker ever<T>(Readable<T> source, void Function(T value) action) {
    return _trackWorker(RawWorker.ever(source, action));
  }

  /// Runs [action] on the first change of [source].
  RawWorker once<T>(Readable<T> source, void Function(T value) action) {
    return _trackWorker(RawWorker.once(source, action));
  }

  /// Debounces changes from [source].
  RawWorker debounce<T>(
    Readable<T> source,
    void Function(T value) action, {
    required Duration duration,
  }) {
    return _trackWorker(
      RawWorker.debounce(source, action, duration: duration),
    );
  }

  /// Throttles changes from [source] to one per [duration].
  RawWorker interval<T>(
    Readable<T> source,
    void Function(T value) action, {
    required Duration duration,
  }) {
    return _trackWorker(
      RawWorker.interval(source, action, duration: duration),
    );
  }

  RawWorker _trackWorker(RawWorker worker) {
    _workers.add(worker);
    return worker;
  }

  /// Dispatches [action] to [reduce] and the observer.
  void dispatch(RawAction action) {
    if (!_mounted) {
      observer.onDroppedEmit(this, action);
      return;
    }
    observer.onAction(this, action);
    reduce(action);
  }

  /// Handles a dispatched action. Override when using [RawAction].
  @protected
  void reduce(RawAction action) {
    throw UnimplementedError(
      '$runtimeType.dispatch() was called, but reduce() is not implemented.',
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _mounted = false;

    final currentObserver = observer;

    for (final subscription in _subscriptions.reversed) {
      subscription.cancel();
    }
    _subscriptions.clear();

    for (final worker in _workers.reversed) {
      worker.cancel();
    }
    _workers.clear();

    for (final command in _commands.reversed) {
      await command.dispose();
    }
    _commands.clear();

    try {
      await onDispose();
    } catch (error, stackTrace) {
      currentObserver.onError(this, error, stackTrace);
    }

    for (final disposable in _owned.reversed) {
      try {
        await disposable.dispose();
      } catch (error, stackTrace) {
        currentObserver.onError(this, error, stackTrace);
      }
    }
    _owned.clear();

    currentObserver.onStoreDisposed(this);
    _scope = null;
  }
}

/// A store with one immutable state value, similar to a Cubit.
///
/// Emitting the same state twice still notifies listeners by default. Pass
/// `distinct: true` to suppress equal states.
abstract class RawStateStore<S> extends RawStore {
  /// Creates a state store.
  RawStateStore(S initial, {bool distinct = false})
      : _state = RawValue<S>(
          initial,
          distinct: distinct,
          debugName: 'state',
        );

  final RawValue<S> _state;

  /// The current state, read-only to the UI.
  Readable<S> get state => _state;

  /// The current state value.
  S get currentState => _state.value;

  /// Emits [next].
  ///
  /// After disposal this is a no-op in release builds and an assertion failure
  /// in debug builds. Commands handle this automatically; manual async code
  /// should still prefer a command.
  @protected
  void emit(S next) {
    if (!_mounted) {
      observer.onDroppedEmit(this, next);
      assert(false, '$runtimeType.emit() called after the store was disposed');
      return;
    }
    _state.value = next;
    observer.onStateChanged(this, next);
  }
}
