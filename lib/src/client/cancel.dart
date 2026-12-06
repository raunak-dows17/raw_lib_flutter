import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

/// Cancels in-flight requests.
///
/// A thin wrapper over Dio's token so application code never imports Dio:
///
/// ```dart
/// final token = RawLibCancelToken();
/// final future = client.rawly.query(intents, cancelToken: token);
/// token.cancel('user navigated away');
/// ```
class RawLibCancelToken {
  /// Creates a cancel token.
  RawLibCancelToken();

  final CancelToken _token = CancelToken();

  /// True once [cancel] has been called.
  bool get isCancelled => _token.isCancelled;

  /// Cancels every request using this token.
  void cancel([Object? reason]) {
    if (_token.isCancelled) return;
    _token.cancel(reason);
  }

  /// The underlying Dio token.
  @internal
  CancelToken get dioToken => _token;
}
