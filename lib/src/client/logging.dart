import '../models/json.dart';

/// Severity of a log event.
enum RawLibLogLevel {
  /// Verbose request/response tracing.
  debug,

  /// Normal lifecycle events.
  info,

  /// Something recoverable.
  warning,

  /// A failed request.
  error,
}

/// One log record.
class RawLibLogEvent {
  /// Creates a log event.
  const RawLibLogEvent({
    required this.level,
    required this.message,
    this.data = const <String, Object?>{},
  });

  /// Severity.
  final RawLibLogLevel level;

  /// Short description.
  final String message;

  /// Structured context, already redacted.
  final Map<String, Object?> data;

  @override
  String toString() {
    final suffix = data.isEmpty ? '' : ' $data';
    return '[raw_lib][${level.name}] $message$suffix';
  }
}

/// Sink for client logs.
///
/// Provide your own to route `raw_lib` events into your logger, crash reporter,
/// or debug console.
abstract class RawLibLogger {
  /// Allows subclasses to be const.
  const RawLibLogger();

  /// Handles one event.
  void log(RawLibLogEvent event);
}

/// Drops every event.
class NoopRawLibLogger extends RawLibLogger {
  /// Creates a no-op logger.
  const NoopRawLibLogger();

  @override
  void log(RawLibLogEvent event) {}
}

/// Prints events to the console.
class ConsoleRawLibLogger extends RawLibLogger {
  /// Creates a console logger.
  const ConsoleRawLibLogger({this.minimumLevel = RawLibLogLevel.debug});

  /// Events below this level are dropped.
  final RawLibLogLevel minimumLevel;

  @override
  void log(RawLibLogEvent event) {
    if (event.level.index < minimumLevel.index) return;
    // ignore: avoid_print
    print(event);
  }
}

/// Headers whose values must never be logged.
const Set<String> sensitiveHeaders = <String>{
  'authorization',
  'cookie',
  'set-cookie',
  'x-api-key',
  'x-auth-token',
};

/// Body keys whose values must never be logged.
const Set<String> sensitiveBodyKeys = <String>{
  'password',
  'accesstoken',
  'access_token',
  'refreshtoken',
  'refresh_token',
  'token',
  'secret',
  'otp',
  'code',
  'authorization',
};

/// Returns a copy of [headers] with sensitive values replaced.
Map<String, Object?> redactHeaders(Map<String, Object?> headers) {
  return <String, Object?>{
    for (final entry in headers.entries)
      entry.key: sensitiveHeaders.contains(entry.key.toLowerCase())
          ? '[redacted]'
          : entry.value,
  };
}

/// Returns a copy of [body] with sensitive values replaced, recursively.
Object? redactBody(Object? body) {
  if (body is Map<Object?, Object?>) {
    return <String, Object?>{
      for (final entry in body.entries)
        entry.key.toString(): sensitiveBodyKeys.contains(
          entry.key.toString().toLowerCase(),
        )
            ? '[redacted]'
            : redactBody(entry.value),
    };
  }
  if (body is Iterable<Object?>) return body.map(redactBody).toList();
  if (body is String && body.length > 512) {
    return '${body.substring(0, 512)}…(${body.length} chars)';
  }
  return body;
}

/// Returns a loggable, redacted view of a JSON payload.
Object? redactJson(Object? value) => redactBody(jsonSafe(value));
