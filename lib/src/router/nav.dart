import 'package:flutter/widgets.dart';

import 'router_delegate.dart';

/// Context-bound navigation for a [RawRouterDelegate].
///
/// ```dart
/// RawNav.of(context).push('/stories/42');
/// ```
///
/// Navigation deliberately requires a context. Services can use an app-owned
/// messenger or a router delegate injected into the scope; there is no global
/// navigator static.
class RawNav {
  RawNav._(this._delegate);

  final RawRouterDelegate _delegate;

  /// Returns the navigation API for the nearest `Router`.
  static RawNav of(BuildContext context) {
    final router = Router.of(context);
    final delegate = router.routerDelegate;
    if (delegate is! RawRouterDelegate) {
      throw StateError(
        'RawNav.of() requires a Router configured with a RawRouterDelegate. '
        'Wrap the app in RawApp or MaterialApp.router with RawRouterDelegate.',
      );
    }
    return RawNav._(delegate);
  }

  /// Pushes [location].
  Future<void> push(String location, {Object? extra}) {
    return _delegate.push(location, extra: extra);
  }

  /// Replaces the current page with [location].
  Future<void> replace(String location, {Object? extra}) {
    return _delegate.replace(location, extra: extra);
  }

  /// Replaces the whole stack with [location].
  Future<void> go(String location, {Object? extra}) {
    return _delegate.go(location, extra: extra);
  }

  /// Pops the current page, if possible.
  void pop() => _delegate.pop();
}
