import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/notifications.dart';
import 'package:raw_lib/rawly.dart';
import 'package:raw_lib/testing.dart';

void main() {
  test('parses SSE stream events', () async {
    final payload = <String>[
      'data: ${jsonEncode(<String, dynamic>{
            'rawly': 1,
            'op': 'event',
            'event': <String, dynamic>{
              'subscriptionId': 'sub-1',
              'target': 'Counter:ticks',
              'seq': 0,
              'type': 'next',
              'data': 1,
            },
          })}\n\n',
      'data: ${jsonEncode(<String, dynamic>{
            'rawly': 1,
            'op': 'event',
            'event': <String, dynamic>{
              'subscriptionId': 'sub-1',
              'target': 'Counter:ticks',
              'seq': 1,
              'type': 'complete',
            },
          })}\n\n',
    ].join();

    final dio = Dio()
      ..httpClientAdapter = MockHttpAdapter(
        (request) => ResponseBody.fromString(
          payload,
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/event-stream'],
          },
        ),
      );

    final client = RawSseClient(
      url: Uri.parse('https://api.test/rawly/stream'),
      dio: dio,
    );

    final events =
        await client.subscribe([Intent.stream('Counter:ticks')]).toList();

    expect(events.map((event) => event.type), <String>['next', 'complete']);
    expect(events.first.data, 1);
  });

  test('maps SSE events to notifications', () async {
    final payload = 'data: ${jsonEncode(<String, dynamic>{
          'rawly': 1,
          'op': 'event',
          'event': <String, dynamic>{
            'subscriptionId': 'sub-1',
            'target': 'notifications',
            'seq': 0,
            'type': 'next',
            'data': <String, dynamic>{
              'id': 'n1',
              'channel': 'user:1',
              'type': 'message',
              'createdAt': '2026-01-01T00:00:00.000Z',
              'cursor': '0001',
            },
          },
        })}\n\n';

    final dio = Dio()
      ..httpClientAdapter = MockHttpAdapter(
        (request) => ResponseBody(
          Stream<Uint8List>.value(
            Uint8List.fromList(utf8.encode(payload)),
          ),
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/event-stream'],
          },
        ),
      );

    final transport = RawSseNotificationTransport(
      client: RawSseClient(
        url: Uri.parse('https://api.test/rawly/stream'),
        dio: dio,
      ),
      channels: const <String>['user:1'],
    );

    final notification = await transport.notifications.first;
    expect(notification.id, 'n1');
    expect(notification.title, isNull);
  });

  test('caps the SSE frame buffer', () async {
    final dio = Dio()
      ..httpClientAdapter = MockHttpAdapter(
        (request) => ResponseBody.fromString(
          'data: ${'x' * 128}',
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['text/event-stream'],
          },
        ),
      );

    final client = RawSseClient(
      url: Uri.parse('https://api.test/rawly/stream'),
      dio: dio,
      maxBufferBytes: 32,
    );

    await expectLater(
      client.subscribe(<Intent>[Intent.stream('Counter:ticks')]).first,
      throwsA(
        isA<RawLibException>()
            .having((error) => error.code, 'code', 'ADAPTER_ERROR'),
      ),
    );
  });
}
