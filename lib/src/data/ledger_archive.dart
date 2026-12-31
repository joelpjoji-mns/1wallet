import 'dart:convert';

import 'ledger_codec.dart';
import 'ledger_models.dart';

const oneWalletArchiveFormat = 'onewallet.ledger.archive';
const oneWalletArchiveVersion = 1;

String encodeLedgerArchive(
  LedgerState state, {
  String source = 'flutter-local',
  DateTime? exportedAt,
}) {
  final payload = encodeLedgerState(state);
  return jsonEncode({
    'format': oneWalletArchiveFormat,
    'archiveVersion': oneWalletArchiveVersion,
    'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'source': source,
    'ledgerStateVersion': state.version,
    'checksum': fnv1a32Hex(payload),
    'summary': {
      'accounts': state.accounts.length,
      'categories': state.categories.length,
      'transactions': state.transactions.length,
      'captureCandidates': state.captureCandidates.length,
      'importBatches': state.importBatches.length,
    },
    'payload': payload,
  });
}

const maximumArchiveJsonNestingDepth = 64;

void ensureSupportedJsonNestingDepth(
  String source, {
  int maxDepth = maximumArchiveJsonNestingDepth,
}) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = 0; i < source.length; i++) {
    final code = source.codeUnitAt(i);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (code == 0x5C /* \ */ ) {
        escaped = true;
      } else if (code == 0x22 /* " */ ) {
        inString = false;
      }
      continue;
    }
    if (code == 0x22 /* " */ ) {
      inString = true;
    } else if (code == 0x7B /* { */ || code == 0x5B /* [ */ ) {
      depth++;
      if (depth > maxDepth) {
        throw const FormatException(
          'Backup JSON nesting exceeds the supported depth.',
        );
      }
    } else if (code == 0x7D /* } */ || code == 0x5D /* ] */ ) {
      if (depth > 0) depth--;
    }
  }
}

LedgerState decodeLedgerArchive(String source) {
  ensureSupportedJsonNestingDepth(source);
  final decoded = jsonDecode(source);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Archive root must be a JSON object.');
  }
  if (decoded['format'] != oneWalletArchiveFormat) {
    throw const FormatException('Unsupported 1Wallet archive format.');
  }
  if (decoded['archiveVersion'] != oneWalletArchiveVersion) {
    throw const FormatException('Unsupported 1Wallet archive version.');
  }
  final payload = decoded['payload'];
  if (payload is! String || payload.trim().isEmpty) {
    throw const FormatException('Archive payload is missing.');
  }
  final ledgerStateVersion = decoded['ledgerStateVersion'];
  if (ledgerStateVersion is int &&
      ledgerStateVersion > currentLedgerStateVersion) {
    throw const FormatException(
      'This backup was created by a newer version of 1Wallet. Update the app to restore it.',
    );
  }
  final checksum = decoded['checksum'];
  if (checksum is! String || checksum != fnv1a32Hex(payload)) {
    throw const FormatException('Archive checksum mismatch.');
  }
  ensureSupportedJsonNestingDepth(payload);
  return decodeLedgerState(payload);
}

String fnv1a32Hex(String source) {
  const offsetBasis = 0x811c9dc5;
  var hash = offsetBasis;
  for (final byte in utf8.encode(source)) {
    hash ^= byte;
    // Split 32-bit FNV prime (0x01000193 = 0x01000000 + 0x0193) to stay strictly
    // inside JS Number.MAX_SAFE_INTEGER (2^53 - 1) on Flutter Web (dart2js).
    final low = (hash & 0xffff) * 0x0193;
    final high = ((hash >> 16) & 0xffff) * 0x0193 + ((hash & 0xffff) << 8);
    hash = ((low + ((high & 0xffff) << 16)) & 0xffffffff);
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
