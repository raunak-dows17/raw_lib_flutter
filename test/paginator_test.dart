import 'dart:async';

import 'package:raw_lib/raw_lib.dart';
import 'package:test/test.dart';

void main() {
  group('page pagination', () {
    test('accumulates pages and stops when hasMore is false', () async {
      final paginator = Paginator<int>.page((page) async {
        return PageResult<int>(
          items: <int>[page * 10, page * 10 + 1],
          page: page,
          hasMore: page < 3,
        );
      });

      final states = <PaginationState<int>>[];
      final subscription = paginator.states.listen(states.add);

      await paginator.loadFirst();
      expect(paginator.state.items, <int>[10, 11]);
      expect(paginator.state.hasMore, isTrue);

      await paginator.loadMore();
      expect(paginator.state.items, <int>[10, 11, 20, 21]);

      await paginator.loadMore();
      expect(paginator.state.hasMore, isFalse);
      expect(paginator.state.items, hasLength(6));

      await paginator.loadMore();
      expect(paginator.state.items, hasLength(6));

      await subscription.cancel();
      expect(states, isNotEmpty);
      expect(states.first.isLoading, isTrue);
      await paginator.dispose();
    });

    test('refresh resets to the first page', () async {
      final paginator = Paginator<int>.page((page) async {
        return PageResult<int>(
          items: <int>[page],
          page: page,
          hasMore: true,
        );
      });

      await paginator.loadFirst();
      await paginator.loadMore();
      expect(paginator.state.items, <int>[1, 2]);

      await paginator.refresh();

      expect(paginator.state.items, <int>[1]);
      await paginator.dispose();
    });

    test('captures errors instead of throwing', () async {
      var shouldFail = true;
      final paginator = Paginator<int>.page((page) async {
        if (shouldFail) throw RawLibException.network('offline');
        return PageResult<int>(items: <int>[1], page: page, hasMore: false);
      });

      await paginator.loadFirst();

      expect(paginator.state.hasError, isTrue);
      expect(paginator.state.error, isA<RawLibException>());
      expect(paginator.state.items, isEmpty);
      expect(paginator.state.isLoading, isFalse);

      shouldFail = false;
      await paginator.retry();

      expect(paginator.state.hasError, isFalse);
      expect(paginator.state.items, <int>[1]);
      await paginator.dispose();
    });

    test('ignores a load while another is in flight', () async {
      var calls = 0;
      final gate = Completer<void>();
      final paginator = Paginator<int>.page((page) async {
        calls++;
        await gate.future;
        return PageResult<int>(items: <int>[page], page: page, hasMore: true);
      });

      final first = paginator.loadFirst();
      await paginator.loadMore();

      gate.complete();
      await first;

      expect(calls, 1);
      await paginator.dispose();
    });

    test('reset clears items and errors', () async {
      final paginator = Paginator<int>.page((page) async {
        return PageResult<int>(items: <int>[page], page: page, hasMore: true);
      });

      await paginator.loadFirst();
      paginator.reset();

      expect(paginator.state.items, isEmpty);
      expect(paginator.state.hasMore, isTrue);
      await paginator.dispose();
    });
  });

  group('cursor pagination', () {
    test('passes the previous cursor to the next fetch', () async {
      final seen = <String?>[];
      final paginator = Paginator<String>.cursor((cursor) async {
        seen.add(cursor);
        final next = cursor == null ? 'c1' : null;
        return PageResult<String>(
          items: <String>['item-${seen.length}'],
          page: seen.length,
          hasMore: next != null,
          nextCursor: next,
        );
      });

      await paginator.loadFirst();
      await paginator.loadMore();
      await paginator.loadMore();

      expect(seen, <String?>[null, 'c1']);
      expect(paginator.state.items, <String>['item-1', 'item-2']);
      await paginator.dispose();
    });
  });
}
