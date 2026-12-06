import 'dart:async';

import '../models/page.dart';

/// Fetches one page. See [Paginator.page] and [Paginator.cursor] for the common
/// shapes.
typedef PageFetcher<T> = Future<PageResult<T>> Function(PageRequest request);

/// Immutable pagination state, safe to render from.
class PaginationState<T> {
  /// Creates a pagination state.
  const PaginationState({
    this.items = const <Never>[],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasMore = true,
    this.page = 0,
    this.nextCursor,
    this.total,
    this.error,
  });

  /// Items loaded so far, oldest first.
  final List<T> items;

  /// True while the first page is loading.
  final bool isLoading;

  /// True while an additional page is loading.
  final bool isLoadingMore;

  /// True when another page can be fetched.
  final bool hasMore;

  /// Last page fetched, or `0` before the first load.
  final int page;

  /// Cursor for the next page, for cursor-based backends.
  final String? nextCursor;

  /// Total item count, when the backend reports it.
  final int? total;

  /// The error from the last failed load, if any.
  final Object? error;

  /// True when nothing is loaded and nothing is in flight.
  bool get isEmpty => items.isEmpty && !isLoading && !isLoadingMore;

  /// True while the very first page is loading.
  bool get isInitial => items.isEmpty && isLoading;

  /// True when a load failed and nothing else is in flight.
  bool get hasError => error != null;

  /// Returns a copy with the given fields replaced.
  PaginationState<T> copyWith({
    List<T>? items,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMore,
    int? page,
    String? nextCursor,
    int? total,
    Object? error,
    bool clearError = false,
  }) {
    return PaginationState<T>(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      page: page ?? this.page,
      nextCursor: nextCursor ?? this.nextCursor,
      total: total ?? this.total,
      error: clearError ? null : (error ?? this.error),
    );
  }

  @override
  String toString() =>
      'PaginationState(items: ${items.length}, page: $page, hasMore: $hasMore)';
}

/// Loads pages and exposes the accumulated state.
///
/// ```dart
/// final paginator = Paginator<Story>.page((page) async {
///   final result = await client.rawly.call(storiesList, input: {'page': page});
///   return PageResult(
///     items: result.data.items,
///     page: page,
///     hasMore: page < result.data.pages,
///   );
/// });
///
/// await paginator.loadFirst();
/// await paginator.loadMore();
/// ```
///
/// Errors are captured in [PaginationState.error] instead of being thrown, so
/// a widget can render them without a try/catch.
class Paginator<T> {
  /// Creates a paginator driven by a [PageFetcher].
  Paginator({
    required PageFetcher<T> fetch,
    int firstPage = 1,
    bool initialHasMore = true,
  })  : _fetch = fetch,
        _firstPage = firstPage,
        _initialHasMore = initialHasMore,
        _nextPage = firstPage;

  /// Creates a page-number paginator.
  factory Paginator.page(
    Future<PageResult<T>> Function(int page) fetch, {
    int firstPage = 1,
    bool initialHasMore = true,
  }) {
    return Paginator<T>(
      fetch: (request) => fetch(request.page),
      firstPage: firstPage,
      initialHasMore: initialHasMore,
    );
  }

  /// Creates a cursor paginator.
  factory Paginator.cursor(
    Future<PageResult<T>> Function(String? cursor) fetch, {
    bool initialHasMore = true,
  }) {
    return Paginator<T>(
      fetch: (request) => fetch(request.cursor),
      initialHasMore: initialHasMore,
    );
  }

  final PageFetcher<T> _fetch;
  final int _firstPage;
  final bool _initialHasMore;
  final StreamController<PaginationState<T>> _controller =
      StreamController<PaginationState<T>>.broadcast();

  PaginationState<T> _state = PaginationState<T>();
  int _nextPage = 1;
  String? _nextCursor;
  bool _disposed = false;

  /// Current state.
  PaginationState<T> get state => _state;

  /// Every state change, as a broadcast stream.
  ///
  /// Pair it with the current [state] for `StreamBuilder(initialData: …)`.
  Stream<PaginationState<T>> get states => _controller.stream;

  /// True while any load is in flight.
  bool get isLoading => _state.isLoading || _state.isLoadingMore;

  /// Resets and loads the first page.
  Future<void> loadFirst() => _load(reset: true);

  /// Alias of [loadFirst], for pull-to-refresh.
  Future<void> refresh() => _load(reset: true);

  /// Loads the next page when there is one.
  Future<void> loadMore() async {
    if (!_state.hasMore) return;
    await _load(reset: false);
  }

  /// Retries the last failed load without discarding loaded items.
  Future<void> retry() => _load(reset: _state.items.isEmpty);

  /// Clears every loaded item and error.
  void reset() {
    _nextPage = _firstPage;
    _nextCursor = null;
    _emit(
      PaginationState<T>(
        hasMore: _initialHasMore,
        page: _firstPage - 1,
      ),
    );
  }

  /// Closes the state stream. Call from `dispose()`.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _controller.close();
  }

  Future<void> _load({required bool reset}) async {
    if (isLoading) return;

    final request = PageRequest(
      page: reset ? _firstPage : _nextPage,
      cursor: reset ? null : _nextCursor,
    );
    final isInitialLoad = reset || _state.items.isEmpty;

    _emit(
      PaginationState<T>(
        items: reset ? <T>[] : _state.items,
        isLoading: isInitialLoad,
        isLoadingMore: !isInitialLoad,
        hasMore: reset ? _initialHasMore : _state.hasMore,
        page: reset ? _firstPage - 1 : _state.page,
        nextCursor: reset ? null : _state.nextCursor,
        total: reset ? null : _state.total,
      ),
    );

    try {
      final result = await _fetch(request);
      if (_disposed) return;

      _nextPage = request.page + 1;
      _nextCursor = result.nextCursor;
      _emit(
        PaginationState<T>(
          items: <T>[..._state.items, ...result.items],
          hasMore: result.hasMore,
          page: result.page,
          nextCursor: result.nextCursor,
          total: result.total,
        ),
      );
    } catch (error) {
      if (_disposed) return;
      _emit(
        _state.copyWith(
          isLoading: false,
          isLoadingMore: false,
          error: error,
        ),
      );
    }
  }

  void _emit(PaginationState<T> next) {
    _state = next;
    if (_disposed || _controller.isClosed) return;
    _controller.add(next);
  }
}
