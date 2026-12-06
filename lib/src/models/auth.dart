import 'json.dart';

/// Access and refresh tokens returned by an auth endpoint.
class AuthTokens {
  /// Creates a token pair.
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    this.accessExpiresAt,
  });

  /// Reads tokens from a JSON body.
  ///
  /// Accepts both camelCase and snake_case keys so non-`raw_lib` backends work
  /// without a custom mapper.
  factory AuthTokens.fromJson(Json json) {
    return AuthTokens(
      accessToken:
          (json['accessToken'] ?? json['access_token'] ?? json['token'] ?? '')
              .toString(),
      refreshToken:
          (json['refreshToken'] ?? json['refresh_token'] ?? '').toString(),
      accessExpiresAt: _parseDate(
        json['accessExpiresAt'] ??
            json['access_expires_at'] ??
            json['expiresAt'],
      ),
    );
  }

  /// Short-lived token sent as `Authorization: Bearer …`.
  final String accessToken;

  /// Long-lived token used to mint a new access token.
  final String refreshToken;

  /// When [accessToken] expires, when the backend reports it.
  final DateTime? accessExpiresAt;

  /// True when [accessExpiresAt] is in the past.
  bool get isExpired {
    final expiresAt = accessExpiresAt;
    if (expiresAt == null) return false;
    return DateTime.now().toUtc().isAfter(expiresAt.toUtc());
  }

  /// True when both tokens are present.
  bool get isComplete => accessToken.isNotEmpty && refreshToken.isNotEmpty;

  /// Serializes these tokens.
  Json toJson() => <String, dynamic>{
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        if (accessExpiresAt != null)
          'accessExpiresAt': accessExpiresAt!.toUtc().toIso8601String(),
      };

  static DateTime? _parseDate(Object? value) {
    if (value is DateTime) return value;
    if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (value * 1000).round(),
        isUtc: true,
      );
    }
    return null;
  }

  @override
  String toString() => 'AuthTokens(accessToken: ${_mask(accessToken)})';

  static String _mask(String value) {
    if (value.length <= 8) return '***';
    return '${value.substring(0, 4)}…${value.substring(value.length - 4)}';
  }
}

/// A signed-in user plus the tokens that prove it.
class AuthResponse<TUser> {
  /// Creates an auth response.
  const AuthResponse({
    required this.user,
    required this.tokens,
    this.raw = const <String, dynamic>{},
  });

  /// The signed-in user, decoded with the app's own model.
  final TUser user;

  /// The token pair.
  final AuthTokens tokens;

  /// The untouched response body, for fields the models do not expose.
  final Json raw;

  /// Shorthand for `tokens.accessToken`.
  String get accessToken => tokens.accessToken;

  /// Shorthand for `tokens.refreshToken`.
  String get refreshToken => tokens.refreshToken;

  @override
  String toString() => 'AuthResponse(tokens: $tokens)';
}

/// A best-effort user model for backends whose user shape is app-specific.
///
/// Apps that have their own `User` class should decode into that instead; this
/// exists so `raw_lib` works out of the box against any auth endpoint.
class AuthUser {
  /// Creates a user.
  const AuthUser({
    this.id,
    this.email,
    this.username,
    this.displayName,
    this.raw = const <String, dynamic>{},
  });

  /// Reads the common user fields from a JSON body.
  factory AuthUser.fromJson(Json json) {
    return AuthUser(
      id: json['id']?.toString(),
      email: json['email']?.toString(),
      username: json['username']?.toString(),
      displayName: (json['displayName'] ?? json['display_name'] ?? json['name'])
          ?.toString(),
      raw: json,
    );
  }

  /// User id, when present.
  final String? id;

  /// Email, when present.
  final String? email;

  /// Username, when present.
  final String? username;

  /// Display name, when present.
  final String? displayName;

  /// The untouched user body.
  final Json raw;

  /// Serializes this user, preferring [raw] so nothing is lost.
  Json toJson() {
    if (raw.isNotEmpty) return raw;
    return <String, dynamic>{
      if (id != null) 'id': id,
      if (email != null) 'email': email,
      if (username != null) 'username': username,
      if (displayName != null) 'displayName': displayName,
    };
  }

  @override
  String toString() => 'AuthUser(id: $id, username: $username)';
}
