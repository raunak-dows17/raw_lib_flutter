import 'dart:async';
import 'dart:convert';

import '../models/json.dart';
import '../utils/uuid.dart';
import 'core.dart';

/// A fast in-memory document store.
///
/// It implements the same contract as the SQLite and web backends, including
/// transactions, unique indexes, TTL, migrations, and watch streams. It is the
/// recommended backend for tests and small ephemeral data.
class MemoryDocumentStore implements RawDocumentStore {
  MemoryDocumentStore._(
    this.name,
    this._options,
    this._clock,
    this._maxDocumentBytes,
  ) : _version = 0;

  /// Opens a memory store and applies migrations.
  ///
  /// [clock] is useful in tests that need deterministic TTL behavior.
  static Future<MemoryDocumentStore> open({
    String name = 'memory',
    RawStorageOptions? options,
    DateTime Function()? clock,
    int maxDocumentBytes = 1024 * 1024,
  }) async {
    final store = MemoryDocumentStore._(
      name,
      options ?? RawStorageOptions(),
      clock ?? () => DateTime.now().toUtc(),
      maxDocumentBytes,
    );
    await store._initialize();
    return store;
  }

  @override
  final String name;

  final RawStorageOptions _options;
  final DateTime Function() _clock;
  final int _maxDocumentBytes;
  final Map<String, _MemoryCollectionState> _states =
      <String, _MemoryCollectionState>{};
  final Map<String, Object> _codecs = <String, Object>{};
  final StreamController<RawChange> _changes =
      StreamController<RawChange>.broadcast();
  final Set<StreamController<List<RawDocument<dynamic>>>> _watchers =
      <StreamController<List<RawDocument<dynamic>>>>{};

  final List<RawChange> _pending = <RawChange>[];
  final Object _zoneKey = Object();
  Future<void> _tail = Future<void>.value();
  int _version;
  int _txDepth = 0;
  bool _closed = false;

  @override
  int get version => _version;

  @override
  Stream<RawChange> get changes => _changes.stream;

  Future<void> _initialize() async {
    final create = _options.onCreate;
    if (create != null) {
      await transaction(create);
    }
    _version = 1;

    for (final migration in _options.migrations) {
      await transaction(migration.up);
      _version = migration.version;
    }
  }

  @override
  RawCollection<T> collection<T>(
    String name, {
    required RawCodec<T> codec,
    List<RawIndex> indexes = const <RawIndex>[],
    Duration? ttl,
    int maxQueryLimit = 1000,
  }) {
    _assertOpen();
    final key = validateCollectionName(name);
    if (maxQueryLimit <= 0) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        '`maxQueryLimit` must be greater than zero',
      );
    }
    final existing = _states[key];
    if (existing != null) {
      _registerCodec<T>(key, codec);
      return _MemoryCollection<T>(this, existing, codec);
    }

    final state = _MemoryCollectionState(
      name: key,
      defaultTtl: validateTtl(ttl),
      maxQueryLimit: maxQueryLimit,
      indexes: List<RawIndex>.unmodifiable(indexes),
    );
    _states[key] = state;
    _registerCodec<T>(key, codec);
    return _MemoryCollection<T>(this, state, codec);
  }

  void _registerCodec<T>(String name, RawCodec<T> codec) {
    final existing = _codecs[name];
    if (existing == null || identical(existing, rawJsonCodec)) {
      _codecs[name] = codec;
      return;
    }
    if (existing.runtimeType != codec.runtimeType) {
      throw RawStorageException(
        'CONFLICT',
        'Collection `$name` is already registered with another codec',
      );
    }
  }

  bool get _insideTransaction => identical(Zone.current[_zoneKey], this);

  @override
  Future<R> transaction<R>(
      Future<R> Function(RawStorageTransaction tx) action) {
    _assertOpen();
    if (_insideTransaction) return _transactionBody(action);
    return _serialize(
      () => runZoned(
        () => _transactionBody(action),
        zoneValues: <Object?, Object?>{_zoneKey: this},
      ),
    );
  }

  Future<R> _transactionBody<R>(
    Future<R> Function(RawStorageTransaction tx) action,
  ) async {
    final snapshot = _snapshot();
    final knownCollections = _states.keys.toSet();
    final pendingStart = _pending.length;
    _txDepth++;
    try {
      final result = await action(_MemoryTransaction(this));
      _txDepth--;
      if (_txDepth == 0) _flushChanges();
      return result;
    } catch (_) {
      _restore(snapshot, knownCollections);
      _pending.removeRange(pendingStart, _pending.length);
      _txDepth--;
      rethrow;
    }
  }

  @override
  Future<int> purgeExpired() {
    return _serialize(() async {
      final now = _clock();
      var removed = 0;
      for (final state in _states.values) {
        final expired = state.records.entries
            .where((entry) => entry.value.isExpired(now))
            .map((entry) => entry.key)
            .toList(growable: false);
        for (final id in expired) {
          state.records.remove(id);
          _recordChange(state.name, id, RawChangeKind.expired, now);
          removed++;
        }
      }
      _flushChanges();
      return removed;
    });
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    await _serialize(() async {
      _closed = true;
      for (final watcher in _watchers.toList(growable: false)) {
        await watcher.close();
      }
      _watchers.clear();
      await _changes.close();
      _states.clear();
      _codecs.clear();
      _pending.clear();
    });
  }

  Future<R> _run<R>(Future<R> Function() action, {bool inTransaction = false}) {
    _assertOpen();
    if (inTransaction || _insideTransaction) return action();
    if (_txDepth > 0) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Use `tx.collection(...)` for operations inside a transaction',
      );
    }
    return _serialize(() async {
      try {
        return await action();
      } finally {
        if (_txDepth == 0) _flushChanges();
      }
    });
  }

  Future<R> _serialize<R>(Future<R> Function() action) {
    final completer = Completer<R>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _assertOpen() {
    if (_closed) {
      throw const RawStorageException('CLOSED', 'The document store is closed');
    }
  }

  void _recordChange(
    String collection,
    String id,
    RawChangeKind kind,
    DateTime at,
  ) {
    _pending.add(
      RawChange(collection: collection, id: id, kind: kind, at: at),
    );
  }

  void _flushChanges() {
    if (_pending.isEmpty) return;
    final changes = List<RawChange>.of(_pending);
    _pending.clear();
    for (final change in changes) {
      if (!_changes.isClosed) _changes.add(change);
    }
  }

  Map<String, Map<String, _MemoryRecord>> _snapshot() {
    return <String, Map<String, _MemoryRecord>>{
      for (final entry in _states.entries)
        entry.key: <String, _MemoryRecord>{
          for (final record in entry.value.records.entries)
            record.key: record.value.copy(),
        },
    };
  }

  void _restore(
    Map<String, Map<String, _MemoryRecord>> snapshot,
    Set<String> knownCollections,
  ) {
    _states.removeWhere((name, _) => !knownCollections.contains(name));
    for (final entry in snapshot.entries) {
      final state = _states[entry.key];
      if (state == null) continue;
      state.records
        ..clear()
        ..addAll(entry.value);
    }
  }

  RawCollection<T> _collectionForTransaction<T>(String name) {
    final key = validateCollectionName(name);
    final raw = _codecs[key] ?? rawJsonCodec;
    if (raw is! RawCodec<T>) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Collection `$key` is not registered with the requested type',
      );
    }
    final state = _states[key];
    if (state == null) {
      final created = _MemoryCollectionState(
        name: key,
        defaultTtl: null,
        maxQueryLimit: 1000,
        indexes: const <RawIndex>[],
      );
      _states[key] = created;
      _codecs[key] = raw;
      return _MemoryCollection<T>(
        this,
        created,
        raw,
        inTransaction: true,
      );
    }
    return _MemoryCollection<T>(
      this,
      state,
      raw,
      inTransaction: true,
    );
  }
}

class _MemoryTransaction implements RawStorageTransaction {
  _MemoryTransaction(this._store);

  final MemoryDocumentStore _store;

  @override
  RawCollection<T> collection<T>(String name) =>
      _store._collectionForTransaction<T>(name);

  @override
  Future<void> execute(
    String statement, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    throw const RawStorageException(
      'UNSUPPORTED_CAPABILITY',
      'The memory backend does not execute SQL',
    );
  }
}

class _MemoryCollection<T> implements RawCollection<T> {
  _MemoryCollection(
    this._store,
    this._state,
    this._codec, {
    this.inTransaction = false,
  });

  final MemoryDocumentStore _store;
  final _MemoryCollectionState _state;
  final RawCodec<T> _codec;
  final bool inTransaction;

  @override
  String get name => _state.name;

  @override
  Stream<RawChange> get changes => _store.changes.where(
        (change) => change.collection == _state.name,
      );

  @override
  Future<RawDocument<T>> put(String id, T value, {Duration? ttl}) {
    final key = validateDocumentId(id);
    final ttlValue = validateTtl(ttl);
    return _store._run(
      () async => _put(key, value, ttlValue),
      inTransaction: inTransaction,
    );
  }

  @override
  Future<RawDocument<T>> add(T value, {String? id, Duration? ttl}) {
    final key = id == null ? generateUuidV4() : validateDocumentId(id);
    return put(key, value, ttl: ttl);
  }

  Future<RawDocument<T>> _put(String id, T value, Duration? ttl) async {
    final json = validateDocumentJson(_codec.encode(value));
    if (utf8.encode(jsonEncode(json)).length > _store._maxDocumentBytes) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Document exceeds the maximum size',
      );
    }
    final now = _store._clock();
    final existing = _state.records[id];
    final expiresAt = _expiry(now, ttl ?? _state.defaultTtl);

    _checkUnique(id, json);

    final record = _MemoryRecord(
      json: json,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      expiresAt: expiresAt,
    );
    _state.records[id] = record;
    _store._recordChange(_state.name, id, RawChangeKind.put, now);
    return _toDocument(id, record, value);
  }

  @override
  Future<RawDocument<T>?> get(String id) {
    final key = validateDocumentId(id);
    return _store._run(
      () async {
        final record = _state.records[key];
        if (record == null || record.isExpired(_store._clock())) {
          return null;
        }
        return _toDocument(key, record);
      },
      inTransaction: inTransaction,
    );
  }

  @override
  Future<bool> delete(String id) {
    final key = validateDocumentId(id);
    return _store._run(
      () async {
        final removed = _state.records.remove(key);
        if (removed == null) return false;
        _store._recordChange(
          _state.name,
          key,
          RawChangeKind.delete,
          _store._clock(),
        );
        return true;
      },
      inTransaction: inTransaction,
    );
  }

  @override
  Future<int> clear() {
    return _store._run(
      () async {
        final count = _state.records.length;
        if (count == 0) return 0;
        _state.records.clear();
        _store._recordChange(
          _state.name,
          '*',
          RawChangeKind.clear,
          _store._clock(),
        );
        return count;
      },
      inTransaction: inTransaction,
    );
  }

  @override
  Future<int> purgeExpired() {
    return _store._run(
      () async {
        final now = _store._clock();
        final expired = _state.records.entries
            .where((entry) => entry.value.isExpired(now))
            .map((entry) => entry.key)
            .toList(growable: false);
        for (final id in expired) {
          _state.records.remove(id);
          _store._recordChange(_state.name, id, RawChangeKind.expired, now);
        }
        return expired.length;
      },
      inTransaction: inTransaction,
    );
  }

  @override
  Future<List<RawDocument<T>>> query([
    RawQuery query = const RawQuery(),
  ]) {
    return _store._run(
      () async => _query(query),
      inTransaction: inTransaction,
    );
  }

  @override
  Future<int> count([RawQuery query = const RawQuery()]) {
    return _store._run(
      () async => (await _query(query)).length,
      inTransaction: inTransaction,
    );
  }

  Future<List<RawDocument<T>>> _query(RawQuery query) async {
    query.validate(maxLimit: _state.maxQueryLimit);
    final now = _store._clock();
    final filter = query.where;
    final records = <MapEntry<String, _MemoryRecord>>[];
    for (final entry in _state.records.entries) {
      if (entry.value.isExpired(now)) continue;
      if (filter != null && !filter.matches(entry.value.json)) continue;
      records.add(entry);
    }

    _sort(records, query.orderBy);

    final offset = query.offset ?? 0;
    final limit = query.limit;
    final start = offset.clamp(0, records.length);
    final end = limit == null
        ? records.length
        : (start + limit).clamp(start, records.length);
    return <RawDocument<T>>[
      for (final entry in records.sublist(start, end))
        _toDocument(entry.key, entry.value),
    ];
  }

  void _sort(
    List<MapEntry<String, _MemoryRecord>> records,
    List<RawOrder> orderBy,
  ) {
    if (orderBy.isEmpty || records.length < 2) return;
    final indexed = <(int, MapEntry<String, _MemoryRecord>)>[
      for (var index = 0; index < records.length; index++)
        (index, records[index]),
    ];
    indexed.sort((left, right) {
      for (final order in orderBy) {
        final a = readRawField(left.$2.value.json, order.field);
        final b = readRawField(right.$2.value.json, order.field);
        final compared = compareRawValues(a, b) ??
            stableJsonEncode(a).compareTo(stableJsonEncode(b));
        if (compared != 0) {
          return order.descending ? -compared : compared;
        }
      }
      return left.$1.compareTo(right.$1);
    });
    for (var index = 0; index < records.length; index++) {
      records[index] = indexed[index].$2;
    }
  }

  @override
  Stream<List<RawDocument<T>>> watch([
    RawQuery query = const RawQuery(),
  ]) {
    late StreamController<List<RawDocument<T>>> controller;
    StreamSubscription<RawChange>? subscription;
    var scheduled = false;
    String? signature;

    Future<void> emit() async {
      if (controller.isClosed) return;
      try {
        final result = await _store._run(
          () async => _query(query),
          inTransaction: inTransaction,
        );
        final next = result
            .map(
              (document) =>
                  '${document.id}:${document.updatedAt.microsecondsSinceEpoch}:'
                  '${stableJsonEncode(_codec.encode(document.value))}',
            )
            .join('|');
        if (next == signature) return;
        signature = next;
        if (!controller.isClosed) controller.add(result);
      } catch (error, stackTrace) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      }
    }

    void schedule() {
      if (scheduled || controller.isClosed) return;
      scheduled = true;
      scheduleMicrotask(() {
        scheduled = false;
        unawaited(emit());
      });
    }

    controller = StreamController<List<RawDocument<T>>>(
      onListen: () {
        subscription = _store.changes
            .where((change) => change.collection == _state.name)
            .listen((_) => schedule());
        unawaited(emit());
      },
      onCancel: () async {
        await subscription?.cancel();
        subscription = null;
        _store._watchers.remove(controller);
      },
    );
    _store._watchers.add(
      controller as StreamController<List<RawDocument<dynamic>>>,
    );
    return controller.stream;
  }

  void _checkUnique(String id, Json json) {
    for (final index in _state.indexes) {
      if (!index.unique) continue;
      final values = <Object?>[
        for (final field in index.fields) readRawField(json, field),
      ];
      if (values.any((value) => value == null)) continue;
      for (final entry in _state.records.entries) {
        if (entry.key == id) continue;
        var matches = true;
        for (var position = 0; position < index.fields.length; position++) {
          final other = readRawField(entry.value.json, index.fields[position]);
          if (stableJsonEncode(other) != stableJsonEncode(values[position])) {
            matches = false;
            break;
          }
        }
        if (matches) {
          throw RawStorageException(
            'CONFLICT',
            'Unique index `${index.fields.join(',')}` already contains this '
                'value',
          );
        }
      }
    }
  }

  RawDocument<T> _toDocument(
    String id,
    _MemoryRecord record, [
    T? decoded,
  ]) {
    final value = decoded ?? _decode(id, record.json);
    return RawDocument<T>(
      id: id,
      value: value,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      expiresAt: record.expiresAt,
    );
  }

  T _decode(String id, Json json) {
    try {
      return _codec.decode(json);
    } catch (error) {
      throw RawStorageException(
        'CORRUPT',
        'Could not decode document `$id`',
        cause: error,
      );
    }
  }

  DateTime? _expiry(DateTime now, Duration? ttl) =>
      ttl == null ? null : now.add(ttl);
}

class _MemoryCollectionState {
  _MemoryCollectionState({
    required this.name,
    required this.defaultTtl,
    required this.maxQueryLimit,
    required this.indexes,
  });

  final String name;
  final Duration? defaultTtl;
  final int maxQueryLimit;
  final List<RawIndex> indexes;
  final Map<String, _MemoryRecord> records = <String, _MemoryRecord>{};
}

class _MemoryRecord {
  _MemoryRecord({
    required this.json,
    required this.createdAt,
    required this.updatedAt,
    required this.expiresAt,
  });

  final Json json;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? expiresAt;

  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);

  _MemoryRecord copy() => _MemoryRecord(
        json: asJson(jsonDecode(jsonEncode(json))) ?? <String, dynamic>{},
        createdAt: createdAt,
        updatedAt: updatedAt,
        expiresAt: expiresAt,
      );
}
