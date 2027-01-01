import '../data/ledger_models.dart';
import '../ledger/ledger_selectors.dart';
import '../utils/currency_utils.dart';

const walletCsvExportColumns = [
  'date',
  'type',
  'account',
  'to_account',
  'category',
  'payee',
  'currency',
  'amount',
  'base_currency',
  'base_amount',
  'notes',
  'tags',
  'tax_deductible',
  'status',
  'id',
];

/// Every posted transaction as CSV, oldest first. Amounts are signed
/// decimal strings built from minor units. [from] and [to] are inclusive
/// local days.
String buildWalletCsvExport(
  LedgerState state, {
  DateTime? from,
  DateTime? to,
  bool taxDeductibleOnly = false,
}) {
  final fromDay = from == null
      ? null
      : DateTime(from.year, from.month, from.day);
  final toDay = to == null ? null : DateTime(to.year, to.month, to.day + 1);
  final baseCurrency = state.preferences.baseCurrency.toUpperCase();
  final rows = state.transactions.where((tx) {
    if (nonPostedTransactionStatuses.contains(tx.status)) return false;
    if (accountById(state, tx.accountId)?.isDeleted ?? true) return false;
    if (taxDeductibleOnly && !tx.isTaxDeductible) return false;
    if (fromDay != null && tx.occurredAt.isBefore(fromDay)) return false;
    if (toDay != null && !tx.occurredAt.isBefore(toDay)) return false;
    return true;
  }).toList()..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

  final buffer = StringBuffer()..write(walletCsvExportColumns.join(','));
  for (final tx in rows) {
    final delta = sourceDelta(tx);
    final base = transactionBaseMinor(state, tx);
    final signedBase = base == null
        ? null
        : (delta < 0 ? -base.abs() : base.abs());
    final cells = [
      _date(tx.occurredAt),
      tx.type,
      accountById(state, tx.accountId)?.name ?? '',
      accountById(state, tx.counterAccountId)?.name ?? '',
      categoryById(state, tx.categoryId)?.name ?? '',
      tx.name ?? '',
      tx.amount.currency.toUpperCase(),
      formatMinorAsDecimal(delta, tx.amount.currency),
      signedBase == null ? '' : baseCurrency,
      signedBase == null ? '' : formatMinorAsDecimal(signedBase, baseCurrency),
      tx.notes ?? '',
      tx.tags.join(';'),
      tx.isTaxDeductible ? 'yes' : 'no',
      tx.status,
      tx.id,
    ];
    buffer
      ..write('\r\n')
      ..write(cells.map(_csvCell).join(','));
  }
  buffer.write('\r\n');
  return buffer.toString();
}

/// "-1234.50" from -123450 minor units, using only integer math.
String formatMinorAsDecimal(int amountMinor, String currency) {
  final digits = minorUnitsForCurrency(currency);
  final sign = amountMinor < 0 ? '-' : '';
  final magnitude = amountMinor.abs().toString();
  if (digits == 0) return '$sign$magnitude';
  final padded = magnitude.padLeft(digits + 1, '0');
  final cut = padded.length - digits;
  return '$sign${padded.substring(0, cut)}.${padded.substring(cut)}';
}

String _date(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _csvCell(String value) {
  // A spreadsheet runs cells that start with these as formulas.
  final safe =
      RegExp(r'^[=+\-@\t\r]').hasMatch(value) &&
          !RegExp(r'^-?\d+(\.\d+)?$').hasMatch(value)
      ? "'$value"
      : value;
  if (RegExp(r'[",\r\n]').hasMatch(safe)) {
    return '"${safe.replaceAll('"', '""')}"';
  }
  return safe;
}
