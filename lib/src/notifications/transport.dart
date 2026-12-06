import 'dart:async';

import '../rawly/protocol.dart';
import '../rawly/socket_client.dart';
import '../rawly/sse_client.dart';
import 'notification.dart';

/// Delivers notifications to [RawNotificationCenter].
abstract interface class RawNotificationTransport {
  /// Notification stream. It may emit duplicates; the center dedupes by id.
  Stream<RawNotification> get notifications;

  /// Starts the transport.
  ///
  /// [cursor] is the newest notification the center already has. Transports
  /// that support replay resume after it so a reconnect does not re-download
  /// the whole inbox.
  Future<void> connect({String? cursor});

  /// Acknowledges read notification ids.
  Future<void> ack(List<String> ids);

  /// Stops the transport.
  Future<void> close();
}

/// A transport backed by a [RawSocketClient] notification subscription.
class RawSocketNotificationTransport implements RawNotificationTransport {
  /// Creates a socket notification transport.
  RawSocketNotificationTransport({
    required this.client,
    required this.channels,
    String? cursor,
    this.ownsClient = false,
  }) : _cursor = cursor;

  /// The socket client.
  final RawSocketClient client;

  /// Channels to subscribe to.
  final List<String> channels;

  /// Whether [close] also disposes [client].
  final bool ownsClient;

  String? _cursor;
  Stream<RawNotification>? _stream;

  @override
  Stream<RawNotification> get notifications => _stream ??= _open();

  Stream<RawNotification> _open() {
    return client
        .subscribeNotifications(channels, cursor: _cursor)
        .where((event) => event.isNext)
        .map(notificationFromEvent)
        .where((notification) => notification.id.isNotEmpty);
  }

  @override
  Future<void> connect({String? cursor}) async {
    if (cursor != null) _cursor = cursor;
    // Open the subscription before connecting so an already-open socket does
    // not miss the first events. Stream events queue until the center listens.
    _stream ??= _open();
    await client.connect();
  }

  @override
  Future<void> ack(List<String> ids) => client.ack(ids);

  @override
  Future<void> close() async {
    if (ownsClient) await client.dispose();
  }
}

/// A one-way notification transport over SSE.
///
/// SSE can receive notifications but cannot acknowledge them; pass [ackHandler]
/// when a separate HTTP or socket client handles acknowledgements.
class RawSseNotificationTransport implements RawNotificationTransport {
  /// Creates an SSE notification transport.
  RawSseNotificationTransport({
    required this.client,
    required this.channels,
    String? cursor,
    this.ackHandler,
  }) : _cursor = cursor;

  /// SSE client.
  final RawSseClient client;

  /// Channels to subscribe to.
  final List<String> channels;

  /// Optional acknowledgement handler.
  final Future<void> Function(List<String> ids)? ackHandler;

  String? _cursor;
  Stream<RawNotification>? _stream;

  @override
  Stream<RawNotification> get notifications => _stream ??= _open();

  Stream<RawNotification> _open() {
    return client
        .subscribeNotifications(channels, cursor: _cursor)
        .where((event) => event.isNext)
        .map(notificationFromEvent)
        .where((notification) => notification.id.isNotEmpty);
  }

  @override
  Future<void> connect({String? cursor}) async {
    if (cursor != null) _cursor = cursor;
  }

  @override
  Future<void> ack(List<String> ids) async {
    await ackHandler?.call(ids);
  }

  @override
  Future<void> close() async {}
}

/// Converts a Rawly stream event into a notification.
RawNotification notificationFromEvent(RawlyStreamEvent event) {
  final data = event.data;
  if (data is Map) {
    final json = data.map((key, value) => MapEntry(key.toString(), value));
    return RawNotification.fromJson(json);
  }
  return RawNotification(
    id: '${event.subscriptionId}:${event.seq}',
    channel: '',
    type: 'event',
    createdAt: DateTime.now().toUtc(),
    cursor: '${event.seq}',
    data: data,
  );
}
