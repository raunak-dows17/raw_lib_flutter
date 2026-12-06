// ignore_for_file: avoid_print

// A runnable, offline tour of the client.
//
//   dart run example/quickstart.dart
//
// Every request is answered by a mock adapter, so this example needs no
// backend. Swap `mockRawLibClient(...)` for
// `RawLibClient(baseUrl: 'https://api.example.com')` to talk to a real one.
import 'dart:typed_data';

import 'package:raw_lib/testing.dart';

Future<void> main() async {
  final client = mockRawLibClient(_handler);
  final session = client.createSession<AuthUser>(
    store: MemoryTokenStore(),
    decodeUser: AuthUser.fromJson,
  );

  await session.restore();
  await session.login(email: 'reader@example.com', password: 'secret');
  print('signed in as ${session.state.user?.username}');

  // 1. Rawly batch — one round trip for a whole screen.
  final snapshot = await client.rawly.query(<Intent>[
    Intent.read('User:me', key: 'me'),
    Intent.read('Stories:list',
        input: <String, dynamic>{'page': 1}, key: 'stories'),
  ]);

  print(
      'rawly took ${snapshot.meta.tookMs}ms for ${snapshot.meta.executed} intents');
  print('me: ${snapshot.data<Json>('me')}');
  print('stories: ${snapshot.data<Json>('stories')}');

  // 2. Typed endpoint — the same call, decoded into a model.
  final result = await client.rawly.call(storiesList, input: 1);
  print(
    result.fold(
      (page) => 'page ${page.page} has ${page.items.length} stories',
      (error) => 'failed: ${error.toUserMessage()}',
    ),
  );

  // 3. Plain REST — works against any backend.
  final health = await client.rest.getJson('/api/health');
  print('health: $health');

  // 4. Pagination.
  final paginator = Paginator<Json>.page((page) async {
    final json = await client.rest.getJson(
      '/api/stories',
      query: <String, dynamic>{'page': page, 'limit': 2},
    );
    return PageResult.fromJsonObjects<Json>(json, (item) => item);
  });

  await paginator.loadFirst();
  await paginator.loadMore();
  print(
      'paginated ${paginator.state.items.length} items, hasMore: ${paginator.state.hasMore}');
  await paginator.dispose();

  // 5. Upload.
  final asset = await client.files.uploadJson(
    path: '/api/media/uploads',
    bytes: Uint8List.fromList(<int>[1, 2, 3]),
    filename: 'cover.png',
    query: <String, dynamic>{'kind': 'cover'},
  );
  print('uploaded ${asset['url']}');

  // 6. Errors are one type everywhere.
  try {
    await client.rawly.callTarget('Nope:list');
  } on RawLibException catch (error) {
    print('error ${error.code}: ${error.toUserMessage()}');
  }

  await client.close();
}

class StoryPage {
  const StoryPage({required this.page, required this.items});

  factory StoryPage.fromJson(Object? json) {
    final map = asJson(json) ?? const <String, dynamic>{};
    final rawItems = asJsonList(map['items']) ?? const <Object?>[];
    return StoryPage(
      page: (asJson(map['page'])?['page'] as num?)?.toInt() ?? 1,
      items: <Json>[
        for (final item in rawItems) asJson(item) ?? const <String, dynamic>{},
      ],
    );
  }

  final int page;
  final List<Json> items;
}

const RawlyEndpoint<int, StoryPage> storiesList = RawlyEndpoint<int, StoryPage>(
  target: 'Stories:list',
  encode: _encodePage,
  decode: StoryPage.fromJson,
);

Json _encodePage(int page) => <String, dynamic>{'page': page};

ResponseBody _handler(MockRequest request) {
  switch (request.path) {
    case '/api/auth/login':
      return jsonResponse(
        authResponseJson(
          user: <String, dynamic>{
            'id': 'user-1',
            'email': 'reader@example.com',
            'username': 'reader',
          },
        ),
      );
    case '/api/rawly':
      return jsonResponse(_rawlySnapshot(request));
    case '/api/health':
      return jsonResponse(
          <String, dynamic>{'ok': true, 'database': 'connected'});
    case '/api/stories':
      final page = (request.queryParameters['page'] as num?)?.toInt() ?? 1;
      return jsonResponse(<String, dynamic>{
        'items': <Object>[
          <String, dynamic>{'id': 'story-$page-a', 'title': 'Page $page A'},
          <String, dynamic>{'id': 'story-$page-b', 'title': 'Page $page B'},
        ],
        'page': <String, dynamic>{
          'page': page,
          'limit': 2,
          'total': 6,
          'pages': 3,
        },
      });
    case '/api/media/uploads':
      return jsonResponse(<String, dynamic>{
        'id': 'asset-1',
        'url': 'https://cdn.example.com/cover.png',
        'mime': 'image/png',
        'size': 3,
      });
    default:
      return jsonResponse(
        errorEnvelopeJson('NOT_FOUND', 'Endpoint not found'),
        statusCode: 404,
      );
  }
}

Json _rawlySnapshot(MockRequest request) {
  final body = request.json ?? const <String, dynamic>{};
  final intents = asJsonList(body['intents']) ?? const <Object?>[];
  final results = <String, Object?>{};

  for (final raw in intents) {
    final intent = asJson(raw) ?? const <String, dynamic>{};
    final target = intent['target']?.toString() ?? '';
    final key = intent['key']?.toString() ?? target;

    switch (target) {
      case 'User:me':
        results[key] = intentOk(<String, dynamic>{
          'user': <String, dynamic>{
            'id': 'user-1',
            'email': 'reader@example.com',
            'username': 'reader',
          },
        });
      case 'Stories:list':
        final input = asJson(intent['input']) ?? const <String, dynamic>{};
        final page = (input['page'] as num?)?.toInt() ?? 1;
        results[key] = intentOk(<String, dynamic>{
          'items': <Object>[
            <String, dynamic>{'id': 'story-$page-a', 'title': 'Page $page A'},
          ],
          'page': <String, dynamic>{
            'page': page,
            'limit': 20,
            'total': 1,
            'pages': 1
          },
        });
      default:
        results[key] = intentError(
          'UNKNOWN_INTENT',
          'No handler is registered for `$target`',
        );
    }
  }

  return rawlySnapshotJson(results: results);
}
