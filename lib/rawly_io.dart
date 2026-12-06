/// Rawly transports for platforms with `dart:io` (Android, iOS, macOS,
/// Windows, Linux).
///
/// Web apps cannot open raw TCP sockets. Use `package:raw_lib/rawly.dart`
/// (WebSocket + SSE) there.
///
/// ```dart
/// import 'package:raw_lib/rawly_io.dart';
///
/// final client = RawTcpClient(
///   config: RawSocketConfig(
///     url: Uri.parse('tls://api.example.com:9443'),
///     auth: () async => {'accessToken': await session.accessToken()},
///   ),
/// );
/// ```
library;

export 'package:raw_lib/rawly.dart';

export 'src/rawly/tcp_client.dart';
