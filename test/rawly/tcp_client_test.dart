import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/client.dart';
import 'package:raw_lib/notifications.dart';
import 'package:raw_lib/rawly_io.dart';

import '../support/rawly_test_server.dart';
import '../support/wait.dart';

void main() {
  late TestRawlyBackend backend;
  late TestRawlyTcpServer server;
  RawTcpClient? client;

  setUp(() async {
    backend = TestRawlyBackend(
      onQuery: (intent) => intent.input,
      onStream: (intent) => Stream<Object?>.fromIterable(<Object?>[1, 2]),
    );
    server = await TestRawlyTcpServer.start(backend);
  });

  tearDown(() async {
    await client?.dispose();
    client = null;
    await server.close();
  });

  RawTcpClient buildClient({Uri? url, Map<String, dynamic>? auth}) {
    return RawTcpClient(
      config: RawSocketConfig(
        url: url ?? server.uri,
        heartbeatInterval: Duration.zero,
        initialReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectAttempts: 3,
        auth: auth == null ? null : () async => auth,
      ),
    );
  }

  test('queries over raw TCP', () async {
    client = buildClient();

    final snapshot = await client!.query(<Intent>[
      Intent.read('User:me', input: <String, dynamic>{'id': 'u1'}),
    ]);

    expect(
      snapshot.data<Map<String, dynamic>>('User:me'),
      <String, dynamic>{'id': 'u1'},
    );
    expect(backend.connectionCount, 1);
  });

  test('sends hello auth before queries', () async {
    client = buildClient(auth: <String, dynamic>{'accessToken': 'token-1'});

    await client!.connect();

    expect(client!.identity, 'token-1');
    expect(backend.hellos, hasLength(1));
    expect(backend.hellos.single['accessToken'], 'token-1');
  });

  test('streams events and unsubscribes when the consumer cancels', () async {
    final controller = StreamController<Object?>();
    backend.onStream = (_) => controller.stream;
    client = buildClient();

    final received = <RawlyStreamEvent>[];
    final subscription = client!.subscribe(
        <Intent>[Intent.stream('Counter:ticks')]).listen(received.add);

    await waitFor(() => backend.subscribeIds.isNotEmpty);
    controller.add(1);
    await waitFor(() => received.isNotEmpty);

    expect(received.single.data, 1);

    await subscription.cancel();
    await waitFor(() => backend.unsubscribed.isNotEmpty);

    expect(backend.unsubscribed.single, backend.subscribeIds.single);
    await controller.close();
  });

  test('completes a subscription when the source ends', () async {
    client = buildClient();

    final events = await client!
        .subscribe(<Intent>[Intent.stream('Counter:ticks')]).toList();

    expect(
      events.map((event) => event.type),
      <String>['next', 'next', 'complete'],
    );
    expect(events.map((event) => event.data), <Object?>[1, 2, null]);
  });

  test('supports length-prefixed framing', () async {
    final prefixed = await TestRawlyTcpServer.start(
      backend,
      framing: RawTcpFraming.lengthPrefixed,
    );
    client = RawTcpClient(
      config: RawSocketConfig(
        url: prefixed.uri,
        heartbeatInterval: Duration.zero,
      ),
      options: const RawTcpOptions(framing: RawTcpFraming.lengthPrefixed),
    );

    final snapshot = await client!.query(<Intent>[
      Intent.read('User:me', input: <String, dynamic>{'id': 'u2'}),
    ]);

    expect(
      snapshot.data<Map<String, dynamic>>('User:me'),
      <String, dynamic>{'id': 'u2'},
    );
    await client!.dispose();
    client = null;
    await prefixed.close();
  });

  test('notification center works over TCP', () async {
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
      'title': 'TCP',
    });

    await waitFor(() => center.notifications.value.isNotEmpty);
    expect(center.notifications.value.single.title, 'TCP');
    expect(center.unreadCount.value, 1);

    await center.dispose();
  });

  test('rejects a non-TCP URL', () async {
    await expectLater(
      RawTcpConnection.connect(Uri.parse('ws://localhost:1234')),
      throwsA(
        isA<RawLibException>()
            .having((error) => error.code, 'code', 'VALIDATION_FAILED'),
      ),
    );
  });

  test('reconnects after the peer closes', () async {
    client = buildClient();

    await client!.connect();
    await waitFor(() => backend.connectionCount == 1);

    await backend.closeConnections();
    await waitFor(() => backend.connectionCount >= 2);
    await waitFor(() => client!.isConnected);

    final snapshot = await client!.query(<Intent>[
      Intent.read('User:me', input: <String, dynamic>{'id': 'u3'}),
    ]);
    expect(
      snapshot.data<Map<String, dynamic>>('User:me'),
      <String, dynamic>{'id': 'u3'},
    );
  });
}
