import 'dart:convert';

import 'package:dio/dio.dart';

import '../client/cancel.dart';
import '../models/error.dart';
import '../models/intent.dart';
import '../models/json.dart';
import 'protocol.dart';

/// A fetch/Dio-based SSE client for Rawly streams and notifications.
class RawSseClient {
  /// Creates an SSE client.
  RawSseClient({
    required this.url,
    Dio? dio,
    this.headers = const <String, String>{},
    this.ticket,
    this.cancelToken,
    this.maxBufferBytes = 1024 * 1024,
  }) : _dio = dio ?? Dio();

  /// Stream URL.
  final Uri url;

  /// Extra request headers.
  final Map<String, String> headers;

  /// Returns a short-lived ticket for browser-style authentication.
  final Future<String?> Function()? ticket;

  /// Optional cancellation token.
  final RawLibCancelToken? cancelToken;

  /// Maximum bytes buffered before an SSE frame boundary.
  final int maxBufferBytes;

  final Dio _dio;

  /// Subscribes to stream intents.
  Stream<RawlyStreamEvent> subscribe(List<Intent> intents) {
    return _open(<String, String>{
      'intents': jsonEncode(intents.map((intent) => intent.toJson()).toList()),
    });
  }

  /// Subscribes to notification channels.
  Stream<RawlyStreamEvent> subscribeNotifications(
    List<String> channels, {
    String? cursor,
  }) {
    return _open(<String, String>{
      'channels': channels.join(','),
      if (cursor != null) 'cursor': cursor,
    });
  }

  Stream<RawlyStreamEvent> _open(Map<String, String> params) async* {
    final ticketValue = await ticket?.call();
    final query = <String, String>{
      ...url.queryParameters,
      ...params,
      if (ticketValue != null && ticketValue.isNotEmpty) 'ticket': ticketValue,
    };
    final response = await _dio.get<ResponseBody>(
      url.replace(queryParameters: query).toString(),
      options: Options(
        responseType: ResponseType.stream,
        headers: <String, String>{
          'accept': 'text/event-stream',
          ...headers,
        },
      ),
      cancelToken: cancelToken?.dioToken,
    );

    final body = response.data;
    if (body == null) {
      throw RawLibException.badResponse('SSE response had no body');
    }

    var buffer = '';
    await for (final chunk
        in body.stream.cast<List<int>>().transform(utf8.decoder)) {
      buffer += chunk;
      if (buffer.length > maxBufferBytes) {
        throw const RawLibException(
          code: 'ADAPTER_ERROR',
          message: 'SSE frame buffer limit exceeded',
        );
      }
      var boundary = buffer.indexOf('\n\n');
      while (boundary != -1) {
        final raw = buffer.substring(0, boundary);
        buffer = buffer.substring(boundary + 2);
        final event = _parse(raw);
        if (event != null) yield event;
        boundary = buffer.indexOf('\n\n');
      }
    }
  }

  RawlyStreamEvent? _parse(String chunk) {
    var data = '';
    for (final line in chunk.split('\n')) {
      if (line.isEmpty || line.startsWith(':')) continue;
      if (line.startsWith('data:')) {
        data += line.substring(5).trimLeft();
      }
    }
    if (data.isEmpty) return null;
    try {
      final json = asJson(jsonDecode(data));
      if (json == null) return null;
      final response = RawlyWireResponse.fromJson(json);
      return response.event;
    } catch (_) {
      return null;
    }
  }
}
