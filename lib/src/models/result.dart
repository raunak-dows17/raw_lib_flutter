import 'error.dart';
import 'json.dart';

/// The outcome of one intent inside a Rawly snapshot.
///
/// A failing intent never fails the rest of a batch, so every result is either
/// a success carrying data or a failure carrying a [RawLibException].
sealed class IntentResult<T> {
  /// Creates a result.
  const IntentResult();

  /// Reads a result from `{ ok, data | error }`.
  static IntentResult<Object?> fromJson(Json json) {
    if (json['ok'] == true) {
      return IntentSuccess<Object?>(json['data']);
    }
    final errorJson = asJson(json['error']);
    return IntentFailure<Object?>(
      errorJson == null
          ? RawLibException(
              code: 'INTERNAL_ERROR',
              message: (json['message'] ?? 'Intent failed').toString(),
              kind: RawLibErrorKind.server,
            )
          : RawLibException.fromJson(errorJson),
    );
  }

  /// True for [IntentSuccess].
  bool get ok;

  /// The payload, or `null` for a failure.
  T? get data => null;

  /// The failure, or `null` for a success.
  RawLibException? get error => null;

  /// Returns the payload or throws the failure.
  T unwrap() {
    return switch (this) {
      IntentSuccess<T>(:final data) => data,
      IntentFailure<T>(:final error) => throw error,
    };
  }

  /// Returns the payload, or `null` for a failure.
  T? valueOrNull() => switch (this) {
        IntentSuccess<T>(:final data) => data,
        IntentFailure<T>() => null,
      };

  /// Collapses both branches into one value.
  R fold<R>(
    R Function(T data) onSuccess,
    R Function(RawLibException error) onFailure,
  ) {
    return switch (this) {
      IntentSuccess<T>(:final data) => onSuccess(data),
      IntentFailure<T>(:final error) => onFailure(error),
    };
  }

  /// Transforms a success payload, preserving a failure untouched.
  IntentResult<R> map<R>(R Function(T data) transform) {
    return switch (this) {
      IntentSuccess<T>(:final data) => IntentSuccess<R>(transform(data)),
      IntentFailure<T>(:final error) => IntentFailure<R>(error),
    };
  }

  /// Serializes this result.
  Json toJson() {
    return switch (this) {
      IntentSuccess<T>(:final data) => <String, dynamic>{
          'ok': true,
          'data': jsonSafe(data),
        },
      IntentFailure<T>(:final error) => <String, dynamic>{
          'ok': false,
          'error': error.toJson(),
        },
    };
  }
}

/// Turns a raw snapshot result into a typed one.
///
/// A missing result becomes a [RawLibException] with code `BAD_RESPONSE`, and a
/// decoder that throws becomes a failure with code `DECODE_ERROR` instead of an
/// unhandled exception, so a UI can render it like any other intent error.
IntentResult<T> decodeIntentResult<T>(
  IntentResult<Object?>? result,
  T Function(Object? json) decode,
  String key,
) {
  if (result == null) {
    return IntentFailure<T>(
      RawLibException.badResponse(
          'Snapshot did not contain a result for `$key`'),
    );
  }

  return switch (result) {
    IntentSuccess<Object?>(:final data) => _decodeIntentData<T>(data, decode),
    IntentFailure<Object?>(:final error) => IntentFailure<T>(error),
  };
}

IntentResult<T> _decodeIntentData<T>(
  Object? data,
  T Function(Object? json) decode,
) {
  try {
    return IntentSuccess<T>(decode(data));
  } catch (error) {
    return IntentFailure<T>(
      RawLibException.decoding(
        'Failed to decode the result into $T',
        cause: error,
        details: data,
      ),
    );
  }
}

/// A successful intent.
final class IntentSuccess<T> extends IntentResult<T> {
  /// Creates a success.
  const IntentSuccess(this.data);

  /// The payload returned by the handler.
  @override
  final T data;

  @override
  bool get ok => true;

  @override
  String toString() => 'IntentSuccess($data)';
}

/// A failed intent.
final class IntentFailure<T> extends IntentResult<T> {
  /// Creates a failure.
  const IntentFailure(this.error);

  /// Why the intent failed.
  @override
  final RawLibException error;

  @override
  bool get ok => false;

  @override
  String toString() => 'IntentFailure(${error.code}: ${error.message})';
}
