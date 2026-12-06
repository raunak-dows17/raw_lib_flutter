import 'dart:math' as math;

import '../models/error.dart';

/// Error kinds that are retried by default.
const Set<RawLibErrorKind> defaultRetryKinds = <RawLibErrorKind>{
  RawLibErrorKind.network,
  RawLibErrorKind.timeout,
  RawLibErrorKind.rateLimited,
};

/// How failed requests are retried.
///
/// Retries only apply to idempotent requests (REST `GET`/`HEAD`, and Rawly
/// batches where every intent is a `read`), so a retry can never duplicate a
/// write.
class RetryPolicy {
  /// Creates a retry policy.
  const RetryPolicy({
    this.maxAttempts = 3,
    this.initialDelay = const Duration(milliseconds: 300),
    this.multiplier = 2.0,
    this.maxDelay = const Duration(seconds: 8),
    this.respectRetryAfter = true,
    this.retryOn = defaultRetryKinds,
  });

  /// Never retries.
  static const RetryPolicy none = RetryPolicy(maxAttempts: 1);

  /// Three attempts with exponential backoff.
  static const RetryPolicy standard = RetryPolicy();

  /// Total attempts, including the first one.
  final int maxAttempts;

  /// Delay before the first retry.
  final Duration initialDelay;

  /// Growth factor applied to the delay after each attempt.
  final double multiplier;

  /// Upper bound for a computed delay.
  final Duration maxDelay;

  /// When true, a server `Retry-After` header wins over the computed delay.
  final bool respectRetryAfter;

  /// Error kinds that may be retried.
  final Set<RawLibErrorKind> retryOn;

  /// True when [error] may be retried after [attempt] attempts have been made.
  bool shouldRetry(RawLibException error, int attempt) {
    if (attempt + 1 >= maxAttempts) return false;
    if (retryOn.contains(error.kind)) return true;
    final status = error.statusCode;
    return status != null && status >= 500;
  }

  /// Delay before retry number [attempt] (0-based).
  Duration delayFor(int attempt, {Duration? retryAfter}) {
    if (respectRetryAfter && retryAfter != null) return retryAfter;
    final scaled =
        initialDelay.inMilliseconds * math.pow(multiplier, attempt).toDouble();
    final millis = scaled.isFinite ? scaled.round() : maxDelay.inMilliseconds;
    return Duration(milliseconds: math.min(millis, maxDelay.inMilliseconds));
  }

  /// Returns a copy with the given fields replaced.
  RetryPolicy copyWith({
    int? maxAttempts,
    Duration? initialDelay,
    double? multiplier,
    Duration? maxDelay,
    bool? respectRetryAfter,
    Set<RawLibErrorKind>? retryOn,
  }) {
    return RetryPolicy(
      maxAttempts: maxAttempts ?? this.maxAttempts,
      initialDelay: initialDelay ?? this.initialDelay,
      multiplier: multiplier ?? this.multiplier,
      maxDelay: maxDelay ?? this.maxDelay,
      respectRetryAfter: respectRetryAfter ?? this.respectRetryAfter,
      retryOn: retryOn ?? this.retryOn,
    );
  }

  @override
  String toString() => 'RetryPolicy(maxAttempts: $maxAttempts)';
}
