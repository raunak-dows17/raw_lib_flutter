/// `raw_lib` — a Flutter and Dart client SDK for `raw_lib` Node backends and
/// any REST API.
///
/// The package is transport-first and platform-neutral: the core never imports
/// `dart:io` or Flutter, so it runs on Android, iOS, web, macOS, Windows, and
/// Linux, and in plain Dart servers and scripts.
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
export 'src/models/auth.dart';
export 'src/models/error.dart';
export 'src/models/intent.dart';
export 'src/models/json.dart';
export 'src/models/page.dart';
export 'src/models/result.dart';
export 'src/models/snapshot.dart';
export 'src/models/upload.dart';
export 'src/pagination/paginator.dart';
export 'src/utils/uuid.dart';
