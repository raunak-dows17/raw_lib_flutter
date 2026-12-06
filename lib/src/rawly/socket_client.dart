import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../client/cancel.dart';
import '../models/error.dart';
import '../models/intent.dart';
import '../models/json.dart';
import '../models/snapshot.dart';
import '../state/readable.dart';
import '../state/value.dart';
import '../utils/uuid.dart';
import 'protocol.dart';

/// Lifecycle of a Rawly socket connection.
enum RawSocketState {
  disconnected,
  connecting,
  connected,
  reconnecting,
  closing,
}

/// Configuration for [RawSocketClient].
class RawSocketConfig {
  /// Creates a socket configuration.
  const RawSocketConfig({
    required this.url,
    this.connectTimeout = const Duration(seconds: 10),
    this.requestTimeout = const Duration(seconds: 20),
    this.heartbeatInterval = const Duration(seconds: 20),
    this.initialReconnectDelay = const Duration(milliseconds: 500),
    this.maxReconnectDelay = const Duration(seconds: 30),
    this.maxReconnectAttempts = 8,
    this.maxQueue = 100,
    this.ticket,
  });

  /// WebSocket URL (`ws://` or `wss://`).
  final Uri url;

  /// Connection timeout.
  final Duration connectTimeout;

  /// Default request timeout.
  final Duration requestTimeout;

  /// Ping interval. Set to [Duration.zero] to disable heartbeats.
  final Duration heartbeatInterval;

  /// First reconnect delay.
  final Duration initialReconnectDelay;

  /// Maximum reconnect delay.
  final Duration maxReconnectDelay;

  /// Maximum reconnect attempts before subscriptions fail. Use `0` for unlimited.
  final int maxReconnectAttempts;

  /// Maximum number of queued requests while reconnecting.
  final int maxQueue;

  /// Returns a short-lived ticket to append to the WebSocket URL.
  final Future<String?> Function()? ticket;
}

/// A message channel used by [RawSocketClient].
///
/// `WebSocketRawSocketConnection` is the production adapter. Tests and custom
/// transports can implement this interface.
abstract interface class RawSocketConnection {
  /// Completes when the connection is open.
  Future<void> get ready;

  /// Decoded JSON messages from the peer.
  Stream<Object?> get messages;

  /// Sends one JSON message.
  Future<void> send(Object? message);

  /// Closes the connection.
  Future<void> close([int? code, String? reason]);

  /// True until the connection is closed.
  bool get isOpen;
}

/// A [RawSocketConnection] backed by `WebSocketChannel`.
class WebSocketRawSocketConnection implements RawSocketConnection {
  WebSocketRawSocketConnection(this._channel);

  final WebSocketChannel _channel;
  bool _closed = false;

  /// Connects to [uri].
  factory WebSocketRawSocketConnection.connect(Uri uri) {
    return WebSocketRawSocketConnection(WebSocketChannel.connect(uri));
  }

  @override
  Future<void> get ready => _channel.ready;

  @override
  Stream<Object?> get messages => _channel.stream.map((message) {
        if (message is String) return jsonDecode(message);
        return message;
      });

  @override
  Future<void> send(Object? message) async {
    _channel.sink.add(jsonEncode(message));
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (_closed) return;
    _closed = true;
    await _channel.sink.close(code, reason);
  }

  @override
  bool get isOpen => !_closed;
}

/// Creates a socket connection for a URI.
typedef RawSocketConnectionFactory = Future<RawSocketConnection> Function(
    Uri uri);

/// A reconnecting Rawly client over WebSocket.
///
/// It supports request/response correlation, stream subscriptions, heartbeat,
/// reconnect with jittered backoff, and notification subscriptions. Raw TCP is
/// added by a separate IO-only connection adapter.
class RawSocketClient {
  /// Creates a socket client.
  RawSocketClient({
    required this.config,
    RawSocketConnectionFactory? connectionFactory,
    this.session,
  }) : _connectionFactory = connectionFactory ??
            ((uri) async => WebSocketRawSocketConnection.connect(uri));

  /// Socket configuration.
  final RawSocketConfig config;

  /// Optional session provider used to obtain a ticket or reconnect after auth.
  final Object? session;

  final RawSocketConnectionFactory _connectionFactory;
  final RawValue<RawSocketState> _state =
      RawValue(RawSocketState.disconnected, debugName: 'socketState');
  final StreamController<RawSocketState> _stateController =
      StreamController<RawSocketState>.broadcast();

  final Map<String, Completer<RawlyWireResponse>> _pending =
      <String, Completer<RawlyWireResponse>>{};
  final Map<String, _SocketSubscription> _subscriptions =
      <String, _SocketSubscription>{};

  RawSocketConnection? _connection;
  StreamSubscription<Object?>? _messageSubscription;
  Future<void>? _connectFuture;
  Timer? _heartbeat;
  Timer? _reconnectTimer;
  DateTime _lastPong = DateTime.now();
  int _reconnectAttempt = 0;
  bool _manualClose = false;
  bool _disposed = false;

  /// Current connection state.
  Readable<RawSocketState> get state => _state;

  /// State changes.
  Stream<RawSocketState> get states => _stateController.stream;

  /// True while the socket is open.
  bool get isConnected => _state.value == RawSocketState.connected;

  /// Connects, sharing an in-flight connection attempt.
  Future<void> connect() {
    if (_disposed) {
      return Future<void>.error(
        const RawLibException(
          code: 'ADAPTER_ERROR',
          message: 'RawSocketClient is disposed',
        ),
      );
    }
    if (isConnected) return Future<void>.value();
    final pending = _connectFuture;
    if (pending != null) return pending;

    final completer = Completer<void>();
    _connectFuture = completer.future;
    unawaited(_performConnect(completer));
    return completer.future;
  }

  Future<void> _performConnect(Completer<void> completer) async {
    _setState(RawSocketState.connecting);
    try {
      final uri = await _connectionUri();
      final connection =
          await _connectionFactory(uri).timeout(config.connectTimeout);
      await connection.ready.timeout(config.connectTimeout);
      if (_disposed) {
        await connection.close();
        completer.completeError(
          const RawLibException(
            code: 'ADAPTER_ERROR',
            message: 'RawSocketClient was disposed while connecting',
          ),
        );
        return;
      }

      _connection = connection;
      _messageSubscription = connection.messages.listen(
        _onMessage,
        onError: _onSocketError,
        onDone: _onSocketDone,
        cancelOnError: false,
      );
      _lastPong = DateTime.now();
      _startHeartbeat();
      _setState(RawSocketState.connected);
      _reconnectAttempt = 0;
      completer.complete();
      await _resubscribeAll();
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(
          _asRawLibException(error, stackTrace),
          stackTrace,
        );
      }
      _scheduleReconnect();
    } finally {
      _connectFuture = null;
    }
  }

  /// Disconnects and fails all pending requests.
  Future<void> disconnect() async {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _setState(RawSocketState.closing);
    _heartbeat?.cancel();
    _heartbeat = null;
    await _messageSubscription?.cancel();
    _messageSubscription = null;
    await _connection?.close(1000, 'client disconnect');
    _connection = null;
    _failPending(
      const RawLibException(
        code: 'NETWORK_ERROR',
        message: 'Rawly socket disconnected',
      ),
    );
    _setState(RawSocketState.disconnected);
    _manualClose = false;
  }

  /// Sends a query and waits for its snapshot.
  Future<Snapshot> query(
    List<Intent> intents, {
    RawLibCancelToken? cancelToken,
  }) async {
    final response = await _request(
      RawlyWireRequest.query(intents),
      cancelToken: cancelToken,
    );
    if (response.error != null) throw response.error!;
    final snapshot = response.snapshot;
    if (snapshot == null) {
      throw RawLibException.badResponse(
          'Rawly socket response had no snapshot');
    }
    return snapshot;
  }

  /// Subscribes to stream intents.
  Stream<RawlyStreamEvent> subscribe(List<Intent> intents) {
    return _openSubscription(
      intents: intents,
      channels: null,
      requestFactory: (id) => RawlyWireRequest.subscribeIntents(
        intents,
        id: id,
        subscriptionId: id,
      ),
    );
  }

  /// Subscribes to notification channels.
  Stream<RawlyStreamEvent> subscribeNotifications(
    List<String> channels, {
    String? cursor,
  }) {
    return _openSubscription(
      intents: null,
      channels: channels,
      cursor: cursor,
      requestFactory: (id) => RawlyWireRequest.subscribeNotifications(
        channels,
        id: id,
        subscriptionId: id,
        cursor: cursor,
      ),
    );
  }

  /// Acknowledges notification ids.
  Future<void> ack(List<String> ids) async {
    final response = await _request(RawlyWireRequest.ack(ids));
    if (response.error != null) throw response.error!;
  }

  /// Closes the client and every subscription.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final subscription in _subscriptions.values) {
      await subscription.controller.close();
    }
    _subscriptions.clear();
    await disconnect();
    await _stateController.close();
    _state.dispose();
  }

  Stream<RawlyStreamEvent> _openSubscription({
    required List<Intent>? intents,
    required List<String>? channels,
    required RawlyWireRequest Function(String id) requestFactory,
    String? cursor,
  }) {
    final id = generateUuidV4();
    final subscription = _SocketSubscription(
      id: id,
      intents: intents,
      channels: channels,
      cursor: cursor,
      requestFactory: requestFactory,
    );
    subscription.onCancel = () => unawaited(_unsubscribe(id));
    _subscriptions[id] = subscription;
    unawaited(_startSubscription(subscription));
    return subscription.controller.stream;
  }

  Future<void> _unsubscribe(String id) async {
    _subscriptions.remove(id);
    if (!isConnected) return;
    try {
      await _request(RawlyWireRequest.unsubscribe(id));
    } catch (_) {
      // The connection may already be gone.
    }
  }

  Future<void> _startSubscription(_SocketSubscription subscription) async {
    try {
      final request = subscription.requestFactory(subscription.id);
      await _request(request);
    } catch (error, stackTrace) {
      final exception = _asRawLibException(error, stackTrace);
      if (!subscription.controller.isClosed) {
        subscription.controller.addError(exception, stackTrace);
        await subscription.controller.close();
      }
      _subscriptions.remove(subscription.id);
    }
  }

  Future<RawlyWireResponse> _request(
    RawlyWireRequest request, {
    RawLibCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw RawLibException.cancelled();
    }
    await connect();
    final connection = _connection;
    if (connection == null || !connection.isOpen) {
      throw RawLibException.network('Rawly socket is not connected');
    }

    final id = request.id ?? generateUuidV4();
    final completer = Completer<RawlyWireResponse>();
    _pending[id] = completer;
    final message = RawlyWireRequest(
      id: id,
      op: request.op,
      intents: request.intents,
      subscriptionId: request.subscriptionId,
      channels: request.channels,
      cursor: request.cursor,
      ids: request.ids,
      auth: request.auth,
      event: request.event,
    );

    try {
      await connection.send(message.toJson());
    } catch (error, stackTrace) {
      _pending.remove(id);
      throw _asRawLibException(error, stackTrace);
    }

    final timeout = Timer(config.requestTimeout, () {
      final pending = _pending.remove(id);
      if (pending != null && !pending.isCompleted) {
        pending.completeError(
          RawLibException.timeout(
            'Rawly request timed out after ${config.requestTimeout.inMilliseconds}ms',
          ),
        );
      }
    });

    try {
      return await completer.future;
    } finally {
      timeout.cancel();
      _pending.remove(id);
    }
  }

  Future<Uri> _connectionUri() async {
    final ticket = await config.ticket?.call();
    if (ticket == null || ticket.isEmpty) return config.url;
    return config.url.replace(
      queryParameters: <String, String>{
        ...config.url.queryParameters,
        'ticket': ticket,
      },
    );
  }

  void _onMessage(Object? message) {
    late final RawlyWireResponse response;
    try {
      response = RawlyWireResponse.decode(message);
    } catch (_) {
      return;
    }

    if (response.op == RawlyWireOp.pong) {
      _lastPong = DateTime.now();
      return;
    }

    final event = response.event;
    if (event != null) {
      final subscription = _subscriptions[event.subscriptionId];
      if (subscription == null) return;
      final data = event.data;
      if (data is Json) {
        final cursor = data['cursor'];
        if (cursor is String) subscription.cursor = cursor;
      }
      if (!subscription.controller.isClosed) {
        subscription.controller.add(event);
      }
      if (event.type == 'complete' || event.type == 'error') {
        unawaited(subscription.controller.close());
        _subscriptions.remove(event.subscriptionId);
      }
      return;
    }

    final id = response.id;
    if (id == null) return;
    final pending = _pending.remove(id);
    if (pending != null && !pending.isCompleted) {
      if (response.error != null) {
        pending.completeError(response.error!);
      } else {
        pending.complete(response);
      }
    }
  }

  void _onSocketError(Object error, StackTrace stackTrace) {
    _failPending(_asRawLibException(error, stackTrace));
    _scheduleReconnect();
  }

  void _onSocketDone() {
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _manualClose) return;
    if (_connection == null && _reconnectTimer != null) return;
    _reconnectAttempt++;
    if (config.maxReconnectAttempts > 0 &&
        _reconnectAttempt > config.maxReconnectAttempts) {
      final error = RawLibException.network(
        'Rawly socket reconnect attempts exhausted',
      );
      _failPending(error);
      for (final subscription in _subscriptions.values) {
        if (!subscription.controller.isClosed) {
          subscription.controller.addError(error);
          unawaited(subscription.controller.close());
        }
      }
      _subscriptions.clear();
      _setState(RawSocketState.disconnected);
      return;
    }

    _setState(RawSocketState.reconnecting);
    final delay = _reconnectDelay(_reconnectAttempt);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      unawaited(connect().catchError((Object _) {}));
    });
  }

  Duration _reconnectDelay(int attempt) {
    final multiplier = 1 << (attempt - 1).clamp(0, 10);
    final millis = config.initialReconnectDelay.inMilliseconds * multiplier;
    final capped = millis.clamp(
      config.initialReconnectDelay.inMilliseconds,
      config.maxReconnectDelay.inMilliseconds,
    );
    final jitter =
        (capped * 0.2 * (DateTime.now().microsecond / 1000000)).round();
    return Duration(milliseconds: capped + jitter);
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    if (config.heartbeatInterval <= Duration.zero) return;
    _heartbeat = Timer.periodic(config.heartbeatInterval, (_) {
      if (!isConnected) return;
      if (DateTime.now().difference(_lastPong) >
          config.heartbeatInterval * 2.5) {
        unawaited(_connection?.close(1001, 'heartbeat timeout'));
        return;
      }
      final connection = _connection;
      if (connection != null && connection.isOpen) {
        unawaited(connection.send(RawlyWireRequest.ping().toJson()));
      }
    });
  }

  Future<void> _resubscribeAll() async {
    for (final subscription in _subscriptions.values.toList()) {
      if (subscription.controller.isClosed) {
        _subscriptions.remove(subscription.id);
        continue;
      }
      final request = subscription.requestFactory(subscription.id);
      try {
        await _request(request);
      } catch (error, stackTrace) {
        if (!subscription.controller.isClosed) {
          subscription.controller.addError(
            _asRawLibException(error, stackTrace),
            stackTrace,
          );
        }
      }
    }
  }

  void _failPending(RawLibException error) {
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.completeError(error);
    }
    _pending.clear();
  }

  void _setState(RawSocketState next) {
    if (_state.value == next) return;
    _state.value = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  RawLibException _asRawLibException(Object error, [StackTrace? stackTrace]) {
    if (error is RawLibException) return error;
    return RawLibException.network(
      error.toString(),
      cause: error,
    );
  }
}

class _SocketSubscription {
  _SocketSubscription({
    required this.id,
    required this.intents,
    required this.channels,
    required this.requestFactory,
    this.cursor,
  });

  final String id;
  final List<Intent>? intents;
  final List<String>? channels;
  final RawlyWireRequest Function(String id) requestFactory;
  String? cursor;
  // The controller is closed when the subscription completes or the client is
  // disposed; cancelling the listener unsubscribes on the server.
  // ignore: close_sinks
  late final StreamController<RawlyStreamEvent> controller =
      StreamController<RawlyStreamEvent>(
    onCancel: () {
      onCancel?.call();
    },
  );

  /// Called when the consumer cancels the stream.
  void Function()? onCancel;
}

/// An in-memory connection for tests.
class MemoryRawSocketConnection implements RawSocketConnection {
  // The controller is closed by [close].
  // ignore: close_sinks
  final StreamController<Object?> _messages =
      StreamController<Object?>.broadcast();
  final Completer<void> _ready = Completer<void>();

  /// Messages sent by the client.
  final List<Object?> sent = <Object?>[];

  bool _closed = false;

  /// Marks the connection open.
  void open() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Emits a decoded server message.
  void emit(Object? message) => _messages.add(message);

  @override
  Future<void> get ready => _ready.future;

  @override
  Stream<Object?> get messages => _messages.stream;

  @override
  Future<void> send(Object? message) async {
    sent.add(message);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (_closed) return;
    _closed = true;
    if (!_ready.isCompleted) _ready.complete();
    await _messages.close();
  }

  @override
  bool get isOpen => !_closed;
}
