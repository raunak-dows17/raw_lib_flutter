import 'package:flutter/widgets.dart';

import 'raw_router.dart';

/// Parses platform route information into a [RawRouteMatch].
class RawRouteInformationParser extends RouteInformationParser<RawRouteMatch> {
  /// Creates a parser around [router].
  RawRouteInformationParser({required this.router});

  /// The route table used for matching.
  final RawRouter router;

  @override
  Future<RawRouteMatch> parseRouteInformation(
    RouteInformation routeInformation,
  ) async {
    return router.match(routeInformation.uri.toString());
  }

  @override
  RouteInformation? restoreRouteInformation(RawRouteMatch configuration) {
    return RouteInformation(
      uri: configuration.uri,
      state: configuration.extra,
    );
  }
}
