// ignore_for_file: avoid_print

// File uploads on non-web platforms.
//
//   dart compile exe example/io_upload.dart
//   ./example/io_upload.exe
//
// `package:raw_lib/io.dart` is the only library that touches `dart:io`, which
// is what keeps `package:raw_lib/raw_lib.dart` web-safe.
import 'dart:io';

import 'package:raw_lib/io.dart';
import 'package:raw_lib/testing.dart';

Future<void> main() async {
  final client = mockRawLibClient(
    (request) => jsonResponse(<String, dynamic>{
      'id': 'asset-1',
      'url': 'https://cdn.example.com/cover.png',
    }),
  );

  final directory = await Directory.systemTemp.createTemp('raw_lib_example');
  final file = File('${directory.path}/cover.png');
  await file.writeAsBytes(<int>[1, 2, 3, 4]);

  final asset = await client.files.uploadFile<Json>(
    path: '/api/media/uploads',
    file: file,
    query: <String, dynamic>{'kind': 'cover'},
    onProgress: (progress) {
      final fraction = progress.fraction;
      if (fraction != null) {
        print('uploaded ${(fraction * 100).round()}%');
      }
    },
  );

  print('asset ${asset['id']} at ${asset['url']}');
  print('file name sent: ${fileNameOf(file)}');

  await client.close();
  await directory.delete(recursive: true);
}
