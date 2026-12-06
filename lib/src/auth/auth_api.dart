import '../client/http.dart';
import '../client/request.dart';
import '../models/auth.dart';
import '../models/error.dart';
import '../models/json.dart';

/// The auth endpoints a [SessionManager] drives.
///
/// Implement this to support any backend (OAuth, custom token exchange, a
/// hosted auth provider). [RestAuthApi] is the configurable REST default.
abstract class AuthApi<TUser> {
  /// Allows subclasses to be const.
  const AuthApi();

  /// Signs in with an email and password.
  Future<AuthResponse<TUser>> login({
    required String email,
    required String password,
    Json extra = const <String, dynamic>{},
  });

  /// Creates an account and signs in.
  Future<AuthResponse<TUser>> register({
    required String email,
    required String password,
    String? username,
    String? displayName,
    Json extra = const <String, dynamic>{},
  });

  /// Exchanges a refresh token for a new token pair.
  Future<AuthResponse<TUser>> refresh(String refreshToken);

  /// Revokes a refresh token. Must not throw when the token is already gone.
  Future<void> logout(String refreshToken);

  /// Loads the current user.
  Future<TUser> me();
}

/// Paths of the auth endpoints, relative to the base URL.
class AuthPaths {
  /// Creates a path set.
  const AuthPaths({
    this.login = '/api/auth/login',
    this.register = '/api/auth/register',
    this.refresh = '/api/auth/refresh',
    this.logout = '/api/auth/logout',
    this.me = '/api/auth/me',
  });

  /// `POST` path that returns tokens for email + password.
  final String login;

  /// `POST` path that creates an account and returns tokens.
  final String register;

  /// `POST` path that exchanges a refresh token.
  final String refresh;

  /// `POST` path that revokes a refresh token.
  final String logout;

  /// `GET` path that returns the signed-in user.
  final String me;
}

/// Configurable REST implementation of [AuthApi].
///
/// The defaults match the shape a `raw_lib`-backed Node API returns
/// (`{ user, accessToken, refreshToken }`), and every path and body encoder can
/// be replaced for other backends.
class RestAuthApi<TUser> extends AuthApi<TUser> {
  /// Creates a REST auth API.
  RestAuthApi({
    required RawLibHttp http,
    required TUser Function(Json json) decodeUser,
    this.paths = const AuthPaths(),
    this.extraHeaders = const <String, String>{},
    this.loginEncoder,
    this.registerEncoder,
    this.refreshEncoder,
    this.logoutEncoder,
    this.meDecoder,
  })  : _http = http,
        _decodeUser = decodeUser;

  final RawLibHttp _http;
  final TUser Function(Json json) _decodeUser;

  /// Endpoint paths.
  final AuthPaths paths;

  /// Headers added to every auth request.
  final Map<String, String> extraHeaders;

  /// Builds the login body. Defaults to `{ email, password, ...extra }`.
  final Json Function({
    required String email,
    required String password,
    Json extra,
  })? loginEncoder;

  /// Builds the register body.
  final Json Function({
    required String email,
    required String password,
    String? username,
    String? displayName,
    Json extra,
  })? registerEncoder;

  /// Builds the refresh body. Defaults to `{ refreshToken }`.
  final Json Function(String refreshToken)? refreshEncoder;

  /// Builds the logout body. Defaults to `{ refreshToken }`.
  final Json Function(String refreshToken)? logoutEncoder;

  /// Decodes the `me` response. Defaults to decoding `body.user`.
  final TUser Function(Json json)? meDecoder;

  @override
  Future<AuthResponse<TUser>> login({
    required String email,
    required String password,
    Json extra = const <String, dynamic>{},
  }) async {
    final encoder = loginEncoder;
    final body =
        encoder?.call(email: email, password: password, extra: extra) ??
            <String, dynamic>{'email': email, 'password': password, ...extra};

    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: paths.login,
        body: body,
        headers: extraHeaders,
        skipAuth: true,
      ),
    );
    return _decodeAuth(response);
  }

  @override
  Future<AuthResponse<TUser>> register({
    required String email,
    required String password,
    String? username,
    String? displayName,
    Json extra = const <String, dynamic>{},
  }) async {
    final encoder = registerEncoder;
    final body = encoder?.call(
          email: email,
          password: password,
          username: username,
          displayName: displayName,
          extra: extra,
        ) ??
        <String, dynamic>{
          'email': email,
          'password': password,
          if (username != null) 'username': username,
          if (displayName != null) 'displayName': displayName,
          ...extra,
        };

    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: paths.register,
        body: body,
        headers: extraHeaders,
        skipAuth: true,
      ),
    );
    return _decodeAuth(response);
  }

  @override
  Future<AuthResponse<TUser>> refresh(String refreshToken) async {
    final encoder = refreshEncoder;
    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: paths.refresh,
        body: encoder?.call(refreshToken) ??
            <String, dynamic>{'refreshToken': refreshToken},
        headers: extraHeaders,
        skipAuth: true,
      ),
    );
    return _decodeAuth(response);
  }

  @override
  Future<void> logout(String refreshToken) async {
    final encoder = logoutEncoder;
    await _http.send(
      RawLibRequest(
        method: HttpMethod.post,
        path: paths.logout,
        body: encoder?.call(refreshToken) ??
            <String, dynamic>{'refreshToken': refreshToken},
        headers: extraHeaders,
        skipAuth: true,
      ),
    );
  }

  @override
  Future<TUser> me() async {
    final response = await _http.send(
      RawLibRequest(
        method: HttpMethod.get,
        path: paths.me,
        headers: extraHeaders,
      ),
    );

    final json = response.json;
    final decoder = meDecoder;
    if (decoder != null) return decoder(json);
    return _decodeUser(asJson(json['user']) ?? json);
  }

  AuthResponse<TUser> _decodeAuth(RawLibResponse response) {
    final json = response.json;
    final tokens = AuthTokens.fromJson(json);
    if (tokens.accessToken.isEmpty) {
      throw RawLibException.badResponse(
        'Auth response did not include an access token',
        statusCode: response.statusCode,
        details: response.data,
      );
    }

    return AuthResponse<TUser>(
      user: _decodeUser(asJson(json['user']) ?? json),
      tokens: tokens,
      raw: json,
    );
  }
}
