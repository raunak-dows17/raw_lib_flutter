import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

void main() {
  late MemoryTokenStore store;

  setUp(() {
    store = MemoryTokenStore();
  });

  MockHttpHandler authHandler({
    Map<String, int>? counters,
    bool rejectRefresh = false,
    bool failRefreshNetwork = false,
  }) {
    final counts = counters ?? <String, int>{};

    return (MockRequest request) {
      final path = request.path;
      counts[path] = (counts[path] ?? 0) + 1;

      if (path == '/api/auth/login' || path == '/api/auth/register') {
        expect(request.json?['password'], isNotNull);
        return jsonResponse(authResponseJson());
      }

      if (path == '/api/auth/refresh') {
        if (failRefreshNetwork) {
          throw DioException(
            requestOptions: request.options,
            type: DioExceptionType.connectionError,
            message: 'offline',
          );
        }
        if (rejectRefresh) {
          return jsonResponse(
            errorEnvelopeJson('SESSION_REVOKED', 'Session was revoked'),
            statusCode: 401,
          );
        }
        return jsonResponse(
          authResponseJson(
            accessToken: 'access-2',
            refreshToken: 'refresh-2',
            user: <String, dynamic>{'id': 'user-1', 'email': 'a@b.co'},
          ),
        );
      }

      if (path == '/api/auth/logout') {
        return textResponse('', statusCode: 204);
      }

      if (path == '/api/auth/me') {
        return jsonResponse(<String, dynamic>{
          'user': <String, dynamic>{'id': 'user-1', 'email': 'a@b.co'},
        });
      }

      return jsonResponse(<String, dynamic>{'ok': true});
    };
  }

  group('login', () {
    test('persists tokens and authenticates the client', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(authHandler(), requests: requests);
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );

      await session.login(email: 'a@b.co', password: 'secret');

      expect(session.state.status, SessionStatus.authenticated);
      expect(session.isAuthenticated, isTrue);
      expect(session.state.user?.email, 'a@b.co');
      expect(store.values['raw_lib.access_token'], 'access-1');
      expect(store.values['raw_lib.refresh_token'], 'refresh-1');
      expect(requests.first.path, '/api/auth/login');

      await client.rest.getJson('/secure');
      expect(requests.last.header('authorization'), 'Bearer access-1');
    });

    test('emits state changes on the stream', () async {
      final client = mockRawLibClient(authHandler());
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );

      final collected = session.states.take(2).toList();

      await session.login(email: 'a@b.co', password: 'secret');
      await session.logout();

      final states = await collected;

      expect(states.first.status, SessionStatus.authenticated);
      expect(states.last.status, SessionStatus.signedOut);
    });
  });

  group('restore', () {
    test('reloads tokens and the stored user', () async {
      final client = mockRawLibClient(authHandler());
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      final restored = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await restored.restore();

      expect(restored.state.status, SessionStatus.authenticated);
      expect(restored.state.user?.id, 'user-1');
      expect(await restored.accessToken(), 'access-1');
    });

    test('signs out when no token is stored', () async {
      final client = mockRawLibClient(authHandler());
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );

      await session.restore();

      expect(session.state.status, SessionStatus.signedOut);
      expect(await session.accessToken(), isNull);
    });
  });

  group('refresh', () {
    test('coalesces concurrent refreshes into one call', () async {
      final counters = <String, int>{};
      final client = mockRawLibClient(authHandler(counters: counters));
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      final results = await Future.wait<bool>(<Future<bool>>[
        session.refresh(),
        session.refresh(),
        session.refresh(),
      ]);

      expect(results, <bool>[true, true, true]);
      expect(counters['/api/auth/refresh'], 1);
      expect(session.state.accessToken, 'access-2');
      expect(store.values['raw_lib.access_token'], 'access-2');
    });

    test('signs out when the refresh token is rejected', () async {
      final client = mockRawLibClient(authHandler(rejectRefresh: true));
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      final refreshed = await session.refresh();

      expect(refreshed, isFalse);
      expect(session.state.status, SessionStatus.signedOut);
      expect(store.values['raw_lib.access_token'], isNull);
    });

    test('keeps the session when the network fails', () async {
      final client = mockRawLibClient(authHandler(failRefreshNetwork: true));
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      final refreshed = await session.refresh();

      expect(refreshed, isFalse);
      expect(session.state.status, SessionStatus.authenticated);
      expect(store.values['raw_lib.access_token'], 'access-1');
    });

    test('returns false when no auth API is configured', () async {
      final session = SessionManager<AuthUser>(store: store);

      expect(await session.refresh(), isFalse);
      expect(session.canRefresh, isFalse);
    });
  });

  group('logout', () {
    test('revokes the refresh token and clears storage', () async {
      final counters = <String, int>{};
      final client = mockRawLibClient(authHandler(counters: counters));
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      await session.logout();

      expect(counters['/api/auth/logout'], 1);
      expect(session.state.status, SessionStatus.signedOut);
      expect(store.values.containsKey('raw_lib.access_token'), isFalse);
      expect(store.values.containsKey('raw_lib.refresh_token'), isFalse);
      expect(store.values.containsKey('raw_lib.user'), isFalse);
    });
  });

  group('device id', () {
    test('is generated once and persisted', () async {
      final session = SessionManager<AuthUser>(
        store: store,
        deviceIdFactory: () => 'fixed-device',
      );

      expect(await session.ensureDeviceId(), 'fixed-device');
      expect(await session.ensureDeviceId(), 'fixed-device');
      expect(store.values['raw_lib.device_id'], 'fixed-device');
    });

    test('is sent as a header on every request', () async {
      final requests = <MockRequest>[];
      final client = mockRawLibClient(authHandler(), requests: requests);
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
        deviceIdFactory: () => 'device-xyz',
      );

      await session.login(email: 'a@b.co', password: 'secret');

      expect(requests.first.header('x-device-id'), 'device-xyz');
    });
  });

  group('me', () {
    test('reloads the user from the backend', () async {
      final client = mockRawLibClient(authHandler());
      final session = client.createSession<AuthUser>(
        store: store,
        decodeUser: AuthUser.fromJson,
      );
      await session.login(email: 'a@b.co', password: 'secret');

      final user = await session.me();

      expect(user?.id, 'user-1');
      expect(session.state.user?.id, 'user-1');
    });
  });

  group('adopt', () {
    test('stores a session obtained elsewhere', () async {
      final session = SessionManager<AuthUser>(store: store);

      await session.adopt(
        const AuthResponse<AuthUser>(
          user: AuthUser(id: 'user-9'),
          tokens: AuthTokens(accessToken: 'a', refreshToken: 'r'),
        ),
      );

      expect(session.isAuthenticated, isTrue);
      expect(store.values['raw_lib.access_token'], 'a');
    });
  });
}
