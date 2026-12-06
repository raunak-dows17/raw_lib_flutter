import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:raw_lib/client.dart';
import 'package:raw_lib/rawly_io.dart';

/// Resolves one query intent.
typedef TestQueryHandler = FutureOr<Object?> Function(Intent intent);

/// Produces the events for one stream intent.
typedef TestStreamHandler = Stream<Object?> Function(Intent intent);

/// A tiny Rawly server used to exercise the real WebSocket and TCP clients.
///
/// It is deliberately not the Node host: it implements just enough of the wire
/// protocol (hello/query/subscribe/unsubscribe/ack/ping) to verify framing,
/// correlation, reconnect, cursor replay, and subscription cleanup end to end.
class TestRawlyBackend {
  TestRawlyBackend({this.onQuery, this.onStream});

  /// Query resolver. Defaults to echoing the intent input.
  TestQueryHandler? onQuery;

  /// Stream resolver. A missing resolver completes the subscription.
  TestStreamHandler? onStream;

  final Map<TestPeer, _PeerState> _peers = <TestPeer, _PeerState>{};
  final Map<TestPeer, StreamSubscription<Map<String, dynamic>>> _incoming =
      <TestPeer, StreamSubscription<Map<String, dynamic>>>{};
  final List<Map<String, dynamic>> _notifications = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> hellos = <Map<String, dynamic>>[];
  final List<List<String>> acks = <List<String>>[];
  final List<String?> notificationSubscribeCursors = <String?>[];
  final List<String> subscribeIds = <String>[];
  final List<String> unsubscribed = <String>[];
  int connectionCount = 0;

  /// Attaches a transport peer.
  void attach(TestPeer peer, Stream<Map<String, dynamic>> incoming) {
    _peers[peer] = _PeerState();
    connectionCount++;
    _incoming[peer] = incoming.listen(
      (message) => _handle(peer, message),
      onError: (Object _) => _detach(peer),
      onDone: () => _detach(peer),
      cancelOnError: false,
    );
  }

  /// Publishes a notification to matching channels and records it for replay.
  void publish(Map<String, dynamic> notification) {
    final entry = <String, dynamic>{
      'id': 'n${_notifications.length + 1}',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'cursor': '${_notifications.length + 1}'.padLeft(6, '0'),
      ...notification,
    };
    _notifications.add(entry);

    for (final peer in _peers.keys.toList()) {
      final state = _peers[peer];
      if (state == null) continue;
      for (final entrySub in state.channelSubs.entries) {
        if (entrySub.value.contains(entry['channel'])) {
          _sendNotification(peer, state, entrySub.key, entry);
        }
      }
    }
  }

  /// Closes every live peer but keeps the listening socket open.
  Future<void> closeConnections() async {
    for (final peer in _peers.keys.toList()) {
      await peer.close();
      _detach(peer);
    }
  }

  Future<void> close() async {
    await closeConnections();
    for (final subscription in _incoming.values) {
      await subscription.cancel();
    }
    _incoming.clear();
  }

  void _detach(TestPeer peer) {
    final state = _peers.remove(peer);
    state?.dispose();
    final incoming = _incoming.remove(peer);
    unawaited(incoming?.cancel());
  }

  Future<void> _handle(TestPeer peer, Map<String, dynamic> message) async {
    final state = _peers[peer];
    if (state == null) return;

    switch (message['op']) {
      case 'hello':
        final auth = asJson(message['auth']) ?? <String, dynamic>{};
        hellos.add(auth);
        peer.send(<String, dynamic>{
          'rawly': 1,
          'op': 'hello',
          if (message['id'] != null) 'id': message['id'],
          'ack': auth['accessToken'] ?? 'anonymous',
        });
        return;
      case 'query':
        await _query(peer, message);
        return;
      case 'subscribe':
        await _subscribe(peer, state, message);
        return;
      case 'unsubscribe':
        final id = message['subscriptionId']?.toString();
        if (id != null) {
          unsubscribed.add(id);
          await state.cancel(id);
        }
        peer.send(<String, dynamic>{
          'rawly': 1,
          'op': 'unsubscribe',
          if (message['id'] != null) 'id': message['id'],
          if (id != null) 'subscriptionId': id,
        });
        return;
      case 'ack':
        final ids = (message['ids'] as List? ?? const <Object?>[])
            .map((id) => id.toString())
            .toList();
        acks.add(ids);
        peer.send(<String, dynamic>{
          'rawly': 1,
          'op': 'ack',
          if (message['id'] != null) 'id': message['id'],
        });
        return;
      case 'ping':
        peer.send(<String, dynamic>{
          'rawly': 1,
          'op': 'pong',
          if (message['id'] != null) 'id': message['id'],
        });
        return;
    }
  }

  Future<void> _query(TestPeer peer, Map<String, dynamic> message) async {
    final intents = <Intent>[
      for (final raw in message['intents'] as List)
        Intent.fromJson(asJson(raw) ?? <String, dynamic>{}),
    ];
    final keys = assignIntentKeys(intents);
    final results = <String, dynamic>{};

    for (var index = 0; index < intents.length; index++) {
      final intent = intents[index];
      try {
        final data = onQuery == null ? intent.input : await onQuery!(intent);
        results[keys[index]] = <String, dynamic>{'ok': true, 'data': data};
      } catch (error) {
        results[keys[index]] = <String, dynamic>{
          'ok': false,
          'error': <String, dynamic>{
            'code': 'INTERNAL_ERROR',
            'message': '$error',
          },
        };
      }
    }

    peer.send(<String, dynamic>{
      'rawly': 1,
      'op': 'query',
      if (message['id'] != null) 'id': message['id'],
      'snapshot': <String, dynamic>{
        'results': results,
        'meta': <String, dynamic>{
          'tookMs': 0,
          'executed': intents.length,
          'deduped': 0,
        },
      },
    });
  }

  Future<void> _subscribe(
    TestPeer peer,
    _PeerState state,
    Map<String, dynamic> message,
  ) async {
    final id = message['subscriptionId']?.toString() ?? generateUuidV4();
    subscribeIds.add(id);
    final channels = message['channels'];

    if (channels is List) {
      final cursor = message['cursor']?.toString();
      notificationSubscribeCursors.add(cursor);
      state.channelSubs[id] =
          channels.map((channel) => channel.toString()).toSet();
      peer.send(<String, dynamic>{
        'rawly': 1,
        'op': 'subscribe',
        if (message['id'] != null) 'id': message['id'],
        'subscriptionId': id,
      });

      final subscribed = state.channelSubs[id]!;
      for (final notification in _notifications) {
        if (!subscribed.contains(notification['channel'])) continue;
        if (cursor != null &&
            (notification['cursor'] as String).compareTo(cursor) <= 0) {
          continue;
        }
        _sendNotification(peer, state, id, notification);
      }
      return;
    }

    peer.send(<String, dynamic>{
      'rawly': 1,
      'op': 'subscribe',
      if (message['id'] != null) 'id': message['id'],
      'subscriptionId': id,
    });

    final intents = <Intent>[
      for (final raw in message['intents'] as List? ?? const <Object?>[])
        Intent.fromJson(asJson(raw) ?? <String, dynamic>{}),
    ];
    if (intents.isEmpty) {
      _sendEvent(peer, state, id, 'notifications', 'complete');
      return;
    }

    var active = intents.length;
    for (final intent in intents) {
      final stream = onStream?.call(intent) ?? const Stream<Object?>.empty();
      final subscription = stream.listen(
        (data) => _sendEvent(peer, state, id, intent.target, 'next', data),
        onError: (Object error) {
          _sendEvent(peer, state, id, intent.target, 'error', null, '$error');
        },
        onDone: () {
          active--;
          if (active == 0) {
            _sendEvent(peer, state, id, intent.target, 'complete');
          }
        },
      );
      state.addStream(id, subscription);
    }
  }

  void _sendEvent(
    TestPeer peer,
    _PeerState state,
    String id,
    String target,
    String type, [
    Object? data,
    String? error,
  ]) {
    final seq = state.nextSeq(id);
    peer.send(<String, dynamic>{
      'rawly': 1,
      'op': 'event',
      'event': <String, dynamic>{
        'subscriptionId': id,
        'target': target,
        'seq': seq,
        'type': type,
        if (data != null) 'data': data,
        if (error != null)
          'error': <String, dynamic>{
            'code': 'INTERNAL_ERROR',
            'message': error
          },
      },
    });
  }

  void _sendNotification(
    TestPeer peer,
    _PeerState state,
    String subscriptionId,
    Map<String, dynamic> notification,
  ) {
    _sendEvent(
      peer,
      state,
      subscriptionId,
      'notifications',
      'next',
      notification,
    );
  }
}

/// One connected client.
abstract interface class TestPeer {
  /// Sends one JSON message.
  void send(Map<String, dynamic> message);

  /// Closes the connection.
  Future<void> close();
}

/// A WebSocket test server.
class TestRawlyWsServer {
  TestRawlyWsServer._(this._http, this.backend, this.uri);

  final HttpServer _http;
  final TestRawlyBackend backend;

  /// Client URL.
  final Uri uri;

  /// Starts listening on an ephemeral loopback port.
  static Future<TestRawlyWsServer> start(TestRawlyBackend backend) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final server = TestRawlyWsServer._(
      http,
      backend,
      Uri(scheme: 'ws', host: '127.0.0.1', port: http.port, path: '/rawly'),
    );

    http.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      // Closed by _WebSocketPeer.close or when the server shuts down.
      // ignore: close_sinks
      final socket = await WebSocketTransformer.upgrade(request);
      final peer = _WebSocketPeer(socket);
      backend.attach(
        peer,
        socket
            .map((message) =>
                asJson(message is String ? jsonDecode(message) : message))
            .where((message) => message != null)
            .cast<Map<String, dynamic>>(),
      );
    });

    return server;
  }

  Future<void> close() async {
    await backend.close();
    await _http.close(force: true);
  }
}

/// A raw TCP test server.
class TestRawlyTcpServer {
  TestRawlyTcpServer._(this._server, this.backend, this.framing, this.uri);

  final ServerSocket _server;
  final TestRawlyBackend backend;

  /// Framing used by both sides.
  final RawTcpFraming framing;

  /// Client URL (`tcp://`).
  final Uri uri;

  /// Starts listening on an ephemeral loopback port.
  static Future<TestRawlyTcpServer> start(
    TestRawlyBackend backend, {
    RawTcpFraming framing = RawTcpFraming.ndjson,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final test = TestRawlyTcpServer._(
      server,
      backend,
      framing,
      Uri(scheme: 'tcp', host: '127.0.0.1', port: server.port),
    );

    server.listen((socket) {
      final decoder = RawTcpFrameDecoder(framing: framing);
      final incoming = StreamController<Map<String, dynamic>>();
      final peer = _TcpPeer(socket, framing, incoming);

      socket.listen(
        (chunk) {
          try {
            for (final frame in decoder.add(chunk)) {
              final message = asJson(jsonDecode(frame));
              if (message != null) incoming.add(message);
            }
          } catch (error) {
            incoming.addError(error);
            unawaited(peer.close());
          }
        },
        onDone: () => incoming.close(),
        onError: (Object error, StackTrace stackTrace) {
          incoming.addError(error, stackTrace);
        },
      );

      backend.attach(peer, incoming.stream);
    });

    return test;
  }

  Future<void> close() async {
    await backend.close();
    await _server.close();
  }
}

class _WebSocketPeer implements TestPeer {
  _WebSocketPeer(this._socket);

  final WebSocket _socket;
  bool _closed = false;

  @override
  void send(Map<String, dynamic> message) {
    if (_closed) return;
    _socket.add(jsonEncode(message));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _socket.close();
  }
}

class _TcpPeer implements TestPeer {
  _TcpPeer(this._socket, this._framing, this._incoming);

  final Socket _socket;
  final RawTcpFraming _framing;
  final StreamController<Map<String, dynamic>> _incoming;
  bool _closed = false;

  @override
  void send(Map<String, dynamic> message) {
    if (_closed) return;
    _socket.add(encodeRawTcpFrame(message, _framing));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    if (!_incoming.isClosed) await _incoming.close();
  }
}

class _PeerState {
  final Map<String, List<StreamSubscription<Object?>>> _streams =
      <String, List<StreamSubscription<Object?>>>{};
  final Map<String, Set<String>> channelSubs = <String, Set<String>>{};
  final Map<String, int> _seqs = <String, int>{};

  int nextSeq(String id) {
    final next = (_seqs[id] ?? -1) + 1;
    _seqs[id] = next;
    return next;
  }

  void addStream(String id, StreamSubscription<Object?> subscription) {
    _streams
        .putIfAbsent(id, () => <StreamSubscription<Object?>>[])
        .add(subscription);
  }

  Future<void> cancel(String id) async {
    final subscriptions =
        _streams.remove(id) ?? const <StreamSubscription<Object?>>[];
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    channelSubs.remove(id);
    _seqs.remove(id);
  }

  void dispose() {
    for (final subscriptions in _streams.values) {
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
    }
    _streams.clear();
    channelSubs.clear();
  }
}
