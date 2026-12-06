import 'cache.dart';
import 'logging.dart';
import 'retry.dart';

/// Transport-level settings shared by every `raw_lib` client.
class RawLibClientConfig {
  /// Creates a configuration.
  const RawLibClientConfig({
    this.connectTimeout = const Duration(seconds: 10),
    this.receiveTimeout = const Duration(seconds: 20),
    this.sendTimeout = const Duration(seconds: 20),
    this.defaultHeaders = const <String, String>{},
    this.retry = RetryPolicy.standard,
    this.cache,
    this.enableLogging = false,
    this.logger,
    this.dedupe = true,
    this.validateTargets = true,
    this.maxBatchSize = 32,
    this.withCredentials = false,
    this.uploadField = 'file',
    this.deviceIdHeader = 'x-device-id',
  });

  /// Time allowed to open a connection.
  final Duration connectTimeout;

  /// Time allowed to receive a full response.
  final Duration receiveTimeout;

  /// Time allowed to send a request body.
  final Duration sendTimeout;

  /// Headers added to every request unless the request overrides them.
  final Map<String, String> defaultHeaders;

  /// Retry behaviour for idempotent requests.
  final RetryPolicy retry;

  /// Optional response cache. Caching only happens for requests that ask for it
  /// with a TTL.
  final CacheStore? cache;

  /// When true, requests and responses are traced through [logger].
  final bool enableLogging;

  /// Custom logger. Defaults to [ConsoleRawLibLogger] when logging is on.
  final RawLibLogger? logger;

  /// When true, identical in-flight idempotent requests share one round trip.
  final bool dedupe;

  /// When true, Rawly targets are validated before a request is sent.
  final bool validateTargets;

  /// Maximum intents per Rawly batch. `raw_lib` defaults to 32.
  final int maxBatchSize;

  /// Sends cookies with cross-origin requests. Required on web when the
  /// backend authenticates with cookies.
  final bool withCredentials;

  /// Default multipart field name for uploads.
  final String uploadField;

  /// Header used to send the device id used for session fingerprinting.
  final String deviceIdHeader;

  /// Returns a copy with the given fields replaced.
  RawLibClientConfig copyWith({
    Duration? connectTimeout,
    Duration? receiveTimeout,
    Duration? sendTimeout,
    Map<String, String>? defaultHeaders,
    RetryPolicy? retry,
    CacheStore? cache,
    bool? enableLogging,
    RawLibLogger? logger,
    bool? dedupe,
    bool? validateTargets,
    int? maxBatchSize,
    bool? withCredentials,
    String? uploadField,
    String? deviceIdHeader,
  }) {
    return RawLibClientConfig(
      connectTimeout: connectTimeout ?? this.connectTimeout,
      receiveTimeout: receiveTimeout ?? this.receiveTimeout,
      sendTimeout: sendTimeout ?? this.sendTimeout,
      defaultHeaders: defaultHeaders ?? this.defaultHeaders,
      retry: retry ?? this.retry,
      cache: cache ?? this.cache,
      enableLogging: enableLogging ?? this.enableLogging,
      logger: logger ?? this.logger,
      dedupe: dedupe ?? this.dedupe,
      validateTargets: validateTargets ?? this.validateTargets,
      maxBatchSize: maxBatchSize ?? this.maxBatchSize,
      withCredentials: withCredentials ?? this.withCredentials,
      uploadField: uploadField ?? this.uploadField,
      deviceIdHeader: deviceIdHeader ?? this.deviceIdHeader,
    );
  }
}
