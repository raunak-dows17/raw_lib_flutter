import 'dart:io';

import 'package:raw_lib/io.dart';
import 'package:raw_lib/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('raw_lib_io_test');
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('uploads a File from disk', () async {
    final file = File('${tempDir.path}/cover.png');
    await file.writeAsBytes(<int>[1, 2, 3]);

    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(<String, dynamic>{'id': 'asset-1'}),
      requests: requests,
    );

    final asset = await client.files.uploadFile<Json>(
      path: '/api/media/uploads',
      file: file,
      query: <String, dynamic>{'kind': 'cover'},
    );

    expect(asset['id'], 'asset-1');
    expect(requests.single.bodyText, contains('filename="cover.png"'));
    expect(requests.single.bodyText, contains('image/png'));
  });

  test('uploads several files from disk', () async {
    final first = File('${tempDir.path}/a.png');
    final second = File('${tempDir.path}/b.jpg');
    await first.writeAsBytes(<int>[1]);
    await second.writeAsBytes(<int>[2]);

    final requests = <MockRequest>[];
    final client = mockRawLibClient(
      (request) => jsonResponse(<String, dynamic>{}),
      requests: requests,
    );

    await client.files.uploadFilesFromDisk<Json>(
      path: '/upload',
      field: 'files',
      files: <File>[first, second],
    );

    expect(requests.single.bodyText, contains('filename="a.png"'));
    expect(requests.single.bodyText, contains('filename="b.jpg"'));
  });

  test('fileNameOf uses the last path segment', () {
    expect(fileNameOf(File('${tempDir.path}/cover.png')), 'cover.png');
    expect(fileNameOf(File('relative.txt')), 'relative.txt');
  });
}
