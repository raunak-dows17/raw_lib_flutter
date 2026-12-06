import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

class _Story {
  const _Story(this.id);

  factory _Story.fromJson(Object? json) {
    final map = asJson(json) ?? const <String, dynamic>{};
    return _Story(map['id']! as String);
  }

  final String id;
}

const RestEndpoint<_Story> _storyById = RestEndpoint<_Story>(
  method: HttpMethod.get,
  pathTemplate: '/api/stories/{id}',
  decode: _Story.fromJson,
);

void main() {
  group('verbs', () {
    test('GET sends query parameters and decodes the body', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'id': 'story-1'}),
        requests: requests,
      );

      final story = await client.rest.get<_Story>(
        '/api/stories/story-1',
        query: <String, dynamic>{'include': 'chapters'},
        decode: _Story.fromJson,
      );

      expect(story.id, 'story-1');
      expect(requests.single.method, 'GET');
      expect(requests.single.queryParameters['include'], 'chapters');
    });

    test('POST sends a JSON body', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'id': 'story-2'}),
        requests: requests,
      );

      await client.rest.postJson(
        '/api/stories',
        body: <String, dynamic>{'title': 'New'},
      );

      expect(requests.single.method, 'POST');
      expect(requests.single.json, <String, dynamic>{'title': 'New'});
    });

    test('PUT, PATCH, and DELETE use the right verbs', () async {
      final methods = <String>[];
      final client = mockRawLibClient((request) {
        methods.add(request.method);
        return jsonResponse(<String, dynamic>{});
      });

      await client.rest.put<Json>('/x', body: <String, dynamic>{});
      await client.rest.patch<Json>('/x', body: <String, dynamic>{});
      await client.rest.delete<Json>('/x');

      expect(methods, <String>['PUT', 'PATCH', 'DELETE']);
    });

    test('raw() returns the untouched response', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          <String, dynamic>{'ok': true},
          headers: <String, List<String>>{
            'content-type': <String>['application/json'],
            'x-request-id': <String>['req-7'],
          },
        ),
      );

      final response = await client.rest.raw(
        const RawLibRequest(method: HttpMethod.get, path: '/x'),
      );

      expect(response.statusCode, 200);
      expect(response.isSuccess, isTrue);
      expect(response.requestId, 'req-7');
      expect(response.json, <String, dynamic>{'ok': true});
    });
  });

  group('typed endpoints', () {
    test('substitutes and encodes path parameters', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'id': 'a b'}),
        requests: requests,
      );

      final story = await client.rest.call(
        _storyById,
        pathParams: <String, String>{'id': 'a b'},
      );

      expect(story.id, 'a b');
      expect(requests.single.path, '/api/stories/a%20b');
    });

    test('rejects a missing path parameter', () {
      expect(
        () => _storyById.resolvePath(const <String, String>{}),
        throwsA(isA<RawLibException>()),
      );
    });

    test('surfaces a decode mismatch', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'nope': 1}),
      );

      await expectLater(
        client.rest.call(_storyById, pathParams: <String, String>{'id': '1'}),
        throwsA(
          isA<RawLibException>().having(
            (error) => error.code,
            'code',
            'DECODE_ERROR',
          ),
        ),
      );
    });
  });

  group('errors', () {
    test('throws a typed exception for a non-2xx response', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          errorEnvelopeJson('NOT_FOUND', 'Story not found'),
          statusCode: 404,
        ),
        config: const RawLibClientConfig(retry: RetryPolicy.none),
      );

      await expectLater(
        client.rest.getJson('/api/stories/missing'),
        throwsA(
          isA<RawLibException>()
              .having((error) => error.isNotFound, 'isNotFound', isTrue)
              .having((error) => error.statusCode, 'status', 404),
        ),
      );
    });

    test('returns an empty map for an empty 200 body', () async {
      final client =
          mockRawLibClient((request) => textResponse('', statusCode: 200));

      final json = await client.rest.getJson('/empty');

      expect(json, isEmpty);
    });
  });
}
