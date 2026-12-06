/// `raw_lib` — a Flutter client SDK for `raw_lib` Node backends and any REST
/// API, with a reactive store, dependency injection, and a typed router.
///
/// ```dart
/// final client = RawLibClient(
///   baseUrl: 'https://api.example.com',
///   session: session,
/// );
///
/// // raw_lib Node backend (Rawly intents)
/// final snapshot = await client.rawly.query(<Intent>[
///   Intent.read('User:me', key: 'me'),
///   Intent.read('Stories:list', input: <String, dynamic>{'page': 1}),
/// ]);
///
/// // any REST backend
/// final health = await client.rest.getJson('/api/health');
/// ```
///
/// The app framework is available from the same import:
///
/// ```dart
/// class CounterStore extends RawStore {
///   final count = 0.obs;
///   void increment() => count.value++;
/// }
///
/// RawBuilder(
///   builder: (context) {
///     final counter = RawScopeProvider.of(context).read<CounterStore>();
///     return Text('${counter.count.value}');
///   },
/// )
/// ```
///
/// See `package:raw_lib/io.dart` for file uploads on non-web platforms and
/// `package:raw_lib/testing.dart` for mocks and fixtures.
library;

export 'src/auth/auth_api.dart';
export 'src/auth/session_manager.dart';
export 'src/auth/session_provider.dart';
export 'src/auth/token_store.dart';
export 'src/client/cache.dart';
export 'src/client/cancel.dart';
export 'src/client/config.dart';
export 'src/client/decode.dart';
export 'src/client/http.dart';
export 'src/client/logging.dart';
export 'src/client/raw_lib_client.dart';
export 'src/client/rawly_client.dart';
export 'src/client/request.dart';
export 'src/client/rest_client.dart';
export 'src/client/retry.dart';
export 'src/client/upload_client.dart';
export 'src/endpoints/batch.dart';
export 'src/endpoints/rawly_endpoint.dart';
export 'src/endpoints/rest_endpoint.dart';
export 'src/flutter/app.dart';
export 'src/flutter/async_builder.dart';
export 'src/flutter/builder.dart';
export 'src/flutter/listener.dart';
export 'src/flutter/messenger.dart';
export 'src/flutter/scope_provider.dart';
export 'src/models/auth.dart';
export 'src/models/error.dart';
export 'src/models/intent.dart';
export 'src/models/json.dart';
export 'src/models/page.dart';
export 'src/models/result.dart';
export 'src/models/snapshot.dart';
export 'src/models/upload.dart';
export 'src/notifications/center.dart';
export 'src/notifications/notification.dart';
export 'src/notifications/transport.dart';
export 'src/pagination/paginator.dart';
export 'src/rawly/protocol.dart';
export 'src/rawly/socket_client.dart';
export 'src/rawly/sse_client.dart';
export 'src/router/nav.dart';
export 'src/router/raw_router.dart';
export 'src/router/route_information_parser.dart';
export 'src/router/route_pattern.dart';
export 'src/router/router_delegate.dart';
export 'src/state/action.dart';
export 'src/state/async_value.dart';
export 'src/state/cancellation.dart';
export 'src/state/command.dart';
export 'src/state/computed.dart';
export 'src/state/disposable.dart';
export 'src/state/effect.dart';
export 'src/state/errors.dart';
export 'src/state/observer.dart';
export 'src/state/rawlib.dart';
export 'src/state/readable.dart'
    hide rawTrackingContext, setRawTrackingContext, trackRawDependency;
export 'src/state/recorder.dart';
export 'src/state/scope.dart';
export 'src/state/store.dart';
export 'src/state/tracker.dart';
export 'src/state/transaction.dart';
export 'src/state/value.dart';
export 'src/state/worker.dart';
export 'src/storage/core.dart';
export 'src/storage/memory.dart';
export 'src/utils/uuid.dart';
