# Migrating from 1.x to 2.0

1.x spoke a **generic RawQL envelope**: one `POST` to a configurable path with
`{ type, entity, data, filter, options, pipeline }`, expecting
`{ status, message, data: { type: "single" | "multiple" | "paginated" } }`.

`raw_lib` v2 does not expose such an endpoint — Rawly is deliberately not a
database proxy. 2.0 therefore replaces the transport and models.

## Quick mapping

| 1.x | 2.0 |
|---|---|
| `RawLibClient(baseUrl: …, rawqlPath: …)` | `RawLibClient(baseUrl: …, rawlyPath: '/api/rawly')` |
| `client.call(request: RawQlRequest(...))` | `client.rawly.query([Intent.read('Resource:op', input: …)])` |
| `RawQlOperation.list` | `IntentKind.read` + a `Resource:operation` target |
| `FieldFilter(field:, op:, value:)` | plain JSON input for the handler |
| `RawQlOptions(sort:, limit:, skip:)` | handler input; use `Paginator` for paging |
| `RawQlResponse.status` | `snapshot.ok(key)` / `IntentResult.ok` |
| `RawQlResponse.data` | `snapshot.data<T>(key)` / `IntentResult.unwrap()` |
| `RawQlResponse.message` | `RawLibException.message` / `toUserMessage()` |
| `tokenProvider` | `SessionManager` (or any `SessionProvider`) |
| `PaginationController<T>` | `Paginator<T>` with a `states` stream |
| `File` uploads | `Uint8List` uploads, or `io.dart` `uploadFile(file: …)` |

## Before

```dart
final client = RawLibClient(
  baseUrl: 'https://api.example.com',
  rawqlPath: '/api/rawql',
  tokenProvider: () async => token,
);

final response = await client.call<Map<String, dynamic>>(
  request: RawQlRequest(
    type: RawQlOperation.list,
    entity: 'stories',
    options: RawQlOptions(limit: 20, sort: [SortOption(field: 'updatedAt', direction: 'desc')]),
  ),
  fromJson: (json) => json,
);

if (response.status) {
  final items = (response.data as RawQlMultipleResponse).items;
}
```

## After

Declare a typed endpoint for the backend target that replaces the old query:

```dart
const storiesList = RawlyEndpoint<int, StoryPage>(
  target: 'Stories:list',
  encode: (page) => <String, dynamic>{'page': page},
  decode: StoryPage.fromJson,
);

final session = client.createSession<AuthUser>(
  store: MySecureTokenStore(),
  decodeUser: AuthUser.fromJson,
);
await session.login(email: email, password: password);

final result = await client.rawly.call(storiesList, input: 1);

switch (result) {
  case IntentSuccess(:final data):
    print(data.items);
  case IntentFailure(:final error):
    print(error.toUserMessage());
}
```

For backends that are not built on `raw_lib`, the same client handles plain REST:

```dart
final stories = await client.rest.getJson(
  '/api/stories',
  query: <String, dynamic>{'limit': 20, 'sort': '-updatedAt'},
);
```

## Notes

- Errors are no longer a `status: false` envelope. Transport problems and HTTP
  error bodies throw `RawLibException`; intent failures stay inside a successful
  snapshot as `IntentFailure`.
- Pagination state is a plain class plus a `Stream`, so it no longer requires
  Flutter's `ChangeNotifier`. Wrap it in `StreamBuilder`, Riverpod, or Bloc.
- Token storage moved out of the package: implement `TokenStore` with
  `flutter_secure_storage` (snippet in the README).
- Uploads accept bytes; `package:raw_lib/io.dart` keeps `File` ergonomics on
  non-web platforms.
