import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/client.dart';
import 'package:raw_lib/notifications.dart';
import 'package:raw_lib/rawly.dart';

import '../support/rawly_test_server.dart';
import '../support/wait.dart';

void main() {
  late TestRawlyBackend backend;
  late TestRawlyWsServer server;
  RawSocketClient? client;

  setUp(() async {
    backend = TestRawlyBackend(
      onQuery: (intent) => intent.input,
      onStream: (intent) => Stream<Object?>.fromIterable(<Object?>[1, 2]),
    );
    server = await TestRawlyWsServer.start(backend);
  });

  tearDown(() async {
    await client?.dispose();
    client = null;
    await server.close();
  });

  RawSocketClient buildClient() {
    return RawSocketClient(
      config: RawSocketConfig(
        url: server.uri,
        heartbeatInterval: Duration.zero,
        initialReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectAttempts: 3,
      ),
    );
  }

  test('queries over a real WebSocket', () async {
    client = buildClient();

    final snapshot = await client!.query(<Intent>[
      Intent.read('User:me', input: <String, dynamic>{'id': 'u1'}),
    ]);

    expect(
      snapshot.data<Map<String, dynamic>>('User:me'),
      <String, dynamic>{'id': 'u1'},
    );
  });

  test('streams and completes over a real WebSocket', () async {
    client = buildClient();

    final events = await client!
        .subscribe(<Intent>[Intent.stream('Counter:ticks')]).toList();

    expect(
      events.map((event) => event.type),
      <String>['next', 'next', 'complete'],
    );
  });

  test('unsubscribes when the consumer cancels', () async {
    final controller = StreamController<Object?>();
    backend.onStream = (_) => controller.stream;
    client = buildClient();

    final received = <RawlyStreamEvent>[];
    final subscription = client!.subscribe(
        <Intent>[Intent.stream('Counter:ticks')]).listen(received.add);

    await waitFor(() => backend.subscribeIds.isNotEmpty);
    controller.add('hello');
    await waitFor(() => received.isNotEmpty);

    await subscription.cancel();
    await waitFor(() => backend.unsubscribed.isNotEmpty);

    expect(backend.unsubscribed.single, backend.subscribeIds.single);
    await controller.close();
  });

  test('notification center receives, marks read, and acknowledges', () async {
    client = buildClient();
    final center = RawNotificationCenter(
      transport: RawSocketNotificationTransport(
        client: client!,
        channels: const <String>['user:1'],
      ),
    );

    await center.connect();
    backend.publish(<String, dynamic>{
      'channel': 'user:1',
      'type': 'message',
      'title': 'Hello',
    });

    await waitFor(() => center.notifications.value.isNotEmpty);
    final notification = center.notifications.value.single;
    expect(notification.title, 'Hello');
    expect(center.unreadCount.value, 1);

    await center.markRead(<String>[notification.id]);
    await waitFor(() => backend.acks.isNotEmpty);

    expect(center.unreadCount.value, 0);
    expect(backend.acks.single, <String>[notification.id]);

    await center.dispose();
  });

  test('resumes notification replay from the last received cursor', () async {
    client = buildClient();
    final events = <RawNotification>[];
    final subscription = client!
        .subscribeNotifications(
          const <String>['user:1'],
          cursor: '000000',
        )
        .where((event) => event.isNext)
        .map(notificationFromEvent)
        .listen(events.add);

    await waitFor(() => backend.notificationSubscribeCursors.isNotEmpty);
    expect(backend.notificationSubscribeCursors.single, '000000');

    backend.publish(<String, dynamic>{
      'channel': 'user:1',
      'type': 'message',
      'title': 'first',
    });
    await waitFor(() => events.isNotEmpty);
    expect(events.single.title, 'first');
    final firstCursor = events.single.cursor;

    await backend.closeConnections();
    await waitFor(() => backend.notificationSubscribeCursors.length >= 2);

    expect(backend.notificationSubscribeCursors.last, firstCursor);

    backend.publish(<String, dynamic>{
      'channel': 'user:1',
      'type': 'message',
      'title': 'second',
    });
    await waitFor(() => events.length >= 2);

    expect(events.map((event) => event.title), <String>['first', 'second']);

    await subscription.cancel();
  });
}
