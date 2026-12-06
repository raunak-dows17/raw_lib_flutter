import 'disposable.dart';
import 'readable.dart';

/// Records every value emitted by a [Readable], for tests and debugging.
///
/// ```dart
/// final recorder = store.count.record();
/// store.increment();
/// expect(recorder.values, [0, 1]);
/// recorder.dispose();
/// ```
class RawRecorder<T> implements RawDisposable {
  /// Starts recording [source].
  RawRecorder(
    Readable<T> source, {
    bool fireImmediately = false,
    int? limit,
  }) : _limit = limit {
    _subscription = source.listen(
      _record,
      fireImmediately: fireImmediately,
    );
  }

  final int? _limit;
  final List<T> _values = <T>[];
  RawSubscription? _subscription;

  /// Everything recorded so far, oldest first.
  List<T> get values => List<T>.unmodifiable(_values);

  /// The last recorded value, or `null`.
  T? get last => _values.isEmpty ? null : _values.last;

  /// Clears the recorded values without stopping the subscription.
  void clear() => _values.clear();

  void _record(T value) {
    _values.add(value);
    final limit = _limit;
    if (limit != null && _values.length > limit) {
      _values.removeRange(0, _values.length - limit);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}

/// Convenience method for [RawRecorder].
extension RawReadableRecorder<T> on Readable<T> {
  /// Records every value from this [Readable].
  RawRecorder<T> record({bool fireImmediately = false, int? limit}) {
    return RawRecorder<T>(
      this,
      fireImmediately: fireImmediately,
      limit: limit,
    );
  }
}
