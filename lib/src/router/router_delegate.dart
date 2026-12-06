import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../flutter/scope_provider.dart';
import '../state/scope.dart';
import 'raw_router.dart';

/// Hosts a [RawRouter] in Flutter's `Router`.
class RawRouterDelegate extends RouterDelegate<RawRouteMatch>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<RawRouteMatch> {
  /// Creates a delegate.
  RawRouterDelegate({
    required this.router,
    required this.rootScope,
  }) : _entries = <_RouteEntry>[
          _RouteEntry(router.match(router.initialLocation), 0),
        ];

  /// The route table.
  final RawRouter router;

  /// The root scope passed to each route page.
  final RawScope rootScope;

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  final List<_RouteEntry> _entries;
  int _nextId = 1;

  @override
  RawRouteMatch get currentConfiguration {
    if (_entries.isEmpty) return router.match(router.initialLocation);
    return _entries.last.match;
  }

  @override
  Future<void> setNewRoutePath(RawRouteMatch configuration) async {
    final resolved = await router.resolve(
      configuration.location,
      extra: configuration.extra,
    );
    _entries
      ..clear()
      ..add(_RouteEntry(resolved, _nextId++));
    notifyListeners();
  }

  /// Pushes [location], resolving guards and redirects first.
  Future<void> push(String location, {Object? extra}) async {
    final match = await router.resolve(location, extra: extra);
    _entries.add(_RouteEntry(match, _nextId++));
    notifyListeners();
  }

  /// Replaces the current page with [location].
  Future<void> replace(String location, {Object? extra}) async {
    final match = await router.resolve(location, extra: extra);
    if (_entries.isNotEmpty) _entries.removeLast();
    _entries.add(_RouteEntry(match, _nextId++));
    notifyListeners();
  }

  /// Replaces the whole stack with [location].
  Future<void> go(String location, {Object? extra}) async {
    final match = await router.resolve(location, extra: extra);
    _entries
      ..clear()
      ..add(_RouteEntry(match, _nextId++));
    notifyListeners();
  }

  /// Pops the top page, if there is more than one.
  void pop() {
    if (_entries.length <= 1) return;
    _entries.removeLast();
    notifyListeners();
  }

  @override
  Future<bool> popRoute() async {
    if (_entries.length <= 1) return false;
    _entries.removeLast();
    notifyListeners();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      pages: <Page<void>>[
        for (final entry in _entries)
          RawRoutePage(
            key: ValueKey<int>(entry.id),
            match: entry.match,
            parentScope: rootScope,
            notFoundBuilder: router.notFoundBuilder,
          ),
      ],
      onDidRemovePage: (page) {
        final key = page.key;
        if (key is! ValueKey<int>) return;
        final index = _entries.indexWhere((entry) => entry.id == key.value);
        if (index == -1) return;
        _entries.removeAt(index);
        if (_entries.isEmpty) {
          _entries.add(
            _RouteEntry(router.match(router.initialLocation), _nextId++),
          );
        }
        notifyListeners();
      },
    );
  }
}

class _RouteEntry {
  const _RouteEntry(this.match, this.id);

  final RawRouteMatch match;
  final int id;
}

/// A page that owns the child scope for a matched route.
class RawRoutePage extends Page<void> {
  /// Creates a route page.
  const RawRoutePage({
    required this.match,
    required this.parentScope,
    this.notFoundBuilder,
    super.key,
  });

  /// The matched route.
  final RawRouteMatch match;

  /// The scope that becomes the parent of the route scope.
  final RawScope parentScope;

  /// Builder for unmatched locations.
  final WidgetBuilder? notFoundBuilder;

  @override
  Route<void> createRoute(BuildContext context) {
    return MaterialPageRoute<void>(
      settings: this,
      builder: (_) => _RawRouteScopePage(
        match: match,
        parentScope: parentScope,
        notFoundBuilder: notFoundBuilder,
      ),
    );
  }
}

class _RawRouteScopePage extends StatefulWidget {
  const _RawRouteScopePage({
    required this.match,
    required this.parentScope,
    this.notFoundBuilder,
  });

  final RawRouteMatch match;
  final RawScope parentScope;
  final WidgetBuilder? notFoundBuilder;

  @override
  State<_RawRouteScopePage> createState() => _RawRouteScopePageState();
}

class _RawRouteScopePageState extends State<_RawRouteScopePage> {
  late final RawScope _scope;

  @override
  void initState() {
    super.initState();
    _scope = widget.parentScope.createChild();
    try {
      widget.match.route?.bind?.call(_scope);
    } catch (_) {
      unawaited(_scope.dispose());
      rethrow;
    }
  }

  @override
  void dispose() {
    unawaited(_scope.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.match.route;
    return RawScopeProvider.value(
      scope: _scope,
      child: Builder(
        builder: (context) {
          if (route == null) {
            final builder = widget.notFoundBuilder;
            if (builder != null) return builder(context);
            return Scaffold(
              appBar: AppBar(title: const Text('Not found')),
              body: Center(child: Text(widget.match.location)),
            );
          }
          return route.builder(context, widget.match);
        },
      ),
    );
  }
}
