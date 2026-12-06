import 'dart:convert';

import '../models/error.dart';
import '../models/intent.dart';
import '../models/json.dart';
import '../models/snapshot.dart';

/// Rawly wire protocol version.
const int rawlyProtocolVersion = 1;

/// Operations understood by every Rawly transport.
enum RawlyWireOp {
  hello('hello'),
  query('query'),
  subscribe('subscribe'),
  unsubscribe('unsubscribe'),
  event('event'),
  ack('ack'),
  ping('ping'),
  pong('pong');

  const RawlyWireOp(this.wire);

  final String wire;

  static RawlyWireOp fromWire(Object? value) {
    final text = value?.toString();
    for (final op in RawlyWireOp.values) {
      if (op.wire == text) return op;
    }
    throw RawLibException.validation(
        'Unsupported Rawly wire operation: $value');
  }
}

/// One event from a Rawly stream or notification subscription.
class RawlyStreamEvent {
  /// Creates an event.
  const RawlyStreamEvent({
    required this.subscriptionId,
    required this.target,
    required this.seq,
    required this.type,
    this.data,
    this.error,
  });

  /// Reads an event from JSON.
  factory RawlyStreamEvent.fromJson(Json json) {
    final errorJson = asJson(json['error']);
    return RawlyStreamEvent(
      subscriptionId: (json['subscriptionId'] ?? '').toString(),
      target: (json['target'] ?? '').toString(),
      seq: _asInt(json['seq']) ?? 0,
      type: (json['type'] ?? 'next').toString(),
      data: json['data'],
      error: errorJson == null ? null : RawLibException.fromJson(errorJson),
    );
  }

  /// The subscription id assigned by the server.
  final String subscriptionId;

  /// The intent target or `notifications`.
  final String target;

  /// Monotonic sequence within the subscription.
  final int seq;

  /// `next`, `error`, or `complete`.
  final String type;

  /// Event payload.
  final Object? data;

  /// Failure for an `error` event.
  final RawLibException? error;

  /// True for a normal event.
  bool get isNext => type == 'next';

  /// True when the subscription completed.
  bool get isComplete => type == 'complete';

  /// True when the event is an error.
  bool get isError => type == 'error';

  /// Serializes the event.
  Json toJson() => <String, dynamic>{
        'subscriptionId': subscriptionId,
        'target': target,
        'seq': seq,
        'type': type,
        if (data != null) 'data': jsonSafe(data),
        if (error != null) 'error': error!.toJson(),
      };

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

/// A transport-neutral request.
class RawlyWireRequest {
  /// Creates a request.
  const RawlyWireRequest({
    this.id,
    required this.op,
    this.intents,
    this.subscriptionId,
    this.channels,
    this.cursor,
    this.ids,
    this.auth,
    this.event,
  });

  /// An authentication handshake used by raw TCP/TLS transports.
  factory RawlyWireRequest.hello(Json auth, {String? id}) {
    return RawlyWireRequest(
      id: id,
      op: RawlyWireOp.hello,
      auth: auth,
    );
  }

  /// A query request.
  factory RawlyWireRequest.query(List<Intent> intents, {String? id}) {
    return RawlyWireRequest(id: id, op: RawlyWireOp.query, intents: intents);
  }

  /// An intent subscription request.
  factory RawlyWireRequest.subscribeIntents(
    List<Intent> intents, {
    String? id,
    String? subscriptionId,
  }) {
    return RawlyWireRequest(
      id: id,
      op: RawlyWireOp.subscribe,
      intents: intents,
      subscriptionId: subscriptionId,
    );
  }

  /// A notification subscription request.
  factory RawlyWireRequest.subscribeNotifications(
    List<String> channels, {
    String? id,
    String? subscriptionId,
    String? cursor,
  }) {
    return RawlyWireRequest(
      id: id,
      op: RawlyWireOp.subscribe,
      channels: channels,
      subscriptionId: subscriptionId,
      cursor: cursor,
    );
  }

  /// An acknowledgement request.
  factory RawlyWireRequest.ack(List<String> ids, {String? id}) {
    return RawlyWireRequest(id: id, op: RawlyWireOp.ack, ids: ids);
  }

  /// An unsubscribe request.
  factory RawlyWireRequest.unsubscribe(String subscriptionId, {String? id}) {
    return RawlyWireRequest(
      id: id,
      op: RawlyWireOp.unsubscribe,
      subscriptionId: subscriptionId,
    );
  }

  /// A ping request.
  factory RawlyWireRequest.ping({String? id}) {
    return RawlyWireRequest(id: id, op: RawlyWireOp.ping);
  }

  /// Correlation id.
  final String? id;

  /// Wire operation.
  final RawlyWireOp op;

  /// Intents for query or subscribe.
  final List<Intent>? intents;

  /// Subscription id for unsubscribe.
  final String? subscriptionId;

  /// Notification channels.
  final List<String>? channels;

  /// Replay cursor.
  final String? cursor;

  /// Notification ids for ack.
  final List<String>? ids;

  /// Authentication payload used by raw TCP sockets.
  final Json? auth;

  /// Inbound event payload.
  final Json? event;

  /// Serializes the request.
  Json toJson() => <String, dynamic>{
        'rawly': rawlyProtocolVersion,
        if (id != null) 'id': id,
        'op': op.wire,
        if (intents != null)
          'intents': intents!.map((intent) => intent.toJson()).toList(),
        if (subscriptionId != null) 'subscriptionId': subscriptionId,
        if (channels != null) 'channels': channels,
        if (cursor != null) 'cursor': cursor,
        if (ids != null) 'ids': ids,
        if (auth != null) 'auth': jsonSafe(auth!),
        if (event != null) 'event': jsonSafe(event!),
      };
}

/// A transport-neutral response.
class RawlyWireResponse {
  /// Creates a response.
  const RawlyWireResponse({
    this.id,
    required this.op,
    this.snapshot,
    this.subscriptionId,
    this.event,
    this.error,
    this.ack,
  });

  /// Reads a response from JSON.
  factory RawlyWireResponse.fromJson(Json json) {
    final snapshotJson = asJson(json['snapshot']);
    final eventJson = asJson(json['event']);
    final errorJson = asJson(json['error']);
    return RawlyWireResponse(
      id: json['id']?.toString(),
      op: RawlyWireOp.fromWire(json['op']),
      snapshot: snapshotJson == null ? null : Snapshot.fromJson(snapshotJson),
      subscriptionId: json['subscriptionId']?.toString(),
      event: eventJson == null ? null : RawlyStreamEvent.fromJson(eventJson),
      error: errorJson == null ? null : RawLibException.fromJson(errorJson),
      ack: json['ack']?.toString(),
    );
  }

  /// Correlation id.
  final String? id;

  /// Wire operation.
  final RawlyWireOp op;

  /// Query snapshot.
  final Snapshot? snapshot;

  /// Subscription id.
  final String? subscriptionId;

  /// Stream event.
  final RawlyStreamEvent? event;

  /// Transport error.
  final RawLibException? error;

  /// Acknowledgement payload.
  final String? ack;

  /// True when the response carries a transport error.
  bool get isError => error != null;

  /// Serializes the response.
  Json toJson() => <String, dynamic>{
        'rawly': rawlyProtocolVersion,
        if (id != null) 'id': id,
        'op': op.wire,
        if (snapshot != null) 'snapshot': snapshot!.toJson(),
        if (subscriptionId != null) 'subscriptionId': subscriptionId,
        if (event != null) 'event': event!.toJson(),
        if (error != null) 'error': error!.toJson(),
        if (ack != null) 'ack': ack,
      };

  /// Parses [message] when it is a JSON string, otherwise expects a map.
  static RawlyWireResponse decode(Object? message) {
    final value = message is String ? jsonDecode(message) : message;
    final json = asJson(value);
    if (json == null) {
      throw RawLibException.badResponse(
          'Expected a JSON object from the transport');
    }
    return RawlyWireResponse.fromJson(json);
  }
}
