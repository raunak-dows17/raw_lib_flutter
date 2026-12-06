import 'dart:async';

import 'package:flutter/widgets.dart';

import '../state/scope.dart';
import 'route_pattern.dart';

/// Builds a route's widget.
typedef RawRouteBuilder = Widget Function(
  BuildContext context,
  RawRouteMatch match,
);

/// Returns `null` to allow a route, or a location to redirect to.
typedef RawRouteGuard = FutureOr<String?> Function(RawRouteMatch match);

/// One entry in a [RawRouter].
///
/// ```dart
/// RawRoute(
///   path: '/stories/:id',
///   builder: (context, match) => StoryPage(id: match.params['id']!),
/// );
/// ```
class RawRoute {
  /// Creates a route from a path template.
  RawRoute({
    required this.path,
    required this.builder,
    this.name,
    this.bind,
    this.guards = const <RawRouteGuard>[],
    this.redirect,
  }) : pattern = RawRoutePattern.parse(path);

  /// The path template, for example `/stories/:id`.
  final String path;

  /// The parsed template.
  final RawRoutePattern pattern;

  /// The widget builder.
  final RawRouteBuilder builder;

  /// Optional route name for `router.routeByName`.
  final String? name;

  /// Called once with the route's child scope before the page is built.
  ///
  /// Register route-scoped stores here; they are disposed when the route is
  /// popped.
  final void Function(RawScope scope)? bind;

  /// Guards that run before the route is shown.
  final List<RawRouteGuard> guards;

  /// Optional per-route redirect.
  final RawRouteGuard? redirect;

  /// Builds a location for this route.
  String pathFor(
    Map<String, String> params, {
    Map<String, String>? query,
  }) {
    return pattern.build(params, query: query);
  }

  @override
  String toString() => 'RawRoute($path)';
}

/// A resolved route match, or a not-found match when [route] is `null`.
class RawRouteMatch {
  /// Creates a match.
  const RawRouteMatch({
    required this.route,
    required this.uri,
    required this.params,
    required this.query,
    this.extra,
  });

  /// The matched route, or `null` when nothing matched.
  final RawRoute? route;

  /// The full location that was matched.
  final Uri uri;

  /// Dynamic path parameters.
  final Map<String, String> params;

  /// Query parameters.
  final Map<String, String> query;

  /// Opaque data carried with the navigation.
  final Object? extra;

  /// The matched location as a string.
  String get location => uri.toString();

  /// The matched path, without query parameters.
  String get path => uri.path;

  /// True when no route matched.
  bool get isNotFound => route == null;

  /// Returns a copy with the given fields replaced.
  RawRouteMatch copyWith({
    RawRoute? route,
    Uri? uri,
    Map<String, String>? params,
    Map<String, String>? query,
    Object? extra,
  }) {
    return RawRouteMatch(
      route: route ?? this.route,
      uri: uri ?? this.uri,
      params: params ?? this.params,
      query: query ?? this.query,
      extra: extra ?? this.extra,
    );
  }

  @override
  String toString() => 'RawRouteMatch($location)';
}

/// Matches locations against a typed route table and runs guards/redirects.
///
/// Static routes win over `:parameter` routes, which win over `*` wildcards,
/// regardless of declaration order.
class RawRouter {
  /// Creates a router.
  RawRouter({
    required List<RawRoute> routes,
    this.guard,
    this.notFoundBuilder,
    this.initialLocation = '/',
  }) : routes = List<RawRoute>.unmodifiable(
          List<RawRoute>.of(routes)..sort(_compareRoutes),
        );

  /// Routes sorted from most specific to least specific.
  final List<RawRoute> routes;

  /// Global guard, run after the route redirect and before route guards.
  final RawRouteGuard? guard;

  /// Builder for unmatched locations.
  final WidgetBuilder? notFoundBuilder;

  /// Location used when the initial platform URL is empty.
  final String initialLocation;

  /// Finds a route by [name].
  RawRoute? routeByName(String name) {
    for (final route in routes) {
      if (route.name == name) return route;
    }
    return null;
  }

  /// Matches [location] without running guards or redirects.
  RawRouteMatch match(String location, {Object? extra}) {
    final normalized = location.trim().isEmpty ? initialLocation : location;
    final uri = Uri.parse(normalized);

    for (final route in routes) {
      final result = route.pattern.match(uri);
      if (result == null) continue;
      return RawRouteMatch(
        route: route,
        uri: uri,
        params: result.params,
        query: result.query,
        extra: extra,
      );
    }

    return RawRouteMatch(
      route: null,
      uri: uri,
      params: const <String, String>{},
      query: Map<String, String>.unmodifiable(uri.queryParameters),
      extra: extra,
    );
  }

  /// Matches [location] and follows redirects and guards.
  ///
  /// Redirect loops are capped at eight hops.
  Future<RawRouteMatch> resolve(String location, {Object? extra}) async {
    var current = location.trim().isEmpty ? initialLocation : location;

    for (var hop = 0; hop < 8; hop++) {
      final match = this.match(current, extra: extra);
      if (match.isNotFound) return match;

      final redirect = await _redirectFor(match);
      if (redirect != null && redirect != current) {
        current = redirect;
        continue;
      }

      return match;
    }

    return match(current, extra: extra);
  }

  Future<String?> _redirectFor(RawRouteMatch match) async {
    final route = match.route;
    if (route == null) return null;

    final routeRedirect = route.redirect;
    if (routeRedirect != null) {
      final target = await routeRedirect(match);
      if (target != null) return target;
    }

    final globalGuard = guard;
    if (globalGuard != null) {
      final target = await globalGuard(match);
      if (target != null) return target;
    }

    for (final routeGuard in route.guards) {
      final target = await routeGuard(match);
      if (target != null) return target;
    }

    return null;
  }

  static int _compareRoutes(RawRoute a, RawRoute b) {
    final specificity = b.pattern.specificity.compareTo(a.pattern.specificity);
    if (specificity != 0) return specificity;
    return b.pattern.path.length.compareTo(a.pattern.path.length);
  }
}
