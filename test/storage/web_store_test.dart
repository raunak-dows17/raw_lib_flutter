import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:raw_lib/client.dart';
import 'package:raw_lib/storage_web.dart';

import '../support/wait.dart';

class User {
  const User({
    required this.name,
    required this.age,
    required this.role,
  });

  final String name;
  final int age;
  final String role;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'name': name, 'age': age, 'role': role};

  static User fromJson(Object? json) {
    final map = asJson(json)!;
    return User(
      name: map['name'] as String,
      age: map['age'] as int,
      role: map['role'] as String,
    );
  }
}

final RawCodec<User> userCodec = RawCodec<User>(
  encode: (user) => user.toJson(),
  decode: User.fromJson,
);

void main() {
  late IdbFactory factory;
  late RawWebDocumentStore store;
  late RawCollection<User> users;
  late RawStorageKey key;

  setUp(() async {
    factory = newIdbFactoryMemory();
    key = RawStorageKey.generate();
    store = await RawWebDocumentStore.open('app', key: key, factory: factory);
    users = store.collection<User>(
      'users',
      codec: userCodec,
      indexes: <RawIndex>[
        RawIndex(<String>['name'], unique: true)
      ],
    );
  });

  tearDown(() => store.close());

  test('puts, gets, updates, and deletes encrypted documents', () async {
    final first = await users.put(
      'u1',
      const User(name: 'Ada', age: 36, role: 'admin'),
    );
    expect(first.id, 'u1');
    expect((await users.get('u1'))!.value.name, 'Ada');

    final second = await users.put(
      'u1',
      const User(name: 'Ada', age: 37, role: 'admin'),
    );
    expect(second.createdAt.millisecondsSinceEpoch,
        first.createdAt.millisecondsSinceEpoch);
    expect((await users.get('u1'))!.value.age, 37);

    expect(await users.delete('u1'), isTrue);
    expect(await users.get('u1'), isNull);
    expect(await users.delete('u1'), isFalse);
  });

  test('never stores the document body in plaintext', () async {
    await users.put('u1', const User(name: 'Ada', age: 36, role: 'admin'));

    final raw = await factory.open('app');
    final txn = raw.transaction('raw_docs', idbModeReadOnly);
    final value = await txn.objectStore('raw_docs').getObject('users/u1');
    await txn.completed;
    raw.close();

    final map = asJson(value)!;
    expect(map['doc'], isA<String>());
    expect(map['doc'] as String, isNot(contains('Ada')));
    expect(map['collection'], 'users');
    expect(map['id'], 'u1');
  });

  test('rejects the wrong key on an existing database', () async {
    await users.put('u1', const User(name: 'Ada', age: 36, role: 'admin'));
    await store.close();

    await expectLater(
      RawWebDocumentStore.open(
        'app',
        key: RawStorageKey.generate(),
        factory: factory,
      ),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'INVALID_KEY'),
      ),
    );
  });

  test('queries, orders, limits, and counts', () async {
    await users.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
    await users.put('b', const User(name: 'Bob', age: 20, role: 'admin'));
    await users.put('c', const User(name: 'Cy', age: 40, role: 'editor'));

    final result = await users.query(
      RawQuery(
        where: RawWhere.eq('role', 'admin') & RawWhere.gt('age', 25),
        orderBy: <RawOrder>[RawOrder.desc('age')],
        limit: 1,
      ),
    );
    expect(result.map((document) => document.id), <String>['a']);

    final page = await users.query(
      RawQuery(orderBy: <RawOrder>[RawOrder.asc('age')], limit: 1, offset: 1),
    );
    expect(page.single.id, 'a');

    expect(
      await users.count(RawQuery(where: RawWhere.ne('role', 'admin'))),
      1,
    );
  });

  test('supports nested fields, lists, and string operators', () async {
    final profiles = store.collection<Json>('profiles', codec: rawJsonCodec);
    await profiles.put('p1', <String, dynamic>{
      'profile': <String, dynamic>{'city': 'London'},
      'tags': <String>['dart', 'flutter'],
      'note': 'hello world',
      'score': 10,
    });
    await profiles.put('p2', <String, dynamic>{
      'profile': <String, dynamic>{'city': 'Paris'},
      'tags': <String>['dart'],
      'note': 'goodbye',
      'score': null,
    });

    expect(
      (await profiles.query(
        RawQuery(where: RawWhere.eq('profile.city', 'London')),
      ))
          .single
          .id,
      'p1',
    );
    expect(
      (await profiles.query(
        RawQuery(where: RawWhere.contains('tags', 'flutter')),
      ))
          .single
          .id,
      'p1',
    );
    expect(
      (await profiles.query(
        RawQuery(where: RawWhere.startsWith('note', 'hello')),
      ))
          .single
          .id,
      'p1',
    );
    expect(
      (await profiles.query(
        RawQuery(where: RawWhere.isNull('score')),
      ))
          .single
          .id,
      'p2',
    );
  });

  test('enforces unique indexes', () async {
    await users.put('a', const User(name: 'Ada', age: 36, role: 'admin'));

    await expectLater(
      users.put('b', const User(name: 'Ada', age: 20, role: 'editor')),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'CONFLICT'),
      ),
    );
  });

  test('expires documents with TTL', () async {
    var now = DateTime.utc(2026, 1, 1);
    final timed = await RawWebDocumentStore.open(
      'timed',
      key: key,
      factory: factory,
      clock: () => now,
    );
    final cache = timed.collection<Json>(
      'cache',
      codec: rawJsonCodec,
      ttl: const Duration(minutes: 5),
    );

    await cache.put('a', <String, dynamic>{'value': 1});
    expect(await cache.get('a'), isNotNull);

    now = now.add(const Duration(minutes: 6));
    expect(await cache.get('a'), isNull);
    expect(await cache.query(), isEmpty);
    expect(await cache.purgeExpired(), 1);

    await timed.close();
  });

  test('commits and rolls back transactions', () async {
    await store.transaction((tx) async {
      final scoped = tx.collection<User>('users');
      await scoped.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
      await scoped.put('b', const User(name: 'Bob', age: 20, role: 'admin'));
    });
    expect((await users.query()).length, 2);

    await expectLater(
      store.transaction((tx) async {
        await tx
            .collection<User>('users')
            .put('c', const User(name: 'Cy', age: 40, role: 'editor'));
        throw StateError('rollback');
      }),
      throwsA(isA<StateError>()),
    );
    expect(await users.get('c'), isNull);
  });

  test('reads its own writes inside a transaction', () async {
    await store.transaction((tx) async {
      final scoped = tx.collection<User>('users');
      await scoped.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
      expect((await scoped.get('a'))!.value.name, 'Ada');
      expect((await scoped.query()).length, 1);
    });
    expect((await users.get('a'))!.value.name, 'Ada');
  });

  test('watch emits now and after changes', () async {
    final seen = <int>[];
    final subscription = users.watch().listen(
          (documents) => seen.add(documents.length),
        );

    await waitFor(() => seen.isNotEmpty);
    expect(seen.first, 0);

    await users.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
    await waitFor(() => seen.last == 1);

    await users.delete('a');
    await waitFor(() => seen.last == 0);

    await subscription.cancel();
  });

  test('runs migrations and records the version', () async {
    final migrated = await RawWebDocumentStore.open(
      'migrated',
      key: key,
      factory: factory,
      options: RawStorageOptions(
        version: 2,
        migrations: <RawMigration>[
          RawMigration(2, (tx) async {
            final seeded = tx.collection<Json>('users');
            await seeded.put(
              'seed',
              <String, dynamic>{'name': 'Seed', 'age': 1, 'role': 'admin'},
            );
          }),
        ],
      ),
    );

    expect(migrated.version, 2);
    final seeded = migrated.collection<Json>('users', codec: rawJsonCodec);
    expect((await seeded.get('seed'))!.value['name'], 'Seed');
    await migrated.close();
  });

  test('upgrades a migration-seeded collection to a typed codec', () async {
    final migrated = await RawWebDocumentStore.open(
      'typed',
      key: key,
      factory: factory,
      options: RawStorageOptions(
        version: 2,
        migrations: <RawMigration>[
          RawMigration(2, (tx) async {
            final seeded = tx.collection<Map<String, dynamic>>('users');
            await seeded.put('seed', <String, dynamic>{
              'name': 'Seed',
              'age': 30,
              'role': 'admin',
            });
          }),
        ],
      ),
    );

    final typed = migrated.collection<User>('users', codec: userCodec);
    expect((await typed.get('seed'))!.value.name, 'Seed');
    await migrated.close();
  });

  test('clear removes every document', () async {
    await users.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
    await users.put('b', const User(name: 'Bob', age: 20, role: 'admin'));

    expect(await users.clear(), 2);
    expect(await users.query(), isEmpty);
    expect(await users.clear(), 0);
  });
}
