import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../state/readable.dart';
import '../state/tracker.dart';

/// Rebuilds when any [Readable] read inside [builder] changes.
///
/// Dependencies are re-collected on every build, so conditional reads are safe:
///
/// ```dart
/// RawBuilder(
///   builder: (context) {
///     final store = RawScopeProvider.of(context).read<CounterStore>();
///     return Text('${store.count.value}');
///   },
/// )
/// ```
class RawBuilder extends StatefulWidget {
  /// Creates a reactive builder.
  const RawBuilder({
    super.key,
    required this.builder,
  });

  /// Builds the subtree and records reactive reads.
  final WidgetBuilder builder;

  @override
  State<RawBuilder> createState() => _RawBuilderState();
}

class _RawBuilderState extends State<RawBuilder> {
  late final RawTracker _tracker = RawTracker(onChanged: _onChanged);
  bool _building = false;
  bool _needsRebuild = false;

  @override
  Widget build(BuildContext context) {
    _building = true;
    final previousContext = setRawTrackingContext(_tracker);
    _tracker.begin();
    try {
      return widget.builder(context);
    } finally {
      setRawTrackingContext(previousContext);
      _tracker.commit();
      _building = false;
      if (_needsRebuild) {
        _needsRebuild = false;
        scheduleMicrotask(() {
          if (mounted) setState(() {});
        });
      }
    }
  }

  void _onChanged() {
    if (!mounted) return;
    if (_building ||
        SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
      _needsRebuild = true;
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _tracker.dispose();
    super.dispose();
  }
}

/// Rebuilds only when the selected value changes.
///
/// ```dart
/// RawSelector<CounterStore, int>(
///   value: counter,
///   select: (store) => store.count.value,
///   builder: (context, count) => Text('$count'),
/// )
/// ```
class RawSelector<T, R> extends StatefulWidget {
  /// Creates a selector.
  const RawSelector({
    super.key,
    required this.value,
    required this.select,
    required this.builder,
  });

  /// The value to observe.
  final Readable<T> value;

  /// Projects the observed value into the value the builder needs.
  final R Function(T value) select;

  /// Builds when the selected value changes.
  final Widget Function(BuildContext context, R value) builder;

  @override
  State<RawSelector<T, R>> createState() => _RawSelectorState<T, R>();
}

class _RawSelectorState<T, R> extends State<RawSelector<T, R>> {
  late final RawTracker _tracker = RawTracker(onChanged: _onChanged);
  R? _selected;
  bool _hasSelected = false;
  bool _building = false;
  bool _needsRefresh = false;

  @override
  Widget build(BuildContext context) {
    _building = true;
    try {
      final next = _read();
      if (!_hasSelected || next != _selected) {
        _selected = next;
        _hasSelected = true;
      }
      return widget.builder(context, _selected as R);
    } finally {
      _building = false;
      if (_needsRefresh) {
        _needsRefresh = false;
        scheduleMicrotask(_refresh);
      }
    }
  }

  R _read() {
    final previousContext = setRawTrackingContext(_tracker);
    _tracker.begin();
    try {
      return widget.select(widget.value.value);
    } finally {
      setRawTrackingContext(previousContext);
      _tracker.commit();
    }
  }

  void _onChanged() {
    if (!mounted) return;
    if (_building ||
        SchedulerBinding.instance.schedulerPhase ==
            SchedulerPhase.persistentCallbacks) {
      _needsRefresh = true;
      return;
    }
    _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    final next = _read();
    if (!_hasSelected || next != _selected) {
      setState(() {
        _selected = next;
        _hasSelected = true;
      });
    }
  }

  @override
  void didUpdateWidget(RawSelector<T, R> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.value, widget.value)) {
      _hasSelected = false;
      _needsRefresh = true;
    }
  }

  @override
  void dispose() {
    _tracker.dispose();
    super.dispose();
  }
}
