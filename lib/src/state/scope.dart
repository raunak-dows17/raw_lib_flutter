import 'dart:async';

import 'disposable.dart';
import 'errors.dart';
import 'observer.dart';
import 'store.dart';

/// Creates a dependency from its owning scope.
typedef RawFactory<T> = T Function(RawScope scope);

/// A compile-time typed key for a dependency.
///
/// Use keys when two instances of the same type need names, or when you want
/// the registration and lookup to be explicit:
///
/// ```dart
/// const clientKey = RawKey<RawLibClient>('client');
/// scope.putKey(clientKey, client);
/// final client = scope.readKey(clientKey);
/// ```
class RawKey<T extends Object> {
  /// Creates a key.
  const RawKey(this.name);

  /// The key name.
  final String name;

  @override
  bool operator ==(Object other) => other is RawKey<T> && other.name == name;

  @override
  int get hashCode => Object.hash(T, name);

  @override
  String toString() => 'RawKey<$T>($name)';
}

class _TypeKey {
  const _TypeKey(this.type, this.name);

  final Type type;
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is _TypeKey && other.type == type && other.name == name;

  @override
  int get hashCode => Object.hash(type, name);

  @override
  String toString() => name == null ? '$type' : '$type(name: $name)';
}

class _Registration {
  _Registration.instance(this.value, {required this.dispose})
      : create = null,
        isFactory = false;

  _Registration.lazy(this.create, {required this.dispose})
      : value = null,
        isFactory = false;

  _Registration.factory(this.create)
      : value = null,
        dispose = false,
        isFactory = true;

  Object? value;
  final Object Function(RawScope scope)? create;
  final bool isFactory;
  final bool dispose;
  bool creating = false;
}

/// A hierarchical dependency container and store owner.
///
/// There is no global static registry. A root scope is created at app startup
/// and passed explicitly (or provided by `RawScopeProvider` in Flutter).
///
/// ```dart
/// final scope = RawScope.root()
///   ..put(RawLibClient(baseUrl: 'https://api.example.com'))
///   ..putLazy<CounterStore>((_) => CounterStore());
///
/// final counter = scope.read<CounterStore>();
/// ```
class RawScope implements RawDisposable {
  /// Creates a root scope.
  RawScope.root({RawObserver? observer})
      : parent = null,
        observer = observer ?? const RawObserver();

  /// Creates a child scope that falls back to [parent].
  RawScope.child(RawScope parent, {RawObserver? observer})
      : parent = parent,
        observer = observer ?? parent.observer {
    parent._children.add(this);
  }

  /// Creates an isolated scope for tests.
  factory RawScope.test({
    RawObserver? observer,
    void Function(RawScope scope)? setup,
  }) {
    final scope = RawScope.root(observer: observer);
    setup?.call(scope);
    return scope;
  }

  /// The parent scope, or `null` for a root.
  final RawScope? parent;

  /// The observer shared by this scope and its children.
  final RawObserver observer;

  final Map<Object, _Registration> _registrations = <Object, _Registration>{};
  final List<RawDisposable> _owned = <RawDisposable>[];
  final Set<RawScope> _children = <RawScope>{};
  final Set<Object> _resolving = <Object>{};
  final List<RawStore> _stores = <RawStore>[];

  bool _disposed = false;
  bool _ready = false;

  /// True after [dispose].
  bool get isDisposed => _disposed;

  /// Creates and registers a child scope.
  RawScope createChild({RawObserver? observer}) {
    _ensureOpen();
    return RawScope.child(this, observer: observer);
  }

  /// Registers an existing [instance].
  ///
  /// Set [replace] to overwrite a previous registration. When [dispose] is
  /// true, the scope disposes the instance with itself.
  void put<T extends Object>(
    T instance, {
    String? name,
    bool dispose = true,
    bool replace = false,
  }) {
    _put(
      _TypeKey(T, name),
      _Registration.instance(instance, dispose: dispose),
      replace: replace,
    );
  }

  /// Registers an existing [instance] under a typed [key].
  void putKey<T extends Object>(
    RawKey<T> key,
    T instance, {
    bool dispose = true,
    bool replace = false,
  }) {
    _put(
      key,
      _Registration.instance(instance, dispose: dispose),
      replace: replace,
    );
  }

  /// Registers a lazy singleton created on first read.
  void putLazy<T extends Object>(
    RawFactory<T> create, {
    String? name,
    bool dispose = true,
    bool replace = false,
  }) {
    _put(
      _TypeKey(T, name),
      _Registration.lazy(
        (scope) => create(scope),
        dispose: dispose,
      ),
      replace: replace,
    );
  }

  /// Registers a lazy singleton under a typed [key].
  void putLazyKey<T extends Object>(
    RawKey<T> key,
    RawFactory<T> create, {
    bool dispose = true,
    bool replace = false,
  }) {
    _put(
      key,
      _Registration.lazy(
        (scope) => create(scope),
        dispose: dispose,
      ),
      replace: replace,
    );
  }

  /// Registers a factory that creates a new instance on every read.
  ///
  /// The caller owns the returned instance. Factories are intended for
  /// short-lived objects, not stores.
  void putFactory<T extends Object>(
    RawFactory<T> create, {
    String? name,
    bool replace = false,
  }) {
    _put(
      _TypeKey(T, name),
      _Registration.factory((scope) => create(scope)),
      replace: replace,
    );
  }

  /// Registers a factory under a typed [key].
  void putFactoryKey<T extends Object>(
    RawKey<T> key,
    RawFactory<T> create, {
    bool replace = false,
  }) {
    _put(
      key,
      _Registration.factory((scope) => create(scope)),
      replace: replace,
    );
  }

  /// Reads a registered instance, creating it lazily when needed.
  T read<T extends Object>({String? name}) {
    return _read<T>(_TypeKey(T, name), required: true)!;
  }

  /// Reads a registered instance under a typed [key].
  T readKey<T extends Object>(RawKey<T> key) {
    return _read<T>(key, required: true)!;
  }

  /// Reads a registered instance, or returns `null` when missing.
  T? maybeRead<T extends Object>({String? name}) {
    return _read<T>(_TypeKey(T, name), required: false);
  }

  /// Reads a registered instance under a typed [key], or returns `null`.
  T? maybeReadKey<T extends Object>(RawKey<T> key) {
    return _read<T>(key, required: false);
  }

  /// True when this scope or a parent can resolve [T].
  bool contains<T extends Object>({String? name}) {
    return _contains(_TypeKey(T, name));
  }

  /// True when this scope or a parent can resolve [key].
  bool containsKey<T extends Object>(RawKey<T> key) {
    return _contains(key);
  }

  /// Removes and disposes a local registration.
  void remove<T extends Object>({String? name}) {
    _remove(_TypeKey(T, name));
  }

  /// Removes and disposes a local registration under a typed [key].
  void removeKey<T extends Object>(RawKey<T> key) {
    _remove(key);
  }

  /// Marks every initialised store ready.
  ///
  /// `RawApp` calls this after the first frame. In pure Dart tests, call it
  /// manually when you need `onReady`.
  void ready() {
    _ensureOpen();
    if (_ready) return;
    _ready = true;
    for (final store in List<RawStore>.of(_stores)) {
      _readyStore(store);
    }
  }

  /// Disposes child scopes first, then every owned instance in reverse order.
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    for (final child in List<RawScope>.of(_children).reversed) {
      try {
        await child.dispose();
      } catch (error, stackTrace) {
        observer.onError(child, error, stackTrace);
      }
    }
    _children.clear();

    for (final disposable in List<RawDisposable>.of(_owned).reversed) {
      try {
        await disposable.dispose();
      } catch (error, stackTrace) {
        observer.onError(disposable, error, stackTrace);
      }
    }
    _owned.clear();
    _registrations.clear();
    _stores.clear();
    _resolving.clear();
    parent?._children.remove(this);
  }

  void _put(Object key, _Registration registration, {required bool replace}) {
    _ensureOpen();
    final existing = _registrations[key];
    if (existing != null && !replace) {
      throw RawStateException(
        'A registration for $key already exists. Pass replace: true to '
        'overwrite it.',
      );
    }
    if (existing != null) {
      _disposeRegistration(existing);
    }

    final instance = registration.value;
    if (instance is RawStore) {
      try {
        instance.attach(this);
      } catch (error) {
        throw RawScopeException.storeAlreadyAttached(instance.runtimeType);
      }
      _stores.add(instance);
      observer.onStoreCreated(instance);
      if (_ready) {
        scheduleMicrotask(() {
          if (!_disposed) _readyStore(instance);
        });
      }
    }

    _registrations[key] = registration;
    if (registration.dispose && instance is RawDisposable) {
      _owned.add(instance);
    }
  }

  T? _read<T extends Object>(Object key, {required bool required}) {
    _ensureOpen();

    final registration = _registrations[key];
    if (registration == null) {
      final parent = this.parent;
      if (parent != null) return parent._read<T>(key, required: required);
      if (!required) return null;
      throw RawScopeException.missing(T, _nameOf(key), _registeredLabels());
    }

    if (registration.isFactory) {
      return registration.create!(this) as T;
    }

    final existing = registration.value;
    if (existing != null) return existing as T;

    if (_resolving.contains(key)) {
      throw RawScopeException.cycle(T, _nameOf(key));
    }

    _resolving.add(key);
    registration.creating = true;
    Object? created;
    try {
      created = registration.create!(this);
      registration.value = created;

      if (created is RawStore) {
        final store = created;
        store.attach(this);
        _stores.add(store);
        observer.onStoreCreated(store);
        if (_ready) {
          scheduleMicrotask(() {
            if (!_disposed) _readyStore(store);
          });
        }
      }

      if (registration.dispose && created is RawDisposable) {
        _owned.add(created);
      }

      return created as T;
    } catch (error) {
      registration.value = null;
      if (created is RawStore) {
        _stores.remove(created);
        unawaited(created.dispose());
      }
      rethrow;
    } finally {
      _resolving.remove(key);
      registration.creating = false;
    }
  }

  bool _contains(Object key) {
    if (_registrations.containsKey(key)) return true;
    return parent?._contains(key) ?? false;
  }

  void _remove(Object key) {
    _ensureOpen();
    final registration = _registrations.remove(key);
    if (registration == null) return;
    _disposeRegistration(registration);
  }

  void _disposeRegistration(_Registration registration) {
    final value = registration.value;
    if (value == null) return;

    if (value is RawStore) {
      _stores.remove(value);
    }

    if (registration.dispose && value is RawDisposable) {
      _owned.remove(value);
      unawaited(
        Future<void>.sync(() async {
          await value.dispose();
        }),
      );
    }
  }

  void _readyStore(RawStore store) {
    if (!store.mounted || store.isReady) return;
    store.ready();
    observer.onStoreReady(store);
  }

  List<String> _registeredLabels() {
    final labels = <String>[];

    void collect(RawScope? scope) {
      if (scope == null) return;
      labels.addAll(
        scope._registrations.keys.map((key) {
          if (key is _TypeKey) return key.toString();
          return key.toString();
        }),
      );
      collect(scope.parent);
    }

    collect(this);
    return labels;
  }

  String? _nameOf(Object key) {
    if (key is _TypeKey) return key.name;
    if (key is RawKey<Object>) return key.name;
    return null;
  }

  void _ensureOpen() {
    if (_disposed) throw RawScopeException.disposed();
  }
}
