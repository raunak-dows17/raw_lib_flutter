import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:idb_shim/idb.dart';

import '../models/json.dart';
import '../utils/uuid.dart';
import 'core.dart';
import 'web_idb_stub.dart' if (dart.library.js_interop) 'web_idb_browser.dart';

/// An encrypted IndexedDB document store for the web.
///
/// The document body is AES-GCM encrypted. Collection names, ids, and
/// timestamps stay in plaintext because IndexedDB needs them for ordering and
/// TTL; field-level queries are executed in Dart after decryption.
///
/// ```dart
/// final store = await RawWebDocumentStore.open(
///   'app',
///   key: RawStorageKey.fromBase64(await secureStorage.read('db-key')!),
/// );
/// ```
class RawWebDocumentStore implements RawDocumentStore {
  RawWebDocumentStore._(
    this._db,
    this.name,
    this._options,
    this._cipher,
    this._clock,
    this._maxDocumentBytes,
  );

  /// Opens (or creates) a database.
  static Future<RawWebDocumentStore> open(
    String name, {
    required RawStorageKey key,
    RawStorageOptions? options,
    IdbFactory? factory,
    DateTime Function()? clock,
    int maxDocumentBytes = 1024 * 1024,
  }) async {
    final idb = factory ?? rawWebIdbFactory();
    final Database db;
    try {
      db = await idb.open(
        name,
        version: 1,
        onUpgradeNeeded: (VersionChangeEvent event) {
          final database = event.database;
          if (!database.objectStoreNames.contains('raw_docs')) {
            final docs = database.createObjectStore(
              'raw_docs',
              keyPath: 'key',
            );
            docs.createIndex('collection', 'collection');
          }
          if (!database.objectStoreNames.contains('raw_meta')) {
            database.createObjectStore('raw_meta', keyPath: 'key');
          }
        },
      );
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not open IndexedDB',
        cause: error,
      );
    }

    final store = RawWebDocumentStore._(
      db,
      name,
      options ?? RawStorageOptions(),
      _WebCipher(key),
      clock ?? () => DateTime.now().toUtc(),
      maxDocumentBytes,
    );
    try {
      await store._initialize();
    } catch (_) {
      db.close();
      rethrow;
    }
    return store;
  }

  final Database _db;
  final RawStorageOptions _options;
  _WebCipher _cipher;
  final DateTime Function() _clock;
  final int _maxDocumentBytes;
  final Map<String, _WebCollectionState> _states =
      <String, _WebCollectionState>{};
  final StreamController<RawChange> _changes =
      StreamController<RawChange>.broadcast();
  final Set<StreamController<List<RawDocument<dynamic>>>> _watchers =
      <StreamController<List<RawDocument<dynamic>>>>{};
  final List<RawChange> _pending = <RawChange>[];
  final Object _zoneKey = Object();

  Future<void> _tail = Future<void>.value();
  int _version = 0;
  bool _closed = false;

  @override
  final String name;

  @override
  int get version => _version;

  @override
  Stream<RawChange> get changes => _changes.stream;

  _WebTransaction? get _currentTx => Zone.current[_zoneKey] as _WebTransaction?;

  Future<void> _initialize() async {
    final check = await _readMeta('key_check');
    if (check == null) {
      await _writeMeta(
        'key_check',
        await _cipher.seal('__meta__', 'key_check', 'raw_lib'),
      );
    } else {
      try {
        await _cipher.open('__meta__', 'key_check', check);
      } catch (error) {
        throw RawStorageException(
          'INVALID_KEY',
          'The database cannot be decrypted with this key',
          cause: error,
        );
      }
    }

    final storedText = await _readMeta('version');
    final stored = storedText == null ? 0 : int.tryParse(storedText) ?? 0;
    if (stored > _options.version) {
      throw RawStorageException(
        'MIGRATION_FAILED',
        'Database version $stored is newer than the app version '
            '${_options.version}',
      );
    }

    if (stored == 0) {
      await transaction((tx) async {
        final create = _options.onCreate;
        if (create != null) await create(tx);
      });
      await _writeMeta('version', '1');
      _version = 1;
    } else {
      _version = stored;
    }

    for (final migration in _options.migrations) {
      if (migration.version <= _version) continue;
      await transaction(migration.up);
      await _writeMeta('version', '${migration.version}');
      _version = migration.version;
    }

    if (_version < _options.version) {
      throw RawStorageException(
        'MIGRATION_FAILED',
        'No migration reaches version ${_options.version} from $_version',
      );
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
    if (maxQueryLimit <= 0) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        '`maxQueryLimit` must be greater than zero',
      );
    }
    final key = validateCollectionName(name);
    final existing = _states[key];
    if (existing != null) {
      if (identical(existing.codec, rawJsonCodec)) {
        existing.codec = codec;
      } else if (existing.codec.runtimeType != codec.runtimeType) {
        throw RawStorageException(
          'CONFLICT',
          'Collection `$key` is already registered with another codec',
        );
      }
      return _WebCollection<T>(this, existing, codec);
    }

    final state = _WebCollectionState(
      name: key,
      codec: codec,
      defaultTtl: validateTtl(ttl),
      maxQueryLimit: maxQueryLimit,
      indexes: List<RawIndex>.unmodifiable(indexes),
    );
    _states[key] = state;
    return _WebCollection<T>(this, state, codec);
  }

  RawCollection<T> _collectionForTransaction<T>(
    _WebTransaction tx,
    String name,
  ) {
    final key = validateCollectionName(name);
    var state = _states[key];
    if (state == null) {
      state = _WebCollectionState(
        name: key,
        codec: rawJsonCodec,
        defaultTtl: null,
        maxQueryLimit: 1000,
        indexes: const <RawIndex>[],
      );
      _states[key] = state;
    }
    final codec = state.codec;
    if (codec is! RawCodec<T>) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Collection `$key` is not registered with the requested type',
      );
    }
    return _WebCollection<T>(this, state, codec);
  }

  @override
  Future<R> transaction<R>(
    Future<R> Function(RawStorageTransaction tx) action,
  ) {
    _assertOpen();
    final current = _currentTx;
    if (current != null) return _nested(current, action);
    return _serialize(() => _outer(action));
  }

  Future<R> _outer<R>(
    Future<R> Function(RawStorageTransaction tx) action,
  ) async {
    final tx = _WebTransaction(this);
    final pendingStart = _pending.length;
    try {
      final result = await runZoned(
        () => action(_WebTransactionHandle(tx)),
        zoneValues: <Object?, Object?>{_zoneKey: tx},
      );
      await _commit(tx);
      return result;
    } catch (_) {
      _pending.removeRange(pendingStart, _pending.length);
      rethrow;
    }
  }

  Future<R> _nested<R>(
    _WebTransaction tx,
    Future<R> Function(RawStorageTransaction tx) action,
  ) async {
    final snapshot = tx.snapshot();
    final pendingStart = _pending.length;
    try {
      return await action(_WebTransactionHandle(tx));
    } catch (_) {
      tx.restore(snapshot);
      _pending.removeRange(pendingStart, _pending.length);
      rethrow;
    }
  }

  Future<void> _commit(_WebTransaction tx) async {
    final puts = <_WebRecord>[];
    final deletes = <String>[];
    for (final collection in tx.records.entries) {
      for (final record in collection.value.entries) {
        if (record.value == null) {
          deletes.add('${collection.key}/${record.key}');
        } else {
          puts.add(record.value!);
        }
      }
    }
    await _writeRecords(puts: puts, deletes: deletes);
    _flushChanges();
  }

  @override
  Future<int> purgeExpired() async {
    return transaction((tx) async {
      var removed = 0;
      for (final state in _states.values) {
        final collection = _WebCollection<Object?>(this, state, null);
        removed += await collection.purgeExpired();
      }
      return removed;
    });
  }

  /// Re-encrypts every document with [newKey].
  ///
  /// All records are decrypted first, then written with the new key together
  /// with a new key-check record in one IndexedDB transaction. If any record
  /// fails authentication the rekey aborts before writing.
  Future<void> rekey(RawStorageKey newKey) async {
    _assertOpen();
    await _serialize(() async {
      final next = _WebCipher(newKey);
      final records = await _loadAllRecords();
      final resealed = <_WebRecord>[];
      for (final record in records) {
        final clear =
            await _cipher.open(record.collection, record.id, record.doc);
        resealed.add(
          record.withDoc(
            await next.seal(record.collection, record.id, clear),
          ),
        );
      }
      await _writeRekey(
        resealed,
        await next.seal('__meta__', 'key_check', 'raw_lib'),
      );
      _cipher = next;
    });
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final watcher in _watchers.toList(growable: false)) {
      await watcher.close();
    }
    _watchers.clear();
    await _changes.close();
    _states.clear();
    _pending.clear();
    _db.close();
  }

  Future<R> _runWrite<R>(Future<R> Function() action) {
    _assertOpen();
    if (_currentTx != null) return action();
    return _serialize(action);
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

  Future<RawDocument<T>> _putCommitted<T>(
    _WebCollectionState state,
    RawCodec<T> codec,
    String id,
    Json json,
    Duration? ttl,
    T value,
  ) async {
    await _checkUnique(state, id, json, null);
    final record = await _prepareRecord(state, id, json, ttl, null);
    await _writeRecords(puts: <_WebRecord>[record]);
    _recordChange(state.name, id, RawChangeKind.put, _clock());
    _flushChanges();
    return _toDocument(record, codec, json, value);
  }

  Future<RawDocument<T>> _putInTx<T>(
    _WebTransaction tx,
    _WebCollectionState state,
    RawCodec<T> codec,
    String id,
    Json json,
    Duration? ttl,
    T value,
  ) async {
    await _checkUnique(state, id, json, tx);
    final record = await _prepareRecord(state, id, json, ttl, tx);
    tx.overlay(state.name)[id] = record;
    _recordChange(state.name, id, RawChangeKind.put, _clock());
    return _toDocument(record, codec, json, value);
  }

  Future<RawDocument<T>?> _get<T>(
    _WebCollectionState state,
    RawCodec<T> codec,
    String id,
  ) async {
    final tx = _currentTx;
    final record = await _recordFor(state.name, id, tx);
    if (record == null) return null;
    if (record.isExpired(_clock())) return null;
    final json = await _decodeRecord(record);
    return _toDocument(record, codec, json);
  }

  Future<List<RawDocument<T>>> _query<T>(
    _WebCollectionState state,
    RawCodec<T> codec,
    RawQuery query,
  ) async {
    query.validate(maxLimit: state.maxQueryLimit);
    final records = await _mergedRecords(state.name, _currentTx);
    final now = _clock();
    final match = <(_WebRecord, Json)>[];
    for (final record in records.values) {
      if (record.isExpired(now)) continue;
      final json = await _decodeRecord(record);
      if (query.where != null && !query.where!.matches(json)) continue;
      match.add((record, json));
    }

    if (query.orderBy.isNotEmpty && match.length > 1) {
      final indexed = <(int, (_WebRecord, Json))>[
        for (var index = 0; index < match.length; index++)
          (index, match[index]),
      ];
      indexed.sort((left, right) {
        for (final order in query.orderBy) {
          final a = readRawField(left.$2.$2, order.field);
          final b = readRawField(right.$2.$2, order.field);
          final compared = compareRawValues(a, b) ??
              stableJsonEncode(a).compareTo(stableJsonEncode(b));
          if (compared != 0) {
            return order.descending ? -compared : compared;
          }
        }
        return left.$1.compareTo(right.$1);
      });
      match
        ..clear()
        ..addAll(indexed.map((entry) => entry.$2));
    }

    final offset = query.offset ?? 0;
    final start = offset.clamp(0, match.length);
    final end = query.limit == null
        ? match.length
        : (start + query.limit!).clamp(start, match.length);
    return <RawDocument<T>>[
      for (final item in match.sublist(start, end))
        _toDocument(item.$1, codec, item.$2),
    ];
  }

  Future<int> _count<T>(
    _WebCollectionState state,
    RawCodec<T> codec,
    RawQuery query,
  ) async {
    return (await _query(state, codec, query)).length;
  }

  Future<bool> _delete(_WebCollectionState state, String id) async {
    final tx = _currentTx;
    if (tx != null) {
      final record = await _recordFor(state.name, id, tx);
      if (record == null) return false;
      tx.overlay(state.name)[id] = null;
      _recordChange(state.name, id, RawChangeKind.delete, _clock());
      return true;
    }
    final record = await _loadRecord(state.name, id);
    if (record == null) return false;
    await _writeRecords(deletes: <String>[record.key]);
    _recordChange(state.name, id, RawChangeKind.delete, _clock());
    _flushChanges();
    return true;
  }

  Future<int> _clear(_WebCollectionState state) async {
    final tx = _currentTx;
    final records = await _mergedRecords(state.name, tx);
    if (records.isEmpty) return 0;
    if (tx != null) {
      tx.cleared.add(state.name);
      final overlay = tx.overlay(state.name);
      for (final id in records.keys) {
        overlay[id] = null;
      }
    } else {
      await _writeRecords(deletes: records.values.map((r) => r.key).toList());
    }
    _recordChange(state.name, '*', RawChangeKind.clear, _clock());
    if (tx == null) _flushChanges();
    return records.length;
  }

  Future<int> _purge(_WebCollectionState state) async {
    final tx = _currentTx;
    final records = await _mergedRecords(state.name, tx);
    final now = _clock();
    final expired = records.values.where((r) => r.isExpired(now)).toList();
    if (expired.isEmpty) return 0;
    if (tx != null) {
      final overlay = tx.overlay(state.name);
      for (final record in expired) {
        overlay[record.id] = null;
        _recordChange(state.name, record.id, RawChangeKind.expired, now);
      }
    } else {
      await _writeRecords(deletes: expired.map((r) => r.key).toList());
      for (final record in expired) {
        _recordChange(state.name, record.id, RawChangeKind.expired, now);
      }
      _flushChanges();
    }
    return expired.length;
  }

  Future<_WebRecord?> _recordFor(
    String collection,
    String id,
    _WebTransaction? tx,
  ) async {
    if (tx != null) {
      final overlay = tx.records[collection];
      if (overlay != null && overlay.containsKey(id)) {
        return overlay[id];
      }
      if (tx.cleared.contains(collection)) return null;
    }
    return _loadRecord(collection, id);
  }

  Future<Map<String, _WebRecord>> _mergedRecords(
    String collection,
    _WebTransaction? tx,
  ) async {
    final records = <String, _WebRecord>{};
    if (tx == null || !tx.cleared.contains(collection)) {
      for (final record in await _loadRecords(collection)) {
        records[record.id] = record;
      }
    }
    if (tx != null) {
      final overlay = tx.records[collection];
      if (overlay != null) {
        for (final entry in overlay.entries) {
          if (entry.value == null) {
            records.remove(entry.key);
          } else {
            records[entry.key] = entry.value!;
          }
        }
      }
    }
    return records;
  }

  Future<void> _checkUnique(
    _WebCollectionState state,
    String id,
    Json json,
    _WebTransaction? tx,
  ) async {
    final unique = state.indexes.where((index) => index.unique).toList();
    if (unique.isEmpty) return;
    final records = await _mergedRecords(state.name, tx);
    for (final index in unique) {
      final values = <Object?>[
        for (final field in index.fields) readRawField(json, field),
      ];
      if (values.any((value) => value == null)) continue;
      for (final entry in records.entries) {
        if (entry.key == id) continue;
        final other = await _decodeRecord(entry.value);
        var matches = true;
        for (var position = 0; position < index.fields.length; position++) {
          final candidate = readRawField(other, index.fields[position]);
          if (stableJsonEncode(candidate) !=
              stableJsonEncode(values[position])) {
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

  Future<_WebRecord> _prepareRecord(
    _WebCollectionState state,
    String id,
    Json json,
    Duration? ttl,
    _WebTransaction? tx,
  ) async {
    final encoded = jsonEncode(json);
    if (utf8.encode(encoded).length > _maxDocumentBytes) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Document exceeds the maximum size',
      );
    }
    final existing = await _recordFor(state.name, id, tx);
    final now = _clock();
    final effectiveTtl = ttl ?? state.defaultTtl;
    return _WebRecord(
      collection: state.name,
      id: id,
      doc: await _cipher.seal(state.name, id, encoded),
      createdAt: existing?.createdAt ?? now.millisecondsSinceEpoch,
      updatedAt: now.millisecondsSinceEpoch,
      expiresAt: effectiveTtl == null
          ? null
          : now.add(effectiveTtl).millisecondsSinceEpoch,
    );
  }

  Future<Json> _decodeRecord(_WebRecord record) async {
    final clear = await _cipher.open(record.collection, record.id, record.doc);
    final json = asJson(jsonDecode(clear));
    if (json == null) {
      throw RawStorageException(
        'CORRUPT',
        'Stored document `${record.id}` is not a JSON object',
      );
    }
    return json;
  }

  Future<List<_WebRecord>> _loadAllRecords() async {
    try {
      final txn = _db.transaction('raw_docs', idbModeReadOnly);
      final records = <_WebRecord>[];
      await for (final cursor
          in txn.objectStore('raw_docs').openCursor(autoAdvance: true)) {
        final map = asJson(cursor.value);
        if (map == null) continue;
        final record = _WebRecord.fromMap(map);
        if (record != null) records.add(record);
      }
      await txn.completed;
      return records;
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not read the database for rekey',
        cause: error,
      );
    }
  }

  Future<void> _writeRekey(
    List<_WebRecord> records,
    String keyCheck,
  ) async {
    try {
      final txn = _db.transactionList(
        <String>['raw_docs', 'raw_meta'],
        idbModeReadWrite,
      );
      final docs = txn.objectStore('raw_docs');
      for (final record in records) {
        unawaited(docs.put(record.toMap()));
      }
      unawaited(
        txn.objectStore('raw_meta').put(<String, dynamic>{
          'key': 'key_check',
          'value': keyCheck,
        }),
      );
      await txn.completed;
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not write the rekeyed database',
        cause: error,
      );
    }
  }

  Future<List<_WebRecord>> _loadRecords(String collection) async {
    try {
      final txn = _db.transaction('raw_docs', idbModeReadOnly);
      final index = txn.objectStore('raw_docs').index('collection');
      final records = <_WebRecord>[];
      await for (final cursor in index.openCursor(
        key: collection,
        autoAdvance: true,
      )) {
        final map = asJson(cursor.value);
        if (map == null) continue;
        final record = _WebRecord.fromMap(map);
        if (record != null) records.add(record);
      }
      await txn.completed;
      return records;
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not read collection `$collection`',
        cause: error,
      );
    }
  }

  Future<_WebRecord?> _loadRecord(String collection, String id) async {
    try {
      final txn = _db.transaction('raw_docs', idbModeReadOnly);
      final value =
          await txn.objectStore('raw_docs').getObject('$collection/$id');
      await txn.completed;
      final map = asJson(value);
      return map == null ? null : _WebRecord.fromMap(map);
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not read document `$id`',
        cause: error,
      );
    }
  }

  Future<void> _writeRecords({
    List<_WebRecord> puts = const <_WebRecord>[],
    List<String> deletes = const <String>[],
  }) async {
    if (puts.isEmpty && deletes.isEmpty) return;
    try {
      final txn = _db.transaction('raw_docs', idbModeReadWrite);
      final store = txn.objectStore('raw_docs');
      for (final key in deletes) {
        unawaited(store.delete(key));
      }
      for (final record in puts) {
        unawaited(store.put(record.toMap()));
      }
      await txn.completed;
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not write documents',
        cause: error,
      );
    }
  }

  Future<String?> _readMeta(String key) async {
    final txn = _db.transaction('raw_meta', idbModeReadOnly);
    final value = await txn.objectStore('raw_meta').getObject(key);
    await txn.completed;
    final map = asJson(value);
    return map?['value']?.toString();
  }

  Future<void> _writeMeta(String key, String value) async {
    final txn = _db.transaction('raw_meta', idbModeReadWrite);
    unawaited(
      txn.objectStore('raw_meta').put(<String, dynamic>{
        'key': key,
        'value': value,
      }),
    );
    await txn.completed;
  }

  RawDocument<T> _toDocument<T>(
    _WebRecord record,
    RawCodec<T> codec,
    Json json, [
    T? decoded,
  ]) {
    final T value;
    if (decoded != null) {
      value = decoded;
    } else {
      try {
        value = codec.decode(json);
      } catch (error) {
        throw RawStorageException(
          'CORRUPT',
          'Could not decode document `${record.id}`',
          cause: error,
        );
      }
    }
    return RawDocument<T>(
      id: record.id,
      value: value,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        record.createdAt,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        record.updatedAt,
        isUtc: true,
      ),
      expiresAt: record.expiresAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              record.expiresAt!,
              isUtc: true,
            ),
    );
  }
}

class _WebTransactionHandle implements RawStorageTransaction {
  _WebTransactionHandle(this._tx);

  final _WebTransaction _tx;

  @override
  RawCollection<T> collection<T>(String name) =>
      _tx.store._collectionForTransaction<T>(_tx, name);

  @override
  Future<void> execute(
    String statement, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    throw const RawStorageException(
      'UNSUPPORTED_CAPABILITY',
      'The web backend does not execute SQL',
    );
  }
}

class _WebTransaction {
  _WebTransaction(this.store);

  final RawWebDocumentStore store;
  final Map<String, Map<String, _WebRecord?>> records =
      <String, Map<String, _WebRecord?>>{};
  final Set<String> cleared = <String>{};

  Map<String, _WebRecord?> overlay(String collection) =>
      records.putIfAbsent(collection, () => <String, _WebRecord?>{});

  _WebSnapshot snapshot() => _WebSnapshot(
        records: <String, Map<String, _WebRecord?>>{
          for (final entry in records.entries)
            entry.key: Map<String, _WebRecord?>.of(entry.value),
        },
        cleared: Set<String>.of(cleared),
      );

  void restore(_WebSnapshot snapshot) {
    records
      ..clear()
      ..addAll(snapshot.records);
    cleared
      ..clear()
      ..addAll(snapshot.cleared);
  }
}

class _WebSnapshot {
  _WebSnapshot({required this.records, required this.cleared});

  final Map<String, Map<String, _WebRecord?>> records;
  final Set<String> cleared;
}

class _WebCollection<T> implements RawCollection<T> {
  _WebCollection(this._store, this._state, this._codec);

  final RawWebDocumentStore _store;
  final _WebCollectionState _state;
  final RawCodec<T>? _codec;

  RawCodec<T> get _decoder =>
      _codec ??
      (throw const RawStorageException(
        'VALIDATION_FAILED',
        'This collection handle has no codec',
      ));

  @override
  String get name => _state.name;

  @override
  Stream<RawChange> get changes => _store.changes.where(
        (change) => change.collection == _state.name,
      );

  @override
  Future<RawDocument<T>> put(String id, T value, {Duration? ttl}) {
    final key = validateDocumentId(id);
    final json = validateDocumentJson(_decoder.encode(value));
    return _store._runWrite(() async {
      final tx = _store._currentTx;
      if (tx != null) {
        return _store._putInTx(tx, _state, _decoder, key, json, ttl, value);
      }
      return _store._putCommitted(_state, _decoder, key, json, ttl, value);
    });
  }

  @override
  Future<RawDocument<T>> add(T value, {String? id, Duration? ttl}) {
    return put(id ?? generateUuidV4(), value, ttl: ttl);
  }

  @override
  Future<RawDocument<T>?> get(String id) {
    _store._assertOpen();
    return _store._get(_state, _decoder, validateDocumentId(id));
  }

  @override
  Future<bool> delete(String id) {
    _store._assertOpen();
    return _store._delete(_state, validateDocumentId(id));
  }

  @override
  Future<int> clear() {
    _store._assertOpen();
    return _store._clear(_state);
  }

  @override
  Future<int> purgeExpired() {
    _store._assertOpen();
    return _store._purge(_state);
  }

  @override
  Future<List<RawDocument<T>>> query([
    RawQuery query = const RawQuery(),
  ]) {
    _store._assertOpen();
    return _store._query(_state, _decoder, query);
  }

  @override
  Future<int> count([RawQuery query = const RawQuery()]) {
    _store._assertOpen();
    return _store._count(_state, _decoder, query);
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
        final result = await _store._query(_state, _decoder, query);
        final next = result
            .map(
              (document) =>
                  '${document.id}:${document.updatedAt.microsecondsSinceEpoch}:'
                  '${stableJsonEncode(_decoder.encode(document.value))}',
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
}

class _WebCollectionState {
  _WebCollectionState({
    required this.name,
    required this.codec,
    required this.defaultTtl,
    required this.maxQueryLimit,
    required this.indexes,
  });

  final String name;
  Object codec;
  final Duration? defaultTtl;
  final int maxQueryLimit;
  final List<RawIndex> indexes;
}

class _WebRecord {
  _WebRecord({
    required this.collection,
    required this.id,
    required this.doc,
    required this.createdAt,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String collection;
  final String id;
  final String doc;
  final int createdAt;
  final int updatedAt;
  final int? expiresAt;

  String get key => '$collection/$id';

  bool isExpired(DateTime now) =>
      expiresAt != null && expiresAt! <= now.millisecondsSinceEpoch;

  _WebRecord withDoc(String next) => _WebRecord(
        collection: collection,
        id: id,
        doc: next,
        createdAt: createdAt,
        updatedAt: updatedAt,
        expiresAt: expiresAt,
      );

  Map<String, Object?> toMap() => <String, Object?>{
        'key': key,
        'collection': collection,
        'id': id,
        'doc': doc,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'expires_at': expiresAt,
      };

  static _WebRecord? fromMap(Json map) {
    final collection = map['collection'];
    final id = map['id'];
    final doc = map['doc'];
    final createdAt = map['created_at'];
    final updatedAt = map['updated_at'];
    if (collection is! String ||
        id is! String ||
        doc is! String ||
        createdAt is! int ||
        updatedAt is! int) {
      return null;
    }
    return _WebRecord(
      collection: collection,
      id: id,
      doc: doc,
      createdAt: createdAt,
      updatedAt: updatedAt,
      expiresAt: (map['expires_at'] as num?)?.toInt(),
    );
  }
}

class _WebCipher {
  _WebCipher(RawStorageKey key) : _key = SecretKey(key.bytes);

  final SecretKey _key;
  final AesGcm _algorithm = AesGcm.with256bits();

  Future<String> seal(String collection, String id, String clear) async {
    final box = await _algorithm.encrypt(
      utf8.encode(clear),
      secretKey: _key,
      nonce: _algorithm.newNonce(),
      aad: utf8.encode('$collection:$id'),
    );
    return 'v1.${base64UrlEncode(box.concatenation())}';
  }

  Future<String> open(String collection, String id, String sealed) async {
    if (!sealed.startsWith('v1.')) {
      throw const RawStorageException(
        'CORRUPT',
        'Encrypted document has an unknown format',
      );
    }
    try {
      final bytes = base64Url.decode(sealed.substring(3));
      final box = SecretBox.fromConcatenation(
        bytes,
        nonceLength: _algorithm.nonceLength,
        macLength: _algorithm.macAlgorithm.macLength,
      );
      final clear = await _algorithm.decrypt(
        box,
        secretKey: _key,
        aad: utf8.encode('$collection:$id'),
      );
      return utf8.decode(clear);
    } on RawStorageException {
      rethrow;
    } catch (error) {
      throw RawStorageException(
        'CORRUPT',
        'Encrypted document failed authentication',
        cause: error,
      );
    }
  }
}
