import 'package:dio/dio.dart';

import '../auth/auth_api.dart';
import '../auth/session_manager.dart';
import '../auth/session_provider.dart';
import '../auth/token_store.dart';
import '../models/json.dart';
import '../pagination/paginator.dart';
import 'config.dart';
import 'http.dart';
import 'rawly_client.dart';
import 'rest_client.dart';
import 'upload_client.dart';

/// The entry point of the package.
///
/// One client exposes every transport:
///
/// ```dart
/// final client = RawLibClient(
///   baseUrl: 'https://api.example.com',
///   session: session,
/// );
///
/// await client.rawly.query(intents);        // raw_lib Node (Rawly)
/// await client.rest.getJson('/api/health'); // any REST backend
/// await client.files.uploadJson(...);       // multipart upload
/// ```
///
/// Pass `rawlyPath: null` for backends that have no Rawly endpoint; `rawly`
/// then throws a clear [StateError] instead of silently calling the wrong URL.
class RawLibClient {
  /// Creates a client.
  RawLibClient({
    required String baseUrl,
    String? rawlyPath = '/api/rawly',
    RawLibClientConfig config = const RawLibClientConfig(),
    Dio? dio,
    SessionProvider? session,
    String? deviceId,
  }) : http = RawLibHttp(
          baseUrl: baseUrl,
          dio: dio,
          config: config,
          session: session,
          deviceId: deviceId,
        ) {
    final path = rawlyPath;
    _rawly = path == null || path.isEmpty
        ? null
        : RawlyClient(http: http, path: path);
  }

  /// The shared transport.
  final RawLibHttp http;

  /// The REST client.
  late final RestClient rest = RestClient(http: http);

  /// The upload client.
  late final UploadClient files = UploadClient(http: http);

  RawlyClient? _rawly;

  /// The Rawly client.
  ///
  /// Throws a [StateError] when the client was created with `rawlyPath: null`.
  RawlyClient get rawly {
    final client = _rawly;
    if (client == null) {
      throw StateError(
        'This RawLibClient was created with rawlyPath: null. '
        'Use client.rest for plain REST backends, or pass a rawlyPath.',
      );
    }
    return client;
  }

  /// True when a Rawly endpoint is configured.
  bool get hasRawly => _rawly != null;

  /// The attached session, when there is one.
  SessionProvider? get session => http.session;

  /// Attaches (or detaches, with `null`) the session used for auth headers and
  /// automatic refresh.
  void attachSession(SessionProvider? session) => http.attachSession(session);

  /// Builds a [SessionManager] backed by a configurable REST auth API and
  /// attaches it to this client.
  ///
  /// ```dart
  /// final session = client.createSession<AuthUser>(
  ///   store: MySecureTokenStore(),
  ///   decodeUser: AuthUser.fromJson,
  /// );
  /// await session.restore();
  /// ```
  SessionManager<TUser> createSession<TUser>({
    required TokenStore store,
    required TUser Function(Json json) decodeUser,
    AuthPaths paths = const AuthPaths(),
    String namespace = 'raw_lib',
    String? deviceId,
    String Function()? deviceIdFactory,
  }) {
    final session = SessionManager<TUser>(
      store: store,
      auth: RestAuthApi<TUser>(
        http: http,
        decodeUser: decodeUser,
        paths: paths,
      ),
      namespace: namespace,
      decodeUser: decodeUser,
      deviceId: deviceId,
      deviceIdFactory: deviceIdFactory,
    );
    http.attachSession(session);
    return session;
  }

  /// The device id sent with requests, when known.
  String? get deviceId => http.deviceId;

  /// Adds a raw Dio interceptor.
  void addInterceptor(Interceptor interceptor) =>
      http.addInterceptor(interceptor);

  /// Creates a paginator bound to this client.
  Paginator<T> paginator<T>({
    required PageFetcher<T> fetch,
    int firstPage = 1,
    bool initialHasMore = true,
  }) {
    return Paginator<T>(
      fetch: fetch,
      firstPage: firstPage,
      initialHasMore: initialHasMore,
    );
  }

  /// Releases the underlying HTTP client.
  Future<void> close() => http.close();
}
