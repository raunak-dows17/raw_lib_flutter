import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/notifications.dart';

class FakeNotificationTransport implements RawNotificationTransport {
  final StreamController<RawNotification> _controller =
      StreamController<RawNotification>.broadcast();
  final List<String> acked = <String>[];
  String? lastCursor;
  bool connected = false;
  bool closed = false;

  @override
  Stream<RawNotification> get notifications => _controller.stream;

  @override
  Future<void> connect({String? cursor}) async {
    lastCursor = cursor;
    connected = true;
  }

  @override
  Future<void> ack(List<String> ids) async {
    acked.addAll(ids);
  }

  @override
  Future<void> close() async {
    closed = true;
    await _controller.close();
  }

  void push(RawNotification notification) => _controller.add(notification);
}

RawNotification notification(
  String id, {
  int cursor = 1,
  bool read = false,
}) {
  return RawNotification(
    id: id,
    channel: 'user:1',
    type: 'message',
    title: id,
    createdAt: DateTime.utc(2026, 1, 1, 0, 0, cursor),
    cursor: cursor.toString().padLeft(4, '0'),
    read: read,
  );
}

void main() {
  test('collects, dedupes, sorts, and counts notifications', () async {
    final transport = FakeNotificationTransport();
    final store = MemoryNotificationStore();
    final center = RawNotificationCenter(
      transport: transport,
      store: store,
      maxNotifications: 2,
    );

    await center.connect();
    transport.push(notification('first', cursor: 1));
    transport.push(notification('second', cursor: 2));
    transport.push(notification('first', cursor: 1));
    await Future<void>.delayed(Duration.zero);

    expect(center.notifications.value.map((item) => item.id),
        <String>['second', 'first']);
    expect(center.unreadCount.value, 2);
    expect(transport.connected, isTrue);

    await center.markRead(<String>['first']);
    expect(center.unreadCount.value, 1);
    expect(
        center.notifications.value
            .firstWhere((item) => item.id == 'first')
            .read,
        isTrue);
    expect(transport.acked, <String>['first']);

    transport.push(notification('third', cursor: 3));
    await Future<void>.delayed(Duration.zero);
    expect(center.notifications.value.map((item) => item.id),
        <String>['third', 'second']);

    await center.dispose();
    expect(transport.closed, isTrue);
    expect((await store.load()).map((item) => item.id),
        <String>['third', 'second']);
  });

  test('loads persisted notifications on connect', () async {
    final store = MemoryNotificationStore(<RawNotification>[
      notification('saved', cursor: 5),
    ]);
    final transport = FakeNotificationTransport();
    final center = RawNotificationCenter(transport: transport, store: store);

    await center.connect();

    expect(
        center.notifications.value.map((item) => item.id), <String>['saved']);
    expect(center.unreadCount.value, 1);
    expect(transport.lastCursor, '0005');

    await center.clear();
    expect(center.notifications.value, isEmpty);
    expect(await store.load(), isEmpty);
    await center.dispose();
  });
}
