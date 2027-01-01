import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Largest Firestore blob written per `wallet_backups/chunk_N` document.
const cloudBackupChunkBytes = 900 * 1024;

const int _maxCloudBackupBytes = 64 * 1024 * 1024;
const _integrityTag = '1wallet-integrity v1';
const _gzipExtra = 0x04;
const _gzipName = 0x08;
const _gzipComment = 0x10;
const _gzipHeaderCrc = 0x02;

/// What a complete cloud backup looks like: how many chunks it was split
/// into and the SHA-256 and length of the uncompressed snapshot.
///
/// It is stored in the gzip header comment of `chunk_0` (the Firestore rules
/// only allow `index`, `data` and `updatedAt` on a chunk). Every gzip reader,
/// including the PWA and the MCP host, skips the comment. Backups written
/// without it are still accepted and checked the old way.
@immutable
class CloudBackupIntegrity {
  const CloudBackupIntegrity({
    required this.chunkCount,
    required this.sha256Hex,
    required this.length,
  });

  final int chunkCount;
  final String sha256Hex;
  final int length;

  static final _pattern = RegExp(
    r'^1wallet-integrity v1 chunks=(\d{4}) sha256=([0-9a-f]{64}) bytes=(\d{12})$',
  );

  /// Fixed width, so the chunk count can be worked out before it is written.
  String get comment =>
      '$_integrityTag chunks=${chunkCount.toString().padLeft(4, '0')} '
      'sha256=$sha256Hex bytes=${length.toString().padLeft(12, '0')}';

  static CloudBackupIntegrity? parse(String comment) {
    final match = _pattern.firstMatch(comment);
    if (match == null) return null;
    return CloudBackupIntegrity(
      chunkCount: int.parse(match.group(1)!),
      sha256Hex: match.group(2)!,
      length: int.parse(match.group(3)!),
    );
  }
}

/// Compresses [snapshot] and splits it into Firestore-sized chunks, with a
/// [CloudBackupIntegrity] record in the gzip header.
List<Uint8List> encodeCloudBackupChunks(
  List<int> snapshot, {
  int chunkSize = cloudBackupChunkBytes,
}) {
  final compressed = const GZipEncoder().encode(snapshot);
  final headerEnd = _gzipHeaderEnd(compressed);
  var bytes = compressed;
  if (headerEnd != null &&
      compressed[3] & (_gzipComment | _gzipHeaderCrc) == 0 &&
      snapshot.length < 1000000000000) {
    final digest = sha256.convert(snapshot).toString();
    final sizing = CloudBackupIntegrity(
      chunkCount: 0,
      sha256Hex: digest,
      length: snapshot.length,
    ).comment;
    final total = compressed.length + sizing.length + 1;
    final chunkCount = (total + chunkSize - 1) ~/ chunkSize;
    if (chunkCount <= 9999) {
      final comment = ascii.encode(
        CloudBackupIntegrity(
          chunkCount: chunkCount,
          sha256Hex: digest,
          length: snapshot.length,
        ).comment,
      );
      final withComment = Uint8List(total)
        ..setRange(0, headerEnd, compressed)
        ..setRange(headerEnd, headerEnd + comment.length, comment)
        ..setRange(
          headerEnd + comment.length + 1,
          total,
          compressed,
          headerEnd,
        );
      withComment[3] = compressed[3] | _gzipComment;
      bytes = withComment;
    }
  }
  return [
    for (var i = 0; i < bytes.length; i += chunkSize)
      Uint8List.fromList(
        bytes.sublist(i, math.min(i + chunkSize, bytes.length)),
      ),
  ];
}

/// The integrity record in a backup's gzip header, or null when the writer
/// did not add one.
CloudBackupIntegrity? readCloudBackupIntegrity(List<int> gzip) {
  if (gzip.length < 10 || gzip[0] != 0x1f || gzip[1] != 0x8b) return null;
  final flags = gzip[3];
  if (flags & _gzipComment == 0) return null;
  var position = 10;
  if (flags & _gzipExtra != 0) {
    if (position + 2 > gzip.length) return null;
    position += 2 + (gzip[position] | gzip[position + 1] << 8);
  }
  if (flags & _gzipName != 0) {
    final end = _zeroAfter(gzip, position);
    if (end == null) return null;
    position = end + 1;
  }
  final end = _zeroAfter(gzip, position);
  if (end == null) return null;
  return CloudBackupIntegrity.parse(latin1.decode(gzip.sublist(position, end)));
}

/// Decompresses a downloaded backup and, when it carries an integrity record,
/// checks the content against it.
Uint8List decodeCloudBackupBytes(List<int> gzip) {
  final output = OutputMemoryStream();
  final ok = const GZipDecoder().decodeStream(
    InputMemoryStream(gzip),
    output,
    maxOutputSize: _maxCloudBackupBytes,
  );
  if (!ok) {
    throw const FormatException(
      'Cloud backup is corrupt or exceeds maximum safe uncompressed size (64 MiB).',
    );
  }
  final decoded = output.getBytes();
  if (decoded.length > _maxCloudBackupBytes) {
    throw const FormatException(
      'Cloud backup exceeds maximum allowed uncompressed size (64 MiB).',
    );
  }
  final integrity = readCloudBackupIntegrity(gzip);
  if (integrity != null &&
      (decoded.length != integrity.length ||
          sha256.convert(decoded).toString() != integrity.sha256Hex)) {
    throw const FormatException(
      'Cloud backup content does not match its integrity record.',
    );
  }
  return decoded;
}

/// Index just past the gzip header (before any comment is added), or null
/// when [gzip] is not a plain deflate gzip stream.
int? _gzipHeaderEnd(List<int> gzip) {
  if (gzip.length < 18 || gzip[0] != 0x1f || gzip[1] != 0x8b || gzip[2] != 8) {
    return null;
  }
  final flags = gzip[3];
  var position = 10;
  if (flags & _gzipExtra != 0) {
    position += 2 + (gzip[position] | gzip[position + 1] << 8);
  }
  if (flags & _gzipName != 0) {
    final end = _zeroAfter(gzip, position);
    if (end == null) return null;
    position = end + 1;
  }
  return position <= gzip.length ? position : null;
}

int? _zeroAfter(List<int> bytes, int start) {
  if (start >= bytes.length) return null;
  final end = bytes.indexOf(0, start);
  return end < 0 ? null : end;
}
