import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

class _User {
  const _User(this.id);

  factory _User.fromJson(Object? json) {
    final map = asJson(json) ?? const <String, dynamic>{};
    return _User(map['id']! as String);
  }

  final String id;
}

const RawlyEndpoint<Object, _User> _userMe = RawlyEndpoint<Object, _User>(
  target: 'User:me',
  decode: _User.fromJson,
);

const RawlyEndpoint<Object, List<String>> _tags =
    RawlyEndpoint<Object, List<String>>(
  target: 'Stories:tags',
  decode: _decodeTags,
);

List<String> _decodeTags(Object? json) {
  final list = asJsonList(json) ?? const <Object?>[];
  return list.map((item) => item.toString()).toList();
}

void main() {
  test('assigns handle keys exactly like the backend', () async {
    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(
        rawlySnapshotJson(results: <String, Object?>{
          'User:me': intentOk(<String, dynamic>{'id': 'user-1'}),
          'Stories:tags': intentOk(<Object>['a']),
          'Stories:tags#2': intentOk(<Object>['b']),
        }),
      ),
      requests: requests,
    );

    final batch = client.rawly.batch();
    final me = batch.add(_userMe);
    final firstTags = batch.add(_tags);
    final secondTags = batch.add(_tags);

    expect(batch.length, 3);

    await batch.execute();

    expect(me.key, 'User:me');
    expect(firstTags.key, 'Stories:tags');
    expect(secondTags.key, 'Stories:tags#2');
    expect(requests.single.json?['intents'], hasLength(3));
  });

  test('decodes each handle with its own decoder', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(
        rawlySnapshotJson(results: <String, Object?>{
          'me': intentOk(<String, dynamic>{'id': 'user-1'}),
          'tags': intentOk(<Object>['fantasy']),
        }),
      ),
    );

    final batch = client.rawly.batch();
    final meHandle = batch.add(_userMe, key: 'me');
    final tagsHandle = batch.add(_tags, key: 'tags');

    final snapshot = await batch.execute();

    expect(batch.result(meHandle, snapshot).unwrap().id, 'user-1');
    expect(batch.result(tagsHandle, snapshot).unwrap(), <String>['fantasy']);
  });

  test('surfaces a failed intent through its handle', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(
        rawlySnapshotJson(results: <String, Object?>{
          'me': intentError('UNAUTHORIZED', 'Sign in to continue'),
        }),
      ),
    );

    final batch = client.rawly.batch();
    final handle = batch.add(_userMe, key: 'me');

    final snapshot = await batch.execute();
    final result = batch.result(handle, snapshot);

    expect(result.ok, isFalse);
    expect(result.error?.isUnauthorized, isTrue);
  });

  test('returns BAD_RESPONSE when the snapshot lost a key', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(rawlySnapshotJson()),
    );

    final batch = client.rawly.batch();
    final handle = batch.add(_userMe, key: 'me');

    final snapshot = await batch.execute();

    expect(batch.result(handle, snapshot).error?.code, 'BAD_RESPONSE');
  });

  test('rejects an empty batch', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(rawlySnapshotJson()),
    );

    await expectLater(
      client.rawly.batch().execute(),
      throwsA(isA<RawLibException>()),
    );
  });

  test('clear() empties the batch', () {
    final client = mockRawLibClient(
      (request) => jsonResponse(rawlySnapshotJson()),
    );

    final batch = client.rawly.batch()
      ..add(_userMe)
      ..clear();

    expect(batch.isEmpty, isTrue);
  });
}
