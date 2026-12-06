import 'dart:typed_data';

import '../models/json.dart';
import '../models/upload.dart';
import 'cancel.dart';
import 'decode.dart';
import 'http.dart';
import 'request.dart';

/// Client for multipart uploads.
///
/// Uploads take bytes rather than a `dart:io` `File`, so the same call works on
/// web, mobile, and desktop. `package:raw_lib/io.dart` adds `uploadFile` for
/// non-web platforms.
class UploadClient {
  /// Creates an upload client.
  UploadClient({required RawLibHttp http}) : _http = http;

  final RawLibHttp _http;

  /// Uploads one file and decodes the response.
  Future<T> upload<T>({
    required String path,
    required Uint8List bytes,
    required String filename,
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
    final response = await _http.upload(
      RawLibUploadRequest(
        path: path,
        files: <UploadFile>[
          UploadFile(
            bytes: bytes,
            filename: filename,
            contentType: contentType,
          ),
        ],
        field: field ?? _http.config.uploadField,
        query: query,
        fields: fields,
        headers: headers,
        onProgress: onProgress,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
    );
    return decodeResponse<T>(response.data, decode);
  }

  /// Uploads one file and returns the JSON object body.
  Future<Json> uploadJson({
    required String path,
    required Uint8List bytes,
    required String filename,
    String? field,
    String? contentType,
    Json? query,
    Map<String, String>? fields,
    Map<String, String>? headers,
    void Function(UploadProgress progress)? onProgress,
    bool skipAuth = false,
    Duration? timeout,
    RawLibCancelToken? cancelToken,
  }) {
    return upload<Json>(
      path: path,
      bytes: bytes,
      filename: filename,
      field: field,
      contentType: contentType,
      query: query,
      fields: fields,
      headers: headers,
      onProgress: onProgress,
      skipAuth: skipAuth,
      timeout: timeout,
      cancelToken: cancelToken,
    );
  }

  /// Uploads several files under one field name and decodes the response.
  Future<T> uploadFiles<T>({
    required String path,
    required List<UploadFile> files,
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
    final response = await _http.upload(
      RawLibUploadRequest(
        path: path,
        files: files,
        field: field ?? _http.config.uploadField,
        query: query,
        fields: fields,
        headers: headers,
        onProgress: onProgress,
        skipAuth: skipAuth,
        timeout: timeout,
        cancelToken: cancelToken,
      ),
    );
    return decodeResponse<T>(response.data, decode);
  }
}
