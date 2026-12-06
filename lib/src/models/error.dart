import 'json.dart';

/// Normalized error category, derived from the server code and HTTP status.
enum RawLibErrorKind {
  /// The request or intent input was rejected.
  validation,

  /// The requested resource does not exist.
  notFound,

  /// The request conflicts with existing data.
  conflict,

  /// Sign-in is required, or the session/token is no longer valid.
  unauthorized,

  /// The caller is authenticated but not allowed to do this.
  forbidden,

  /// Too many requests; retry after a delay.
  rateLimited,

  /// The request exceeded a timeout.
  timeout,

  /// The adapter cannot express this query shape.
  unsupportedCapability,

  /// The backend has no handler for the requested target.
  unknownIntent,

  /// A response could not be decoded into the expected type.
  decoding,

  /// A response was structurally wrong (missing `results`, no access token…).
  badResponse,

  /// The backend failed while handling an otherwise valid request.
  server,

  /// The request never reached the backend.
  network,

  /// The caller cancelled the request.
  cancelled,

  /// Anything else.
  unknown,
}

/// Where an error came from.
enum RawLibErrorOrigin {
  /// The backend returned it.
  server,

  /// The client produced it before or after the round trip.
  client,

  /// The transport failed before a response existed.
  network,
}

/// One field-level validation problem.
class FieldError {
  /// Creates a field error.
  const FieldError({required this.path, required this.message, this.code});

  /// Reads a field error from a validator issue.
  factory FieldError.fromJson(Json json) {
    return FieldError(
      path: pathToString(json['path']),
      message: (json['message'] ?? json['error'] ?? '').toString(),
      code: json['code']?.toString(),
    );
  }

  /// Dotted path of the offending field, for example `profile.email`.
  final String path;

  /// Human-readable message.
  final String message;

  /// Optional machine-readable code.
  final String? code;

  /// Serializes this error.
  Json toJson() => <String, dynamic>{
        'path': path,
        'message': message,
        if (code != null) 'code': code,
      };

  /// Flattens a validator path, which may be a string or a segment list.
  static String pathToString(Object? path) {
    if (path == null) return '';
    if (path is String) return path;
    if (path is Iterable<Object?>) {
      return path.map((segment) {
        if (segment is Map<Object?, Object?>) {
          return (segment['key'] ?? '').toString();
        }
        return segment.toString();
      }).join('.');
    }
    return path.toString();
  }

  @override
  String toString() => 'FieldError($path: $message)';
}

/// The single error type every `raw_lib` client call can throw.
///
/// It carries the raw backend `code` (so unknown codes from non-`raw_lib`
/// backends survive), a normalized [kind] for branching, the HTTP status, the
/// request id, and parsed [fieldErrors] for form UIs.
class RawLibException implements Exception {
  /// Creates an exception.
  const RawLibException({
    required this.code,
    required this.message,
    this.details,
    this.statusCode,
    this.requestId,
    this.retryAfter,
    this.kind = RawLibErrorKind.unknown,
    this.origin = RawLibErrorOrigin.server,
    this.cause,
  });

  /// A validation failure produced by the client.
  factory RawLibException.validation(String message, {Object? details}) {
    return RawLibException(
      code: 'VALIDATION_FAILED',
      message: message,
      details: details,
      kind: RawLibErrorKind.validation,
      origin: RawLibErrorOrigin.client,
    );
  }

  /// A response that did not match the expected protocol.
  factory RawLibException.badResponse(
    String message, {
    int? statusCode,
    Object? details,
  }) {
    return RawLibException(
      code: 'BAD_RESPONSE',
      message: message,
      details: details,
      statusCode: statusCode,
      kind: RawLibErrorKind.badResponse,
    );
  }

  /// A response that could not be decoded into the expected type.
  factory RawLibException.decoding(
    String message, {
    Object? cause,
    Object? details,
  }) {
    return RawLibException(
      code: 'DECODE_ERROR',
      message: message,
      details: details,
      cause: cause,
      kind: RawLibErrorKind.decoding,
      origin: RawLibErrorOrigin.client,
    );
  }

  /// A transport failure that never reached the backend.
  factory RawLibException.network(String message, {Object? cause}) {
    return RawLibException(
      code: 'NETWORK_ERROR',
      message: message,
      cause: cause,
      kind: RawLibErrorKind.network,
      origin: RawLibErrorOrigin.network,
    );
  }

  /// A request that exceeded a timeout.
  factory RawLibException.timeout(String message, {Object? cause}) {
    return RawLibException(
      code: 'TIMEOUT',
      message: message,
      cause: cause,
      kind: RawLibErrorKind.timeout,
      origin: RawLibErrorOrigin.network,
    );
  }

  /// A cancelled request.
  factory RawLibException.cancelled(
      [String message = 'Request was cancelled']) {
    return RawLibException(
      code: 'CANCELLED',
      message: message,
      kind: RawLibErrorKind.cancelled,
      origin: RawLibErrorOrigin.client,
    );
  }

  /// A missing or expired session.
  factory RawLibException.unauthorized([
    String message = 'Sign in to continue',
  ]) {
    return RawLibException(
      code: 'UNAUTHORIZED',
      message: message,
      kind: RawLibErrorKind.unauthorized,
      origin: RawLibErrorOrigin.client,
    );
  }

  /// Reads an error from a `raw_lib` shape.
  ///
  /// Accepts `{ error: { code, message, details } }` (HTTP error envelope) and
  /// `{ code, message, details }` (a failed Rawly intent result), and falls back
  /// to a status-derived code when the body carries no code.
  factory RawLibException.fromJson(
    Json json, {
    int? statusCode,
    String? requestId,
    Duration? retryAfter,
    RawLibErrorOrigin origin = RawLibErrorOrigin.server,
  }) {
    final envelope = asJson(json['error']) ?? json;
    final rawCode = envelope['code'] ?? json['code'];
    final code =
        rawCode == null ? defaultCodeForStatus(statusCode) : rawCode.toString();
    final rawMessage = envelope['message'] ?? json['message'];
    final message = rawMessage == null || rawMessage.toString().trim().isEmpty
        ? defaultMessageForStatus(statusCode)
        : rawMessage.toString();
    final rawRequestId = envelope['requestId'] ?? json['requestId'];

    return RawLibException(
      code: code,
      message: message,
      details: envelope['details'] ?? json['details'],
      statusCode: statusCode,
      requestId: rawRequestId?.toString() ?? requestId,
      retryAfter: retryAfter,
      kind: kindFor(code: code, statusCode: statusCode),
      origin: origin,
    );
  }

  /// Raw backend code, for example `VALIDATION_FAILED` or `user_not_found`.
  final String code;

  /// Human-readable message from the backend (or the client).
  final String message;

  /// Optional structured details, usually validator issues.
  final Object? details;

  /// HTTP status, when the error came from a response.
  final int? statusCode;

  /// Backend request id, when the backend sends `x-request-id`.
  final String? requestId;

  /// Server-provided retry delay, parsed from `Retry-After`.
  final Duration? retryAfter;

  /// Normalized category used for branching.
  final RawLibErrorKind kind;

  /// Where the error came from.
  final RawLibErrorOrigin origin;

  /// Underlying transport or decoding error, when there is one.
  final Object? cause;

  /// True when a session is missing, expired, or revoked.
  bool get isUnauthorized => kind == RawLibErrorKind.unauthorized;

  /// True when the caller is authenticated but not permitted.
  bool get isForbidden => kind == RawLibErrorKind.forbidden;

  /// True when the resource does not exist.
  bool get isNotFound => kind == RawLibErrorKind.notFound;

  /// True for input validation failures.
  bool get isValidation => kind == RawLibErrorKind.validation;

  /// True when the request conflicts with existing data.
  bool get isConflict => kind == RawLibErrorKind.conflict;

  /// True when the backend rate-limited the caller.
  bool get isRateLimited => kind == RawLibErrorKind.rateLimited;

  /// True when the request never reached the backend.
  bool get isNetwork => kind == RawLibErrorKind.network;

  /// True when the caller cancelled the request.
  bool get isCancelled => kind == RawLibErrorKind.cancelled;

  /// True when a timeout fired.
  bool get isTimeout => kind == RawLibErrorKind.timeout;

  /// True when the backend failed while handling the request.
  bool get isServerError => kind == RawLibErrorKind.server;

  /// True when retrying the same request could succeed.
  bool get isRetryable {
    switch (kind) {
      case RawLibErrorKind.network:
      case RawLibErrorKind.timeout:
      case RawLibErrorKind.rateLimited:
        return true;
      case RawLibErrorKind.server:
        return statusCode == null || statusCode! >= 500;
      default:
        return false;
    }
  }

  /// Field-level problems extracted from [details], for form UIs.
  List<FieldError> get fieldErrors {
    final raw = details;
    final issues = <Object?>[];
    if (raw is List<Object?>) {
      issues.addAll(raw);
    } else if (raw is Map<Object?, Object?>) {
      final nested = raw['issues'] ?? raw['errors'] ?? raw['fields'];
      if (nested is List<Object?>) issues.addAll(nested);
    }

    final errors = <FieldError>[];
    for (final issue in issues) {
      final json = asJson(issue);
      if (json != null) {
        final error = FieldError.fromJson(json);
        if (error.message.isEmpty && error.path.isEmpty) continue;
        errors.add(error);
      } else if (issue is String && issue.isNotEmpty) {
        errors.add(FieldError(path: '', message: issue));
      }
    }
    return errors;
  }

  /// A message safe to show in a UI.
  ///
  /// Backends usually send user-facing text, so [message] wins; the per-kind
  /// default is only used when the backend sent nothing useful.
  String toUserMessage() {
    final trimmed = message.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return defaultMessageForKind(kind);
  }

  /// Serializes this exception.
  Json toJson() => <String, dynamic>{
        'code': code,
        'message': message,
        if (details != null) 'details': jsonSafe(details),
        if (statusCode != null) 'statusCode': statusCode,
        if (requestId != null) 'requestId': requestId,
      };

  /// Returns a copy with the given fields replaced.
  RawLibException copyWith({
    String? code,
    String? message,
    Object? details,
    int? statusCode,
    String? requestId,
    Duration? retryAfter,
    RawLibErrorKind? kind,
    RawLibErrorOrigin? origin,
    Object? cause,
  }) {
    return RawLibException(
      code: code ?? this.code,
      message: message ?? this.message,
      details: details ?? this.details,
      statusCode: statusCode ?? this.statusCode,
      requestId: requestId ?? this.requestId,
      retryAfter: retryAfter ?? this.retryAfter,
      kind: kind ?? this.kind,
      origin: origin ?? this.origin,
      cause: cause ?? this.cause,
    );
  }

  /// Maps a backend code (and optionally a status) to a [RawLibErrorKind].
  static RawLibErrorKind kindFor({required String code, int? statusCode}) {
    switch (code.toUpperCase()) {
      case 'VALIDATION_FAILED':
        return RawLibErrorKind.validation;
      case 'NOT_FOUND':
        return RawLibErrorKind.notFound;
      case 'CONFLICT':
        return RawLibErrorKind.conflict;
      case 'UNAUTHORIZED':
      case 'INVALID_CREDENTIALS':
      case 'TOKEN_EXPIRED':
      case 'TOKEN_INVALID':
      case 'SESSION_REVOKED':
      case 'FINGERPRINT_MISMATCH':
      case 'OTP_EXPIRED':
      case 'OTP_INVALID':
      case 'OTP_ATTEMPTS_EXCEEDED':
      case 'OTP_ALREADY_USED':
        return RawLibErrorKind.unauthorized;
      case 'FORBIDDEN':
        return RawLibErrorKind.forbidden;
      case 'RATE_LIMITED':
        return RawLibErrorKind.rateLimited;
      case 'TIMEOUT':
        return RawLibErrorKind.timeout;
      case 'UNSUPPORTED_CAPABILITY':
        return RawLibErrorKind.unsupportedCapability;
      case 'UNKNOWN_INTENT':
        return RawLibErrorKind.unknownIntent;
      case 'DECODE_ERROR':
        return RawLibErrorKind.decoding;
      case 'BAD_RESPONSE':
        return RawLibErrorKind.badResponse;
      case 'NETWORK_ERROR':
        return RawLibErrorKind.network;
      case 'CANCELLED':
        return RawLibErrorKind.cancelled;
      case 'ADAPTER_ERROR':
      case 'INTERNAL_ERROR':
        return RawLibErrorKind.server;
    }

    if (statusCode != null) return kindForStatus(statusCode);
    return RawLibErrorKind.unknown;
  }

  /// Maps an HTTP status to a [RawLibErrorKind].
  static RawLibErrorKind kindForStatus(int? status) {
    if (status == null) return RawLibErrorKind.unknown;
    if (status == 401) return RawLibErrorKind.unauthorized;
    if (status == 403) return RawLibErrorKind.forbidden;
    if (status == 404) return RawLibErrorKind.notFound;
    if (status == 409) return RawLibErrorKind.conflict;
    if (status == 429) return RawLibErrorKind.rateLimited;
    if (status == 504 || status == 408) return RawLibErrorKind.timeout;
    if (status >= 500) return RawLibErrorKind.server;
    if (status >= 400) return RawLibErrorKind.validation;
    return RawLibErrorKind.unknown;
  }

  /// The `raw_lib` code that best matches an HTTP status.
  static String defaultCodeForStatus(int? status) {
    switch (kindForStatus(status)) {
      case RawLibErrorKind.validation:
        return 'VALIDATION_FAILED';
      case RawLibErrorKind.notFound:
        return 'NOT_FOUND';
      case RawLibErrorKind.conflict:
        return 'CONFLICT';
      case RawLibErrorKind.unauthorized:
        return 'UNAUTHORIZED';
      case RawLibErrorKind.forbidden:
        return 'FORBIDDEN';
      case RawLibErrorKind.rateLimited:
        return 'RATE_LIMITED';
      case RawLibErrorKind.timeout:
        return 'TIMEOUT';
      case RawLibErrorKind.server:
        return 'INTERNAL_ERROR';
      default:
        return 'UNKNOWN';
    }
  }

  /// Fallback message for a status with no body message.
  static String defaultMessageForStatus(int? status) {
    if (status == null) return 'Request failed';
    return 'Request failed with status $status';
  }

  /// Fallback user-facing message for a kind.
  static String defaultMessageForKind(RawLibErrorKind kind) {
    switch (kind) {
      case RawLibErrorKind.validation:
        return 'Please check the highlighted fields.';
      case RawLibErrorKind.notFound:
        return 'We could not find what you were looking for.';
      case RawLibErrorKind.conflict:
        return 'That change conflicts with something that already exists.';
      case RawLibErrorKind.unauthorized:
        return 'Sign in to continue.';
      case RawLibErrorKind.forbidden:
        return 'You do not have access to that.';
      case RawLibErrorKind.rateLimited:
        return 'Too many requests. Try again in a moment.';
      case RawLibErrorKind.timeout:
        return 'That took too long. Try again.';
      case RawLibErrorKind.unsupportedCapability:
        return 'That request is not supported by this backend.';
      case RawLibErrorKind.unknownIntent:
        return 'The backend does not handle that request.';
      case RawLibErrorKind.decoding:
        return 'We could not read the response.';
      case RawLibErrorKind.badResponse:
        return 'The server sent an unexpected response.';
      case RawLibErrorKind.server:
        return 'Something went wrong on the server.';
      case RawLibErrorKind.network:
        return 'Check your connection and try again.';
      case RawLibErrorKind.cancelled:
        return 'Request cancelled.';
      case RawLibErrorKind.unknown:
        return 'Something went wrong.';
    }
  }

  @override
  String toString() {
    final status = statusCode == null ? '' : ' (HTTP $statusCode)';
    return 'RawLibException($code)$status: $message';
  }
}
