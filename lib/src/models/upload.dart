import 'dart:typed_data';

/// A file to upload.
///
/// Bytes are used instead of `dart:io`'s `File` so the same code path works on
/// web, mobile, and desktop. `package:raw_lib/io.dart` adds a `File` helper for
/// non-web platforms.
class UploadFile {
  /// Creates an upload file.
  const UploadFile({
    required this.bytes,
    required this.filename,
    this.contentType,
  });

  /// File contents.
  final Uint8List bytes;

  /// Name sent in the multipart part.
  final String filename;

  /// MIME type, for example `image/png`.
  ///
  /// Many backends (including `raw_lib`-backed upload routes) reject parts
  /// without a recognizable type, so pass one when you can. When omitted, the
  /// client infers it from [filename].
  final String? contentType;

  /// Size in bytes.
  int get length => bytes.length;

  @override
  String toString() => 'UploadFile($filename, $length bytes)';
}

/// Progress of an upload.
class UploadProgress {
  /// Creates a progress snapshot.
  const UploadProgress(this.sent, this.total);

  /// Bytes sent so far.
  final int sent;

  /// Total bytes to send, or `-1` when the transport does not know.
  final int total;

  /// Completion between `0` and `1`, or `null` when the total is unknown.
  double? get fraction {
    if (total <= 0) return null;
    return (sent / total).clamp(0.0, 1.0);
  }

  /// True when everything has been sent.
  bool get isDone => total > 0 && sent >= total;

  @override
  String toString() => 'UploadProgress($sent/$total)';
}

/// Guesses a MIME type from a filename extension.
///
/// Returns `null` for unknown extensions so the transport can decide.
String? contentTypeForFilename(String filename) {
  final dot = filename.lastIndexOf('.');
  if (dot < 0 || dot == filename.length - 1) return null;
  return _mimeTypes[filename.substring(dot + 1).toLowerCase()];
}

const Map<String, String> _mimeTypes = <String, String>{
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'webp': 'image/webp',
  'gif': 'image/gif',
  'avif': 'image/avif',
  'heic': 'image/heic',
  'svg': 'image/svg+xml',
  'pdf': 'application/pdf',
  'json': 'application/json',
  'txt': 'text/plain',
  'csv': 'text/csv',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'zip': 'application/zip',
};
