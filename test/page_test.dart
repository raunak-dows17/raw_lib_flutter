import 'package:raw_lib/raw_lib.dart';
import 'package:test/test.dart';

void main() {
  group('PageResult.fromJsonObjects', () {
    test('reads a nested page object', () {
      final page = PageResult.fromJsonObjects<Map<String, dynamic>>(
        <String, dynamic>{
          'items': <Object>[
            <String, dynamic>{'id': 'a'},
            <String, dynamic>{'id': 'b'},
          ],
          'page': <String, dynamic>{
            'page': 2,
            'limit': 20,
            'total': 57,
            'pages': 3,
          },
        },
        (item) => item,
      );

      expect(page.items, hasLength(2));
      expect(page.page, 2);
      expect(page.limit, 20);
      expect(page.total, 57);
      expect(page.totalPages, 3);
      expect(page.hasMore, isTrue);
    });

    test('reads a meta object and an explicit hasMore', () {
      final page = PageResult.fromJsonObjects<String>(
        <String, dynamic>{
          'items': <Object>[
            <String, dynamic>{'id': 'a'},
          ],
          'meta': <String, dynamic>{'page': 1, 'hasMore': false},
        },
        (item) => item['id']! as String,
      );

      expect(page.hasMore, isFalse);
      expect(page.page, 1);
      expect(page.items, <String>['a']);
    });

    test('throws when an item is not an object', () {
      expect(
        () => PageResult.fromJsonObjects<String>(
          <String, dynamic>{
            'items': <Object>['oops'],
          },
          (item) => item['id']! as String,
        ),
        throwsA(isA<RawLibException>()),
      );
    });
  });

  group('PageResult.fromJson', () {
    test('reads top-level scalars', () {
      final page = PageResult.fromJson<String>(
        <String, dynamic>{
          'items': <Object>[],
          'page': 3,
          'total': 10,
          'totalPages': 5,
        },
        (item) => item.toString(),
      );

      expect(page.page, 3);
      expect(page.total, 10);
      expect(page.totalPages, 5);
      expect(page.hasMore, isTrue);
    });

    test('falls back to non-empty items when nothing is known', () {
      final page = PageResult.fromJson<String>(
        <String, dynamic>{
          'items': <Object>['a'],
        },
        (item) => item.toString(),
      );

      expect(page.items, <String>['a']);
      expect(page.page, 1);
      expect(page.hasMore, isTrue);
    });

    test('reads a cursor and a custom items key', () {
      final page = PageResult.fromJson<String>(
        <String, dynamic>{
          'data': <Object>['a', 'b'],
          'pagination': <String, dynamic>{'nextCursor': 'abc'},
        },
        (item) => item.toString(),
        itemsKey: 'data',
      );

      expect(page.items, <String>['a', 'b']);
      expect(page.nextCursor, 'abc');
    });
  });

  test('map preserves pagination metadata', () {
    const page = PageResult<int>(
      items: <int>[1, 2],
      page: 1,
      hasMore: true,
      total: 10,
    );

    final mapped = page.map((item) => item.toString());

    expect(mapped.items, <String>['1', '2']);
    expect(mapped.total, 10);
    expect(mapped.hasMore, isTrue);
  });
}
