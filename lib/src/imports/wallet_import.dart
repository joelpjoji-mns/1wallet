import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/ledger_models.dart';
import 'ofx_parser.dart';
import 'qif_parser.dart';
import 'wallet_csv_parser.dart';

/// OFX/QFX, QIF or CSV, from the file name and then the content.
WalletImportFormat detectWalletImportFormat(String fileName, String text) {
  final name = fileName.trim().toLowerCase();
  if (name.endsWith('.ofx') || name.endsWith('.qfx')) {
    return WalletImportFormat.ofx;
  }
  if (name.endsWith('.qif')) return WalletImportFormat.qif;
  final head = text
      .substring(0, text.length < 2048 ? text.length : 2048)
      .trimLeft()
      .replaceFirst('\uFEFF', '');
  if (head.startsWith('OFXHEADER') ||
      RegExp(r'<OFX>', caseSensitive: false).hasMatch(head)) {
    return WalletImportFormat.ofx;
  }
  if (RegExp(r'^!(Type|Account|Option)', caseSensitive: false).hasMatch(head)) {
    return WalletImportFormat.qif;
  }
  return WalletImportFormat.csv;
}

/// Parses an import file of any supported format. [fallbackCurrency] is used
/// when the file does not say (QIF never does).
ParsedWalletCsvResult parseWalletImportFile({
  required String fileName,
  required String text,
  required String fallbackCurrency,
  ImportDateOrder? dateOrder,
  ImportDateOrder ambiguousDateOrder = ImportDateOrder.dayFirst,
}) {
  return switch (detectWalletImportFormat(fileName, text)) {
    WalletImportFormat.ofx => parseOfx(
      text,
      fallbackCurrency: fallbackCurrency,
    ),
    WalletImportFormat.qif => parseQif(
      text,
      fallbackCurrency: fallbackCurrency,
      dateOrder: dateOrder,
      ambiguousDateOrder: ambiguousDateOrder,
    ),
    WalletImportFormat.csv => parseWalletCsv(
      text,
      fallbackCurrency: fallbackCurrency,
      dateOrder: dateOrder,
      ambiguousDateOrder: ambiguousDateOrder,
    ),
  };
}

/// What identifies [row] in its file, without notes (a note can be added or
/// edited later without making the row look new).
String walletImportRowKey(ParsedWalletCsvRow row, String accountId) {
  final date = row.occurredAt;
  return [
    date == null
        ? ''
        : '${date.year.toString().padLeft(4, '0')}-'
              '${date.month.toString().padLeft(2, '0')}-'
              '${date.day.toString().padLeft(2, '0')}',
    row.type,
    row.amount.amountMinor,
    row.amount.currency.toUpperCase(),
    accountId,
    _normalize(row.payee),
    _normalize(row.categoryName),
  ].join('|');
}

/// Stable id of an imported row, stored as [TransactionRecord.externalRef].
/// Rows with a bank id (OFX FITID) use it; other rows hash their
/// [walletImportRowKey] with [occurrence], the count of identical rows
/// before it in the same file, so two equal coffees on one day stay two
/// records while a second import of the file adds nothing.
String walletImportFingerprint(
  ParsedWalletCsvRow row,
  String accountId,
  int occurrence,
) {
  final externalId = row.externalId?.trim();
  if (externalId != null && externalId.isNotEmpty) {
    return 'ofx:$accountId:$externalId';
  }
  final digest = sha256.convert(
    utf8.encode('${walletImportRowKey(row, accountId)}|$occurrence'),
  );
  return 'import:${digest.toString().substring(0, 32)}';
}

String _normalize(String? value) =>
    (value ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

enum WalletImportRowStatus { ready, duplicate, rejected }

/// One row of an import preview: what would be saved, or why not.
class WalletImportPreviewRow {
  const WalletImportPreviewRow({
    required this.row,
    required this.status,
    this.record,
    this.reason,
  });

  final ParsedWalletCsvRow row;
  final WalletImportRowStatus status;

  /// The record that would be saved (ready rows) or that already exists
  /// (duplicates). Its id is assigned on import.
  final TransactionRecord? record;

  /// Why a rejected row cannot be imported.
  final String? reason;
}

class WalletImportPreview {
  const WalletImportPreview({required this.rows, this.parseIssues = const []});

  final List<WalletImportPreviewRow> rows;

  /// Rows the parser could not read.
  final List<WalletImportIssue> parseIssues;

  List<WalletImportPreviewRow> get ready => _with(WalletImportRowStatus.ready);
  List<WalletImportPreviewRow> get duplicates =>
      _with(WalletImportRowStatus.duplicate);

  /// Every row that will not be imported, parser issues included, by row.
  List<WalletImportIssue> get rejected => [
    ...parseIssues,
    for (final row in _with(WalletImportRowStatus.rejected))
      WalletImportIssue(rowNumber: row.row.rowNumber, message: row.reason!),
  ]..sort((a, b) => a.rowNumber.compareTo(b.rowNumber));

  int get totalRows => rows.length + parseIssues.length;

  List<WalletImportPreviewRow> _with(WalletImportRowStatus status) =>
      rows.where((row) => row.status == status).toList();
}

class WalletImportResult {
  const WalletImportResult({
    required this.batchId,
    required this.importedCount,
    required this.duplicateCount,
    required this.rejectedCount,
  });

  final String batchId;
  final int importedCount;
  final int duplicateCount;
  final int rejectedCount;
}
