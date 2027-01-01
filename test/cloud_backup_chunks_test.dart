import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_backup_chunks.dart';

void main() {
  List<int> joined(List<List<int>> chunks) => [for (final c in chunks) ...c];

  test('chunk 0 records the chunk count, length and hash', () {
    final random = Random(1);
    final snapshot = utf8.encode(
      String.fromCharCodes([
        for (var i = 0; i < 5000; i++) 33 + random.nextInt(90),
      ]),
    );
    final chunks = encodeCloudBackupChunks(snapshot, chunkSize: 1024);
    expect(chunks.length, greaterThan(1));
    final integrity = readCloudBackupIntegrity(chunks.first)!;
    expect(integrity.chunkCount, chunks.length);
    expect(integrity.length, snapshot.length);

    final bytes = joined(chunks);
    expect(decodeCloudBackupBytes(bytes), snapshot);
    // Any gzip reader (PWA, MCP host) still reads it.
    expect(const GZipDecoder().decodeBytes(bytes), snapshot);
  });

  test('a backup without the record is still accepted', () {
    final snapshot = utf8.encode('{"accounts":[]}');
    final plain = const GZipEncoder().encode(snapshot);
    expect(readCloudBackupIntegrity(plain), isNull);
    expect(decodeCloudBackupBytes(plain), snapshot);
  });

  test('content that does not match the record is rejected', () {
    final snapshot = utf8.encode('{"accounts":[]}');
    final bytes = joined(encodeCloudBackupChunks(snapshot));
    final other = joined(
      encodeCloudBackupChunks(utf8.encode('{"accounts":[1]}')),
    );
    final headerLength = bytes.indexOf(0, 10) + 1;
    final spliced = [
      ...bytes.sublist(0, headerLength),
      ...other.sublist(headerLength),
    ];
    expect(() => decodeCloudBackupBytes(spliced), throwsFormatException);
  });
}
