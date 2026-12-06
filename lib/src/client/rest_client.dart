import '../endpoints/rest_endpoint.dart';
import '../models/json.dart';
import 'cancel.dart';
import 'decode.dart';
import 'http.dart';
import 'request.dart';

/// Client for conventional REST APIs.
///
/// This is what keeps `raw_lib` useful against backends that are not built on
/// `raw_lib` Node: the same session, retry, cache, error, and upload behaviour
/// applies to plain JSON endpoints.
class RestClient {
  /// Creates a REST client.
  RestClient({required RawLibHttp http}) : _http = http;

  final RawLibHttp _http;

  /// Sends a request and returns the untouched response.
  Future<RawLibResponse> raw(RawLibRequest request) => _http.send(request);

  /// Sends a request and decodes the body.
  Future<T> send<T>(
    RawLibRequest request, {
    T Function(Object? json)? decode,
  }) async {
    final response = await _http.send(request);
    return decodeResponse<T>(response.data, decode);
  }

  /// Sends a request and returns the JSON object body.
  ///
  /// An empty or non-object body becomes an empty map instead of an error, so
  /// `204 No Content` endpoints do not need special handling.
  Future<Json> sendJson(RawLibRequest request) async {
    final response = await _http.send(request);
    return response.json;
  }

  /// `GET` a path and decode the body.
  Future<T> get<T>(
    String path, {
    Json? query,
    Map<String, String>? headers,
    T Function(Object? json)? decode,
    Duration? cacheTtl,
    bool bypassCache = false,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<T>(
      RawLibRequest(
        method: HttpMethod.get,
        path: path,
        query: query,
        headers: headers,
        cacheTtl: cacheTtl,
        bypassCache: bypassCache,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: decode,
    );
  }

  /// `POST` a body and decode the response.
  Future<T> post<T>(
    String path, {
    Object? body,
    Json? query,
    Map<String, String>? headers,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<T>(
      RawLibRequest(
        method: HttpMethod.post,
        path: path,
        query: query,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: decode,
    );
  }

  /// `PUT` a body and decode the response.
  Future<T> put<T>(
    String path, {
    Object? body,
    Json? query,
    Map<String, String>? headers,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<T>(
      RawLibRequest(
        method: HttpMethod.put,
        path: path,
        query: query,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: decode,
    );
  }

  /// `PATCH` a body and decode the response.
  Future<T> patch<T>(
    String path, {
    Object? body,
    Json? query,
    Map<String, String>? headers,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<T>(
      RawLibRequest(
        method: HttpMethod.patch,
        path: path,
        query: query,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: decode,
    );
  }

  /// `DELETE` a path and decode the response.
  Future<T> delete<T>(
    String path, {
    Object? body,
    Json? query,
    Map<String, String>? headers,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<T>(
      RawLibRequest(
        method: HttpMethod.delete,
        path: path,
        query: query,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: decode,
    );
  }

  /// Calls a typed [RestEndpoint].
  Future<TOutput> call<TOutput>(
    RestEndpoint<TOutput> endpoint, {
    Map<String, String>? pathParams,
    Json? query,
    Object? body,
    Map<String, String>? headers,
    bool skipAuth = false,
    bool bypassCache = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return send<TOutput>(
      endpoint.request(
        pathParams: pathParams,
        query: query,
        body: body,
        headers: headers,
        skipAuth: skipAuth,
        bypassCache: bypassCache,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
      decode: endpoint.decode,
    );
  }

  /// `GET` a path and return the JSON object body.
  Future<Json> getJson(
    String path, {
    Json? query,
    Map<String, String>? headers,
    Duration? cacheTtl,
    bool bypassCache = false,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return sendJson(
      RawLibRequest(
        method: HttpMethod.get,
        path: path,
        query: query,
        headers: headers,
        cacheTtl: cacheTtl,
        bypassCache: bypassCache,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
    );
  }

  /// `POST` a body and return the JSON object body.
  Future<Json> postJson(
    String path, {
    Object? body,
    Json? query,
    Map<String, String>? headers,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return sendJson(
      RawLibRequest(
        method: HttpMethod.post,
        path: path,
        query: query,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
    );
  }
}
