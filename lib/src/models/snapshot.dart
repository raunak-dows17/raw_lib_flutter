import 'error.dart';
import 'json.dart';
import 'result.dart';

/// Execution statistics for one snapshot.
class SnapshotMeta {
  /// Creates snapshot metadata.
  const SnapshotMeta({
    required this.tookMs,
    required this.executed,
    required this.deduped,
  });

  /// Reads metadata from JSON, tolerating a missing or partial `meta` object.
  factory SnapshotMeta.fromJson(Json json) {
    return SnapshotMeta(
      tookMs: _asInt(json['tookMs']) ?? 0,
      executed: _asInt(json['executed']) ?? 0,
      deduped: _asInt(json['deduped']) ?? 0,
    );
  }

  /// Wall-clock time the backend spent resolving the batch.
  final int tookMs;

  /// Number of unique handlers that actually ran.
  final int executed;

  /// Number of intents collapsed into an existing execution.
  final int deduped;

  /// Serializes this metadata.
  Json toJson() => <String, dynamic>{
        'tookMs': tookMs,
        'executed': executed,
        'deduped': deduped,
      };

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  @override
  String toString() =>
      'SnapshotMeta(tookMs: $tookMs, executed: $executed, deduped: $deduped)';
}

/// One Rawly response: a result per intent plus execution metadata.
///
/// Keys match the snapshot keys the backend assigned, which the client
/// predicts with `assignIntentKeys`.
class Snapshot {
  /// Creates a snapshot.
  const Snapshot({required this.results, required this.meta});

  /// Reads a snapshot from `{ results, meta }`.
  factory Snapshot.fromJson(Json json) {
    final rawResults = asJson(json['results']);
    final results = <String, IntentResult<Object?>>{};
    if (rawResults != null) {
      for (final entry in rawResults.entries) {
        final value = asJson(entry.value);
        if (value == null) continue;
        results[entry.key] = IntentResult.fromJson(value);
      }
    }

    final metaJson = asJson(json['meta']);
    return Snapshot(
      results: results,
      meta: metaJson == null
          ? SnapshotMeta(
              tookMs: 0,
              executed: results.length,
              deduped: 0,
            )
          : SnapshotMeta.fromJson(metaJson),
    );
  }

  /// Result per snapshot key.
  final Map<String, IntentResult<Object?>> results;

  /// Backend execution statistics.
  final SnapshotMeta meta;

  /// Every key present in the snapshot.
  Iterable<String> get keys => results.keys;

  /// True when [key] exists and succeeded.
  bool ok(String key) => results[key]?.ok ?? false;

  /// True when [key] exists.
  bool has(String key) => results.containsKey(key);

  /// The raw result for [key], or `null` when it is missing.
  IntentResult<Object?>? result(String key) => results[key];

  /// The payload for [key] cast to [T], or `null` when missing or failed.
  T? data<T>(String key) {
    final result = results[key];
    if (result is IntentSuccess<Object?>) {
      final value = result.data;
      return value is T ? value : null;
    }
    return null;
  }

  /// The failure for [key], or `null` when it succeeded or is missing.
  RawLibException? error(String key) => results[key]?.error;

  /// Every failed result, keyed by snapshot key.
  Map<String, RawLibException> get failures => <String, RawLibException>{
        for (final entry in results.entries)
          if (entry.value.error case final RawLibException error)
            entry.key: error,
      };

  /// Throws the first failure, if any. Useful after a "must all succeed" batch.
  void throwIfFailed() {
    for (final entry in results.entries) {
      final error = entry.value.error;
      if (error != null) throw error;
    }
  }

  /// Serializes this snapshot.
  Json toJson() => <String, dynamic>{
        'results': <String, dynamic>{
          for (final entry in results.entries) entry.key: entry.value.toJson(),
        },
        'meta': meta.toJson(),
      };

  @override
  String toString() => 'Snapshot(keys: ${results.keys.toList()}, meta: $meta)';
}
