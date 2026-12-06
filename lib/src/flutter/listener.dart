import 'package:flutter/widgets.dart';

import '../state/readable.dart';

/// Calls [listen] after [value] changes, without rebuilding its child.
///
/// Use this for navigation, snackbars, and other one-off effects:
///
/// ```dart
/// RawListener<SessionState<AuthUser>>(
///   value: session.state,
///   listen: (context, previous, next) {
///     if (next.isSignedOut) RawNav.of(context).go('/login');
///   },
///   child: const HomePage(),
/// )
/// ```
class RawListener<T> extends StatefulWidget {
  /// Creates a listener.
  const RawListener({
    super.key,
    required this.value,
    required this.listen,
    required this.child,
    this.fireImmediately = false,
  });

  /// The value to observe.
  final Readable<T> value;

  /// Called after the value changes.
  final void Function(BuildContext context, T previous, T next) listen;

  /// The subtree that never rebuilds because of this widget.
  final Widget child;

  /// Calls [listen] once with the initial value.
  final bool fireImmediately;

  @override
  State<RawListener<T>> createState() => _RawListenerState<T>();
}

class _RawListenerState<T> extends State<RawListener<T>> {
  RawSubscription? _subscription;
  late T _previous;

  @override
  void initState() {
    super.initState();
    _previous = widget.value.value;
    _subscription = widget.value.listen(_onData);
    if (widget.fireImmediately) {
      _schedule(_previous, _previous);
    }
  }

  void _onData(T next) {
    final previous = _previous;
    _previous = next;
    _schedule(previous, next);
  }

  void _schedule(T previous, T next) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.listen(context, previous, next);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void didUpdateWidget(RawListener<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.value, widget.value)) {
      _subscription?.cancel();
      _previous = widget.value.value;
      _subscription = widget.value.listen(_onData);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
