import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/client.dart';
import 'package:raw_lib/storage.dart';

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
  late MemoryDocumentStore store;
  late RawCollection<User> users;

  setUp(() async {
    store = await MemoryDocumentStore.open();
    users = store.collection<User>(
      'users',
      codec: userCodec,
      indexes: <RawIndex>[
        RawIndex(<String>['name'], unique: true)
      ],
    );
  });

  tearDown(() => store.close());

  test('puts, gets, and deletes a typed document', () async {
    final document = await users.put(
      'u1',
      const User(name: 'Ada', age: 36, role: 'admin'),
    );

    expect(document.id, 'u1');
    expect(document.createdAt, isNotNull);
    expect(document.updatedAt, isNotNull);

    final loaded = await users.get('u1');
    expect(loaded!.value.name, 'Ada');
    expect(loaded.value.age, 36);

    expect(await users.delete('u1'), isTrue);
    expect(await users.get('u1'), isNull);
    expect(await users.delete('u1'), isFalse);
  });

  test('updates preserve createdAt and refresh updatedAt', () async {
    final first = await users.put(
      'u1',
      const User(name: 'Ada', age: 36, role: 'admin'),
    );
    final second = await users.put(
      'u1',
      const User(name: 'Ada', age: 37, role: 'admin'),
    );

    expect(second.createdAt, first.createdAt);
    expect(
      second.updatedAt.microsecondsSinceEpoch,
      greaterThanOrEqualTo(first.updatedAt.microsecondsSinceEpoch),
    );
    expect((await users.get('u1'))!.value.age, 37);
  });

  test('add generates an id', () async {
    final document = await users.add(
      const User(name: 'Grace', age: 40, role: 'editor'),
    );

    expect(document.id, isNotEmpty);
    expect((await users.get(document.id))!.value.name, 'Grace');
  });

  test('queries filter, order, limit, and offset', () async {
    await users.put('a', const User(name: 'Ada', age: 36, role: 'admin'));
    await users.put('b', const User(name: 'Bob', age: 20, role: 'admin'));
    await users.put('c', const User(name: 'Cy', age: 40, role: 'editor'));

    final result = await users.query(
      RawQuery(
        where: RawWhere.eq('role', 'admin') & RawWhere.gt('age', 25),
        orderBy: <RawOrder>[RawOrder.desc('age')],
        limit: 1,
        offset: 0,
      ),
    );

    expect(result.map((document) => document.id), <String>['a']);

    final all = await users.query(
      RawQuery(orderBy: <RawOrder>[RawOrder.asc('age')], limit: 1, offset: 1),
    );
    expect(all.single.id, 'a');

    expect(
      await users.count(RawQuery(where: RawWhere.ne('role', 'admin'))),
      1,
    );
  });

  test('supports nested fields, lists, and null checks', () async {
    final profiles = store.collection<Json>(
      'profiles',
      codec: rawJsonCodec,
    );
    await profiles.put('p1', <String, dynamic>{
      'profile': <String, dynamic>{'city': 'London'},
      'tags': <String>['dart', 'flutter'],
      'score': 10,
    });
    await profiles.put('p2', <String, dynamic>{
      'profile': <String, dynamic>{'city': 'Paris'},
      'tags': <String>['dart'],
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
        RawQuery(where: RawWhere.isNull('score')),
      ))
          .single
          .id,
      'p2',
    );
    expect(
      (await profiles.query(
        RawQuery(
          where: RawWhere.inList('profile.city', <String>['London', 'Paris']),
        ),
      ))
          .length,
      2,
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

    await users.put('a', const User(name: 'Ada', age: 37, role: 'admin'));
  });

  test('expires documents with TTL', () async {
    var now = DateTime.utc(2026, 1, 1);
    final timed = await MemoryDocumentStore.open(clock: () => now);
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
    expect(await cache.purgeExpired(), 0);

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
    expect((await users.query()).length, 2);
  });

  test('supports nested transactions with inner rollbacks', () async {
    await store.transaction((tx) async {
      final scoped = tx.collection<User>('users');
      await scoped.put('outer', const User(name: 'Outer', age: 1, role: 'x'));

      try {
        await store.transaction((inner) async {
          await inner
              .collection<User>('users')
              .put('inner', const User(name: 'Inner', age: 2, role: 'x'));
          throw StateError('inner rollback');
        });
      } on StateError {
        // The outer transaction continues.
      }

      await scoped.put('after', const User(name: 'After', age: 3, role: 'x'));
    });

    expect(await users.get('outer'), isNotNull);
    expect(await users.get('inner'), isNull);
    expect(await users.get('after'), isNotNull);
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
    final migrated = await MemoryDocumentStore.open(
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
    final migrated = await MemoryDocumentStore.open(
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

  test('rejects invalid documents and unsafe fields', () async {
    expect(
      () => users.put(
        'bad',
        const User(name: 'Ada', age: 36, role: 'admin'),
      ),
      returnsNormally,
    );

    final raw = store.collection<Json>('raw', codec: rawJsonCodec);
    await expectLater(
      raw.put('bad', <String, dynamic>{'value': Object()}),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );

    expect(
      () => RawWhere.eq('__proto__.x', 1),
      throwsA(isA<RawStorageException>()),
    );
    await expectLater(
      users.query(RawQuery(limit: 5000)),
      throwsA(isA<RawStorageException>()),
    );
  });
}
