import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/rawly.dart';
import 'package:raw_lib/src/models/intent.dart';

void main() {
  test('queries over a socket connection', () async {
    final connection = MemoryRawSocketConnection()..open();
    final client = RawSocketClient(
      config: RawSocketConfig(url: Uri.parse('ws://localhost/rawly')),
      connectionFactory: (_) async => connection,
    );

    await client.connect();
    final future = client.query([
      Intent.read('User:me'),
    ]);
    await Future<void>.delayed(Duration.zero);
    final request = connection.sent.last as Map<String, dynamic>;
    connection.emit(<String, dynamic>{
      'rawly': 1,
      'id': request['id'],
      'op': 'query',
      'snapshot': <String, dynamic>{
        'results': <String, dynamic>{
          'User:me': <String, dynamic>{
            'ok': true,
            'data': <String, dynamic>{'id': 'u1'},
          },
        },
        'meta': <String, dynamic>{'tookMs': 1, 'executed': 1, 'deduped': 0},
      },
    });

    final snapshot = await future;
    expect(snapshot.data<Map<String, dynamic>>('User:me'),
        <String, dynamic>{'id': 'u1'});
    await client.dispose();
  });

  test('subscribes to stream events', () async {
    final connection = MemoryRawSocketConnection()..open();
    final client = RawSocketClient(
      config: RawSocketConfig(url: Uri.parse('ws://localhost/rawly')),
      connectionFactory: (_) async => connection,
    );

    final events = <RawlyStreamEvent>[];
    final done = Completer<void>();
    final subscription = client.subscribe([
      Intent.stream('Counter:ticks'),
    ]).listen(
      events.add,
      onDone: done.complete,
      onError: done.completeError,
    );

    await Future<void>.delayed(Duration.zero);
    final request = connection.sent.last as Map<String, dynamic>;
    final id = request['subscriptionId'] as String;

    connection.emit(<String, dynamic>{
      'rawly': 1,
      'op': 'subscribe',
      'id': request['id'],
      'subscriptionId': id,
    });
    connection.emit(<String, dynamic>{
      'rawly': 1,
      'op': 'event',
      'event': <String, dynamic>{
        'subscriptionId': id,
        'target': 'Counter:ticks',
        'seq': 0,
        'type': 'next',
        'data': 1,
      },
    });
    connection.emit(<String, dynamic>{
      'rawly': 1,
      'op': 'event',
      'event': <String, dynamic>{
        'subscriptionId': id,
        'target': 'Counter:ticks',
        'seq': 1,
        'type': 'complete',
      },
    });

    await done.future;
    await subscription.cancel();

    expect(events.map((event) => event.type), <String>['next', 'complete']);
    expect(events.first.data, 1);
    await client.dispose();
  });

  test('reconnects after the peer closes', () async {
    final first = MemoryRawSocketConnection()..open();
    final second = MemoryRawSocketConnection()..open();
    var calls = 0;

    final client = RawSocketClient(
      config: RawSocketConfig(
        url: Uri.parse('ws://localhost/rawly'),
        initialReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectDelay: const Duration(milliseconds: 10),
        maxReconnectAttempts: 3,
      ),
      connectionFactory: (_) async {
        calls++;
        return calls == 1 ? first : second;
      },
    );

    await client.connect();
    await first.close(1001, 'peer closed');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(client.isConnected, isTrue);
    expect(calls, 2);
    await client.dispose();
  });
}
