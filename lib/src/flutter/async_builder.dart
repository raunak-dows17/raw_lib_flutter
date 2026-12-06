// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../state/async_value.dart';
import '../state/readable.dart';
import 'builder.dart';

/// Builds a widget for each branch of a [RawAsync].
///
/// ```dart
/// RawAsyncBuilder<StoryPage>(
///   value: store.state,
///   loading: (context, previous) => const CircularProgressIndicator(),
///   data: (context, page) => StoryList(page.items),
///   error: (context, error, stack, previous) => ErrorView(error),
/// )
/// ```
class RawAsyncBuilder<T> extends StatelessWidget {
  /// Creates an async builder.
  const RawAsyncBuilder({
    super.key,
    required this.value,
    this.idle,
    this.loading,
    this.data,
    this.error,
    this.builder,
  });

  /// The async state to observe.
  final Readable<RawAsync<T>> value;

  /// Builder for [RawIdle].
  final WidgetBuilder? idle;

  /// Builder for [RawLoading], with the last successful data if any.
  final Widget Function(BuildContext context, T? previous)? loading;

  /// Builder for [RawLoaded].
  final Widget Function(BuildContext context, T data)? data;

  /// Builder for [RawFailed].
  final Widget Function(
    BuildContext context,
    Object error,
    StackTrace stackTrace,
    T? previous,
  )? error;

  /// Custom builder that receives the whole state.
  final Widget Function(BuildContext context, RawAsync<T> state)? builder;

  @override
  Widget build(BuildContext context) {
    return RawBuilder(
      builder: (context) {
        final state = value.value;
        final custom = builder;
        if (custom != null) return custom(context, state);

        return switch (state) {
          RawIdle<T>() => idle?.call(context) ?? const SizedBox.shrink(),
          RawLoading<T>(:final previous) => loading?.call(context, previous) ??
              const Center(child: CircularProgressIndicator()),
          RawLoaded<T>(:final data) =>
            this.data?.call(context, data) ?? const SizedBox.shrink(),
          RawFailed<T>(
            :final error,
            :final stackTrace,
            :final previous,
          ) =>
            this.error?.call(context, error, stackTrace, previous) ??
                ErrorWidget(error),
        };
      },
    );
  }
}
