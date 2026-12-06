import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/state.dart';
import 'package:raw_lib/testing.dart';

const RawlyEndpoint<void, String> nameEndpoint = RawlyEndpoint<void, String>(
  target: 'Stories:name',
  decode: _decodeName,
);

String _decodeName(Object? json) => json! as String;

void main() {
  test('RawEndpointStore loads a typed endpoint', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(
        rawlySnapshotJson(
          results: <String, Object?>{
            'Stories:name': intentOk('hello'),
          },
        ),
      ),
    );

    final scope = RawScope.root();
    scope.putLazy<RawEndpointStore<String, void>>(
      (_) => RawEndpointStore<String, void>(
        client: client,
        endpoint: nameEndpoint,
      ),
    );

    final store = scope.read<RawEndpointStore<String, void>>();
    final state = await store.load();

    expect(state, isA<RawLoaded<String>>());
    expect((state as RawLoaded<String>).data, 'hello');
    expect(store.state.value, isA<RawLoaded<String>>());

    await scope.dispose();
    await client.close();
  });

  test('RawPagedStore mirrors paginator state', () async {
    final paginator = Paginator<int>.page(
      (page) async => PageResult<int>(
        items: <int>[page],
        page: page,
        hasMore: page < 2,
      ),
    );
    final scope = RawScope.root();
    scope.putLazy<RawPagedStore<int>>((_) => RawPagedStore<int>(paginator));
    final store = scope.read<RawPagedStore<int>>();

    await store.loadFirst();
    await pumpEventQueue();
    expect(store.state.value.items, <int>[1]);
    expect(store.state.value.hasMore, isTrue);

    await store.loadMore();
    await pumpEventQueue();
    expect(store.state.value.items, <int>[1, 2]);
    expect(store.state.value.hasMore, isFalse);

    await scope.dispose();
  });

  test('RawSessionStore mirrors session state', () async {
    final session = SessionManager<String>(
      store: MemoryTokenStore(),
    );
    final scope = RawScope.root();
    scope.putLazy<RawSessionStore<String>>(
      (_) => RawSessionStore<String>(session),
    );
    final store = scope.read<RawSessionStore<String>>();

    await store.restore();
    await Future<void>.delayed(Duration.zero);

    expect(store.state.value.status, SessionStatus.signedOut);

    await scope.dispose();
    await session.dispose();
  });
}
