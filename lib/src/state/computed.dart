import 'dart:async';

import 'package:meta/meta.dart';

import 'errors.dart';
import 'readable.dart';
import 'tracker.dart';
import 'transaction.dart';

/// A lazily computed, cached value derived from other [Readable] values.
///
/// ```dart
/// final count = RawValue(2);
/// final doubled = RawComputed(() => count.value * 2);
/// ```
///
/// The computation is lazy: it only runs when [value] is read and at least one
/// source changed. Sources are re-tracked on every recomputation, so
/// conditional dependencies are handled correctly.
class RawComputed<T> extends RawNotifier<T> {
  /// Creates a computed value.
  RawComputed(
    T Function() compute, {
    this.debugName,
    bool Function(T a, T b)? equals,
    bool distinct = true,
  })  : _compute = compute,
        _equals = equals ?? _defaultEquals,
        _distinct = distinct {
    _tracker = RawTracker(onChanged: _onDependencyChanged);
  }

  final T Function() _compute;
  final bool Function(T a, T b) _equals;
  final bool _distinct;

  /// Optional name used by logging and debug tools.
  final String? debugName;

  late RawTracker _tracker;
  T? _value;
  bool _hasValue = false;
  bool _dirty = true;
  bool _scheduled = false;
  bool _disposed = false;

  @override
  T get value {
    trackRawDependency(this);
    if (!_hasValue || _dirty) _recompute();
    return _value as T;
  }

  @override
  @protected
  T get current {
    if (!_hasValue || _dirty) _recompute();
    return _value as T;
  }

  @override
  void onListenerAdded() {
    _dirty = true;
  }

  @override
  void onListenerRemoved() {
    _tracker.reset();
    _dirty = true;
  }

  void _recompute() {
    if (_disposed) {
      throw const RawStateException('Cannot read a disposed RawComputed');
    }

    final previousContext = setRawTrackingContext(_tracker);
    _tracker.begin();
    try {
      final wasInitialized = _hasValue;
      final next = _compute();
      final changed = wasInitialized && !_equals(_value as T, next);
      _value = next;
      _hasValue = true;
      _dirty = false;

      if (wasInitialized && (changed || !_distinct)) {
        RawTransaction.schedule(this, () => notifyListeners(_value as T));
      }
    } finally {
      setRawTrackingContext(previousContext);
      _tracker.commit();
    }
  }

  void _onDependencyChanged() {
    if (_disposed) return;
    _dirty = true;
    if (!hasListeners || _scheduled) return;

    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_disposed || !_dirty) return;
      _recompute();
    });
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _tracker.dispose();
    super.dispose();
  }

  @override
  String toString() => 'RawComputed(${debugName ?? 'computed'})';
}

bool _defaultEquals<T>(T a, T b) => a == b;
