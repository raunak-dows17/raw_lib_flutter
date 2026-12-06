import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

import 'support/fake_session.dart';

void main() {
  group('headers', () {
    test('sends the bearer token and device id', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'ok': true}),
        session: FakeSession(token: 'token-1'),
        requests: requests,
      );

      await client.rest.getJson('/secure');

      expect(requests.single.header('authorization'), 'Bearer token-1');
      expect(requests.single.header('x-device-id'), 'device-1');
      expect(requests.single.method, 'GET');
      expect(requests.single.path, '/secure');
    });

    test('omits auth when skipAuth is set', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{'ok': true}),
        session: FakeSession(token: 'token-1'),
        requests: requests,
      );

      await client.rest.getJson('/public', skipAuth: true);

      expect(requests.single.header('authorization'), isNull);
    });

    test('adds configured default headers', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(
        (request) => jsonResponse(<String, dynamic>{}),
        config: const RawLibClientConfig(
          defaultHeaders: <String, String>{'x-app': 'demo'},
        ),
        requests: requests,
      );

      await client.rest.getJson('/x');

      expect(requests.single.header('x-app'), 'demo');
    });
  });

  group('refresh on 401', () {
    test('refreshes once and retries the request', () async {
      final requests = <MockRequest>[];
      final session = FakeSession(token: 'old', refreshResult: true);
      final client = mockRawLibClient(
        (request) {
          if (request.header('authorization') == 'Bearer refreshed-token') {
            return jsonResponse(<String, dynamic>{'ok': true});
          }
          return jsonResponse(
            errorEnvelopeJson('UNAUTHORIZED', 'Access token has expired'),
            statusCode: 401,
          );
        },
        session: session,
        requests: requests,
      );

      final result = await client.rest.getJson('/secure');

      expect(result, <String, dynamic>{'ok': true});
      expect(session.refreshCalls, 1);
      expect(requests, hasLength(2));
    });

    test('surfaces the 401 when refresh is impossible', () async {
      final session = FakeSession(token: 'old', refreshResult: false);
      final client = mockRawLibClient(
        (request) => jsonResponse(
          errorEnvelopeJson('UNAUTHORIZED', 'Sign in to continue'),
          statusCode: 401,
        ),
        session: session,
      );

      await expectLater(
        client.rest.getJson('/secure'),
        throwsA(
          isA<RawLibException>()
              .having(
                  (error) => error.kind, 'kind', RawLibErrorKind.unauthorized)
              .having((error) => error.statusCode, 'status', 401),
        ),
      );
      expect(session.refreshCalls, 1);
    });
  });

  group('error mapping', () {
    test('parses an error envelope and request id', () async {
      final client = mockRawLibClient(
        (request) => jsonResponse(
          errorEnvelopeJson(
            'VALIDATION_FAILED',
            'Please check the highlighted fields',
            details: <String, dynamic>{
              'issues': <Object>[
                <String, dynamic>{'path': 'email', 'message': 'Invalid email'},
              ],
            },
            requestId: 'req-9',
          ),
          statusCode: 400,
          headers: <String, List<String>>{
            'content-type': <String>['application/json'],
            'x-request-id': <String>['req-9'],
          },
        ),
        config: const RawLibClientConfig(retry: RetryPolicy.none),
      );

      await expectLater(
        client.rest.getJson('/x'),
        throwsA(
          isA<RawLibException>()
              .having((error) => error.code, 'code', 'VALIDATION_FAILED')
              .having((error) => error.requestId, 'requestId', 'req-9')
              .having(
                  (error) => error.fieldErrors, 'fieldErrors', hasLength(1)),
        ),
      );
    });

    test('maps a transport failure to a network error', () async {
      final client = mockRawLibClient(
        (request) => throw DioException(
          requestOptions: request.options,
          type: DioExceptionType.connectionError,
          message: 'offline',
        ),
        config: const RawLibClientConfig(retry: RetryPolicy.none),
      );

      await expectLater(
        client.rest.getJson('/x'),
        throwsA(
          isA<RawLibException>()
              .having((error) => error.kind, 'kind', RawLibErrorKind.network)
              .having((error) => error.isRetryable, 'isRetryable', isTrue),
        ),
      );
    });

    test('maps a plain text 500 to a server error', () async {
      final client = mockRawLibClient(
        (request) => textResponse('boom', statusCode: 500),
        config: const RawLibClientConfig(retry: RetryPolicy.none),
      );

      await expectLater(
        client.rest.getJson('/x'),
        throwsA(
          isA<RawLibException>().having(
            (error) => error.kind,
            'kind',
            RawLibErrorKind.server,
          ),
        ),
      );
    });
  });

  group('retry', () {
    test('retries idempotent requests and stops after maxAttempts', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return textResponse('boom', statusCode: 500);
        },
        config: const RawLibClientConfig(retry: instantRetry),
      );

      await expectLater(
        client.rest.getJson('/x'),
        throwsA(isA<RawLibException>()),
      );
      expect(calls, 3);
    });

    test('does not retry writes', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return textResponse('boom', statusCode: 500);
        },
        config: const RawLibClientConfig(retry: instantRetry),
      );

      await expectLater(
        client.rest.postJson('/x', body: <String, dynamic>{'a': 1}),
        throwsA(isA<RawLibException>()),
      );
      expect(calls, 1);
    });

    test('stops retrying once a request succeeds', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          if (calls < 2) return textResponse('boom', statusCode: 503);
          return jsonResponse(<String, dynamic>{'ok': true});
        },
        config: const RawLibClientConfig(retry: instantRetry),
      );

      final result = await client.rest.getJson('/x');

      expect(result, <String, dynamic>{'ok': true});
      expect(calls, 2);
    });
  });

  group('deduplication', () {
    test('shares one round trip for identical in-flight reads', () async {
      var calls = 0;
      final client = mockRawLibClient((request) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return jsonResponse(<String, dynamic>{'n': calls});
      });

      final results = await Future.wait<Json>(<Future<Json>>[
        client.rest.getJson('/x'),
        client.rest.getJson('/x'),
      ]);

      expect(calls, 1);
      expect(results.first, results.last);
    });

    test('does not dedupe writes', () async {
      var calls = 0;
      final client = mockRawLibClient((request) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return jsonResponse(<String, dynamic>{'n': calls});
      });

      await Future.wait<Json>(<Future<Json>>[
        client.rest.postJson('/x', body: <String, dynamic>{'a': 1}),
        client.rest.postJson('/x', body: <String, dynamic>{'a': 1}),
      ]);

      expect(calls, 2);
    });
  });

  group('cache', () {
    test('serves a cached response until bypassed', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return jsonResponse(<String, dynamic>{'n': calls});
        },
        config: RawLibClientConfig(cache: MemoryCacheStore()),
      );

      final first = await client.rest.getJson(
        '/x',
        cacheTtl: const Duration(minutes: 1),
      );
      final second = await client.rest.getJson(
        '/x',
        cacheTtl: const Duration(minutes: 1),
      );
      final bypassed = await client.rest.getJson(
        '/x',
        cacheTtl: const Duration(minutes: 1),
        bypassCache: true,
      );

      expect(calls, 2);
      expect(first, <String, dynamic>{'n': 1});
      expect(second, <String, dynamic>{'n': 1});
      expect(bypassed, <String, dynamic>{'n': 2});
    });

    test('does not cache without a TTL', () async {
      var calls = 0;
      final client = mockRawLibClient(
        (request) {
          calls++;
          return jsonResponse(<String, dynamic>{'n': calls});
        },
        config: RawLibClientConfig(cache: MemoryCacheStore()),
      );

      await client.rest.getJson('/x');
      await client.rest.getJson('/x');

      expect(calls, 2);
    });
  });

  group('cancellation', () {
    test('a pre-cancelled token fails without a round trip', () async {
      var calls = 0;
      final client = mockRawLibClient((request) {
        calls++;
        return jsonResponse(<String, dynamic>{});
      });

      final token = RawLibCancelToken()..cancel('nope');

      await expectLater(
        client.rest.getJson('/x', cancelToken: token),
        throwsA(
          isA<RawLibException>().having(
            (error) => error.kind,
            'kind',
            RawLibErrorKind.cancelled,
          ),
        ),
      );
      expect(calls, 0);
    });
  });
}
