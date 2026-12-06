import 'dart:convert';

/// A decoded JSON object.
typedef Json = Map<String, dynamic>;

/// A decoded JSON array.
typedef JsonList = List<dynamic>;

/// Returns [value] as a [Json] map, or `null` when it is not a map.
///
/// Decoded JSON and hand-built maps are both accepted; keys are coerced to
/// `String` so `Map<dynamic, dynamic>` never leaks into the models.
Json? asJson(Object? value) {
  if (value is Map<Object?, Object?>) {
    return <String, dynamic>{
      for (final entry in value.entries) entry.key.toString(): entry.value,
    };
  }
  return null;
}

/// Returns [value] as a [JsonList], or `null` when it is not a list.
JsonList? asJsonList(Object? value) {
  if (value is List<Object?>) return value;
  return null;
}

/// Recursively converts [value] into something `jsonEncode` accepts.
///
/// `DateTime` becomes an ISO-8601 UTC string (the same shape `raw_lib` Node
/// produces with `Date#toISOString`), maps and iterables are copied, and every
/// other value is returned unchanged.
Object? jsonSafe(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is DateTime) return value.toUtc().toIso8601String();
  if (value is Map<Object?, Object?>) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key.toString(): jsonSafe(entry.value),
    };
  }
  if (value is Iterable<Object?>) return value.map(jsonSafe).toList();
  return value;
}

/// Encodes [value] as JSON with object keys sorted at every level.
///
/// Used for cache keys and request de-duplication, where two structurally
/// equal payloads must produce the same string.
String stableJsonEncode(Object? value) {
  final safe = jsonSafe(value);
  if (safe is Map<Object?, Object?>) {
    final keys = safe.keys.map((key) => key.toString()).toList()..sort();
    final entries = <String>[
      for (final key in keys)
        '${jsonEncode(key)}:${stableJsonEncode(safe[key])}',
    ];
    return '{${entries.join(',')}}';
  }
  if (safe is Iterable<Object?>) {
    return '[${safe.map(stableJsonEncode).join(',')}]';
  }
  return jsonEncode(safe);
}
