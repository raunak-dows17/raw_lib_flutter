import 'error.dart';
import 'json.dart';

/// One page of results, normalized across page- and cursor-based backends.
class PageResult<T> {
  /// Creates a page.
  const PageResult({
    required this.items,
    required this.page,
    required this.hasMore,
    this.total,
    this.totalPages,
    this.nextCursor,
    this.limit,
  });

  /// Reads a page from a JSON body.
  ///
  /// [decodeItem] receives each raw element of the items array, so lists of
  /// objects, strings, or numbers all work. Pagination fields are discovered in
  /// a nested `page`, `meta`, or `pagination` object (and at the top level), so
  /// common REST shapes need no custom mapper:
  ///
  /// ```json
  /// { "items": [], "page": { "page": 1, "limit": 20, "total": 57, "pages": 3 } }
  /// ```
  static PageResult<T> fromJson<T>(
    Json json,
    T Function(Object? item) decodeItem, {
    String itemsKey = 'items',
    String? metaKey,
  }) {
    final items = <T>[];
    final rawItems = asJsonList(json[itemsKey]);
    if (rawItems != null) {
      for (final item in rawItems) {
        items.add(decodeItem(item));
      }
    }

    final meta = _resolveMeta(json, metaKey);
    final page = _asInt(meta['page']) ?? 1;
    final limit = _asInt(meta['limit']);
    final total = _asInt(meta['total']) ?? _asInt(meta['totalItems']);
    final totalPages = _asInt(meta['pages']) ?? _asInt(meta['totalPages']);
    final nextCursor =
        (meta['nextCursor'] ?? meta['next'] ?? meta['cursor'])?.toString();

    var hasMore = _asBool(meta['hasMore']);
    if (hasMore == null) {
      if (totalPages != null) {
        hasMore = page < totalPages;
      } else if (total != null && limit != null && limit > 0) {
        hasMore = page * limit < total;
      } else {
        hasMore = items.isNotEmpty;
      }
    }

    return PageResult<T>(
      items: items,
      page: page,
      hasMore: hasMore,
      total: total,
      totalPages: totalPages,
      nextCursor: nextCursor,
      limit: limit,
    );
  }

  /// Items in this page.
  final List<T> items;

  /// 1-based page index this page represents.
  final int page;

  /// Whether another page can be fetched.
  final bool hasMore;

  /// Total item count, when the backend reports it.
  final int? total;

  /// Total page count, when the backend reports it.
  final int? totalPages;

  /// Cursor for the next page, for cursor-based backends.
  final String? nextCursor;

  /// Page size, when the backend reports it.
  final int? limit;

  /// True when the page carried no items.
  bool get isEmpty => items.isEmpty;

  /// Transforms every item, preserving pagination metadata.
  PageResult<R> map<R>(R Function(T item) transform) {
    return PageResult<R>(
      items: items.map(transform).toList(),
      page: page,
      hasMore: hasMore,
      total: total,
      totalPages: totalPages,
      nextCursor: nextCursor,
      limit: limit,
    );
  }

  /// Reads a page whose items are JSON objects.
  ///
  /// Throws a `DECODE_ERROR` [RawLibException] when an element is not an
  /// object, which is usually a sign the items key is wrong.
  static PageResult<T> fromJsonObjects<T>(
    Json json,
    T Function(Json item) decodeItem, {
    String itemsKey = 'items',
    String? metaKey,
  }) {
    return PageResult.fromJson<T>(
      json,
      (item) {
        final itemJson = asJson(item);
        if (itemJson == null) {
          throw RawLibException.decoding(
            'Expected a JSON object item but received ${item.runtimeType}',
            details: item,
          );
        }
        return decodeItem(itemJson);
      },
      itemsKey: itemsKey,
      metaKey: metaKey,
    );
  }

  static Json _resolveMeta(Json json, String? metaKey) {
    final merged = <String, dynamic>{};
    const scalarKeys = <String>[
      'page',
      'limit',
      'total',
      'totalItems',
      'pages',
      'totalPages',
      'hasMore',
      'nextCursor',
      'next',
      'cursor',
    ];
    for (final key in scalarKeys) {
      final value = json[key];
      if (value == null || value is Map<Object?, Object?>) continue;
      if (value is List<Object?>) continue;
      merged[key] = value;
    }

    final candidates = <Object?>[
      if (metaKey != null) json[metaKey],
      json['page'],
      json['meta'],
      json['pagination'],
    ];
    for (final candidate in candidates) {
      final nested = asJson(candidate);
      if (nested != null) merged.addAll(nested);
    }
    return merged;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static bool? _asBool(Object? value) {
    if (value is bool) return value;
    if (value is String) {
      if (value == 'true') return true;
      if (value == 'false') return false;
    }
    return null;
  }

  @override
  String toString() =>
      'PageResult(page: $page, items: ${items.length}, hasMore: $hasMore)';
}

/// What to ask the backend for next.
class PageRequest {
  /// Creates a page request.
  const PageRequest({required this.page, this.cursor});

  /// 1-based page index.
  final int page;

  /// Cursor from the previous page, for cursor-based backends.
  final String? cursor;

  @override
  String toString() => 'PageRequest(page: $page, cursor: $cursor)';
}
