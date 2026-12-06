import 'dart:typed_data';

import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

void main() {
  test('sends a multipart body with an inferred content type', () async {
    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(<String, dynamic>{
        'id': 'asset-1',
        'url': 'https://cdn.example/cover.png',
      }),
      requests: requests,
    );

    final asset = await client.files.uploadJson(
      path: '/api/media/uploads',
      bytes: Uint8List.fromList(<int>[1, 2, 3]),
      filename: 'cover.png',
      query: <String, dynamic>{'kind': 'cover'},
      fields: <String, String>{'alt': 'A koala'},
    );

    final request = requests.single;
    expect(request.method, 'POST');
    expect(request.path, '/api/media/uploads');
    expect(request.queryParameters['kind'], 'cover');
    expect(request.header('content-type'), contains('multipart/form-data'));
    expect(request.bodyText, contains('name="file"'));
    expect(request.bodyText, contains('filename="cover.png"'));
    expect(request.bodyText, contains('image/png'));
    expect(request.bodyText, contains('name="alt"'));
    expect(asset['id'], 'asset-1');
  });

  test('honours an explicit field name and content type', () async {
    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(<String, dynamic>{}),
      requests: requests,
    );

    await client.files.upload<Json>(
      path: '/upload',
      bytes: Uint8List.fromList(<int>[0]),
      filename: 'note.bin',
      field: 'attachment',
      contentType: 'application/octet-stream',
    );

    expect(requests.single.bodyText, contains('name="attachment"'));
    expect(requests.single.bodyText, contains('application/octet-stream'));
  });

  test('uploads several files under one field', () async {
    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(<String, dynamic>{}),
      requests: requests,
    );

    await client.files.uploadFiles<Json>(
      path: '/upload',
      field: 'files',
      files: <UploadFile>[
        UploadFile(
          bytes: Uint8List.fromList(<int>[1]),
          filename: 'a.png',
          contentType: 'image/png',
        ),
        UploadFile(
          bytes: Uint8List.fromList(<int>[2]),
          filename: 'b.jpg',
          contentType: 'image/jpeg',
        ),
      ],
    );

    expect(requests.single.bodyText, contains('filename="a.png"'));
    expect(requests.single.bodyText, contains('filename="b.jpg"'));
  });

  test('maps an upload failure to a typed exception', () async {
    final client = mockRawLibClient(
      (request) => jsonResponse(
        errorEnvelopeJson(
          'VALIDATION_FAILED',
          'Upload a PNG, JPEG, WebP, GIF, or AVIF image',
        ),
        statusCode: 400,
      ),
      config: const RawLibClientConfig(retry: RetryPolicy.none),
    );

    await expectLater(
      client.files.uploadJson(
        path: '/api/media/uploads',
        bytes: Uint8List.fromList(<int>[1]),
        filename: 'note.txt',
      ),
      throwsA(
        isA<RawLibException>().having(
          (error) => error.isValidation,
          'isValidation',
          isTrue,
        ),
      ),
    );
  });

  group('contentTypeForFilename', () {
    test('maps common extensions', () {
      expect(contentTypeForFilename('a.png'), 'image/png');
      expect(contentTypeForFilename('a.JPEG'), 'image/jpeg');
      expect(contentTypeForFilename('a.pdf'), 'application/pdf');
    });

    test('returns null for unknown or missing extensions', () {
      expect(contentTypeForFilename('a.unknown'), isNull);
      expect(contentTypeForFilename('noextension'), isNull);
      expect(contentTypeForFilename('trailing.'), isNull);
    });
  });
}
