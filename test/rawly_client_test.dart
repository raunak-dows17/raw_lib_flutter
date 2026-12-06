import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

class _Story {
  const _Story(this.id, this.title);

  factory _Story.fromJson(Object? json) {
    final map = asJson(json) ?? const <String, dynamic>{};
    return _Story(map['id']! as String, map['title']! as String);
  }

  final String id;
  final String title;
}

const RawlyEndpoint<Object, _Story> _storyById = RawlyEndpoint<Object, _Story>(
  target: 'Stories:get',
  decode: _Story.fromJson,
);

void main() {
  group('request shape', () {
    test('posts an intents array to the rawly path', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'Stories:list': intentOk(<String, dynamic>{'items': <Object>[]}),
          }),
        ),
        requests: requests,
      );

      await client.rawly.query(<Intent>[
        Intent.read(
          'Stories:list',
          input: <String, dynamic>{'page': 1},
        ),
      ]);

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/api/rawly');
      expect(request.header('content-type'), contains('application/json'));
      expect(request.json, <String, dynamic>{
        'intents': <Object>[
          <String, dynamic>{
            'kind': 'read',
            'target': 'Stories:list',
            'input': <String, dynamic>{'page': 1},
          },
        ],
      });
    });

    test('uses a custom rawly path', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(rawlySnapshotJson()),
        rawlyPath: '/intents',
        requests: requests,
      );

      await client.rawly.query(<Intent>[Intent.read('User:me')]);

      expect(requests.single.path, '/intents');
    });
  });

  group('snapshot reading', () {
    test('keeps intent-level failures inside a successful response', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'User:me': intentOk(<String, dynamic>{'id': 'user-1'}),
            'Orders:list':
                intentError('FORBIDDEN', 'Not allowed to run `Orders:list`'),
          }),
        ),
      );

      final snapshot = await client.rawly.query(<Intent>[
        Intent.read('User:me'),
        Intent.read('Orders:list'),
      ]);

      expect(snapshot.ok('User:me'), isTrue);
      expect(snapshot.ok('Orders:list'), isFalse);
      expect(snapshot.error('Orders:list')?.kind, RawLibErrorKind.forbidden);
      expect(snapshot.failures.keys, <String>['Orders:list']);
    });

    test('throws when the body has no results', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'unexpected': true}),
      );

      await expectLater(
        client.rawly.query(<Intent>[Intent.read('User:me')]),
        throwsA(
          isA<RawLibException>().having(
            (error) => error.code,
            'code',
            'BAD_RESPONSE',
          ),
        ),
      );
    });
  });

  group('typed calls', () {
    test('decodes a typed endpoint result', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'Stories:get': intentOk(<String, dynamic>{
              'id': 'story-1',
              'title': 'The Koala',
            }),
          }),
        ),
      );

      final result = await client.rawly.call(
        _storyById,
        input: <String, dynamic>{'id': 'story-1'},
      );

      expect(result.ok, isTrue);
      expect(result.unwrap().title, 'The Koala');
    });

    test('returns a failure when the decoder throws', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'Stories:get': intentOk(<String, dynamic>{'id': 'story-1'}),
          }),
        ),
      );

      final result = await client.rawly.call(_storyById);

      expect(result.ok, isFalse);
      expect(result.error?.code, 'DECODE_ERROR');
    });

    test('returns the backend failure for a failed intent', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'Stories:get': intentError('NOT_FOUND', 'Story not found'),
          }),
        ),
      );

      final result = await client.rawly.call(_storyById);

      expect(result.error?.kind, RawLibErrorKind.notFound);
    });

    test('callTarget works without a typed endpoint', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          rawlySnapshotJson(results: <String, Object?>{
            'User:me': intentOk(<String, dynamic>{'id': 'user-1'}),
          }),
        ),
      );

      final result = await client.rawly.callTarget('User:me');

      expect(result.ok, isTrue);
      expect(result.unwrap(), <String, dynamic>{'id': 'user-1'});
    });
  });

  group('validation', () {
    test('rejects an empty batch', () async {
      final client =
          mockRawLibClient((request) => jsonResponse(rawlySnapshotJson()));

      await expectLater(
        client.rawly.query(<Intent>[]),
        throwsA(isA<RawLibException>()),
      );
    });

    test('rejects a batch larger than maxBatchSize', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(rawlySnapshotJson()),
        config: const RawLibClientConfig(maxBatchSize: 2),
      );

      await expectLater(
        client.rawly.query(<Intent>[
          Intent.read('A:a'),
          Intent.read('A:b'),
          Intent.read('A:c'),
        ]),
        throwsA(isA<RawLibException>()),
      );
    });

    test('rejects a malformed target before sending', () async {
      var calls = 0;
      final client = mockRawLibClient((request) {
        calls++;
        return jsonResponse(rawlySnapshotJson());
      });

      await expectLater(
        client.rawly.query(<Intent>[Intent.read('nope')]),
        throwsA(isA<RawLibException>()),
      );
      expect(calls, 0);
    });

    test('can skip target validation', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(rawlySnapshotJson()),
        config: const RawLibClientConfig(validateTargets: false),
      );

      final snapshot = await client.rawly.query(<Intent>[Intent.read('nope')]);

      expect(snapshot.results, isEmpty);
    });
  });

  group('retry policy for batches', () {
    test('retries a read-only batch', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return textResponse('boom', statusCode: 500);
        },
        config: const RawLibClientConfig(
            retry: RetryPolicy(
          maxAttempts: 2,
          initialDelay: Duration.zero,
          maxDelay: Duration.zero,
          respectRetryAfter: false,
        )),
      );

      await expectLater(
        client.rawly.query(<Intent>[Intent.read('User:me')]),
        throwsA(isA<RawLibException>()),
      );
      expect(calls, 2);
    });

    test('never retries a batch that contains a write', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return textResponse('boom', statusCode: 500);
        },
        config: const RawLibClientConfig(
            retry: RetryPolicy(
          maxAttempts: 3,
          initialDelay: Duration.zero,
          maxDelay: Duration.zero,
          respectRetryAfter: false,
        )),
      );

      await expectLater(
        client.rawly.query(<Intent>[
          Intent.read('User:me'),
          Intent.write('Stories:create'),
        ]),
        throwsA(isA<RawLibException>()),
      );
      expect(calls, 1);
    });
  });

  group('client wiring', () {
    test('throws a helpful error when rawly is disabled', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{}),
        rawlyPath: null,
      );

      expect(client.hasRawly, isFalse);
      expect(() => client.rawly, throwsA(isA<StateError>()));
      await client.close();
    });
  });
}
