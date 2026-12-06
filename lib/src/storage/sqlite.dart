import 'dart:async';
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../models/json.dart';
import '../utils/uuid.dart';
import 'core.dart';

/// SQLite-specific options.
class RawSqliteOptions {
  /// Creates SQLite options.
  const RawSqliteOptions({
    this.cipherKey,
    this.allowPlaintext = false,
    this.readOnly = false,
    this.maxDocumentBytes = 1024 * 1024,
    this.clock,
  });

  /// SQLCipher key. When set, SQLCipher must be linked into the app.
  final RawStorageKey? cipherKey;

  /// Allow a plaintext database.
  ///
  /// This is intentionally explicit: the default fails closed instead of
  /// silently writing unencrypted data when a key was expected.
  final bool allowPlaintext;

  /// Open the database read-only.
  final bool readOnly;

  /// Largest encoded document accepted by a write.
  final int maxDocumentBytes;

  /// Clock override, useful for deterministic TTL tests.
  final DateTime Function()? clock;
}

/// A SQLite or SQLCipher document store.
///
/// On mobile and desktop, add `sqlcipher_flutter_libs` to the app to replace
/// the system SQLite with SQLCipher, then pass a [RawStorageKey]. Without
/// SQLCipher a key is rejected with `CIPHER_UNAVAILABLE`; it never falls back
/// to plaintext.
///
/// ```dart
/// final store = await RawSqliteDocumentStore.open(
///   '$supportDir/rawly.db',
///   cipherKey: key,
///   options: RawStorageOptions(version: 2, migrations: <RawMigration>[...]),
/// );
/// ```
class RawSqliteDocumentStore implements RawDocumentStore {
  RawSqliteDocumentStore._(
    this._db,
    this.name,
    this._options,
    this._sqlite,
  ) : _cipherKey = _sqlite.cipherKey;

  /// Opens a database at [path] (`:memory:` is supported for tests).
  static Future<RawSqliteDocumentStore> open(
    String path, {
    RawStorageOptions? options,
    RawSqliteOptions sqliteOptions = const RawSqliteOptions(),
  }) async {
    if (sqliteOptions.cipherKey == null && !sqliteOptions.allowPlaintext) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Provide a cipher key, or set allowPlaintext for a development '
            'database',
      );
    }

    final Database db;
    try {
      db = path == ':memory:'
          ? sqlite3.openInMemory()
          : sqlite3.open(
              path,
              mode: sqliteOptions.readOnly
                  ? OpenMode.readOnly
                  : OpenMode.readWriteCreate,
            );
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not open the SQLite database',
        cause: error,
      );
    }

    final store = RawSqliteDocumentStore._(
      db,
      path,
      options ?? RawStorageOptions(),
      sqliteOptions,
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
  final RawSqliteOptions _sqlite;
  RawStorageKey? _cipherKey;
  final Map<String, _SqliteCollectionState> _states =
      <String, _SqliteCollectionState>{};
  final StreamController<RawChange> _changes =
      StreamController<RawChange>.broadcast();
  final Set<StreamController<List<RawDocument<dynamic>>>> _watchers =
      <StreamController<List<RawDocument<dynamic>>>>{};
  final List<RawChange> _pending = <RawChange>[];
  final Object _zoneKey = Object();

  Future<void> _txTail = Future<void>.value();
  int _version = 0;
  int _txDepth = 0;
  int _savepoint = 0;
  bool _closed = false;

  @override
  final String name;

  @override
  int get version => _version;

  @override
  Stream<RawChange> get changes => _changes.stream;

  bool get _insideTransaction => identical(Zone.current[_zoneKey], this);

  Future<void> _initialize() async {
    _configure();
    _db.execute(
      'CREATE TABLE IF NOT EXISTS raw_meta ('
      'key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
    );

    final rows = _db.select(
      'SELECT value FROM raw_meta WHERE key = ?',
      <Object?>['version'],
    );
    final stored = rows.isEmpty
        ? 0
        : int.tryParse((rows.first['value'] as String?) ?? '') ?? 0;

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
        _writeVersion(1);
      });
      _version = 1;
    } else {
      _version = stored;
    }

    for (final migration in _options.migrations) {
      if (migration.version <= _version) continue;
      await transaction((tx) async {
        await migration.up(tx);
        _writeVersion(migration.version);
      });
      _version = migration.version;
    }

    if (_version < _options.version) {
      throw RawStorageException(
        'MIGRATION_FAILED',
        'No migration reaches version ${_options.version} from $_version',
      );
    }
  }

  void _configure() {
    final key = _cipherKey;
    if (key != null) {
      _db.execute('PRAGMA key = "x\'${key.toHex()}\'"');
      final cipher = _db.select('PRAGMA cipher_version');
      if (cipher.isEmpty) {
        throw const RawStorageException(
          'CIPHER_UNAVAILABLE',
          'A cipher key was provided but SQLCipher is not linked. Add '
              'sqlcipher_flutter_libs to the app.',
        );
      }
      try {
        _db.select('SELECT count(*) FROM sqlite_master');
      } catch (error) {
        throw RawStorageException(
          'INVALID_KEY',
          'The database cannot be decrypted with this key',
          cause: error,
        );
      }
      try {
        _db.execute('PRAGMA cipher_memory_security = ON');
      } catch (_) {
        // Older SQLCipher builds may not expose this pragma.
      }
    }

    _db.execute('PRAGMA foreign_keys = ON');
    _db.execute('PRAGMA busy_timeout = 5000');
    try {
      _db.execute('PRAGMA secure_delete = ON');
    } catch (_) {
      // Older SQLite builds may not support this pragma.
    }
    try {
      _db.execute('PRAGMA trusted_schema = OFF');
    } catch (_) {
      // Older SQLite builds do not know this pragma.
    }
    if (name != ':memory:' && !_sqlite.readOnly) {
      try {
        _db.select('PRAGMA journal_mode = WAL');
      } catch (_) {
        // Some sandboxes do not allow WAL; rollback journal still works.
      }
    }
  }

  void _writeVersion(int version) {
    _db.execute(
      'INSERT INTO raw_meta (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      <Object?>['version', '$version'],
    );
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
    if (_txDepth > 0) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Register collections before starting a transaction',
      );
    }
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
      } else {
        _checkCodec<T>(key, existing.codec, codec);
      }
      return _SqliteCollection<T>(this, existing, codec);
    }

    final state = _SqliteCollectionState(
      name: key,
      codec: codec,
      defaultTtl: validateTtl(ttl),
      maxQueryLimit: maxQueryLimit,
      indexes: List<RawIndex>.unmodifiable(indexes),
    );
    _ensureTable(state);
    _states[key] = state;
    return _SqliteCollection<T>(this, state, codec);
  }

  RawCollection<T> _collectionForTransaction<T>(String name) {
    final key = validateCollectionName(name);
    var state = _states[key];
    if (state == null) {
      state = _SqliteCollectionState(
        name: key,
        codec: rawJsonCodec,
        defaultTtl: null,
        maxQueryLimit: 1000,
        indexes: const <RawIndex>[],
      );
      _ensureTable(state);
      _states[key] = state;
    }
    final codec = state.codec;
    if (codec is! RawCodec<T>) {
      throw RawStorageException(
        'VALIDATION_FAILED',
        'Collection `$key` is not registered with the requested type',
      );
    }
    return _SqliteCollection<T>(this, state, codec);
  }

  void _checkCodec<T>(String name, Object existing, RawCodec<T> codec) {
    if (existing.runtimeType != codec.runtimeType) {
      throw RawStorageException(
        'CONFLICT',
        'Collection `$name` is already registered with another codec',
      );
    }
  }

  void _ensureTable(_SqliteCollectionState state) {
    final table = _quote(state.table);
    _db.execute(
      'CREATE TABLE IF NOT EXISTS $table ('
      'id TEXT PRIMARY KEY NOT NULL, '
      'doc TEXT NOT NULL, '
      'created_at INTEGER NOT NULL, '
      'updated_at INTEGER NOT NULL, '
      'expires_at INTEGER)',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS ${_quote('${state.table}_expires')} '
      'ON $table (expires_at)',
    );

    for (final index in state.indexes) {
      final name = rawIndexName(state.name, index);
      final columns = index.fields
          .map((field) => "json_extract(doc, '\$.$field')")
          .join(', ');
      try {
        _db.execute(
          'CREATE ${index.unique ? 'UNIQUE ' : ''}INDEX '
          'IF NOT EXISTS ${_quote(name)} ON $table ($columns)',
        );
      } on SqliteException catch (error) {
        throw RawStorageException(
          'CONFLICT',
          'Could not create index `$name`',
          cause: error,
        );
      }
    }
  }

  @override
  Future<R> transaction<R>(
    Future<R> Function(RawStorageTransaction tx) action,
  ) {
    _assertOpen();
    if (_insideTransaction) return _transactionBody(action);
    return _enqueueTransaction(() => _transactionBody(action));
  }

  Future<R> _enqueueTransaction<R>(Future<R> Function() action) {
    final completer = Completer<R>();
    _txTail = _txTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<R> _transactionBody<R>(
    Future<R> Function(RawStorageTransaction tx) action,
  ) async {
    final outermost = _txDepth == 0;
    final savepoint = outermost ? null : 'raw_sp_${_savepoint++}';
    final pendingStart = _pending.length;
    if (outermost) {
      _db.execute('BEGIN IMMEDIATE');
    } else {
      _db.execute('SAVEPOINT $savepoint');
    }
    _txDepth++;
    try {
      final result = await runZoned(
        () => action(_SqliteTransaction(this)),
        zoneValues: <Object?, Object?>{_zoneKey: this},
      );
      _txDepth--;
      if (outermost) {
        _db.execute('COMMIT');
        _flushChanges();
      } else {
        _db.execute('RELEASE $savepoint');
      }
      return result;
    } catch (_) {
      _txDepth--;
      _pending.removeRange(pendingStart, _pending.length);
      try {
        if (outermost) {
          _db.execute('ROLLBACK');
        } else {
          _db.execute('ROLLBACK TO $savepoint');
          _db.execute('RELEASE $savepoint');
        }
      } catch (_) {
        // The connection may already be in a failed transaction.
      }
      rethrow;
    }
  }

  @override
  Future<int> purgeExpired() async {
    return transaction((tx) async {
      var removed = 0;
      final now = _nowMs;
      for (final state in _states.values) {
        final rows = _db.select(
          'SELECT id FROM ${_quote(state.table)} '
          'WHERE expires_at IS NOT NULL AND expires_at <= ?',
          <Object?>[now],
        );
        if (rows.isEmpty) continue;
        _db.execute(
          'DELETE FROM ${_quote(state.table)} '
          'WHERE expires_at IS NOT NULL AND expires_at <= ?',
          <Object?>[now],
        );
        for (final row in rows) {
          final id = row['id'] as String;
          _recordChange(state.name, id, RawChangeKind.expired, now);
          removed++;
        }
      }
      return removed;
    });
  }

  /// Re-encrypts the database with [newKey] using SQLCipher's `rekey`.
  ///
  /// It fails closed when the database was opened in plaintext or when
  /// SQLCipher is not linked.
  Future<void> rekey(RawStorageKey newKey) async {
    _assertOpen();
    if (_cipherKey == null) {
      throw const RawStorageException(
        'UNSUPPORTED_CAPABILITY',
        'A plaintext SQLite database cannot be rekeyed',
      );
    }
    if (_db.select('PRAGMA cipher_version').isEmpty) {
      throw const RawStorageException(
        'CIPHER_UNAVAILABLE',
        'SQLCipher is not linked',
      );
    }
    try {
      _db.execute('PRAGMA rekey = "x\'${newKey.toHex()}\'"');
      _db.select('SELECT count(*) FROM sqlite_master');
      _cipherKey = newKey;
    } catch (error) {
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not rekey the database',
        cause: error,
      );
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_txDepth > 0) {
      try {
        _db.execute('ROLLBACK');
      } catch (_) {
        // Best effort.
      }
      _txDepth = 0;
    }
    for (final watcher in _watchers.toList(growable: false)) {
      await watcher.close();
    }
    _watchers.clear();
    await _changes.close();
    _states.clear();
    _pending.clear();
    _db.close();
  }

  void _assertOpen() {
    if (_closed) {
      throw const RawStorageException('CLOSED', 'The document store is closed');
    }
  }

  void _guard() {
    _assertOpen();
    if (_txDepth > 0 && !_insideTransaction) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Use `tx.collection(...)` for operations inside a transaction',
      );
    }
  }

  void _recordChange(
    String collection,
    String id,
    RawChangeKind kind,
    int atMs,
  ) {
    _pending.add(
      RawChange(
        collection: collection,
        id: id,
        kind: kind,
        at: DateTime.fromMillisecondsSinceEpoch(atMs, isUtc: true),
      ),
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

  void _finishWrite() {
    if (_txDepth == 0) _flushChanges();
  }

  int get _nowMs =>
      (_sqlite.clock?.call() ?? DateTime.now()).toUtc().millisecondsSinceEpoch;

  static String _quote(String identifier) =>
      '"${identifier.replaceAll('"', '""')}"';
}

class _SqliteTransaction implements RawStorageTransaction {
  _SqliteTransaction(this._store);

  final RawSqliteDocumentStore _store;

  @override
  RawCollection<T> collection<T>(String name) =>
      _store._collectionForTransaction<T>(name);

  @override
  Future<void> execute(
    String statement, [
    List<Object?> parameters = const <Object?>[],
  ]) async {
    _store._db.execute(statement, parameters);
  }
}

class _SqliteCollection<T> implements RawCollection<T> {
  _SqliteCollection(this._store, this._state, this._codec);

  final RawSqliteDocumentStore _store;
  final _SqliteCollectionState _state;
  final RawCodec<T> _codec;

  @override
  String get name => _state.name;

  @override
  Stream<RawChange> get changes => _store.changes.where(
        (change) => change.collection == _state.name,
      );

  @override
  Future<RawDocument<T>> put(String id, T value, {Duration? ttl}) async {
    _store._guard();
    final key = validateDocumentId(id);
    final json = validateDocumentJson(_codec.encode(value));
    final encoded = jsonEncode(json);
    if (utf8.encode(encoded).length > _store._sqlite.maxDocumentBytes) {
      throw const RawStorageException(
        'VALIDATION_FAILED',
        'Document exceeds the maximum size',
      );
    }

    final now = _store._nowMs;
    final expires = _expiresAt(now, ttl ?? _state.defaultTtl);
    try {
      _store._db.execute(
        'INSERT INTO $_table '
        '(id, doc, created_at, updated_at, expires_at) VALUES (?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'doc = excluded.doc, '
        'updated_at = excluded.updated_at, '
        'expires_at = excluded.expires_at',
        <Object?>[key, encoded, now, now, expires],
      );
    } on SqliteException catch (error) {
      if (error.resultCode == 19) {
        throw RawStorageException(
          'CONFLICT',
          'A unique index rejected this document',
          cause: error,
        );
      }
      throw RawStorageException(
        'ADAPTER_ERROR',
        'Could not write document `$key`',
        cause: error,
      );
    }

    _store._recordChange(_state.name, key, RawChangeKind.put, now);
    _store._finishWrite();
    return _readDocument(key, decoded: value) ??
        (throw const RawStorageException(
          'ADAPTER_ERROR',
          'Document disappeared after write',
        ));
  }

  @override
  Future<RawDocument<T>> add(T value, {String? id, Duration? ttl}) {
    final key = id == null ? generateUuidV4() : validateDocumentId(id);
    return put(key, value, ttl: ttl);
  }

  @override
  Future<RawDocument<T>?> get(String id) async {
    _store._guard();
    return _readDocument(validateDocumentId(id));
  }

  @override
  Future<bool> delete(String id) async {
    _store._guard();
    final key = validateDocumentId(id);
    _store._db.execute(
      'DELETE FROM $_table WHERE id = ?',
      <Object?>[key],
    );
    final deleted = _store._db.updatedRows > 0;
    if (deleted) {
      _store._recordChange(
        _state.name,
        key,
        RawChangeKind.delete,
        _store._nowMs,
      );
      _store._finishWrite();
    }
    return deleted;
  }

  @override
  Future<int> clear() async {
    _store._guard();
    _store._db.execute('DELETE FROM $_table');
    final removed = _store._db.updatedRows;
    if (removed > 0) {
      _store._recordChange(
        _state.name,
        '*',
        RawChangeKind.clear,
        _store._nowMs,
      );
      _store._finishWrite();
    }
    return removed;
  }

  @override
  Future<int> purgeExpired() async {
    _store._guard();
    final now = _store._nowMs;
    final rows = _store._db.select(
      'SELECT id FROM $_table WHERE expires_at IS NOT NULL AND expires_at <= ?',
      <Object?>[now],
    );
    if (rows.isEmpty) return 0;
    _store._db.execute(
      'DELETE FROM $_table WHERE expires_at IS NOT NULL AND expires_at <= ?',
      <Object?>[now],
    );
    for (final row in rows) {
      _store._recordChange(
        _state.name,
        row['id'] as String,
        RawChangeKind.expired,
        now,
      );
    }
    _store._finishWrite();
    return rows.length;
  }

  @override
  Future<List<RawDocument<T>>> query([
    RawQuery query = const RawQuery(),
  ]) async {
    _store._guard();
    return _query(query);
  }

  @override
  Future<int> count([RawQuery query = const RawQuery()]) async {
    _store._guard();
    query.validate(maxLimit: _state.maxQueryLimit);
    final params = <Object?>[];
    final where =
        query.where == null ? '1 = 1' : _compileWhere(query.where!, params);
    final now = _store._nowMs;
    final sql = 'SELECT COUNT(*) AS total FROM $_table '
        'WHERE ($where) AND (expires_at IS NULL OR expires_at > ?)';
    final rows = _store._db.select(sql, <Object?>[...params, now]);
    return (rows.first['total'] as int?) ?? 0;
  }

  List<RawDocument<T>> _query(RawQuery query) {
    query.validate(maxLimit: _state.maxQueryLimit);
    final params = <Object?>[];
    final where =
        query.where == null ? '1 = 1' : _compileWhere(query.where!, params);
    final now = _store._nowMs;

    final order = query.orderBy.isEmpty
        ? ''
        : 'ORDER BY ${query.orderBy.map((order) {
            final direction = order.descending ? 'DESC' : 'ASC';
            final nulls = order.descending ? 'NULLS LAST' : 'NULLS FIRST';
            return '${_field(order.field)} $direction $nulls';
          }).join(', ')} ';

    final sql = 'SELECT id, doc, created_at, updated_at, expires_at '
        'FROM $_table '
        'WHERE ($where) AND (expires_at IS NULL OR expires_at > ?) '
        '$order'
        'LIMIT ? OFFSET ?';
    final rows = _store._db.select(
      sql,
      <Object?>[
        ...params,
        now,
        query.limit ?? -1,
        query.offset ?? 0,
      ],
    );
    return <RawDocument<T>>[
      for (final row in rows) _mapRow(row),
    ];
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
        final result = await _store._guardAnd(() => _query(query));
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

  RawDocument<T>? _readDocument(String id, {T? decoded}) {
    final now = _store._nowMs;
    final rows = _store._db.select(
      'SELECT id, doc, created_at, updated_at, expires_at FROM $_table '
      'WHERE id = ? AND (expires_at IS NULL OR expires_at > ?)',
      <Object?>[id, now],
    );
    if (rows.isEmpty) return null;
    return _mapRow(rows.first, decoded: decoded);
  }

  RawDocument<T> _mapRow(Row row, {T? decoded}) {
    final id = row['id'] as String;
    final encoded = row['doc'] as String;
    final json = asJson(jsonDecode(encoded));
    if (json == null) {
      throw RawStorageException(
        'CORRUPT',
        'Stored document `$id` is not a JSON object',
      );
    }
    final T value;
    if (decoded != null) {
      value = decoded;
    } else {
      try {
        value = _codec.decode(json);
      } catch (error) {
        throw RawStorageException(
          'CORRUPT',
          'Could not decode document `$id`',
          cause: error,
        );
      }
    }
    return RawDocument<T>(
      id: id,
      value: value,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
      expiresAt: row['expires_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              row['expires_at'] as int,
              isUtc: true,
            ),
    );
  }

  int? _expiresAt(int now, Duration? ttl) =>
      ttl == null ? null : now + ttl.inMilliseconds;

  String get _table => RawSqliteDocumentStore._quote(_state.table);

  String _field(String field) => "json_extract(doc, '\$.$field')";

  String _compileWhere(RawWhere where, List<Object?> params) {
    switch (where.kind) {
      case RawWhereKind.all:
        return '1 = 1';
      case RawWhereKind.and:
        return '(${where.children!.map((child) => _compileWhere(child, params)).join(' AND ')})';
      case RawWhereKind.or:
        return '(${where.children!.map((child) => _compileWhere(child, params)).join(' OR ')})';
      case RawWhereKind.not:
        return 'NOT (${_compileWhere(where.children!.single, params)})';
      case RawWhereKind.eq:
        final expr = _field(where.field!);
        final value = where.value;
        if (value == null) return '$expr IS NULL';
        params.add(_sqlValue(value));
        return value is Map || value is List ? '$expr = json(?)' : '$expr = ?';
      case RawWhereKind.ne:
        final expr = _field(where.field!);
        final value = where.value;
        if (value == null) return '$expr IS NOT NULL';
        params.add(_sqlValue(value));
        return value is Map || value is List
            ? '$expr IS NOT json(?)'
            : '$expr IS NOT ?';
      case RawWhereKind.gt:
        return _binary(where, params, '>');
      case RawWhereKind.gte:
        return _binary(where, params, '>=');
      case RawWhereKind.lt:
        return _binary(where, params, '<');
      case RawWhereKind.lte:
        return _binary(where, params, '<=');
      case RawWhereKind.inList:
        final expr = _field(where.field!);
        final values = where.values!;
        if (values.isEmpty) return '0';
        final placeholders = <String>[];
        for (final value in values) {
          final complex = value is Map || value is List;
          placeholders.add(complex ? 'json(?)' : '?');
          params.add(_sqlValue(value));
        }
        return '$expr IN (${placeholders.join(', ')})';
      case RawWhereKind.notInList:
        final expr = _field(where.field!);
        final values = where.values!;
        if (values.isEmpty) return '1';
        final placeholders = <String>[];
        for (final value in values) {
          final complex = value is Map || value is List;
          placeholders.add(complex ? 'json(?)' : '?');
          params.add(_sqlValue(value));
        }
        return '$expr NOT IN (${placeholders.join(', ')})';
      case RawWhereKind.contains:
        final field = where.field!;
        final expr = _field(field);
        final expected = where.value;
        final complex = expected is Map || expected is List;
        final comparison = complex ? 'json(?)' : '?';
        params
          ..add(_sqlValue(expected))
          ..add(_sqlValue(expected))
          ..add(_sqlValue(expected));
        return '(CASE json_type(doc, \'\$.$field\') '
            "WHEN 'array' THEN EXISTS (SELECT 1 FROM json_each($expr) "
            'WHERE json_each.value = $comparison) '
            "WHEN 'object' THEN EXISTS (SELECT 1 FROM json_each($expr) "
            'WHERE json_each.key = $comparison) '
            'ELSE instr(CAST($expr AS TEXT), CAST(? AS TEXT)) > 0 END)';
      case RawWhereKind.startsWith:
        final expr = _field(where.field!);
        params
          ..add(where.value)
          ..add(where.value);
        return 'substr(CAST($expr AS TEXT), 1, length(?)) = CAST(? AS TEXT)';
      case RawWhereKind.endsWith:
        final expr = _field(where.field!);
        params
          ..add(where.value)
          ..add(where.value);
        return 'substr(CAST($expr AS TEXT), -length(?)) = CAST(? AS TEXT)';
      case RawWhereKind.isNull:
        return '${_field(where.field!)} IS NULL';
      case RawWhereKind.isNotNull:
        return '${_field(where.field!)} IS NOT NULL';
      case RawWhereKind.exists:
        return "json_type(doc, '\$.${where.field!}') IS NOT NULL";
    }
  }

  String _binary(RawWhere where, List<Object?> params, String operator) {
    params.add(_sqlValue(where.value));
    return '${_field(where.field!)} $operator ?';
  }

  Object? _sqlValue(Object? value) {
    if (value is bool) return value ? 1 : 0;
    if (value is Map || value is List) {
      return jsonEncode(canonicalJsonValue(value));
    }
    return value;
  }
}

class _SqliteCollectionState {
  _SqliteCollectionState({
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
  String get table => 'raw_collection_$name';
}

extension on RawSqliteDocumentStore {
  Future<R> _guardAnd<R>(R Function() action) async {
    _guard();
    return action();
  }
}
