import '../models/json.dart';

/// A notification delivered by a Rawly server.
class RawNotification {
  /// Creates a notification.
  const RawNotification({
    required this.id,
    required this.channel,
    required this.type,
    required this.createdAt,
    required this.cursor,
    this.title,
    this.body,
    this.data,
    this.read = false,
  });

  /// Reads a notification from JSON.
  factory RawNotification.fromJson(Json json) {
    final createdAt = DateTime.tryParse((json['createdAt'] ?? '').toString());
    return RawNotification(
      id: (json['id'] ?? '').toString(),
      channel: (json['channel'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      title: json['title']?.toString(),
      body: json['body']?.toString(),
      data: json['data'],
      createdAt: createdAt ?? DateTime.now().toUtc(),
      cursor: (json['cursor'] ?? '').toString(),
      read: json['read'] == true,
    );
  }

  /// Stable notification id.
  final String id;

  /// Channel, for example `user:42`.
  final String channel;

  /// Application-defined type.
  final String type;

  /// Optional title.
  final String? title;

  /// Optional body.
  final String? body;

  /// Structured payload.
  final Object? data;

  /// Creation time.
  final DateTime createdAt;

  /// Opaque replay cursor.
  final String cursor;

  /// Whether the user has read it.
  final bool read;

  /// Returns a copy with selected fields replaced.
  RawNotification copyWith({bool? read}) {
    return RawNotification(
      id: id,
      channel: channel,
      type: type,
      title: title,
      body: body,
      data: data,
      createdAt: createdAt,
      cursor: cursor,
      read: read ?? this.read,
    );
  }

  /// Serializes the notification.
  Json toJson() => <String, dynamic>{
        'id': id,
        'channel': channel,
        'type': type,
        if (title != null) 'title': title,
        if (body != null) 'body': body,
        if (data != null) 'data': jsonSafe(data),
        'createdAt': createdAt.toIso8601String(),
        'cursor': cursor,
        'read': read,
      };
}
