/// Testing helpers for `raw_lib` clients.
///
/// ```dart
/// final client = mockRawLibClient((request) {
///   expect(request.json?['intents'], hasLength(1));
///   return jsonResponse(rawlySnapshotJson(results: {'me': intentOk(user)}));
/// });
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:raw_lib/raw_lib.dart';

export 'package:dio/dio.dart'
    show DioException, DioExceptionType, RequestOptions, ResponseBody;
export 'package:raw_lib/raw_lib.dart';

/// One request captured by [MockHttpAdapter].
class MockRequest {
  /// Creates a captured request.
  MockRequest({required this.options, required this.bodyBytes});

  /// The Dio request options.
  final RequestOptions options;

  /// The encoded request body.
  final Uint8List bodyBytes;

  /// HTTP verb.
  String get method => options.method;

  /// Path relative to the base URL.
  String get path => options.path;

  /// Full URI.
  String get uri => options.uri.toString();

  /// Request headers.
  Map<String, dynamic> get headers => options.headers;

  /// Query parameters.
  Map<String, dynamic> get queryParameters => options.queryParameters;

  /// The body as text.
  String get bodyText => utf8.decode(bodyBytes, allowMalformed: true);

  /// The body decoded as a JSON object, or `null`.
  Json? get json {
    try {
      return asJson(jsonDecode(bodyText));
    } catch (_) {
      return null;
    }
  }

  /// The body decoded as a JSON array, or `null`.
  JsonList? get jsonList {
    try {
      return asJsonList(jsonDecode(bodyText));
    } catch (_) {
      return null;
    }
  }

  /// The first value of a header, case-insensitively.
  String? header(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) {
        return entry.value?.toString();
      }
    }
    return null;
  }

  @override
  String toString() => 'MockRequest($method $path)';
}

/// Produces a response for a captured request.
typedef MockHttpHandler = FutureOr<ResponseBody> Function(MockRequest request);

/// A Dio adapter that answers from a handler and records every request.
class MockHttpAdapter implements HttpClientAdapter {
  /// Creates an adapter.
  MockHttpAdapter(this.handler);

  /// Called for every request.
  final MockHttpHandler handler;

  /// Every request received, in order.
  final List<MockRequest> requests = <MockRequest>[];

  /// The last request, or `null` when nothing was sent.
  MockRequest? get lastRequest => requests.isEmpty ? null : requests.last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes =
        requestStream == null ? Uint8List(0) : await _collect(requestStream);
    final request = MockRequest(options: options, bodyBytes: bytes);
    requests.add(request);
    return handler(request);
  }

  @override
  void close({bool force = false}) {}
}

/// Builds a `RawLibClient` wired to a [MockHttpAdapter].
RawLibClient mockRawLibClient(
  MockHttpHandler handler, {
  String baseUrl = 'https://api.test',
  String? rawlyPath = '/api/rawly',
  RawLibClientConfig config = const RawLibClientConfig(),
  SessionProvider? session,
  String? deviceId,
  List<MockRequest>? requests,
}) {
  final adapter = MockHttpAdapter((request) {
    requests?.add(request);
    return handler(request);
  });
  final dio = Dio()..httpClientAdapter = adapter;

  return RawLibClient(
    baseUrl: baseUrl,
    rawlyPath: rawlyPath,
    config: config,
    dio: dio,
    session: session,
    deviceId: deviceId,
  );
}

/// A JSON response body.
ResponseBody jsonResponse(
  Object? body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: headers ??
        <String, List<String>>{
          Headers.contentTypeHeader: <String>[Headers.jsonContentType],
        },
  );
}

/// A plain-text response body.
ResponseBody textResponse(
  String body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    body,
    statusCode,
    headers: headers ??
        <String, List<String>>{
          Headers.contentTypeHeader: <String>['text/plain'],
        },
  );
}

/// A successful Rawly intent result.
Json intentOk(Object? data) => <String, dynamic>{'ok': true, 'data': data};

/// A failed Rawly intent result.
Json intentError(
  String code,
  String message, {
  Object? details,
}) =>
    <String, dynamic>{
      'ok': false,
      'error': <String, dynamic>{
        'code': code,
        'message': message,
        if (details != null) 'details': details,
      },
    };

/// A Rawly snapshot body.
Json rawlySnapshotJson({
  Map<String, Object?> results = const <String, Object?>{},
  int tookMs = 1,
  int? executed,
  int deduped = 0,
}) =>
    <String, dynamic>{
      'results': results,
      'meta': <String, dynamic>{
        'tookMs': tookMs,
        'executed': executed ?? results.length,
        'deduped': deduped,
      },
    };

/// An HTTP error envelope, as `raw_lib`-backed APIs return it.
Json errorEnvelopeJson(
  String code,
  String message, {
  Object? details,
  String? requestId,
}) =>
    <String, dynamic>{
      'error': <String, dynamic>{
        'code': code,
        'message': message,
        if (details != null) 'details': details,
        if (requestId != null) 'requestId': requestId,
      },
    };

/// A `raw_lib` auth response body.
Json authResponseJson({
  Json user = const <String, dynamic>{'id': 'user-1', 'email': 'a@b.co'},
  String accessToken = 'access-1',
  String refreshToken = 'refresh-1',
  String? accessExpiresAt,
}) =>
    <String, dynamic>{
      'user': user,
      'accessToken': accessToken,
      'refreshToken': refreshToken,
      if (accessExpiresAt != null) 'accessExpiresAt': accessExpiresAt,
    };

Future<Uint8List> _collect(Stream<Uint8List> stream) async {
  final chunks = await stream.toList();
  final total = chunks.fold<int>(0, (sum, chunk) => sum + chunk.length);
  final bytes = Uint8List(total);
  var offset = 0;
  for (final chunk in chunks) {
    bytes.setRange(offset, offset + chunk.length, chunk);
    offset += chunk.length;
  }
  return bytes;
}
