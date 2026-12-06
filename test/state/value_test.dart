import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';

void main() {
  group('RawValue', () {
    test('fires immediately and on change', () {
      final value = RawValue(1);
      final seen = <int>[];
      final subscription = value.listen(seen.add, fireImmediately: true);

      value.value = 2;
      value.value = 2;

      expect(seen, <int>[1, 2]);
      subscription.cancel();
    });

    test('supports custom equality and distinct: false', () {
      final distinct = RawValue(
        const <int>[1],
        equals: (a, b) => a.length == b.length,
      );
      final seenDistinct = <List<int>>[];
      distinct.listen(seenDistinct.add);

      distinct.value = const <int>[2, 3];
      expect(seenDistinct, hasLength(1));

      final always = RawValue(1, distinct: false);
      final seenAlways = <int>[];
      always.listen(seenAlways.add);
      always.value = 1;
      always.value = 1;
      expect(seenAlways, <int>[1, 1]);
    });

    test('update applies the function', () {
      final value = RawValue(2);
      value.update((current) => current * 3);
      expect(value.value, 6);
    });

    test('select produces a computed projection', () {
      final value = RawValue(2);
      final doubled = value.select((current) => current * 2);

      expect(doubled.value, 4);
      value.value = 3;
      expect(doubled.value, 6);
    });
  });

  group('RawComputed', () {
    test('derives values and recomputes lazily', () async {
      final a = RawValue(1);
      final b = RawComputed(() => a.value * 2);
      final c = RawComputed(() => a.value + 1);
      final d = RawComputed(() => b.value + c.value);

      expect(d.value, 4);

      a.value = 2;
      await Future<void>.delayed(Duration.zero);

      expect(d.value, 7);
    });

    test('re-tracks conditional dependencies', () async {
      final useA = RawValue(true);
      final a = RawValue(1);
      final b = RawValue(10);
      final selected = RawComputed(() => useA.value ? a.value : b.value);
      final seen = <int>[];
      final subscription = selected.listen(seen.add);

      expect(selected.value, 1);

      b.value = 20;
      await Future<void>.delayed(Duration.zero);
      expect(seen, isEmpty);

      useA.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(selected.value, 20);
      expect(seen, <int>[20]);

      subscription.cancel();
    });
  });

  test('RawRecorder captures values', () {
    final value = RawValue(0);
    final recorder = value.record(fireImmediately: true);

    value.value = 1;
    value.value = 2;

    expect(recorder.values, <int>[0, 1, 2]);
    expect(recorder.last, 2);

    recorder.clear();
    expect(recorder.values, isEmpty);
    recorder.dispose();
  });

  group('RawTransaction', () {
    test('batches notifications per value', () {
      final first = RawValue(0);
      final second = RawValue(0);
      final firstSeen = <int>[];
      final secondSeen = <int>[];

      first.listen(firstSeen.add);
      second.listen(secondSeen.add);

      RawTransaction.run(() {
        first.value = 1;
        first.value = 2;
        second.value = 1;
      });

      expect(firstSeen, <int>[2]);
      expect(secondSeen, <int>[1]);
      expect(first.value, 2);
      expect(second.value, 1);
    });
  });

  group('RawEffect', () {
    test('re-runs when dependencies change', () async {
      final source = RawValue(0);
      final seen = <int>[];
      final effect = RawEffect(() => seen.add(source.value));

      source.value = 1;
      source.value = 2;
      await Future<void>.delayed(Duration.zero);

      expect(seen, <int>[0, 2]);
      effect.dispose();
    });
  });
}
