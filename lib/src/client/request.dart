import 'package:dio/dio.dart';

import '../models/json.dart';
import '../models/upload.dart';
import 'cache.dart';
import 'cancel.dart';

/// HTTP verbs used by the client.
enum HttpMethod {
  /// `GET`.
  get,

  /// `POST`.
  post,

  /// `PUT`.
  put,

  /// `PATCH`.
  patch,

  /// `DELETE`.
  delete,

  /// `HEAD`.
  head;

  /// The value sent on the wire.
  String get wire => name.toUpperCase();

  /// True for verbs that may be retried and de-duplicated safely.
  bool get isIdempotent => this == HttpMethod.get || this == HttpMethod.head;

  /// Parses a verb, case-insensitively.
  static HttpMethod parse(String value) {
    final normalized = value.toLowerCase();
    for (final method in HttpMethod.values) {
      if (method.name == normalized) return method;
    }
    throw ArgumentError.value(value, 'value', 'Unsupported HTTP method');
  }
}

/// One request to send through [RawLibHttp].
class RawLibRequest {
  /// Creates a request.
  const RawLibRequest({
    required this.method,
    required this.path,
    this.query,
    this.headers,
    this.body,
    this.idempotent,
    this.cacheTtl,
    this.cacheScope = CacheScope.user,
    this.bypassCache = false,
    this.skipAuth = false,
    this.timeout,
    this.cancelToken,
  });

  /// HTTP verb.
  final HttpMethod method;

  /// Path relative to the base URL, for example `/api/rawly`.
  final String path;

  /// Query parameters.
  final Json? query;

  /// Extra headers for this request.
  final Map<String, String>? headers;

  /// Request body. Maps and lists are JSON-encoded.
  final Object? body;

  /// Overrides whether this request may be retried and de-duplicated.
  final bool? idempotent;

  /// When set (and a cache is configured) the successful response is cached
  /// for this long.
  final Duration? cacheTtl;

  /// Whether a cached response may be shared across users.
  final CacheScope cacheScope;

  /// Skips the cache read for this call.
  final bool bypassCache;

  /// Sends the request without the `Authorization` header.
  final bool skipAuth;

  /// Overrides the configured receive/send timeout.
  final Duration? timeout;

  /// Cancels this request.
  final RawLibCancelToken? cancelToken;

  /// True when this request may be retried and de-duplicated.
  bool get isIdempotent => idempotent ?? method.isIdempotent;

  /// Returns a copy with the given fields replaced.
  RawLibRequest copyWith({
    HttpMethod? method,
    String? path,
    Json? query,
    Map<String, String>? headers,
    Object? body,
    bool? idempotent,
    Duration? cacheTtl,
    CacheScope? cacheScope,
    bool? bypassCache,
    bool? skipAuth,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return RawLibRequest(
      method: method ?? this.method,
      path: path ?? this.path,
      query: query ?? this.query,
      headers: headers ?? this.headers,
      body: body ?? this.body,
      idempotent: idempotent ?? this.idempotent,
      cacheTtl: cacheTtl ?? this.cacheTtl,
      cacheScope: cacheScope ?? this.cacheScope,
      bypassCache: bypassCache ?? this.bypassCache,
      skipAuth: skipAuth ?? this.skipAuth,
      timeout: timeout ?? this.timeout,
      cancelToken: cancelToken ?? this.cancelToken,
    );
  }

  @override
  String toString() => 'RawLibRequest(${method.wire} $path)';
}

/// One multipart upload.
class RawLibUploadRequest {
  /// Creates an upload request.
  const RawLibUploadRequest({
    required this.path,
    required this.files,
    this.field = 'file',
    this.query,
    this.fields,
    this.headers,
    this.onProgress,
    this.skipAuth = false,
    this.timeout,
    this.cancelToken,
  });

  /// Path relative to the base URL.
  final String path;

  /// Files to send. More than one uses the same [field] name.
  final List<UploadFile> files;

  /// Multipart field name for the file parts.
  final String field;

  /// Query parameters.
  final Json? query;

  /// Extra text fields in the multipart body.
  final Map<String, String>? fields;

  /// Extra headers for this request.
  final Map<String, String>? headers;

  /// Called as bytes are sent.
  final void Function(UploadProgress progress)? onProgress;

  /// Sends the request without the `Authorization` header.
  final bool skipAuth;

  /// Overrides the configured receive/send timeout.
  final Duration? timeout;

  /// Cancels this request.
  final RawLibCancelToken? cancelToken;
}

/// One response from [RawLibHttp].
class RawLibResponse {
  /// Creates a response.
  const RawLibResponse({
    required this.statusCode,
    required this.headers,
    this.data,
  });

  /// Builds a response from a Dio response.
  factory RawLibResponse.fromDio(Response<dynamic> response) {
    final headers = <String, List<String>>{};
    response.headers.map.forEach((name, values) {
      headers[name.toLowerCase()] = List<String>.from(values);
    });
    return RawLibResponse(
      statusCode: response.statusCode ?? 0,
      headers: headers,
      data: response.data,
    );
  }

  /// Rebuilds a response from a cached entry.
  factory RawLibResponse.fromCache(Json json) {
    final rawHeaders = asJson(json['headers']) ?? const <String, dynamic>{};
    final headers = <String, List<String>>{};
    for (final entry in rawHeaders.entries) {
      final value = entry.value;
      headers[entry.key.toLowerCase()] = value is List<Object?>
          ? value.map((item) => item.toString()).toList()
          : <String>[value.toString()];
    }
    return RawLibResponse(
      statusCode: (json['statusCode'] as num?)?.toInt() ?? 200,
      headers: headers,
      data: json['data'],
    );
  }

  /// HTTP status.
  final int statusCode;

  /// Response headers, lowercased.
  final Map<String, List<String>> headers;

  /// Decoded body. JSON is already decoded into maps and lists.
  final Object? data;

  /// True for 2xx responses.
  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  /// The body as a JSON object, or an empty map.
  Json get json => asJson(data) ?? const <String, dynamic>{};

  /// The body as a JSON array, or an empty list.
  JsonList get jsonList => asJsonList(data) ?? const <Object?>[];

  /// Every `Set-Cookie` header.
  List<String> get setCookie => headers['set-cookie'] ?? const <String>[];

  /// The backend request id, when present.
  String? get requestId => header('x-request-id');

  /// The first value of [name], case-insensitively.
  String? header(String name) {
    final values = headers[name.toLowerCase()];
    if (values == null || values.isEmpty) return null;
    return values.first;
  }

  /// Serializes this response for the cache.
  Json toJson() => <String, dynamic>{
        'statusCode': statusCode,
        'headers': headers,
        'data': jsonSafe(data),
      };

  @override
  String toString() => 'RawLibResponse($statusCode)';
}
