import 'dart:async';

import 'package:flutter/widgets.dart';

import '../state/scope.dart';

/// Provides a [RawScope] to its subtree.
///
/// Use [RawScopeProvider] to create and own a feature scope:
///
/// ```dart
/// RawScopeProvider(
///   create: (scope) {
///     scope.putLazy<StoriesStore>((s) => StoriesStore(s.read<RawLibClient>()));
///   },
///   child: const StoriesPage(),
/// )
/// ```
///
/// Use [RawScopeProvider.value] when the scope is owned elsewhere.
class RawScopeProvider extends StatefulWidget {
  /// Creates a scope provider that owns the scope it creates.
  const RawScopeProvider({
    super.key,
    required this.child,
    this.create,
    this.scope,
    this.disposeScope,
  }) : assert(
          create != null || scope != null,
          'Pass create or scope to RawScopeProvider.',
        );

  /// Provides an existing scope without taking ownership by default.
  const RawScopeProvider.value({
    super.key,
    required this.scope,
    required this.child,
    this.disposeScope,
  }) : create = null;

  /// The subtree that can read the scope.
  final Widget child;

  /// Registers dependencies on a new child scope.
  final void Function(RawScope scope)? create;

  /// An existing scope to provide.
  final RawScope? scope;

  /// Whether to dispose the scope when this widget is removed.
  ///
  /// Defaults to `true` when the provider creates its own scope and `false`
  /// when [scope] is passed.
  final bool? disposeScope;

  /// Returns the nearest scope, subscribing to scope changes.
  static RawScope of(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<_RawScopeInherited>();
    if (inherited == null) {
      throw StateError(
        'RawScopeProvider.of() called with a context that does not contain a '
        'RawScopeProvider.',
      );
    }
    return inherited.scope;
  }

  /// Returns the nearest scope, or `null`.
  static RawScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_RawScopeInherited>()
        ?.scope;
  }

  @override
  State<RawScopeProvider> createState() => _RawScopeProviderState();
}

class _RawScopeProviderState extends State<RawScopeProvider> {
  RawScope? _scope;
  bool _ownsScope = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.scope;
    if (existing != null) {
      _scope = existing;
      _ownsScope = widget.disposeScope ?? false;
      widget.create?.call(existing);
      return;
    }

    final inherited =
        context.getInheritedWidgetOfExactType<_RawScopeInherited>();
    final parent = inherited?.scope ?? RawScope.root();
    final scope = parent.createChild();
    try {
      widget.create?.call(scope);
    } catch (_) {
      unawaited(scope.dispose());
      rethrow;
    }
    _scope = scope;
    _ownsScope = widget.disposeScope ?? true;
  }

  @override
  void dispose() {
    final scope = _scope;
    if (scope != null && _ownsScope) {
      unawaited(scope.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _RawScopeInherited(scope: _scope!, child: widget.child);
  }
}

class _RawScopeInherited extends InheritedWidget {
  const _RawScopeInherited({
    required this.scope,
    required super.child,
  });

  final RawScope scope;

  @override
  bool updateShouldNotify(_RawScopeInherited oldWidget) {
    return !identical(scope, oldWidget.scope);
  }
}

/// Convenience accessors for the nearest scope.
extension RawScopeBuildContext on BuildContext {
  /// The nearest scope.
  RawScope get rawScope => RawScopeProvider.of(this);

  /// Reads a dependency from the nearest scope.
  T rawRead<T extends Object>({String? name}) {
    return rawScope.read<T>(name: name);
  }
}
