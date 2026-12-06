/// Rawly transport protocol and socket client.
///
/// ```dart
/// final socket = RawSocketClient(
///   config: RawSocketConfig(url: Uri.parse('wss://api.example.com/rawly')),
/// );
/// ```
library;

export 'src/rawly/protocol.dart';
export 'src/rawly/socket_client.dart';
export 'src/rawly/sse_client.dart';
