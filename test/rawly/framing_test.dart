import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:raw_lib/rawly_io.dart';

void main() {
  test('decodes NDJSON regardless of chunk boundaries', () {
    final first = encodeRawTcpFrame(
      <String, dynamic>{'n': 1},
      RawTcpFraming.ndjson,
    );
    final second = encodeRawTcpFrame(
      <String, dynamic>{'n': 2},
      RawTcpFraming.ndjson,
    );
    final decoder = RawTcpFrameDecoder();

    expect(decoder.add(first.sublist(0, 3)), isEmpty);

    final rest = decoder.add(first.sublist(3));
    expect(rest, hasLength(1));
    expect((jsonDecode(rest.single) as Map<String, dynamic>)['n'], 1);

    final next = decoder.add(second);
    expect(next, hasLength(1));
    expect((jsonDecode(next.single) as Map<String, dynamic>)['n'], 2);
  });

  test('decodes length-prefixed frames across reads', () {
    final first = encodeRawTcpFrame(
      <String, dynamic>{'n': 1},
      RawTcpFraming.lengthPrefixed,
    );
    final second = encodeRawTcpFrame(
      <String, dynamic>{'n': 2},
      RawTcpFraming.lengthPrefixed,
    );
    final decoder = RawTcpFrameDecoder(framing: RawTcpFraming.lengthPrefixed);

    expect(decoder.add(first.sublist(0, 2)), isEmpty);

    final rest = decoder.add(first.sublist(2));
    expect(rest, hasLength(1));
    expect((jsonDecode(rest.single) as Map<String, dynamic>)['n'], 1);

    final next = decoder.add(second);
    expect(next, hasLength(1));
    expect((jsonDecode(next.single) as Map<String, dynamic>)['n'], 2);
  });

  test('rejects oversized NDJSON frames', () {
    final decoder = RawTcpFrameDecoder(maxFrameBytes: 4);
    expect(
      () => decoder.add(utf8.encode('12345')),
      throwsA(isA<Exception>()),
    );
  });

  test('rejects an oversized length prefix', () {
    final decoder = RawTcpFrameDecoder(
      framing: RawTcpFraming.lengthPrefixed,
      maxFrameBytes: 4,
    );
    expect(
      () => decoder.add(<int>[0, 0, 0, 5]),
      throwsA(isA<Exception>()),
    );
  });
}
