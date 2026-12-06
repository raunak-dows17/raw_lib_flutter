import 'package:raw_lib/raw_lib.dart';
import 'package:test/test.dart';

void main() {
  group('Intent serialization', () {
    test('matches the raw_lib wire shape', () {
      final intent = Intent.read(
        'Stories:list',
        input: <String, dynamic>{'page': 1},
        key: 'stories',
      );

      expect(intent.toJson(), <String, dynamic>{
        'kind': 'read',
        'target': 'Stories:list',
        'input': <String, dynamic>{'page': 1},
        'key': 'stories',
      });
    });

    test('omits null input and empty dependsOn', () {
      final intent = Intent.write('Stories:create', dependsOn: <String>[]);

      expect(intent.toJson().keys, <String>['kind', 'target']);
    });

    test('converts DateTime input to an ISO-8601 UTC string', () {
      final intent = Intent.write(
        'Stories:create',
        input: <String, dynamic>{
          'publishedAt': DateTime.utc(2026, 1, 2, 3, 4, 5),
        },
      );

      expect(
        (intent.toJson()['input']! as Map<String, dynamic>)['publishedAt'],
        '2026-01-02T03:04:05.000Z',
      );
    });

    test('round-trips through fromJson', () {
      const original = Intent(
        kind: IntentKind.action,
        target: 'Story:publish',
        input: <String, dynamic>{'id': 'story-1'},
        key: 'publish',
        dependsOn: <String>['load'],
      );

      final parsed = Intent.fromJson(original.toJson());

      expect(parsed.kind, IntentKind.action);
      expect(parsed.target, 'Story:publish');
      expect(parsed.key, 'publish');
      expect(parsed.dependsOn, <String>['load']);
    });

    test('rejects an unknown kind', () {
      expect(
        () => Intent.fromJson(<String, dynamic>{
          'kind': 'explode',
          'target': 'Story:get',
        }),
        throwsA(isA<RawLibException>()),
      );
    });
  });

  group('target validation', () {
    test('accepts Resource:operation', () {
      expect(isValidIntentTarget('User:me'), isTrue);
      expect(isValidIntentTarget('Orders.list:by-id'), isTrue);
      expect(intentTargetError('User:me'), isNull);
    });

    test('rejects malformed targets', () {
      expect(isValidIntentTarget('User'), isFalse);
      expect(isValidIntentTarget('User:'), isFalse);
      expect(isValidIntentTarget(':me'), isFalse);
      expect(isValidIntentTarget('1User:me'), isFalse);
      expect(intentTargetError(''), isNotNull);
    });
  });

  group('assignIntentKeys', () {
    test('defaults to the target', () {
      final keys = assignIntentKeys(<Intent>[
        Intent.read('User:me'),
        Intent.read('Stories:list'),
      ]);

      expect(keys, <String>['User:me', 'Stories:list']);
    });

    test('suffixes collisions with the intent index', () {
      final keys = assignIntentKeys(<Intent>[
        Intent.read('Stories:list'),
        Intent.read('Stories:list'),
        Intent.read('Stories:list'),
      ]);

      expect(
          keys, <String>['Stories:list', 'Stories:list#1', 'Stories:list#2']);
    });

    test('honours explicit keys', () {
      final keys = assignIntentKeys(<Intent>[
        Intent.read('Stories:list', key: 'first'),
        Intent.read('Stories:list', key: 'second'),
      ]);

      expect(keys, <String>['first', 'second']);
    });

    test('falls back to intent#index for an empty target', () {
      final keys = assignIntentKeys(<Intent>[Intent.read('')]);

      expect(keys, <String>['intent#0']);
    });

    test('rejects empty, reserved, and duplicate explicit keys', () {
      expect(
        () => assignIntentKeys(<Intent>[Intent.read('A:b', key: '')]),
        throwsA(isA<RawLibException>()),
      );
      expect(
        () => assignIntentKeys(<Intent>[Intent.read('A:b', key: '__proto__')]),
        throwsA(isA<RawLibException>()),
      );
      expect(
        () => assignIntentKeys(<Intent>[
          Intent.read('A:b', key: 'same'),
          Intent.read('A:c', key: 'same'),
        ]),
        throwsA(isA<RawLibException>()),
      );
    });
  });

  group('dedupe key', () {
    test('is stable regardless of map key order', () {
      final first = Intent.read(
        'Stories:list',
        input: <String, dynamic>{'page': 1, 'limit': 20},
      );
      final second = Intent.read(
        'Stories:list',
        input: <String, dynamic>{'limit': 20, 'page': 1},
      );

      expect(intentDedupeKey(first), intentDedupeKey(second));
    });

    test('differs when kind, target, or input differ', () {
      final read = Intent.read('Stories:list');
      final write = Intent.write('Stories:list');

      expect(intentDedupeKey(read), isNot(intentDedupeKey(write)));
      expect(
        intentDedupeKey(read),
        isNot(intentDedupeKey(Intent.read('Stories:mine'))),
      );
    });
  });
}
