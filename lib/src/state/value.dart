import 'package:meta/meta.dart';

import 'computed.dart';
import 'readable.dart';
import 'transaction.dart';

bool _defaultEquals<T>(T a, T b) => a == b;

/// A writable reactive value.
///
/// ```dart
/// final count = RawValue(0);
/// count.value = 1;
/// count.update((value) => value + 1);
/// ```
///
/// By default a write only notifies when the new value is different. Pass
/// `distinct: false` when every write matters, even if the value is equal.
class RawValue<T> extends RawNotifier<T> {
  /// Creates a reactive value.
  RawValue(
    T initial, {
    this.debugName,
    this.sensitive = false,
    bool Function(T a, T b)? equals,
    bool distinct = true,
  })  : _value = initial,
        _equals = equals ?? _defaultEquals<T>,
        _distinct = distinct;

  T _value;
  final bool Function(T a, T b) _equals;
  final bool _distinct;

  /// Optional name used by logging and debug tools.
  final String? debugName;

  /// When true, logging observers should redact this value.
  final bool sensitive;

  @override
  T get value {
    trackRawDependency(this);
    return _value;
  }

  @override
  @protected
  T get current => _value;

  set value(T next) {
    if (_distinct && _equals(_value, next)) return;
    _value = next;
    RawTransaction.schedule(this, () => notifyListeners(_value));
  }

  /// Replaces the value with the result of [update].
  void update(T Function(T current) update) {
    value = update(_value);
  }

  /// Alias of the [value] setter.
  void set(T next) {
    value = next;
  }

  /// Creates a computed projection of this value.
  RawComputed<R> select<R>(
    R Function(T value) selector, {
    bool Function(R a, R b)? equals,
    String? debugName,
  }) {
    return RawComputed<R>(
      () => selector(value),
      equals: equals,
      debugName: debugName,
    );
  }

  @override
  String toString() => 'RawValue(${debugName ?? 'value'}: $_value)';
}

/// `0.obs` creates a reactive integer.
extension RawIntObservable on int {
  /// A reactive integer initialised with this value.
  RawValue<int> get obs => RawValue<int>(this);
}

/// `0.0.obs` creates a reactive double.
extension RawDoubleObservable on double {
  /// A reactive double initialised with this value.
  RawValue<double> get obs => RawValue<double>(this);
}

/// `'text'.obs` creates a reactive string.
extension RawStringObservable on String {
  /// A reactive string initialised with this value.
  RawValue<String> get obs => RawValue<String>(this);
}

/// `true.obs` creates a reactive boolean.
extension RawBoolObservable on bool {
  /// A reactive boolean initialised with this value.
  RawValue<bool> get obs => RawValue<bool>(this);
}
