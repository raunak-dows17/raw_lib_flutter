import 'dart:async';
import 'dart:convert';

import '../models/auth.dart';
import '../models/error.dart';
import '../models/json.dart';
import '../utils/uuid.dart';
import 'auth_api.dart';
import 'session_provider.dart';
import 'token_store.dart';

/// Where the session currently stands.
enum SessionStatus {
  /// Nothing has been restored or attempted yet.
  unknown,

  /// No valid session.
  signedOut,

  /// A session exists and its access token is usable.
  authenticated,

  /// A refresh is in flight; the previous tokens are still stored.
  refreshing,
}

/// Immutable session state, safe to render from.
class SessionState<TUser> {
  /// Creates a session state.
  const SessionState({
    this.status = SessionStatus.unknown,
    this.user,
    this.accessToken,
    this.refreshToken,
  });

  /// Current status.
  final SessionStatus status;

  /// The signed-in user, when known.
  final TUser? user;

  /// Current access token.
  final String? accessToken;

  /// Current refresh token.
  final String? refreshToken;

  /// True when a usable access token exists.
  bool get isAuthenticated =>
      status == SessionStatus.authenticated &&
      (accessToken?.isNotEmpty ?? false);

  /// True when the client is definitely signed out.
  bool get isSignedOut => status == SessionStatus.signedOut;

  /// True while tokens are being refreshed.
  bool get isRefreshing => status == SessionStatus.refreshing;

  /// Returns a copy with the given fields replaced.
  SessionState<TUser> copyWith({
    SessionStatus? status,
    TUser? user,
    String? accessToken,
    String? refreshToken,
  }) {
    return SessionState<TUser>(
      status: status ?? this.status,
      user: user ?? this.user,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
    );
  }

  @override
  String toString() => 'SessionState(${status.name})';
}

/// Owns the session: tokens, persistence, refresh, and auth state.
///
/// `RawLibHttp` talks to it through [SessionProvider], so every client built on
/// `raw_lib` gets bearer headers and single-flight refresh for free.
class SessionManager<TUser> extends SessionProvider {
  /// Creates a session manager.
  SessionManager({
    required TokenStore store,
    AuthApi<TUser>? auth,
    this.namespace = 'raw_lib',
    this.decodeUser,
    this.encodeUser,
    String? deviceId,
    String Function()? deviceIdFactory,
  })  : _store = store,
        _auth = auth,
        _deviceId = deviceId,
        _deviceIdFactory = deviceIdFactory;

  final TokenStore _store;
  final AuthApi<TUser>? _auth;
  final String Function()? _deviceIdFactory;

  /// Prefix for every key written to the [TokenStore].
  final String namespace;

  /// Decodes a persisted user. Required to restore a user across restarts.
  final TUser Function(Json json)? decodeUser;

  /// Encodes a user for persistence.
  final Json Function(TUser user)? encodeUser;

  final StreamController<SessionState<TUser>> _controller =
      StreamController<SessionState<TUser>>.broadcast();

  SessionState<TUser> _state = SessionState<TUser>();
  Future<bool>? _refreshing;
  String? _deviceId;
  bool _disposed = false;

  /// Current state.
  SessionState<TUser> get state => _state;

  /// Every state change, as a broadcast stream.
  Stream<SessionState<TUser>> get states => _controller.stream;

  /// The auth API, when one was provided.
  AuthApi<TUser>? get auth => _auth;

  /// The device id used for session fingerprinting, once known.
  String? get deviceId => _deviceId;

  /// True when a refresh could be attempted.
  bool get canRefresh =>
      _auth != null && (_state.refreshToken?.isNotEmpty ?? false);

  /// True when a usable access token exists.
  bool get isAuthenticated => _state.isAuthenticated;

  String get _accessKey => '$namespace.access_token';
  String get _refreshKey => '$namespace.refresh_token';
  String get _userKey => '$namespace.user';
  String get _deviceKey => '$namespace.device_id';

  /// Loads tokens (and the user, when it can be decoded) from storage.
  ///
  /// Call this once at startup before rendering auth-gated UI.
  Future<void> restore() async {
    final access = await _store.read(_accessKey);
    final refresh = await _store.read(_refreshKey);
    final user = _decodeStoredUser(await _store.read(_userKey));
    await ensureDeviceId();

    if (access == null || access.isEmpty) {
      _emit(SessionState<TUser>(status: SessionStatus.signedOut));
      return;
    }

    _emit(
      SessionState<TUser>(
        status: SessionStatus.authenticated,
        user: user,
        accessToken: access,
        refreshToken: refresh,
      ),
    );
  }

  /// Signs in and persists the resulting session.
  Future<AuthResponse<TUser>> login({
    required String email,
    required String password,
    Json extra = const <String, dynamic>{},
  }) async {
    final api = _requireAuth();
    final response = await api.login(
      email: email,
      password: password,
      extra: extra,
    );
    await adopt(response);
    return response;
  }

  /// Registers and persists the resulting session.
  Future<AuthResponse<TUser>> register({
    required String email,
    required String password,
    String? username,
    String? displayName,
    Json extra = const <String, dynamic>{},
  }) async {
    final api = _requireAuth();
    final response = await api.register(
      email: email,
      password: password,
      username: username,
      displayName: displayName,
      extra: extra,
    );
    await adopt(response);
    return response;
  }

  /// Stores a session obtained elsewhere (for example from a custom login
  /// screen that called the backend directly).
  Future<void> adopt(AuthResponse<TUser> response) async {
    await _store.write(_accessKey, response.tokens.accessToken);
    await _store.write(_refreshKey, response.tokens.refreshToken);

    final encoded = _encodeUser(response.user);
    if (encoded.isNotEmpty) await _store.write(_userKey, jsonEncode(encoded));

    _emit(
      SessionState<TUser>(
        status: SessionStatus.authenticated,
        user: response.user,
        accessToken: response.tokens.accessToken,
        refreshToken: response.tokens.refreshToken,
      ),
    );
  }

  /// Refreshes the access token, coalescing concurrent callers.
  ///
  /// Returns `false` when no refresh was possible or the backend rejected it.
  /// A rejected refresh token signs the session out; a network failure keeps the
  /// stored session so the next call can try again.
  @override
  Future<bool> refresh() {
    final pending = _refreshing;
    if (pending != null) return pending;

    final future = _doRefresh();
    _refreshing = future;
    unawaited(
      future.then<void>(
        (_) => _clearRefreshing(future),
        onError: (Object _, StackTrace __) => _clearRefreshing(future),
      ),
    );
    return future;
  }

  /// Reloads the user from the backend and stores it.
  Future<TUser?> me() async {
    final api = _auth;
    if (api == null) return _state.user;

    final user = await api.me();
    _emit(_state.copyWith(user: user));
    final encoded = _encodeUser(user);
    if (encoded.isNotEmpty) await _store.write(_userKey, jsonEncode(encoded));
    return user;
  }

  /// Revokes the refresh token (best effort) and clears local state.
  Future<void> logout({bool revoke = true}) async {
    final token = _state.refreshToken ?? await _store.read(_refreshKey);
    final api = _auth;

    if (revoke && api != null && token != null && token.isNotEmpty) {
      try {
        await api.logout(token);
      } catch (_) {
        // Signing out locally must always succeed.
      }
    }

    await clear();
  }

  /// Clears every stored value and emits [SessionStatus.signedOut].
  Future<void> clear() async {
    await _store.delete(_accessKey);
    await _store.delete(_refreshKey);
    await _store.delete(_userKey);
    _emit(SessionState<TUser>(status: SessionStatus.signedOut));
  }

  /// The current access token, reading storage when state is empty.
  @override
  Future<String?> accessToken() async {
    final current = _state.accessToken;
    if (current != null && current.isNotEmpty) return current;
    final stored = await _store.read(_accessKey);
    return stored != null && stored.isNotEmpty ? stored : null;
  }

  /// The current refresh token, reading storage when state is empty.
  Future<String?> refreshToken() async {
    final current = _state.refreshToken;
    if (current != null && current.isNotEmpty) return current;
    final stored = await _store.read(_refreshKey);
    return stored != null && stored.isNotEmpty ? stored : null;
  }

  /// Returns the device id, creating and persisting one on first use.
  @override
  Future<String?> ensureDeviceId() async {
    final current = _deviceId;
    if (current != null && current.isNotEmpty) return current;

    final stored = await _store.read(_deviceKey);
    if (stored != null && stored.isNotEmpty) {
      _deviceId = stored;
      return stored;
    }

    final factory = _deviceIdFactory ?? generateUuidV4;
    final generated = factory();
    _deviceId = generated;
    await _store.write(_deviceKey, generated);
    return generated;
  }

  /// Closes the state stream. Call from `dispose()`.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _controller.close();
  }

  Future<bool> _doRefresh() async {
    final api = _auth;
    final token = await refreshToken();
    if (api == null || token == null) return false;

    final previous = _state.status;
    _emit(_state.copyWith(status: SessionStatus.refreshing));

    try {
      final response = await api.refresh(token);
      await adopt(response);
      return true;
    } on RawLibException catch (error) {
      if (error.isUnauthorized || error.isForbidden) {
        await clear();
      } else {
        _emit(_state.copyWith(status: previous));
      }
      return false;
    } catch (_) {
      _emit(_state.copyWith(status: previous));
      return false;
    }
  }

  AuthApi<TUser> _requireAuth() {
    final api = _auth;
    if (api == null) {
      throw RawLibException.validation(
        'SessionManager was created without an AuthApi, so it cannot sign in.',
      );
    }
    return api;
  }

  void _clearRefreshing(Future<bool> future) {
    if (identical(_refreshing, future)) _refreshing = null;
  }

  Json _encodeUser(TUser user) {
    final encoder = encodeUser;
    if (encoder != null) return encoder(user);
    if (user is AuthUser) return user.toJson();
    return const <String, dynamic>{};
  }

  TUser? _decodeStoredUser(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = asJson(jsonDecode(raw));
      if (json == null) return null;

      final decoder = decodeUser;
      if (decoder != null) return decoder(json);
      if (TUser == AuthUser) return AuthUser.fromJson(json) as TUser;
    } catch (_) {
      // A corrupt stored user must never block restoring the session.
    }
    return null;
  }

  void _emit(SessionState<TUser> next) {
    _state = next;
    if (_disposed || _controller.isClosed) return;
    _controller.add(next);
  }
}
