import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../auth/session_provider.dart';
import '../models/error.dart';
import '../models/json.dart';
import '../models/upload.dart';
import 'cache.dart';
import 'config.dart';
import 'logging.dart';
import 'request.dart';

/// The transport every `raw_lib` client is built on.
///
/// It owns authentication headers, the device id, retries, single-flight
/// de-duplication, caching, cancellation, logging, and the mapping from
/// transport failures to [RawLibException]. `RawlyClient`, `RestClient`, and
/// `UploadClient` are thin layers on top, and any custom protocol client can
/// use it directly.
class RawLibHttp {
  /// Creates a transport.
  ///
  /// Pass [dio] to reuse an existing Dio instance (its interceptors are kept);
  /// the base URL and any unset timeouts are filled in from [config].
  RawLibHttp({
    required String baseUrl,
    Dio? dio,
    this.config = const RawLibClientConfig(),
    SessionProvider? session,
    String? deviceId,
  })  : _dio = dio ?? Dio(),
        _session = session,
        _deviceId = deviceId {
    final options = _dio.options;
    options.baseUrl = baseUrl;
    options.connectTimeout ??= config.connectTimeout;
    options.receiveTimeout ??= config.receiveTimeout;
    options.sendTimeout ??= config.sendTimeout;
    options.headers = <String, dynamic>{
      ...config.defaultHeaders,
      ...options.headers,
    };
  }

  final Dio _dio;
  final Map<String, Future<RawLibResponse>> _inflight =
      <String, Future<RawLibResponse>>{};

  /// Transport settings.
  final RawLibClientConfig config;

  SessionProvider? _session;
  String? _deviceId;

  late final RawLibLogger _logger =
      config.logger ?? const ConsoleRawLibLogger();

  /// Read by the browser adapter, which is the only place cookies matter.
  Map<String, dynamic>? get _requestExtra => config.withCredentials
      ? const <String, dynamic>{'withCredentials': true}
      : null;

  /// The underlying Dio instance, for advanced configuration.
  Dio get dio => _dio;

  /// The attached session, when there is one.
  SessionProvider? get session => _session;

  /// The device id sent with requests, when known.
  String? get deviceId => _deviceId;

  /// Attaches (or detaches, with `null`) the session used for auth headers and
  /// automatic refresh.
  void attachSession(SessionProvider? session) {
    _session = session;
  }

  /// Overrides the device id sent with requests.
  void setDeviceId(String? deviceId) {
    _deviceId = deviceId;
  }

  /// Adds a raw Dio interceptor, for anything `raw_lib` does not cover.
  void addInterceptor(Interceptor interceptor) {
    _dio.interceptors.add(interceptor);
  }

  /// Sends [request], applying auth, retry, de-duplication, and caching.
  Future<RawLibResponse> send(RawLibRequest request) async {
    final store = config.cache;
    final wantsCache =
        request.cacheTtl != null && store != null && !request.bypassCache;
    final wantsDedupe =
        config.dedupe && request.isIdempotent && request.cancelToken == null;

    if (!wantsCache && !wantsDedupe) return _execute(request);

    final key = await _requestKey(request);
    if (wantsDedupe) {
      final pending = _inflight[key];
      if (pending != null) return pending;
    }

    final future =
        wantsCache ? _executeCached(request, store, key) : _execute(request);
    if (wantsDedupe) _track(key, future);
    return future;
  }

  /// Sends a multipart upload, applying auth and a single refresh retry.
  Future<RawLibResponse> upload(RawLibUploadRequest request) async {
    var allowRefresh = !request.skipAuth;

    while (true) {
      final cancelToken = request.cancelToken;
      if (cancelToken != null && cancelToken.isCancelled) {
        throw RawLibException.cancelled();
      }

      try {
        return await _dispatchUpload(request);
      } on RawLibException catch (error) {
        if (allowRefresh && error.isUnauthorized) {
          allowRefresh = false;
          final session = _session;
          if (session != null && await session.refresh()) continue;
        }
        rethrow;
      }
    }
  }

  /// Releases the underlying HTTP client.
  Future<void> close() async {
    _inflight.clear();
    _dio.close(force: true);
  }

  Future<RawLibResponse> _executeCached(
    RawLibRequest request,
    CacheStore store,
    String key,
  ) async {
    final cached = await store.read(key);
    final cachedJson = asJson(cached);
    if (cachedJson != null) {
      _log(RawLibLogLevel.debug,
          'cache hit ${request.method.wire} ${request.path}');
      return RawLibResponse.fromCache(cachedJson);
    }

    final response = await _execute(request);
    if (response.isSuccess) {
      await store.write(key, response.toJson(), ttl: request.cacheTtl);
    }
    return response;
  }

  Future<RawLibResponse> _execute(RawLibRequest request) async {
    var attempt = 0;
    var allowRefresh = !request.skipAuth;

    while (true) {
      final cancelToken = request.cancelToken;
      if (cancelToken != null && cancelToken.isCancelled) {
        throw RawLibException.cancelled();
      }

      try {
        return await _dispatch(request);
      } on RawLibException catch (error) {
        if (allowRefresh && error.isUnauthorized) {
          allowRefresh = false;
          final session = _session;
          if (session != null && await session.refresh()) {
            continue;
          }
        }

        if (request.isIdempotent && config.retry.shouldRetry(error, attempt)) {
          attempt++;
          final delay = config.retry.delayFor(
            attempt - 1,
            retryAfter: error.retryAfter,
          );
          _log(RawLibLogLevel.warning,
              'retry ${request.method.wire} ${request.path}', <String, Object?>{
            'attempt': attempt,
            'delayMs': delay.inMilliseconds,
            'code': error.code,
          });
          await Future<void>.delayed(delay);
          continue;
        }

        rethrow;
      }
    }
  }

  Future<RawLibResponse> _dispatch(RawLibRequest request) async {
    final headers = await _buildHeaders(
      request.headers,
      skipAuth: request.skipAuth,
    );
    _log(
      RawLibLogLevel.debug,
      '→ ${request.method.wire} ${request.path}',
      <String, Object?>{
        'headers': redactHeaders(headers),
        'query': request.query,
        'body': redactJson(request.body),
      },
    );

    try {
      final response = await _dio.request<dynamic>(
        request.path,
        data: request.body == null ? null : jsonSafe(request.body),
        queryParameters: request.query,
        cancelToken: request.cancelToken?.dioToken,
        options: Options(
          method: request.method.wire,
          headers: headers,
          receiveTimeout: request.timeout,
          sendTimeout: request.timeout,
          extra: _requestExtra,
        ),
      );
      final result = RawLibResponse.fromDio(response);
      _log(
        RawLibLogLevel.debug,
        '← ${result.statusCode} ${request.method.wire} ${request.path}',
        <String, Object?>{'data': redactJson(result.data)},
      );
      return result;
    } on DioException catch (error, stackTrace) {
      final mapped = _mapDioException(error);
      _log(
        RawLibLogLevel.error,
        '✖ ${request.method.wire} ${request.path}',
        <String, Object?>{
          'code': mapped.code,
          'status': mapped.statusCode,
          'message': mapped.message,
        },
      );
      Error.throwWithStackTrace(mapped, stackTrace);
    }
  }

  Future<RawLibResponse> _dispatchUpload(RawLibUploadRequest request) async {
    final formData = FormData();
    for (final file in request.files) {
      formData.files.add(
        MapEntry<String, MultipartFile>(request.field, _toMultipartFile(file)),
      );
    }
    final fields = request.fields;
    if (fields != null) {
      for (final entry in fields.entries) {
        formData.fields.add(MapEntry<String, String>(entry.key, entry.value));
      }
    }

    final headers = await _buildHeaders(
      request.headers,
      skipAuth: request.skipAuth,
    );
    final onProgress = request.onProgress;
    _log(RawLibLogLevel.debug,
        '→ POST ${request.path} (upload)', <String, Object?>{
      'headers': redactHeaders(headers),
      'files': request.files.map((file) => file.filename).toList(),
    });

    try {
      final response = await _dio.request<dynamic>(
        request.path,
        data: formData,
        queryParameters: request.query,
        cancelToken: request.cancelToken?.dioToken,
        onSendProgress: onProgress == null
            ? null
            : (sent, total) => onProgress(UploadProgress(sent, total)),
        options: Options(
          method: HttpMethod.post.wire,
          headers: headers,
          receiveTimeout: request.timeout,
          sendTimeout: request.timeout,
          extra: _requestExtra,
        ),
      );
      return RawLibResponse.fromDio(response);
    } on DioException catch (error, stackTrace) {
      Error.throwWithStackTrace(_mapDioException(error), stackTrace);
    }
  }

  Future<Map<String, dynamic>> _buildHeaders(
    Map<String, String>? extra, {
    required bool skipAuth,
  }) async {
    final headers = <String, dynamic>{...?extra};
    final session = _session;

    if (!skipAuth && session != null) {
      final token = await session.accessToken();
      if (token != null && token.isNotEmpty) {
        headers['authorization'] = 'Bearer $token';
      }
    }

    final device = _deviceId ?? await session?.ensureDeviceId();
    if (device != null && device.isNotEmpty) {
      headers.putIfAbsent(config.deviceIdHeader, () => device);
    }

    return headers;
  }

  Future<String> _requestKey(RawLibRequest request) async {
    final scope = request.cacheScope == CacheScope.user
        ? await _tokenFingerprint()
        : 'global';
    return <String>[
      scope,
      request.method.wire,
      _dio.options.baseUrl,
      request.path,
      stableJsonEncode(request.query ?? const <String, dynamic>{}),
      stableJsonEncode(request.body),
    ].join('|');
  }

  Future<String> _tokenFingerprint() async {
    final session = _session;
    if (session == null) return 'anon';
    final token = await session.accessToken();
    if (token == null || token.isEmpty) return 'anon';
    final head = token.substring(0, token.length < 12 ? token.length : 12);
    return 'user:${token.length}:$head';
  }

  void _track(String key, Future<RawLibResponse> future) {
    _inflight[key] = future;
    unawaited(
      future.then<void>(
        (_) => _removeInflight(key, future),
        onError: (Object _, StackTrace __) => _removeInflight(key, future),
      ),
    );
  }

  void _removeInflight(String key, Future<RawLibResponse> future) {
    if (identical(_inflight[key], future)) _inflight.remove(key);
  }

  RawLibException _mapDioException(DioException error) {
    // Use comparisons instead of an exhaustive switch: Dio adds enum values in
    // minor releases, and a switch would then fail to compile for older
    // versions in the supported range.
    final type = error.type;
    if (type == DioExceptionType.cancel) {
      return RawLibException.cancelled(
        error.message ?? 'Request was cancelled',
      );
    }
    if (type == DioExceptionType.connectionTimeout ||
        type == DioExceptionType.sendTimeout ||
        type == DioExceptionType.receiveTimeout) {
      return RawLibException.timeout(
        error.message ?? 'Request timed out',
        cause: error.error,
      );
    }
    if (type == DioExceptionType.connectionError ||
        type == DioExceptionType.badCertificate) {
      return RawLibException.network(
        error.message ?? 'Network error',
        cause: error.error,
      );
    }
    if (type == DioExceptionType.badResponse) {
      return _fromBadResponse(error.response);
    }
    return RawLibException.network(
      error.message ?? 'Request failed',
      cause: error.error,
    );
  }

  RawLibException _fromBadResponse(Response<dynamic>? response) {
    final status = response?.statusCode;
    final requestId = response?.headers.value('x-request-id');
    final retryAfter = _parseRetryAfter(response?.headers.value('retry-after'));

    var json = asJson(response?.data);
    if (json == null) {
      final raw = response?.data;
      if (raw is String && raw.isNotEmpty) {
        try {
          json = asJson(jsonDecode(raw));
        } on FormatException {
          json = null;
        }
      }
    }

    if (json != null) {
      return RawLibException.fromJson(
        json,
        statusCode: status,
        requestId: requestId,
        retryAfter: retryAfter,
      );
    }

    return RawLibException(
      code: RawLibException.defaultCodeForStatus(status),
      message: response?.statusMessage ??
          RawLibException.defaultMessageForStatus(status),
      statusCode: status,
      requestId: requestId,
      retryAfter: retryAfter,
      kind: RawLibException.kindForStatus(status),
    );
  }

  Duration? _parseRetryAfter(String? value) {
    if (value == null || value.isEmpty) return null;
    final seconds = int.tryParse(value);
    if (seconds != null && seconds >= 0) return Duration(seconds: seconds);

    final date = DateTime.tryParse(value);
    if (date == null) return null;
    final delta = date.difference(DateTime.now());
    return delta.isNegative ? Duration.zero : delta;
  }

  void _log(
    RawLibLogLevel level,
    String message, [
    Map<String, Object?> data = const <String, Object?>{},
  ]) {
    if (!config.enableLogging) return;
    _logger.log(RawLibLogEvent(level: level, message: message, data: data));
  }
}

MultipartFile _toMultipartFile(UploadFile file) {
  final type = file.contentType ?? contentTypeForFilename(file.filename);
  return MultipartFile.fromBytes(
    file.bytes,
    filename: file.filename,
    contentType: type == null ? null : DioMediaType.parse(type),
  );
}
