import '../client/cancel.dart';
import '../client/request.dart';
import '../models/error.dart';
import '../models/json.dart';

/// A typed REST route.
///
/// ```dart
/// const storyById = RestEndpoint<Story>(
///   method: HttpMethod.get,
///   pathTemplate: '/api/stories/{id}',
///   decode: Story.fromJson,
/// );
///
/// final story = await client.rest.call(storyById, pathParams: {'id': id});
/// ```
class RestEndpoint<TOutput> {
  /// Creates an endpoint.
  const RestEndpoint({
    required this.method,
    required this.pathTemplate,
    required this.decode,
    this.idempotent,
    this.cacheTtl,
    this.headers,
  });

  /// HTTP verb.
  final HttpMethod method;

  /// Path with `{name}` placeholders, relative to the base URL.
  final String pathTemplate;

  /// Converts the response body into [TOutput].
  final TOutput Function(Object? json) decode;

  /// Overrides whether the call may be retried and de-duplicated.
  final bool? idempotent;

  /// When set, successful responses are cached for this long.
  final Duration? cacheTtl;

  /// Extra headers for this route.
  final Map<String, String>? headers;

  /// Replaces `{name}` placeholders in [pathTemplate].
  ///
  /// Values are URI-encoded, and a missing parameter is a validation error
  /// instead of a malformed URL.
  String resolvePath(Map<String, String> pathParams) {
    return pathTemplate.replaceAllMapped(_placeholder, (match) {
      final name = match.group(1)!;
      final value = pathParams[name];
      if (value == null) {
        throw RawLibException.validation(
          'Missing path parameter `$name` for `$pathTemplate`',
        );
      }
      return Uri.encodeComponent(value);
    });
  }

  /// Builds the request for this route.
  RawLibRequest request({
    Map<String, String>? pathParams,
    Json? query,
    Object? body,
    Map<String, String>? headers,
    RawLibCancelToken? cancelToken,
    Duration? timeout,
    bool skipAuth = false,
    bool bypassCache = false,
  }) {
    return RawLibRequest(
      method: method,
      path: resolvePath(pathParams ?? const <String, String>{}),
      query: query,
      headers: headers == null
          ? this.headers
          : <String, String>{
              ...?this.headers,
              ...headers,
            },
      body: body,
      idempotent: idempotent,
      cacheTtl: cacheTtl,
      bypassCache: bypassCache,
      skipAuth: skipAuth,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }

  static final RegExp _placeholder = RegExp(r'\{([A-Za-z_][A-Za-z0-9_]*)\}');

  @override
  String toString() => 'RestEndpoint(${method.wire} $pathTemplate)';
}
