import 'dart:convert';

import 'error.dart';
import 'json.dart';

/// The kind of work an intent performs.
///
/// Mirrors `IntentKind` in `raw_lib/rawly`: a handler may declare the kind it
/// accepts and reject anything else.
enum IntentKind {
  /// A read that must not change state.
  read('read'),

  /// A mutation.
  write('write'),

  /// A side effect that is not a plain CRUD write.
  action('action'),

  /// Reserved for streaming targets.
  stream('stream');

  const IntentKind(this.wire);

  /// The value sent to the backend.
  final String wire;

  /// Parses a wire value, throwing a [RawLibException] when it is unknown.
  static IntentKind fromWire(String value) {
    for (final kind in IntentKind.values) {
      if (kind.wire == value) return kind;
    }
    throw RawLibException.validation('Unsupported intent kind: $value');
  }
}

/// Keys the backend refuses because they can poison object prototypes.
const Set<String> reservedIntentKeys = <String>{
  '__proto__',
  'constructor',
  'prototype',
};

/// `Resource:operation`, exactly as `raw_lib` validates it.
final RegExp intentTargetPattern = RegExp(
  r'^([A-Za-z][A-Za-z0-9_.-]*):([A-Za-z][A-Za-z0-9_.-]*)$',
);

/// True when [target] matches `Resource:operation`.
bool isValidIntentTarget(String target) => intentTargetPattern.hasMatch(target);

/// Returns a validation message for [target], or `null` when it is valid.
String? intentTargetError(String target) {
  if (target.isEmpty) return '`intent.target` must be a non-empty string';
  if (!isValidIntentTarget(target)) {
    return 'Invalid target `$target`; expected `Resource:operation`';
  }
  return null;
}

/// One declarative request in a Rawly batch.
///
/// A client says *what* it needs; the backend decides which handler resolves
/// it. There is deliberately no generic "run this query" intent in `raw_lib`.
class Intent {
  /// Creates an intent.
  const Intent({
    required this.kind,
    required this.target,
    this.input,
    this.key,
    this.dependsOn,
  });

  /// A read intent.
  factory Intent.read(
    String target, {
    Object? input,
    String? key,
    List<String>? dependsOn,
  }) {
    return Intent(
      kind: IntentKind.read,
      target: target,
      input: input,
      key: key,
      dependsOn: dependsOn,
    );
  }

  /// A write intent.
  factory Intent.write(
    String target, {
    Object? input,
    String? key,
    List<String>? dependsOn,
  }) {
    return Intent(
      kind: IntentKind.write,
      target: target,
      input: input,
      key: key,
      dependsOn: dependsOn,
    );
  }

  /// An action intent.
  factory Intent.action(
    String target, {
    Object? input,
    String? key,
    List<String>? dependsOn,
  }) {
    return Intent(
      kind: IntentKind.action,
      target: target,
      input: input,
      key: key,
      dependsOn: dependsOn,
    );
  }

  /// A stream intent.
  factory Intent.stream(
    String target, {
    Object? input,
    String? key,
    List<String>? dependsOn,
  }) {
    return Intent(
      kind: IntentKind.stream,
      target: target,
      input: input,
      key: key,
      dependsOn: dependsOn,
    );
  }

  /// Reads an intent from JSON.
  factory Intent.fromJson(Json json) {
    final rawTarget = json['target'];
    if (rawTarget is! String) {
      throw RawLibException.validation('`intent.target` must be a string');
    }
    final rawKey = json['key'];
    if (rawKey != null && rawKey is! String) {
      throw RawLibException.validation('`intent.key` must be a string');
    }
    final rawDependsOn = asJsonList(json['dependsOn']);

    return Intent(
      kind: IntentKind.fromWire((json['kind'] ?? 'read').toString()),
      target: rawTarget,
      input: json['input'],
      key: rawKey as String?,
      dependsOn: rawDependsOn?.map((item) => item.toString()).toList(),
    );
  }

  /// What the intent does.
  final IntentKind kind;

  /// `Resource:operation`, for example `User:me` or `Orders:list`.
  final String target;

  /// Handler input. Omitted from the wire when `null`.
  final Object? input;

  /// Snapshot key. Defaults to [target] on the backend.
  final String? key;

  /// Reserved by `raw_lib` for a future dependency-aware scheduler.
  final List<String>? dependsOn;

  /// Serializes this intent exactly as `raw_lib` expects it.
  Json toJson() => <String, dynamic>{
        'kind': kind.wire,
        'target': target,
        if (input != null) 'input': jsonSafe(input),
        if (key != null) 'key': key,
        if (dependsOn != null && dependsOn!.isNotEmpty) 'dependsOn': dependsOn,
      };

  /// Returns a copy with the given fields replaced.
  Intent copyWith({
    IntentKind? kind,
    String? target,
    Object? input,
    String? key,
    List<String>? dependsOn,
  }) {
    return Intent(
      kind: kind ?? this.kind,
      target: target ?? this.target,
      input: input ?? this.input,
      key: key ?? this.key,
      dependsOn: dependsOn ?? this.dependsOn,
    );
  }

  @override
  String toString() => 'Intent(${jsonEncode(toJson())})';
}

/// Computes the snapshot key the backend will use for each intent.
///
/// This mirrors `assignKeys` in `raw_lib/rawly` so the client can read results
/// without guessing: explicit keys must be non-empty, non-reserved, and unique;
/// implicit keys default to the target and get `#<index>` on collision.
List<String> assignIntentKeys(List<Intent> intents) {
  final used = <String>{};
  final keys = <String>[];

  for (var index = 0; index < intents.length; index++) {
    final intent = intents[index];
    final explicit = intent.key;

    if (explicit != null) {
      if (explicit.isEmpty) {
        throw RawLibException.validation(
          '`intent.key` must be a non-empty string',
        );
      }
      if (reservedIntentKeys.contains(explicit)) {
        throw RawLibException.validation(
          '`intent.key` cannot be a reserved key: `$explicit`',
        );
      }
      if (used.contains(explicit)) {
        throw RawLibException.validation('Duplicate intent key: $explicit');
      }
      used.add(explicit);
      keys.add(explicit);
      continue;
    }

    final base = intent.target.isNotEmpty ? intent.target : 'intent#$index';
    var key = base;
    if (used.contains(key)) key = '$key#$index';
    while (used.contains(key)) {
      key = '$key#$index';
    }

    used.add(key);
    keys.add(key);
  }

  return keys;
}

/// Dedupe key the backend uses to collapse identical intents.
String intentDedupeKey(Intent intent) {
  return '${intent.kind.wire}|${intent.target}|${stableJsonEncode(intent.input)}';
}
