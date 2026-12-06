import 'package:flutter_test/flutter_test.dart';

/// Polls [predicate] until it is true or [timeout] expires.
Future<void> waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason ?? 'Timed out after ${timeout.inMilliseconds}ms');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
