import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../router/raw_router.dart';
import '../router/route_information_parser.dart';
import '../router/router_delegate.dart';
import '../state/scope.dart';
import 'messenger.dart';
import 'scope_provider.dart';

/// Bootstraps a `MaterialApp.router` with a [RawScope], [RawRouter], and
/// app-owned [RawMessenger].
///
/// ```dart
/// final scope = RawScope.root()
///   ..put(RawLibClient(baseUrl: 'https://api.example.com'));
///
/// void main() => runApp(
///   RawApp(
///     scope: scope,
///     router: RawRouter(routes: <RawRoute>[...]),
///   ),
/// );
/// ```
class RawApp extends StatefulWidget {
  /// Creates the app shell.
  const RawApp({
    super.key,
    required this.scope,
    required this.router,
    this.title = '',
    this.theme,
    this.darkTheme,
    this.themeMode = ThemeMode.system,
    this.builder,
    this.locale,
    this.localizationsDelegates,
    this.supportedLocales = const <Locale>[Locale('en')],
    this.debugShowCheckedModeBanner = true,
    this.disposeScope = true,
  });

  /// The root scope.
  final RawScope scope;

  /// The typed route table.
  final RawRouter router;

  /// App title.
  final String title;

  /// Light theme.
  final ThemeData? theme;

  /// Dark theme.
  final ThemeData? darkTheme;

  /// Theme mode.
  final ThemeMode themeMode;

  /// Optional app builder.
  final TransitionBuilder? builder;

  /// Optional locale.
  final Locale? locale;

  /// Localization delegates.
  final Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates;

  /// Supported locales.
  final Iterable<Locale> supportedLocales;

  /// Whether to show the debug banner.
  final bool debugShowCheckedModeBanner;

  /// Whether to dispose [scope] when the app is disposed.
  final bool disposeScope;

  @override
  State<RawApp> createState() => _RawAppState();
}

class _RawAppState extends State<RawApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  late final RawRouterDelegate _delegate;
  late final RawRouteInformationParser _parser;
  late final PlatformRouteInformationProvider _routeInformationProvider;

  @override
  void initState() {
    super.initState();
    _delegate = RawRouterDelegate(
      router: widget.router,
      rootScope: widget.scope,
    );
    _parser = RawRouteInformationParser(router: widget.router);
    final platformRoute =
        WidgetsBinding.instance.platformDispatcher.defaultRouteName;
    final initialLocation = platformRoute.isEmpty || platformRoute == '/'
        ? widget.router.initialLocation
        : platformRoute;
    _routeInformationProvider = PlatformRouteInformationProvider(
      initialRouteInformation: RouteInformation(
        uri: Uri.parse(initialLocation),
      ),
    );

    widget.scope
      ..put<RawRouter>(widget.router, replace: true)
      ..put<RawMessenger>(
        RawMessenger(
          scaffoldMessengerKey: _messengerKey,
          navigatorKey: _delegate.navigatorKey,
        ),
        replace: true,
      );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.scope.ready();
    });
  }

  @override
  void dispose() {
    _delegate.dispose();
    if (widget.disposeScope) unawaited(widget.scope.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawScopeProvider.value(
      scope: widget.scope,
      disposeScope: false,
      child: MaterialApp.router(
        title: widget.title,
        theme: widget.theme,
        darkTheme: widget.darkTheme,
        themeMode: widget.themeMode,
        scaffoldMessengerKey: _messengerKey,
        routerConfig: RouterConfig<RawRouteMatch>(
          routerDelegate: _delegate,
          routeInformationProvider: _routeInformationProvider,
          routeInformationParser: _parser,
          backButtonDispatcher: RootBackButtonDispatcher(),
        ),
        builder: widget.builder,
        locale: widget.locale,
        localizationsDelegates: widget.localizationsDelegates,
        supportedLocales: widget.supportedLocales,
        debugShowCheckedModeBanner: widget.debugShowCheckedModeBanner,
      ),
    );
  }
}
