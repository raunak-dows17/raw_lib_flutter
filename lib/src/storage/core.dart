import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../models/json.dart';

/// A storage failure.
class RawStorageException implements Exception {
  /// Creates a storage failure.
  const RawStorageException(this.code, this.message, {this.cause});

  /// Stable machine-readable code.
  final String code;

  /// Human-readable message.
  final String message;

  /// Underlying error, when any.
  final Object? cause;

  @override
  String toString() => 'RawStorageException($code): $message';
}

/// A 256-bit key for SQLCipher or AES-GCM.
///
/// The key is never persisted by the storage layer and never appears in
/// `toString`. Keep it in platform secure storage and pass it to the store at
/// startup.
class RawStorageKey {
  /// Creates a key from exactly 32 bytes.
  RawStorageKey(List<int> bytes)
      : bytes = List<int>.unmodifiable(
          bytes.length == 32
              ? bytes
              : throw RawStorageException(
                  'VALIDATION_FAILED',
                  'A storage key must be exactly 32 bytes',
                ),
        );

  /// Generates a cryptographically secure key.
  factory RawStorageKey.generate({Random? random}) {
    final source = random ?? Random.secure();
    return RawStorageKey(
      List<int>.generate(32, (_) => source.nextInt(256), growable: false),
    );
  }

  /// Decodes a base64 key.
  factory RawStorageKey.fromBase64(String value) {
    try {
      return RawStorageKey(base64Decode(value));
    } catch (error) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Storage key is not valid base64',
        cause: error,
      );
    }
  }

  /// Decodes a hex key.
  factory RawStorageKey.fromHex(String value) {
    final normalized = value.trim();
    if (normalized.length != 64) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'A hex storage key must be 64 characters',
      );
    }
    final bytes = <int>[];
    for (var index = 0; index < normalized.length; index += 2) {
      final byte = int.tryParse(
        normalized.substring(index, index + 2),
        radix: 16,
      );
      if (byte == null) {
        throw const RawStorageException(
          'VALIDATION_FAILED',
          'A hex storage key may only contain 0-9 and a-f',
        );
      }
      bytes.add(byte);
    }
    return RawStorageKey(bytes);
  }

  /// Raw key material.
  final List<int> bytes;

  /// Base64 representation, for secure storage adapters.
  String toBase64() => base64Encode(bytes);

  /// Hex representation.
  String toHex() =>
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

  @override
  String toString() => 'RawStorageKey(<redacted>)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! RawStorageKey) return false;
    if (other.bytes.length != bytes.length) return false;
    for (var index = 0; index < bytes.length; index++) {
      if (bytes[index] != other.bytes[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(bytes);
}

/// Converts a typed value to and from a JSON object.
///
/// ```dart
/// const userCodec = RawCodec<User>(
///   encode: (user) => user.toJson(),
///   decode: User.fromJson,
/// );
/// ```
class RawCodec<T> {
  /// Creates a codec.
  const RawCodec({required this.encode, required this.decode});

  /// Converts a value into a JSON object.
  final Object? Function(T value) encode;

  /// Converts a JSON object back into a value.
  final T Function(Object? json) decode;
}

/// The default codec for untyped JSON documents.
final RawCodec<Json> rawJsonCodec = RawCodec<Json>(
  encode: (value) => value,
  decode: (value) {
    final json = asJson(value);
    if (json == null) {
      throw const RawStorageException(
        'CORRUPT',
        'Stored document is not a JSON object',
      );
    }
    return json;
  },
);

/// A stored document plus its metadata.
class RawDocument<T> {
  /// Creates a document.
  const RawDocument({
    required this.id,
    required this.value,
    required this.createdAt,
    required this.updatedAt,
    this.expiresAt,
  });

  /// Document id.
  final String id;

  /// Decoded value.
  final T value;

  /// First write time.
  final DateTime createdAt;

  /// Last write time.
  final DateTime updatedAt;

  /// Expiry time, when a TTL applies.
  final DateTime? expiresAt;

  /// True when [now] is at or after [expiresAt].
  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);
}

/// What changed in a collection.
enum RawChangeKind { put, delete, expired, clear }

/// One committed change.
class RawChange {
  /// Creates a change notification.
  const RawChange({
    required this.collection,
    required this.id,
    required this.kind,
    required this.at,
  });

  /// Collection name.
  final String collection;

  /// Document id, or `*` for [RawChangeKind.clear].
  final String id;

  /// Kind of change.
  final RawChangeKind kind;

  /// Commit time.
  final DateTime at;
}

/// Supported filter operations.
enum RawWhereKind {
  all,
  eq,
  ne,
  gt,
  gte,
  lt,
  lte,
  inList,
  notInList,
  contains,
  startsWith,
  endsWith,
  isNull,
  isNotNull,
  exists,
  and,
  or,
  not,
}

const Object _missing = Object();

/// A validated document filter.
///
/// Field paths use dots for nested objects, for example `profile.city`. The
/// same expression runs in memory, over SQLite JSON1, and over the encrypted
/// web backend.
class RawWhere {
  const RawWhere._(
    this.kind, {
    this.field,
    this.value,
    this.values,
    this.children,
  });

  /// Matches every document.
  const RawWhere.all() : this._(RawWhereKind.all);

  /// Field equals [value].
  factory RawWhere.eq(String field, Object? value) => RawWhere._(
        RawWhereKind.eq,
        field: validateRawField(field),
        value: value,
      );

  /// Field does not equal [value].
  factory RawWhere.ne(String field, Object? value) => RawWhere._(
        RawWhereKind.ne,
        field: validateRawField(field),
        value: value,
      );

  /// Field is greater than [value].
  factory RawWhere.gt(String field, Object? value) => RawWhere._(
        RawWhereKind.gt,
        field: validateRawField(field),
        value: value,
      );

  /// Field is greater than or equal to [value].
  factory RawWhere.gte(String field, Object? value) => RawWhere._(
        RawWhereKind.gte,
        field: validateRawField(field),
        value: value,
      );

  /// Field is less than [value].
  factory RawWhere.lt(String field, Object? value) => RawWhere._(
        RawWhereKind.lt,
        field: validateRawField(field),
        value: value,
      );

  /// Field is less than or equal to [value].
  factory RawWhere.lte(String field, Object? value) => RawWhere._(
        RawWhereKind.lte,
        field: validateRawField(field),
        value: value,
      );

  /// Field is one of [values].
  factory RawWhere.inList(String field, Iterable<Object?> values) => RawWhere._(
        RawWhereKind.inList,
        field: validateRawField(field),
        values: List<Object?>.unmodifiable(values),
      );

  /// Field is none of [values].
  factory RawWhere.notInList(String field, Iterable<Object?> values) =>
      RawWhere._(
        RawWhereKind.notInList,
        field: validateRawField(field),
        values: List<Object?>.unmodifiable(values),
      );

  /// A string field contains [value], or a list contains [value].
  factory RawWhere.contains(String field, Object? value) => RawWhere._(
        RawWhereKind.contains,
        field: validateRawField(field),
        value: value,
      );

  /// A string field starts with [value].
  factory RawWhere.startsWith(String field, String value) => RawWhere._(
        RawWhereKind.startsWith,
        field: validateRawField(field),
        value: value,
      );

  /// A string field ends with [value].
  factory RawWhere.endsWith(String field, String value) => RawWhere._(
        RawWhereKind.endsWith,
        field: validateRawField(field),
        value: value,
      );

  /// Field is null or missing.
  factory RawWhere.isNull(String field) => RawWhere._(
        RawWhereKind.isNull,
        field: validateRawField(field),
      );

  /// Field exists and is not null.
  factory RawWhere.isNotNull(String field) => RawWhere._(
        RawWhereKind.isNotNull,
        field: validateRawField(field),
      );

  /// Field exists, even when its value is null.
  factory RawWhere.exists(String field) => RawWhere._(
        RawWhereKind.exists,
        field: validateRawField(field),
      );

  /// Operation.
  final RawWhereKind kind;

  /// Field path, when the operation needs one.
  final String? field;

  /// Scalar operand.
  final Object? value;

  /// List operand.
  final List<Object?>? values;

  /// Nested expressions.
  final List<RawWhere>? children;

  /// Both this and [other].
  RawWhere and(RawWhere other) => RawWhere._(
        RawWhereKind.and,
        children: List<RawWhere>.unmodifiable(<RawWhere>[this, other]),
      );

  /// Either this or [other].
  RawWhere or(RawWhere other) => RawWhere._(
        RawWhereKind.or,
        children: List<RawWhere>.unmodifiable(<RawWhere>[this, other]),
      );

  /// Negates this expression.
  RawWhere not() => RawWhere._(
        RawWhereKind.not,
        children: List<RawWhere>.unmodifiable(<RawWhere>[this]),
      );

  /// Shorthand for [and].
  RawWhere operator &(RawWhere other) => and(other);

  /// Shorthand for [or].
  RawWhere operator |(RawWhere other) => or(other);

  /// Evaluates the filter against one document.
  bool matches(Json document) {
    switch (kind) {
      case RawWhereKind.all:
        return true;
      case RawWhereKind.and:
        return children!.every((child) => child.matches(document));
      case RawWhereKind.or:
        return children!.any((child) => child.matches(document));
      case RawWhereKind.not:
        return !children!.single.matches(document);
      case RawWhereKind.eq:
        return _equals(_read(document), value);
      case RawWhereKind.ne:
        return !_equals(_read(document), value);
      case RawWhereKind.gt:
        final result = _compare(document, value);
        return result != null && result > 0;
      case RawWhereKind.gte:
        final result = _compare(document, value);
        return result != null && result >= 0;
      case RawWhereKind.lt:
        final result = _compare(document, value);
        return result != null && result < 0;
      case RawWhereKind.lte:
        final result = _compare(document, value);
        return result != null && result <= 0;
      case RawWhereKind.inList:
        return values!.any((item) => _equals(_read(document), item));
      case RawWhereKind.notInList:
        return !values!.any((item) => _equals(_read(document), item));
      case RawWhereKind.contains:
        return _contains(_read(document), value);
      case RawWhereKind.startsWith:
        return _string(document)?.startsWith(value! as String) ?? false;
      case RawWhereKind.endsWith:
        return _string(document)?.endsWith(value! as String) ?? false;
      case RawWhereKind.isNull:
        return identical(_read(document), _missing) || _read(document) == null;
      case RawWhereKind.isNotNull:
        return !identical(_read(document), _missing) && _read(document) != null;
      case RawWhereKind.exists:
        return !identical(_read(document), _missing);
    }
  }

  Object? _read(Json document) {
    Object? current = document;
    for (final segment in field!.split('.')) {
      if (current is Map) {
        if (!current.containsKey(segment)) return _missing;
        current = current[segment];
      } else if (current is List) {
        final index = int.tryParse(segment);
        if (index == null || index < 0 || index >= current.length) {
          return _missing;
        }
        current = current[index];
      } else {
        return _missing;
      }
    }
    return current;
  }

  int? _compare(Json document, Object? expected) {
    final actual = _read(document);
    if (actual is num && expected is num) {
      return actual.compareTo(expected);
    }
    if (actual is String && expected is String) {
      return actual.compareTo(expected);
    }
    return null;
  }

  String? _string(Json document) {
    final actual = _read(document);
    return actual is String ? actual : null;
  }

  static bool _equals(Object? left, Object? right) {
    if (identical(left, right)) return true;
    if (left == null || right == null) return left == right;
    if (left is num && right is num) return left == right;
    if (left is Map || left is List || right is Map || right is List) {
      return stableJsonEncode(left) == stableJsonEncode(right);
    }
    return left == right;
  }

  static bool _contains(Object? actual, Object? expected) {
    if (actual is String && expected is String) {
      return actual.contains(expected);
    }
    if (actual is List) {
      return actual.any((item) => _equals(item, expected));
    }
    if (actual is Map) {
      return actual.containsKey(expected);
    }
    return false;
  }

  /// Adds every field referenced by this expression to [fields].
  void collectFields(Set<String> fields) {
    final name = field;
    if (name != null) fields.add(name);
    for (final child in children ?? const <RawWhere>[]) {
      child.collectFields(fields);
    }
  }
}

/// Sort direction for one field.
class RawOrder {
  /// Ascending order.
  RawOrder.asc(String field)
      : field = validateRawField(field),
        descending = false;

  /// Descending order.
  RawOrder.desc(String field)
      : field = validateRawField(field),
        descending = true;

  /// Field path.
  final String field;

  /// True for descending order.
  final bool descending;
}

/// A validated query.
class RawQuery {
  /// Creates a query. All fields are optional.
  const RawQuery({
    this.where,
    this.orderBy = const <RawOrder>[],
    this.limit,
    this.offset,
  });

  /// Filter expression.
  final RawWhere? where;

  /// Sort order, applied left to right.
  final List<RawOrder> orderBy;

  /// Maximum documents to return.
  final int? limit;

  /// Documents to skip.
  final int? offset;

  /// Validates limits and offsets against [maxLimit].
  void validate({required int maxLimit}) {
    final take = limit;
    if (take != null && (take < 0 || take > maxLimit)) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        '`limit` must be between 0 and $maxLimit',
      );
    }
    final skip = offset;
    if (skip != null && skip < 0) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        '`offset` cannot be negative',
      );
    }
  }
}

/// A declared index on one or more document fields.
class RawIndex {
  /// Creates an index.
  RawIndex(
    Iterable<String> fields, {
    this.unique = false,
    this.name,
  }) : fields = List<String>.unmodifiable(
          fields.map(validateRawField),
        ) {
    if (this.fields.isEmpty) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'An index needs at least one field',
      );
    }
    final custom = name;
    if (custom != null && !_indexName.hasMatch(custom)) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'An index name may only contain letters, digits, and underscores',
      );
    }
  }

  /// Indexed fields.
  final List<String> fields;

  /// Whether values must be unique.
  final bool unique;

  /// Optional name. It is derived from the fields when omitted.
  final String? name;
}

/// One schema migration.
class RawMigration {
  /// Creates a migration.
  const RawMigration(this.version, this.up);

  /// Target schema version. Must be greater than 1.
  final int version;

  /// Migration body.
  final Future<void> Function(RawStorageTransaction tx) up;
}

/// Storage initialization options.
class RawStorageOptions {
  /// Creates options and validates the migration chain.
  RawStorageOptions({
    this.version = 1,
    List<RawMigration> migrations = const <RawMigration>[],
    this.onCreate,
  }) : migrations = List<RawMigration>.unmodifiable(migrations) {
    if (version < 1) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Storage version must be at least 1',
      );
    }
    var previous = 1;
    for (final migration in this.migrations) {
      if (migration.version <= previous || migration.version > version) {
        throw RawStorageException(
          'VALIDATION_FAILED',
          'Migrations must be strictly increasing and end at $version',
        );
      }
      previous = migration.version;
    }
  }

  /// Target schema version.
  final int version;

  /// Migrations from version 2 to [version].
  final List<RawMigration> migrations;

  /// Runs once when a database is first created.
  final Future<void> Function(RawStorageTransaction tx)? onCreate;
}

/// A typed collection handle.
abstract interface class RawCollection<T> {
  /// Collection name.
  String get name;

  /// Inserts or replaces [id].
  Future<RawDocument<T>> put(String id, T value, {Duration? ttl});

  /// Inserts a new document.
  Future<RawDocument<T>> add(T value, {String? id, Duration? ttl});

  /// Returns one document, or `null` when missing or expired.
  Future<RawDocument<T>?> get(String id);

  /// Deletes one document.
  Future<bool> delete(String id);

  /// Runs a query.
  Future<List<RawDocument<T>>> query([RawQuery query = const RawQuery()]);

  /// Emits the query result now and again after every committed change.
  Stream<List<RawDocument<T>>> watch([RawQuery query = const RawQuery()]);

  /// Counts matching documents.
  Future<int> count([RawQuery query = const RawQuery()]);

  /// Removes expired documents and returns how many were deleted.
  Future<int> purgeExpired();

  /// Removes every document in the collection.
  Future<int> clear();

  /// Committed changes for this collection.
  Stream<RawChange> get changes;
}

/// A transaction handle.
abstract interface class RawStorageTransaction {
  /// Returns a collection bound to this transaction.
  RawCollection<T> collection<T>(String name);

  /// Runs a backend-specific statement.
  ///
  /// SQLite accepts SQL. Memory and the web backend reject it with
  /// `UNSUPPORTED_CAPABILITY`.
  Future<void> execute(
    String statement, [
    List<Object?> parameters = const <Object?>[],
  ]);
}

/// A document store backend.
abstract interface class RawDocumentStore {
  /// Store name.
  String get name;

  /// Current schema version.
  int get version;

  /// Returns a typed collection handle.
  RawCollection<T> collection<T>(
    String name, {
    required RawCodec<T> codec,
    List<RawIndex> indexes = const <RawIndex>[],
    Duration? ttl,
    int maxQueryLimit = 1000,
  });

  /// Runs [action] atomically.
  Future<T> transaction<T>(Future<T> Function(RawStorageTransaction tx) action);

  /// Removes expired documents from every collection.
  Future<int> purgeExpired();

  /// Committed changes across every collection.
  Stream<RawChange> get changes;

  /// Closes the store. Further operations fail.
  Future<void> close();
}

/// Validates a collection name.
String validateCollectionName(String name) {
  if (!_collectionName.hasMatch(name)) {
    throw const RawStorageException(
      'VALIDATION_FAILED',
      'Collection names must start with a letter and contain at most '
          '64 letters, digits, or underscores',
    );
  }
  return name;
}

/// Validates a document id.
String validateDocumentId(String id) {
  if (id.isEmpty || id.length > 256) {
    throw const RawStorageException(
      'VALIDATION_FAILED',
      'Document ids must be between 1 and 256 characters',
    );
  }
  for (final rune in id.runes) {
    if (rune < 0x20 || rune == 0x7F) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Document ids cannot contain control characters',
      );
    }
  }
  return id;
}

/// Validates one dotted field path.
String validateRawField(String field) {
  if (field.isEmpty || field.length > 256) {
    throw const RawStorageException(
      'VALIDATION_FAILED',
      'Field paths must be between 1 and 256 characters',
    );
  }
  final segments = field.split('.');
  for (final segment in segments) {
    if (!_fieldSegment.hasMatch(segment)) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Invalid field path segment `$segment` in `$field`',
      );
    }
    if (_reservedFields.contains(segment)) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Field path may not contain `$segment`',
      );
    }
  }
  return field;
}

/// Validates a TTL.
Duration? validateTtl(Duration? ttl) {
  if (ttl != null && ttl <= Duration.zero) {
    throw const RawStorageException(
      'VALIDATION_FAILED',
      'TTL must be greater than zero',
    );
  }
  return ttl;
}

/// Validates and normalizes an encoded document.
///
/// The value must be a JSON object with only JSON-safe values. It is copied
/// through an encode/decode round trip so callers cannot mutate stored state
/// after a write and so unsupported objects fail before reaching a backend.
Json validateDocumentJson(Object? encoded) {
  final json = asJson(encoded);
  if (json == null) {
    throw const RawStorageException(
      'VALIDATION_FAILED',
      'A document codec must encode to a JSON object',
    );
  }
  try {
    // Canonical key order makes object equality identical in memory, SQLite,
    // and the encrypted web backend.
    final normalized = asJson(jsonDecode(stableJsonEncode(json)));
    if (normalized == null) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'A document codec must encode to a JSON object',
      );
    }
    return normalized;
  } on RawStorageException {
    rethrow;
  } catch (error) {
    throw RawStorageException(
      'VALIDATION_FAILED',
      'A document contains a value that cannot be stored as JSON',
      cause: error,
    );
  }
}

/// Returns a canonical copy of a JSON value with sorted object keys.
Object? canonicalJsonValue(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  try {
    return jsonDecode(stableJsonEncode(value));
  } catch (error) {
    throw RawStorageException(
      'VALIDATION_FAILED',
      'A query value cannot be represented as JSON',
      cause: error,
    );
  }
}

/// Reads a dotted field path from a JSON document.
Object? readRawField(Json document, String field) {
  Object? current = document;
  for (final segment in field.split('.')) {
    if (current is Map) {
      if (!current.containsKey(segment)) return null;
      current = current[segment];
    } else if (current is List) {
      final index = int.tryParse(segment);
      if (index == null || index < 0 || index >= current.length) return null;
      current = current[index];
    } else {
      return null;
    }
  }
  return current;
}

/// Compares two JSON values, returning `null` when they are not comparable.
int? compareRawValues(Object? left, Object? right) {
  if (left == null && right == null) return 0;
  if (left == null) return -1;
  if (right == null) return 1;
  if (left is num && right is num) return left.compareTo(right);
  if (left is String && right is String) return left.compareTo(right);
  if (left is bool && right is bool) {
    if (left == right) return 0;
    return left ? 1 : -1;
  }
  return null;
}

/// Stable identity for index deduplication.
String rawIndexName(String collection, RawIndex index) {
  final custom = index.name;
  if (custom != null) return 'raw_${collection}_$custom';
  return 'raw_${collection}_${index.fields.join('_')}';
}

final RegExp _collectionName = RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$');
final RegExp _fieldSegment = RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*$');
final RegExp _indexName = RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$');
const Set<String> _reservedFields = <String>{
  '__proto__',
  'constructor',
  'prototype',
};
