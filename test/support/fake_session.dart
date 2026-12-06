import 'package:raw_lib/raw_lib.dart';

/// A minimal [SessionProvider] for transport tests.
class FakeSession implements SessionProvider {
  /// Creates a fake session.
  FakeSession(
      {this.token, this.refreshResult = false, this.deviceId = 'device-1'});

  /// The token handed to the transport.
  String? token;

  /// What [refresh] returns.
  bool refreshResult;

  /// The device id handed to the transport.
  String? deviceId;

  /// How many times [refresh] was called.
  int refreshCalls = 0;

  /// How many times [accessToken] was called.
  int accessTokenCalls = 0;

  @override
  Future<String?> accessToken() async {
    accessTokenCalls++;
    return token;
  }

  @override
  Future<bool> refresh() async {
    refreshCalls++;
    if (refreshResult) token = 'refreshed-token';
    return refreshResult;
  }

  @override
  Future<String?> ensureDeviceId() async => deviceId;
}

/// A retry policy that never waits, for fast tests.
const RetryPolicy instantRetry = RetryPolicy(
  maxAttempts: 3,
  initialDelay: Duration.zero,
  maxDelay: Duration.zero,
  respectRetryAfter: false,
);
