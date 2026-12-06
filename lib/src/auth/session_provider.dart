/// What the HTTP layer needs from a session.
///
/// `SessionManager` implements this, but any object can be used instead — handy
/// when an app already owns its auth state and only wants `raw_lib`'s transport.
abstract class SessionProvider {
  /// Allows subclasses to be const.
  const SessionProvider();

  /// The current access token, or `null` when signed out.
  Future<String?> accessToken();

  /// Attempts to mint a new access token.
  ///
  /// Implementations must be safe to call concurrently (single-flight) and
  /// return `false` when no new token could be obtained.
  Future<bool> refresh();

  /// The device id used for session fingerprinting, creating and persisting one
  /// when necessary.
  Future<String?> ensureDeviceId();
}
