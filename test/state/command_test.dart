import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

void main() {
  group('RawCommand', () {
    test('loads data', () async {
      final command = RawCommand<int>.fixed((_) async => 42);
      final state = await command.run();

      expect(state, isA<RawLoaded<int>>());
      expect((state as RawLoaded<int>).data, 42);
      expect(command.isRunning, isFalse);
      await command.dispose();
    });

    test('captures errors', () async {
      final command = RawCommand<int>.fixed(
        (_) async => throw StateError('nope'),
      );
      final state = await command.run();

      expect(state, isA<RawFailed<int>>());
      expect((state as RawFailed<int>).error, isA<StateError>());
      await command.dispose();
    });

    test('restartable drops the stale result', () async {
      final first = Completer<int>();
      final second = Completer<int>();
      var run = 0;
      final command = RawCommand<int>(
        mode: RawCommandMode.restartable,
      );

      final firstFuture = command.runWith((_) {
        run++;
        return first.future;
      });
      final secondFuture = command.runWith((_) {
        run++;
        return second.future;
      });

      second.complete(2);
      expect((await secondFuture as RawLoaded<int>).data, 2);
      first.complete(1);
      await firstFuture;

      expect((command.state.value as RawLoaded<int>).data, 2);
      expect(run, 2);
      await command.dispose();
    });

    test('droppable ignores a second run while one is active', () async {
      final first = Completer<int>();
      var runs = 0;
      final command = RawCommand<int>(mode: RawCommandMode.droppable);

      final firstFuture = command.runWith((_) {
        runs++;
        return first.future;
      });
      final secondState = await command.runWith((_) async {
        runs++;
        return 2;
      });

      expect(secondState.isLoading, isTrue);
      expect(runs, 1);
      first.complete(1);
      expect((await firstFuture as RawLoaded<int>).data, 1);
      await command.dispose();
    });

    test('sequential queues runs', () async {
      final order = <int>[];
      final command = RawCommand<int>(mode: RawCommandMode.sequential);

      final first = command.runWith((_) async {
        order.add(1);
        return 1;
      });
      final second = command.runWith((_) async {
        order.add(2);
        return 2;
      });

      await Future.wait(<Future<RawAsync<int>>>[first, second]);
      expect(order, <int>[1, 2]);
      expect((command.state.value as RawLoaded<int>).data, 2);
      await command.dispose();
    });

    test('cancel returns to the previous data', () async {
      final pending = Completer<int>();
      final command = RawCommand<int>();
      final future = command.runWith((_) => pending.future);

      expect(command.isRunning, isTrue);
      command.cancel();
      expect(command.isRunning, isFalse);
      expect(command.state.value, isA<RawIdle<int>>());

      pending.complete(1);
      await future;
      expect(command.state.value, isA<RawIdle<int>>());
      await command.dispose();
    });
  });
}
