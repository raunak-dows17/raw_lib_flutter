import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/error.dart';
import 'socket_client.dart';

/// Framing used by a raw Rawly TCP/TLS connection.
///
/// Both framings are newline-free JSON payloads; they differ only in how the
/// receiver finds the boundary. `ndjson` is the default because it is easy to
/// inspect with `nc` or a proxy. `lengthPrefixed` is safer for payloads that
/// may contain newlines and is what high-throughput services usually prefer.
enum RawTcpFraming {
  /// One JSON object per line (`\n` terminated).
  ndjson,

  /// A four-byte big-endian length followed by one JSON object.
  lengthPrefixed,
}

/// Encodes one Rawly frame for [framing].
Uint8List encodeRawTcpFrame(Object? payload, RawTcpFraming framing) {
  final body = utf8.encode(jsonEncode(payload));
  if (framing == RawTcpFraming.ndjson) {
    final frame = Uint8List(body.length + 1);
    frame.setRange(0, body.length, body);
    frame[body.length] = 0x0A;
    return frame;
  }

  final frame = Uint8List(body.length + 4);
  frame[0] = (body.length >> 24) & 0xFF;
  frame[1] = (body.length >> 16) & 0xFF;
  frame[2] = (body.length >> 8) & 0xFF;
  frame[3] = body.length & 0xFF;
  frame.setRange(4, frame.length, body);
  return frame;
}

/// Incrementally decodes raw TCP frames.
///
/// A socket chunk is not a frame: one read may contain three messages or half
/// of one. Feed every chunk to [add] and dispatch the complete JSON strings it
/// returns.
class RawTcpFrameDecoder {
  /// Creates a decoder.
  RawTcpFrameDecoder({
    this.framing = RawTcpFraming.ndjson,
    this.maxFrameBytes = 1024 * 1024,
  });

  /// Frame format.
  final RawTcpFraming framing;

  /// Largest accepted payload. Oversized frames fail the connection.
  final int maxFrameBytes;

  List<int> _buffer = <int>[];

  /// Appends [chunk] and returns every complete frame it completed.
  List<String> add(List<int> chunk) {
    if (chunk.isEmpty) return const <String>[];
    _buffer = <int>[..._buffer, ...chunk];
    return framing == RawTcpFraming.ndjson
        ? _readNdjson()
        : _readLengthPrefixed();
  }

  List<String> _readNdjson() {
    final frames = <String>[];
    while (true) {
      final boundary = _buffer.indexOf(0x0A);
      if (boundary == -1) break;
      if (boundary > maxFrameBytes) {
        throw RawLibException.validation('Rawly TCP frame is too large');
      }
      final body = _buffer.sublist(0, boundary);
      _buffer = _buffer.sublist(boundary + 1);
      frames.add(utf8.decode(body));
    }
    if (_buffer.length > maxFrameBytes) {
      throw RawLibException.validation('Rawly TCP frame is too large');
    }
    return frames;
  }

  List<String> _readLengthPrefixed() {
    final frames = <String>[];
    while (_buffer.length >= 4) {
      final length = (_buffer[0] << 24) |
          (_buffer[1] << 16) |
          (_buffer[2] << 8) |
          _buffer[3];
      if (length < 0 || length > maxFrameBytes) {
        throw RawLibException.validation('Rawly TCP frame is too large');
      }
      if (_buffer.length < 4 + length) break;
      final body = _buffer.sublist(4, 4 + length);
      _buffer = _buffer.sublist(4 + length);
      frames.add(utf8.decode(body));
    }
    return frames;
  }
}

/// Options for a raw TCP/TLS [RawTcpConnection].
class RawTcpOptions {
  /// Creates TCP options.
  const RawTcpOptions({
    this.framing = RawTcpFraming.ndjson,
    this.maxFrameBytes = 1024 * 1024,
    this.connectTimeout = const Duration(seconds: 10),
    this.allowInsecureTls = false,
  });

  /// Frame format. It must match the server.
  final RawTcpFraming framing;

  /// Largest accepted frame.
  final int maxFrameBytes;

  /// Socket connection timeout.
  final Duration connectTimeout;

  /// Accept invalid or self-signed TLS certificates.
  ///
  /// This exists for local development only. Never enable it in a release
  /// build: it removes the identity guarantee of TLS and allows interception.
  final bool allowInsecureTls;
}

/// A [RawSocketConnection] over a raw TCP or TLS socket.
///
/// Pass one to [RawSocketClient] through a connection factory, or use
/// [RawTcpClient] which wires it up for you:
///
/// ```dart
/// final client = RawTcpClient(
///   config: RawSocketConfig(
///     url: Uri.parse('tls://api.example.com:9443'),
///     auth: () async => {'accessToken': await session.accessToken()},
///   ),
/// );
/// ```
class RawTcpConnection implements RawSocketConnection {
  RawTcpConnection._(this._socket, this._options)
      : _decoder = RawTcpFrameDecoder(
          framing: _options.framing,
          maxFrameBytes: _options.maxFrameBytes,
        );

  final Socket _socket;
  final RawTcpOptions _options;
  final RawTcpFrameDecoder _decoder;
  // Closed by _onDone or close().
  // ignore: close_sinks
  final StreamController<Object?> _messages =
      StreamController<Object?>.broadcast();
  final Completer<void> _ready = Completer<void>();

  StreamSubscription<Uint8List>? _subscription;
  bool _closed = false;

  /// Opens a TCP (`tcp://`) or TLS (`tls://`) connection.
  static Future<RawTcpConnection> connect(
    Uri uri, {
    RawTcpOptions options = const RawTcpOptions(),
  }) async {
    final secure = switch (uri.scheme) {
      'tcp' => false,
      'tls' || 'ssl' => true,
      _ => throw RawLibException.validation(
          'RawTcpConnection expects a tcp:// or tls:// URI, got ${uri.scheme}://',
        ),
    };
    if (!uri.hasPort || uri.port <= 0 || uri.port > 65535) {
      throw RawLibException.validation(
        'RawTcpConnection needs an explicit port, for example tls://host:9443',
      );
    }
    if (uri.host.isEmpty) {
      throw RawLibException.validation('RawTcpConnection needs a host');
    }

    // Owned by the returned connection, which closes it.
    // ignore: close_sinks
    final Socket socket;
    if (secure) {
      socket = await SecureSocket.connect(
        uri.host,
        uri.port,
        timeout: options.connectTimeout,
        onBadCertificate:
            options.allowInsecureTls ? (X509Certificate _) => true : null,
      );
    } else {
      socket = await Socket.connect(
        uri.host,
        uri.port,
        timeout: options.connectTimeout,
      );
    }

    final connection = RawTcpConnection._(socket, options);
    connection._start();
    return connection;
  }

  void _start() {
    _socket.setOption(SocketOption.tcpNoDelay, true);
    _subscription = _socket.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
    if (!_ready.isCompleted) _ready.complete();
  }

  void _onData(Uint8List chunk) {
    try {
      for (final frame in _decoder.add(chunk)) {
        final message = jsonDecode(frame);
        if (!_messages.isClosed) _messages.add(message);
      }
    } catch (error, stackTrace) {
      _fail(
        error is RawLibException
            ? error
            : RawLibException.decoding(
                'Rawly sent a malformed TCP frame',
                cause: error,
              ),
        stackTrace,
      );
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    _fail(
      RawLibException.network('Rawly TCP connection failed', cause: error),
      stackTrace,
    );
  }

  void _onDone() {
    _closed = true;
    if (!_ready.isCompleted) _ready.complete();
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  void _fail(RawLibException error, StackTrace stackTrace) {
    _closed = true;
    if (!_ready.isCompleted) _ready.completeError(error, stackTrace);
    if (!_messages.isClosed) {
      _messages.addError(error, stackTrace);
      unawaited(_messages.close());
    }
    _socket.destroy();
  }

  @override
  Future<void> get ready => _ready.future;

  @override
  Stream<Object?> get messages => _messages.stream;

  @override
  Future<void> send(Object? message) async {
    if (_closed) {
      throw RawLibException.network('Rawly TCP connection is closed');
    }
    // Do not flush per message: concurrent flush() calls on an IOSink race and
    // can drop or interleave frames. Socket errors still surface through the
    // stream listener inside the connection.
    _socket.add(encodeRawTcpFrame(message, _options.framing));
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    _socket.destroy();
    if (!_messages.isClosed) await _messages.close();
  }

  @override
  bool get isOpen => !_closed;
}

/// A reconnecting Rawly client over raw TCP or TLS.
///
/// It is [RawSocketClient] with the transport swapped, so request correlation,
/// subscriptions, heartbeats, backoff, resubscribe, auth, and backpressure all
/// behave exactly like the WebSocket client.
class RawTcpClient extends RawSocketClient {
  /// Creates a TCP/TLS client.
  // ignore: use_super_parameters
  RawTcpClient({
    required RawSocketConfig config,
    RawTcpOptions options = const RawTcpOptions(),
  }) : super(
          config: config,
          connectionFactory: (uri) =>
              RawTcpConnection.connect(uri, options: options),
        );
}
