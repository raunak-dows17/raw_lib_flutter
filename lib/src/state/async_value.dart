import 'value.dart';

/// The four states of an asynchronous operation.
sealed class RawAsync<T> {
  /// Creates an async state.
  const RawAsync();

  /// True when nothing has started.
  bool get isIdle => this is RawIdle<T>;

  /// True while the operation is running.
  bool get isLoading => this is RawLoading<T>;

  /// True when data is available.
  bool get hasData => this is RawLoaded<T>;

  /// True when the last run failed.
  bool get hasError => this is RawFailed<T>;

  /// The current or most recent data.
  T? get dataOrNull;

  /// The failure, when the last run failed.
  Object? get errorOrNull;

  /// Collapses every branch into one result.
  R when<R>({
    required R Function() onIdle,
    required R Function(T? previous) onLoading,
    required R Function(T value) onData,
    required R Function(Object error, StackTrace stackTrace, T? previous)
        onError,
  }) {
    return switch (this) {
      RawIdle<T>() => onIdle(),
      RawLoading<T>(:final previous) => onLoading(previous),
      RawLoaded<T>(:final data) => onData(data),
      RawFailed<T>(
        :final error,
        :final stackTrace,
        :final previous,
      ) =>
        onError(error, stackTrace, previous),
    };
  }

  /// Transforms the loaded data while preserving every other branch.
  RawAsync<R> map<R>(R Function(T data) transform) {
    return switch (this) {
      RawIdle<T>() => RawIdle<R>(),
      RawLoading<T>(:final previous) => RawLoading<R>(
          previous: previous == null ? null : transform(previous),
        ),
      RawLoaded<T>(:final data) => RawLoaded<R>(transform(data)),
      RawFailed<T>(
        :final error,
        :final stackTrace,
        :final previous,
      ) =>
        RawFailed<R>(
          error,
          stackTrace,
          previous: previous == null ? null : transform(previous),
        ),
    };
  }
}

/// Nothing has started.
final class RawIdle<T> extends RawAsync<T> {
  /// Creates an idle state.
  const RawIdle();

  @override
  T? get dataOrNull => null;

  @override
  Object? get errorOrNull => null;

  @override
  String toString() => 'RawIdle<$T>()';
}

/// A run is in flight.
final class RawLoading<T> extends RawAsync<T> {
  /// Creates a loading state, optionally with the last successful data.
  const RawLoading({this.previous});

  /// The last successful data, kept for stale-while-revalidate UIs.
  final T? previous;

  @override
  T? get dataOrNull => previous;

  @override
  Object? get errorOrNull => null;

  @override
  String toString() => 'RawLoading<$T>(previous: $previous)';
}

/// A run completed successfully.
final class RawLoaded<T> extends RawAsync<T> {
  /// Creates a loaded state.
  const RawLoaded(this.data);

  /// The result.
  final T data;

  @override
  T get dataOrNull => data;

  @override
  Object? get errorOrNull => null;

  @override
  String toString() => 'RawLoaded<$T>($data)';
}

/// A run failed.
final class RawFailed<T> extends RawAsync<T> {
  /// Creates a failed state.
  const RawFailed(
    this.error,
    this.stackTrace, {
    this.previous,
  });

  /// The thrown error.
  final Object error;

  /// The stack trace captured when the error was thrown.
  final StackTrace stackTrace;

  /// The last successful data, kept for stale-while-revalidate UIs.
  final T? previous;

  @override
  T? get dataOrNull => previous;

  @override
  Object get errorOrNull => error;

  @override
  String toString() => 'RawFailed<$T>($error)';
}

/// A reactive [RawAsync] value with convenience setters.
class RawAsyncValue<T> extends RawValue<RawAsync<T>> {
  /// Creates an async value, idle by default.
  RawAsyncValue([RawAsync<T>? initial])
      : super(initial ?? RawIdle<T>(), distinct: false, debugName: 'async');

  /// The current or most recent data.
  T? get dataOrNull => value.dataOrNull;

  /// The failure, when the last run failed.
  Object? get errorOrNull => value.errorOrNull;

  /// True while a run is in flight.
  bool get isLoading => value.isLoading;

  /// Moves to a loading state.
  void loading({T? previous}) {
    value = RawLoading<T>(previous: previous ?? value.dataOrNull);
  }

  /// Moves to a loaded state.
  void loaded(T data) {
    value = RawLoaded<T>(data);
  }

  /// Moves to a failed state.
  void failed(Object error, StackTrace stackTrace) {
    value = RawFailed<T>(error, stackTrace, previous: value.dataOrNull);
  }

  /// Moves back to idle.
  void reset() {
    value = RawIdle<T>();
  }
}
