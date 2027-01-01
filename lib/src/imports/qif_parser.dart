import '../data/ledger_models.dart';
import 'import_row.dart';

const _supportedTypes = {'bank', 'cash', 'ccard', 'oth a', 'oth l'};

/// Reads the bank, cash and card transactions of a QIF file. QIF has no
/// currency, so amounts are read in [fallbackCurrency] (the account being
/// imported into). Investment, category and memorised lists are skipped.
/// A category in brackets (`L[Savings]`) is a transfer; it comes through as
/// a `transfer` row, which the importer turns away with a reason.
ParsedWalletCsvResult parseQif(
  String raw, {
  String fallbackCurrency = kDefaultCurrency,
  ImportDateOrder? dateOrder,
  ImportDateOrder ambiguousDateOrder = ImportDateOrder.monthFirst,
}) {
  final records = <_QifRecord>[];
  final issues = <WalletImportIssue>[];
  var section = '';
  var accountName = '';
  var skippedSection = '';
  _QifRecord? current;

  final lines = raw.replaceFirst('\uFEFF', '').split(RegExp(r'\r\n|\r|\n'));
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trimRight();
    if (line.trim().isEmpty) continue;
    if (line.startsWith('!')) {
      final header = line.substring(1).trim().toLowerCase();
      if (header.startsWith('type:')) {
        section = header.substring(5).trim();
      } else if (header == 'account') {
        section = 'account';
      } else if (header.startsWith('option') || header.startsWith('clear')) {
        continue;
      } else {
        section = header;
      }
      current = null;
      if (section != 'account' &&
          !_supportedTypes.contains(section) &&
          skippedSection != section) {
        skippedSection = section;
        issues.add(
          WalletImportIssue(
            rowNumber: index + 1,
            message: '"${line.substring(1).trim()}" lists are not imported.',
          ),
        );
      }
      continue;
    }
    final code = line[0];
    final value = line.substring(1).trim();
    if (section == 'account') {
      if (code == 'N') accountName = value;
      continue;
    }
    if (!_supportedTypes.contains(section)) continue;
    if (code == '^') {
      if (current != null) records.add(current);
      current = null;
      continue;
    }
    current ??= _QifRecord(index + 1, accountName);
    switch (code) {
      case 'D':
        current.date = value;
      case 'T' || 'U':
        current.amount ??= value;
      case 'P':
        current.payee = value;
      case 'M':
        current.memo = value;
      case 'L':
        current.category = value;
    }
  }
  if (current != null) records.add(current);

  final resolved = resolveImportDateOrder(
    records.map((record) => record.date ?? ''),
    forced: dateOrder,
    fallback: ambiguousDateOrder,
  );
  final order = resolved.order ?? ambiguousDateOrder;
  final currency = fallbackCurrency.trim().toUpperCase();
  final rows = <ParsedWalletCsvRow>[];
  for (final record in records) {
    void reject(String message) => issues.add(
      WalletImportIssue(rowNumber: record.rowNumber, message: message),
    );
    final rawAmount = record.amount ?? '';
    final amountMinor = parseImportAmountMinor(rawAmount, currency);
    if (amountMinor == null) {
      reject(
        rawAmount.isEmpty
            ? 'The amount is missing.'
            : '"$rawAmount" is not an amount.',
      );
      continue;
    }
    final rawDate = record.date ?? '';
    final date = parseImportDate(rawDate, order: order);
    if (date == null) {
      reject(unreadableDateMessage(rawDate));
      continue;
    }
    final category = _category(record.category);
    rows.add(
      ParsedWalletCsvRow(
        rowNumber: record.rowNumber,
        accountName: record.accountName,
        amount: Money(amountMinor: amountMinor.abs(), currency: currency),
        type: category.isTransfer
            ? 'transfer'
            : (amountMinor > 0 ? 'income' : 'expense'),
        categoryName: category.isTransfer ? null : category.name,
        payee: importTextOrNull(record.payee),
        notes: importTextOrNull(record.memo),
        occurredAt: date,
      ),
    );
  }
  issues.sort((a, b) => a.rowNumber.compareTo(b.rowNumber));

  return ParsedWalletCsvResult(
    rows: rows,
    issues: issues,
    dateOrder: resolved.order,
    dateOrderFromData: resolved.fromData,
    format: WalletImportFormat.qif,
  );
}

/// `Food:Coffee/Business` → `Coffee`; `[Savings]` is a transfer.
({String? name, bool isTransfer}) _category(String? raw) {
  final value = importTextOrNull(raw);
  if (value == null) return (name: null, isTransfer: false);
  if (value.startsWith('[')) return (name: null, isTransfer: true);
  final withoutClass = value.split('/').first;
  return (
    name: importTextOrNull(withoutClass.split(':').last),
    isTransfer: false,
  );
}

class _QifRecord {
  _QifRecord(this.rowNumber, this.accountName);

  final int rowNumber;
  final String accountName;
  String? date;
  String? amount;
  String? payee;
  String? memo;
  String? category;
}
