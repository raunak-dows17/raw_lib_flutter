import 'dart:async';

import 'disposable.dart';
import 'readable.dart';
import 'tracker.dart';

/// A reactive side effect that re-runs when any value it reads changes.
///
/// ```dart
/// final effect = RawEffect(() {
///   final query = search.value;
///   if (query.isNotEmpty) scheduleSearch(query);
/// });
/// ```
///
/// Re-runs are coalesced into a microtask, so several synchronous writes only
/// produce one effect run. Call [dispose] when the owner is disposed.
class RawEffect implements RawDisposable {
  /// Creates an effect, optionally running it immediately.
  RawEffect(this._effect, {bool runImmediately = true}) {
    _tracker = RawTracker(onChanged: _schedule);
    if (runImmediately) run();
  }

  final void Function() _effect;
  late final RawTracker _tracker;

  bool _scheduled = false;
  bool _disposed = false;

  /// Runs the effect immediately and re-collects dependencies.
  void run() {
    if (_disposed) return;
    final previousContext = setRawTrackingContext(_tracker);
    _tracker.begin();
    try {
      _effect();
    } finally {
      setRawTrackingContext(previousContext);
      _tracker.commit();
    }
  }

  void _schedule() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!_disposed) run();
    });
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _tracker.dispose();
  }
}
