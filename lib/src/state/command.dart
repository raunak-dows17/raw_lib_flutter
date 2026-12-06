import 'dart:async';

import 'async_value.dart';
import 'cancellation.dart';
import 'disposable.dart';
import 'observer.dart';

/// How a command treats a new run while another one is in flight.
enum RawCommandMode {
  /// Cancel the previous run and start the new one. This is the default for
  /// search and refresh actions.
  restartable,

  /// Queue runs and execute them one after another.
  sequential,

  /// Ignore a new run while one is already in flight.
  droppable,
}

/// A cancellable asynchronous operation with [RawAsync] state.
///
/// ```dart
/// final load = store.command<StoryPage>();
///
/// await load.runWith((token) async {
///   final result = await client.rawly.call(
///     storiesList,
///     cancelToken: token.toLibCancelToken(),
///   );
///   return result.unwrap();
/// });
/// ```
///
/// Errors are captured in [state] instead of being thrown, so a UI can render
/// them directly. Stale results are dropped when a newer run supersedes them.
class RawCommand<T> implements RawDisposable {
  /// Creates a command whose body is supplied to each run.
  RawCommand({
    this.mode = RawCommandMode.restartable,
    RawAsyncValue<T>? state,
    this.observer = const RawObserver(),
    this.owner,
    this.debugName,
  })  : state = state ?? RawAsyncValue<T>(),
        _ownsState = state == null,
        _body = null;

  /// Creates a command with a fixed body.
  RawCommand.fixed(
    Future<T> Function(RawCancellationToken token) body, {
    this.mode = RawCommandMode.restartable,
    RawAsyncValue<T>? state,
    this.observer = const RawObserver(),
    this.owner,
    this.debugName,
  })  : state = state ?? RawAsyncValue<T>(),
        _ownsState = state == null,
        _body = body;

  /// Concurrency behaviour for new runs.
  final RawCommandMode mode;

  /// The observable async state.
  final RawAsyncValue<T> state;

  /// Observer notified about command transitions.
  final RawObserver observer;

  /// Store or object reported as the owner of errors.
  final Object? owner;

  /// Optional name used by logging and debug tools.
  final String? debugName;

  final bool _ownsState;
  final Future<T> Function(RawCancellationToken token)? _body;

  final Completer<void> _disposedCompleter = Completer<void>();

  Future<void> _serial = Future<void>.value();
  RawCancellationToken? _activeToken;
  int _runId = 0;
  bool _disposed = false;

  /// True while a run is in flight.
  bool get isRunning => _activeToken != null;

  /// Runs the fixed body, or throws when the command was created without one.
  Future<RawAsync<T>> run() {
    final body = _body;
    if (body == null) {
      throw StateError(
        'This RawCommand has no fixed body. Use runWith(...) instead.',
      );
    }
    return runWith(body);
  }

  /// Runs [body] under this command's concurrency policy.
  Future<RawAsync<T>> runWith(
    Future<T> Function(RawCancellationToken token) body,
  ) {
    if (_disposed) return Future<RawAsync<T>>.value(state.value);

    switch (mode) {
      case RawCommandMode.droppable:
        if (isRunning) return Future<RawAsync<T>>.value(state.value);
        return _start(body);
      case RawCommandMode.sequential:
        final next = _serial.then((_) => _start(body));
        _serial = next.then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {},
        );
        return next;
      case RawCommandMode.restartable:
        cancel(updateState: false);
        return _start(body);
    }
  }

  /// Cancels the active run and optionally returns the state to the last
  /// successful data (or idle).
  void cancel({bool updateState = true}) {
    final token = _activeToken;
    _activeToken = null;
    token?.cancel();

    if (!updateState) return;
    final current = state.value;
    final previous =
        current is RawLoading<T> ? current.previous : current.dataOrNull;
    state.value = previous == null ? RawIdle<T>() : RawLoaded<T>(previous);
  }

  Future<RawAsync<T>> _start(
    Future<T> Function(RawCancellationToken token) body,
  ) async {
    if (_disposed) return state.value;

    final runId = ++_runId;
    final token = RawCancellationToken();
    _activeToken = token;
    state.loading(previous: state.value.dataOrNull);
    observer.onCommandStateChanged(this, state.value);

    try {
      final value = await body(token);
      if (_disposed || runId != _runId || token.isCancelled) {
        return state.value;
      }
      state.loaded(value);
      observer.onCommandStateChanged(this, state.value);
      return state.value;
    } catch (error, stackTrace) {
      if (_disposed || runId != _runId || token.isCancelled) {
        return state.value;
      }
      state.failed(error, stackTrace);
      observer.onCommandStateChanged(this, state.value);
      observer.onError(owner, error, stackTrace);
      return state.value;
    } finally {
      if (runId == _runId) _activeToken = null;
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    cancel(updateState: false);
    if (_ownsState) state.dispose();
    if (!_disposedCompleter.isCompleted) _disposedCompleter.complete();
  }
}
