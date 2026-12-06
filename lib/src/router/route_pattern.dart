/// The result of matching a location against a [RawRoutePattern].
class RawRoutePatternMatch {
  /// Creates a match.
  const RawRoutePatternMatch({
    required this.pattern,
    required this.uri,
    required this.params,
    required this.query,
  });

  /// The template that matched, for example `/stories/:id`.
  final String pattern;

  /// The full URI that was matched.
  final Uri uri;

  /// Dynamic path parameters, for example `{id: '42'}`.
  final Map<String, String> params;

  /// Query parameters from [uri].
  final Map<String, String> query;

  /// The matched URI as a string.
  String get location => uri.toString();
}

/// A path template with literals, `:parameters`, and a trailing `*` wildcard.
///
/// ```dart
/// final pattern = RawRoutePattern.parse('/stories/:id');
/// final match = pattern.match(Uri.parse('/stories/42?tab=comments'));
///
/// match?.params['id'];  // 42
/// match?.query['tab'];  // comments
/// pattern.build({'id': '7'}); // /stories/7
/// ```
class RawRoutePattern {
  RawRoutePattern._(this.path, this._segments);

  /// Parses [path] into a pattern.
  ///
  /// A trailing `:name?` is optional. A trailing `*` captures the remaining
  /// path in `params['*']`.
  factory RawRoutePattern.parse(String path) {
    final normalized = normalize(path);
    final rawSegments = normalized == '/'
        ? const <String>[]
        : normalized.substring(1).split('/');
    final segments = <_PatternSegment>[];

    for (var index = 0; index < rawSegments.length; index++) {
      final part = rawSegments[index];
      if (part.isEmpty) {
        throw ArgumentError.value(path, 'path', 'Empty path segment');
      }

      if (part == '*') {
        if (index != rawSegments.length - 1) {
          throw ArgumentError.value(
            path,
            'path',
            'A wildcard must be the last segment',
          );
        }
        segments.add(const _WildcardSegment());
        continue;
      }

      if (part.startsWith(':')) {
        var name = part.substring(1);
        var optional = false;
        if (name.endsWith('?')) {
          optional = true;
          name = name.substring(0, name.length - 1);
        }
        if (name.isEmpty) {
          throw ArgumentError.value(path, 'path', 'Empty parameter name');
        }
        if (optional && index != rawSegments.length - 1) {
          throw ArgumentError.value(
            path,
            'path',
            'An optional parameter must be the last segment',
          );
        }
        segments.add(_ParamSegment(name, optional: optional));
        continue;
      }

      segments.add(_LiteralSegment(part));
    }

    return RawRoutePattern._(
        normalized,
        List<_PatternSegment>.unmodifiable(
          segments,
        ));
  }

  /// Normalizes a path to start with `/` and not end with one.
  static String normalize(String path) {
    var value = path.trim();
    if (value.isEmpty) value = '/';
    if (!value.startsWith('/')) value = '/$value';
    if (value.length > 1 && value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// The normalized template.
  final String path;

  final List<_PatternSegment> _segments;

  /// Higher scores are more specific. Static routes win over dynamic routes,
  /// and dynamic routes win over wildcards.
  int get specificity {
    var score = 0;
    for (final segment in _segments) {
      if (segment is _LiteralSegment) {
        score += 1000;
      } else if (segment is _ParamSegment) {
        score += 10;
      }
    }
    return score + (_hasWildcard ? 0 : 1);
  }

  bool get _hasWildcard =>
      _segments.any((segment) => segment is _WildcardSegment);

  /// Matches [uri] against this pattern.
  RawRoutePatternMatch? match(Uri uri) {
    final locationSegments =
        uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    final params = <String, String>{};
    var index = 0;

    for (final segment in _segments) {
      if (segment is _WildcardSegment) {
        params['*'] = locationSegments.skip(index).join('/');
        index = locationSegments.length;
        break;
      }

      if (segment is _ParamSegment &&
          segment.optional &&
          index >= locationSegments.length) {
        continue;
      }

      if (index >= locationSegments.length) return null;

      if (segment is _LiteralSegment) {
        if (segment.value != locationSegments[index]) return null;
      } else if (segment is _ParamSegment) {
        final value = locationSegments[index];
        if (value.isEmpty) return null;
        params[segment.name] = value;
      }

      index++;
    }

    if (index != locationSegments.length) return null;

    return RawRoutePatternMatch(
      pattern: path,
      uri: uri,
      params: Map<String, String>.unmodifiable(params),
      query: Map<String, String>.unmodifiable(uri.queryParameters),
    );
  }

  /// Builds a location from [params] and [query].
  ///
  /// Throws when a required parameter is missing.
  String build(
    Map<String, String> params, {
    Map<String, String>? query,
  }) {
    final buffer = StringBuffer();

    for (final segment in _segments) {
      if (segment is _LiteralSegment) {
        buffer
          ..write('/')
          ..write(Uri.encodeComponent(segment.value));
      } else if (segment is _ParamSegment) {
        final value = params[segment.name];
        if (value == null || value.isEmpty) {
          if (segment.optional) continue;
          throw ArgumentError(
            'Missing path parameter "${segment.name}" for "$path"',
          );
        }
        buffer
          ..write('/')
          ..write(Uri.encodeComponent(value));
      } else if (segment is _WildcardSegment) {
        final rest = params['*'] ?? '';
        for (final part in rest.split('/')) {
          if (part.isEmpty) continue;
          buffer
            ..write('/')
            ..write(Uri.encodeComponent(part));
        }
      }
    }

    if (buffer.isEmpty) buffer.write('/');

    final queryString = query == null || query.isEmpty
        ? ''
        : '?${Uri(queryParameters: query).query}';
    return '${buffer.toString()}$queryString';
  }

  @override
  String toString() => 'RawRoutePattern($path)';
}

sealed class _PatternSegment {
  const _PatternSegment();
}

final class _LiteralSegment extends _PatternSegment {
  const _LiteralSegment(this.value);

  final String value;
}

final class _ParamSegment extends _PatternSegment {
  const _ParamSegment(this.name, {required this.optional});

  final String name;
  final bool optional;
}

final class _WildcardSegment extends _PatternSegment {
  const _WildcardSegment();
}
