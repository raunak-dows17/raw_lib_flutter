import 'readable.dart';

/// Collects the dependencies read by a computation and subscribes to them.
///
/// A tracker is used by [RawBuilder], [RawComputed], and [RawEffect]. Each run
/// starts with [begin], reads values while the tracker is installed, then calls
/// [commit] to swap subscriptions for exactly the values that were read. This
/// is what makes conditional reads safe: a branch that stops reading a value
/// also stops listening to it.
class RawTracker implements RawTrackingContext {
  /// Creates a tracker that calls [onChanged] when a dependency changes.
  RawTracker({required this.onChanged});

  /// Called after a dependency changes.
  final void Function() onChanged;

  final Set<Readable<Object?>> _dependencies = <Readable<Object?>>{};
  final Map<Readable<Object?>, RawSubscription> _subscriptions =
      <Readable<Object?>, RawSubscription>{};

  bool _collecting = false;
  bool _disposed = false;

  /// Starts a new dependency collection pass.
  void begin() {
    if (_disposed) return;
    _dependencies.clear();
    _collecting = true;
  }

  /// Stops collecting and subscribes to the dependencies read since [begin].
  void commit() {
    if (_disposed) return;
    _collecting = false;

    for (final dependency in _subscriptions.keys.toList()) {
      if (!_dependencies.contains(dependency)) {
        _subscriptions.remove(dependency)?.cancel();
      }
    }

    for (final dependency in _dependencies) {
      _subscriptions.putIfAbsent(
        dependency,
        () => dependency.listen((_) => _schedule()),
      );
    }
  }

  @override
  void track(Readable<Object?> readable) {
    if (_collecting && !_disposed) {
      _dependencies.add(readable);
    }
  }

  /// Drops every subscription but keeps the tracker usable.
  void reset() {
    if (_disposed) return;
    _collecting = false;
    _dependencies.clear();
    for (final subscription in _subscriptions.values) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }

  /// Releases every subscription.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    reset();
  }

  void _schedule() {
    if (_disposed) return;
    onChanged();
  }
}
