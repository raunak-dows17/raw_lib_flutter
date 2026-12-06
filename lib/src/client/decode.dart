import '../models/error.dart';

/// Converts a decoded response body into [T].
///
/// When [decode] is provided it owns the conversion. Otherwise the body must
/// already be a [T] (which covers `Map<String, dynamic>`, `List<dynamic>`,
/// `String`, `num`, `bool`, and `void`-like nullable types).
T decodeResponse<T>(Object? data, T Function(Object? json)? decode) {
  if (decode != null) {
    try {
      return decode(data);
    } catch (error) {
      throw RawLibException.decoding(
        'Failed to decode the response into $T',
        cause: error,
        details: data,
      );
    }
  }
  if (data is T) return data;
  if (data == null && null is T) return null as T;
  throw RawLibException.decoding(
    'Expected $T but received ${data.runtimeType}',
    details: data,
  );
}
