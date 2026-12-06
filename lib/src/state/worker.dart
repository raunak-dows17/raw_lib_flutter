import 'dart:async';

import 'readable.dart';

/// A source subscription with optional debouncing or throttling.
///
/// Workers are usually created through a store so they are cancelled
/// automatically when the store is disposed.
class RawWorker {
  RawWorker._(this._cancel);

  final void Function() _cancel;

  /// Stops the worker.
  void cancel() => _cancel();

  /// Runs [action] on every change.
  static RawWorker ever<T>(Readable<T> source, void Function(T value) action) {
    final subscription = source.listen(action);
    return RawWorker._(subscription.cancel);
  }

  /// Runs [action] on the first change, then stops.
  static RawWorker once<T>(
    Readable<T> source,
    void Function(T value) action,
  ) {
    RawSubscription? subscription;
    var fired = false;
    subscription = source.listen((value) {
      if (fired) return;
      fired = true;
      action(value);
      subscription?.cancel();
    });
    return RawWorker._(() => subscription?.cancel());
  }

  /// Runs [action] after the source has been quiet for [duration].
  static RawWorker debounce<T>(
    Readable<T> source,
    void Function(T value) action, {
    required Duration duration,
  }) {
    Timer? timer;
    final subscription = source.listen((value) {
      timer?.cancel();
      timer = Timer(duration, () => action(value));
    });
    return RawWorker._(() {
      timer?.cancel();
      subscription.cancel();
    });
  }

  /// Runs [action] at most once per [duration] with the latest value.
  static RawWorker interval<T>(
    Readable<T> source,
    void Function(T value) action, {
    required Duration duration,
  }) {
    Timer? timer;
    T? latest;
    var hasLatest = false;

    final subscription = source.listen((value) {
      latest = value;
      hasLatest = true;
      if (timer != null) return;
      timer = Timer(duration, () {
        timer = null;
        if (!hasLatest) return;
        final pending = latest as T;
        hasLatest = false;
        action(pending);
      });
    });

    return RawWorker._(() {
      timer?.cancel();
      subscription.cancel();
    });
  }
}
