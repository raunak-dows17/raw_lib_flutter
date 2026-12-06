/// Base class for errors raised by the state, scope, and router layer.
class RawStateException implements Exception {
  /// Creates a state exception.
  const RawStateException(this.message, {this.cause});

  /// Human-readable description.
  final String message;

  /// The underlying error, when there is one.
  final Object? cause;

  @override
  String toString() {
    final suffix = cause == null ? '' : ' (caused by $cause)';
    return 'RawStateException: $message$suffix';
  }
}

/// A dependency could not be registered, found, or created.
class RawScopeException extends RawStateException {
  /// Creates a scope exception.
  const RawScopeException(super.message, {super.cause});

  /// No instance or factory was registered for [type].
  factory RawScopeException.missing(
    Type type,
    String? name,
    Iterable<String> registered,
  ) {
    final label = name == null ? '$type' : '$type (name: $name)';
    final available = registered.isEmpty ? 'none' : registered.join(', ');
    return RawScopeException(
      'No registration for $label. Registered: $available',
    );
  }

  /// A lazy factory asked for itself while it was being created.
  factory RawScopeException.cycle(Type type, String? name) {
    final label = name == null ? '$type' : '$type (name: $name)';
    return RawScopeException('Circular dependency while creating $label');
  }

  /// The scope has already been disposed.
  factory RawScopeException.disposed() {
    return const RawScopeException('This RawScope has been disposed');
  }

  /// A store was already attached to a different scope.
  factory RawScopeException.storeAlreadyAttached(Type type) {
    return RawScopeException(
      'A $type store is already attached to another RawScope. '
      'Create it through the scope that should own it.',
    );
  }
}

/// A store was used after it was disposed.
class RawStoreClosedException extends RawStateException {
  /// Creates a closed-store exception.
  const RawStoreClosedException(super.message);
}
