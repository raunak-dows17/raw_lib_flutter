import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

void main() {
  test('ever runs on every change', () {
    final source = RawValue(0);
    final seen = <int>[];
    final worker = RawWorker.ever(source, seen.add);

    source.value = 1;
    source.value = 2;

    expect(seen, <int>[1, 2]);
    worker.cancel();
  });

  test('once runs only for the first change', () {
    final source = RawValue(0);
    final seen = <int>[];
    final worker = RawWorker.once(source, seen.add);

    source.value = 1;
    source.value = 2;

    expect(seen, <int>[1]);
    worker.cancel();
  });

  test('debounce waits for quiet', () {
    fakeAsync((async) {
      final source = RawValue(0);
      final seen = <int>[];
      final worker = RawWorker.debounce(
        source,
        seen.add,
        duration: const Duration(milliseconds: 100),
      );

      source.value = 1;
      source.value = 2;
      async.elapse(const Duration(milliseconds: 50));
      source.value = 3;
      async.elapse(const Duration(milliseconds: 99));

      expect(seen, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(seen, <int>[3]);
      worker.cancel();
    });
  });

  test('interval emits the latest value once per window', () {
    fakeAsync((async) {
      final source = RawValue(0);
      final seen = <int>[];
      final worker = RawWorker.interval(
        source,
        seen.add,
        duration: const Duration(milliseconds: 100),
      );

      source.value = 1;
      source.value = 2;
      async.elapse(const Duration(milliseconds: 100));
      expect(seen, <int>[2]);

      source.value = 3;
      async.elapse(const Duration(milliseconds: 100));
      expect(seen, <int>[2, 3]);
      worker.cancel();
    });
  });
}
