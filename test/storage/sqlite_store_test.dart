import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/client.dart';
import 'package:raw_lib/storage_sqlite.dart';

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

Future<RawSqliteDocumentStore> openMemory({
  RawStorageOptions? options,
  DateTime Function()? clock,
  int maxDocumentBytes = 1024 * 1024,
}) {
  return RawSqliteDocumentStore.open(
    ':memory:',
    options: options,
    sqliteOptions: RawSqliteOptions(
      allowPlaintext: true,
      clock: clock,
      maxDocumentBytes: maxDocumentBytes,
    ),
  );
}

void main() {
  late RawSqliteDocumentStore store;
  late RawCollection<User> users;

  setUp(() async {
    store = await openMemory();
    users = store.collection<User>(
      'users',
      codec: userCodec,
      indexes: <RawIndex>[
        RawIndex(<String>['name'], unique: true)
      ],
    );
  });

  tearDown(() => store.close());

  test('fails closed without a key or an explicit plaintext override',
      () async {
    await expectLater(
      RawSqliteDocumentStore.open(':memory:'),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );
  });

  test('rejects a cipher key when SQLCipher is not linked', () async {
    await expectLater(
      RawSqliteDocumentStore.open(
        ':memory:',
        sqliteOptions: RawSqliteOptions(cipherKey: RawStorageKey.generate()),
      ),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'CIPHER_UNAVAILABLE'),
      ),
    );
  });

  test('puts, gets, updates, and deletes', () async {
    final first = await users.put(
      'u1',
      const User(name: 'Ada', age: 36, role: 'admin'),
    );
    expect(first.id, 'u1');

    final loaded = await users.get('u1');
    expect(loaded!.value.name, 'Ada');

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
        RawQuery(where: RawWhere.endsWith('note', 'bye')),
      ))
          .single
          .id,
      'p2',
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
        RawQuery(where: RawWhere.exists('score')),
      ))
          .length,
      2,
    );
  });

  test('compares canonical objects', () async {
    final docs = store.collection<Json>('docs', codec: rawJsonCodec);
    await docs.put('a', <String, dynamic>{
      'meta': <String, dynamic>{'b': 2, 'a': 1},
    });

    final found = await docs.query(
      RawQuery(
        where: RawWhere.eq('meta', <String, dynamic>{'a': 1, 'b': 2}),
      ),
    );
    expect(found.single.id, 'a');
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
    final timed = await openMemory(clock: () => now);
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
    final migrated = await openMemory(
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
    final migrated = await openMemory(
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

  test('refuses a downgrade', () async {
    final directory = await Directory.systemTemp.createTemp('raw_lib_sqlite');
    final path = '${directory.path}/app.db';
    try {
      final current = await RawSqliteDocumentStore.open(
        path,
        options: RawStorageOptions(
          version: 2,
          migrations: <RawMigration>[
            RawMigration(2, (tx) async {}),
          ],
        ),
        sqliteOptions: const RawSqliteOptions(allowPlaintext: true),
      );
      await current.close();

      await expectLater(
        RawSqliteDocumentStore.open(
          path,
          sqliteOptions: const RawSqliteOptions(allowPlaintext: true),
        ),
        throwsA(
          isA<RawStorageException>()
              .having((error) => error.code, 'code', 'MIGRATION_FAILED'),
        ),
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('rejects identifier injection and parameterizes values', () async {
    expect(
      () => store.collection<User>(
        'users"; DROP TABLE raw_meta; --',
        codec: userCodec,
      ),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );

    expect(
      () => RawWhere.eq("name') OR 1=1 --", 'x'),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );

    expect(await users.get("x' OR '1'='1"), isNull);

    await users.put(
      'a',
      const User(name: "O'Reilly", age: 36, role: 'admin'),
    );
    final found = await users.query(
      RawQuery(where: RawWhere.eq('name', "O'Reilly")),
    );
    expect(found.single.id, 'a');

    final injected = await users.query(
      RawQuery(where: RawWhere.eq('name', "' OR 1=1 --")),
    );
    expect(injected, isEmpty);
  });

  test('refuses to rekey a plaintext database', () async {
    await expectLater(
      store.rekey(RawStorageKey.generate()),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'UNSUPPORTED_CAPABILITY'),
      ),
    );
  });

  test('rejects documents over the size limit', () async {
    final limited = await openMemory(maxDocumentBytes: 32);
    final docs = limited.collection<Json>('docs', codec: rawJsonCodec);
    await expectLater(
      docs.put('big', <String, dynamic>{'value': 'x' * 64}),
      throwsA(
        isA<RawStorageException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );
    await limited.close();
  });
}
