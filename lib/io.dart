/// `dart:io` helpers for non-web platforms.
///
/// Import this only where `dart:io` exists:
///
/// ```dart
/// import 'package:raw_lib/io.dart';
///
/// await client.files.uploadFile(
///   path: '/api/media/uploads',
///   file: File(pickedPath),
///   query: {'kind': 'cover'},
/// );
/// ```
///
/// The transport core never imports `dart:io`; this library adds the file
/// helpers only where `dart:io` exists.
library;

import 'dart:io';

import 'package:raw_lib/client.dart';

export 'package:raw_lib/client.dart';

export 'src/rawly/tcp_client.dart';

/// File-based uploads on top of [UploadClient].
extension RawLibIoUpload on UploadClient {
  /// Uploads a [File] from disk.
  Future<T> uploadFile<T>({
    required String path,
    required File file,
    String? filename,
    String? field,
    String? contentType,
    Json? query,
    Map<String, String>? fields,
    Map<String, String>? headers,
    void Function(UploadProgress progress)? onProgress,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) async {
    final name = filename ?? fileNameOf(file);
    return upload<T>(
      path: path,
      bytes: await file.readAsBytes(),
      filename: name,
      field: field,
      contentType: contentType,
      query: query,
      fields: fields,
      headers: headers,
      onProgress: onProgress,
      decode: decode,
      skipAuth: skipAuth,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }

  /// Uploads several files from disk under one field name.
  Future<T> uploadFilesFromDisk<T>({
    required String path,
    required List<File> files,
    String? field,
    Json? query,
    Map<String, String>? fields,
    Map<String, String>? headers,
    void Function(UploadProgress progress)? onProgress,
    T Function(Object? json)? decode,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) async {
    final uploads = <UploadFile>[];
    for (final file in files) {
      final name = fileNameOf(file);
      uploads.add(
        UploadFile(
          bytes: await file.readAsBytes(),
          filename: name,
          contentType: contentTypeForFilename(name),
        ),
      );
    }

    return uploadFiles<T>(
      path: path,
      files: uploads,
      field: field,
      query: query,
      fields: fields,
      headers: headers,
      onProgress: onProgress,
      decode: decode,
      skipAuth: skipAuth,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }
}

/// The last path segment of [file], falling back to `upload`.
String fileNameOf(File file) {
  final segments = file.uri.pathSegments;
  if (segments.isEmpty || segments.last.isEmpty) return 'upload';
  return segments.last;
}
