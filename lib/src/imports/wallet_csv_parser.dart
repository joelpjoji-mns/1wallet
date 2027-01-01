import '../data/ledger_models.dart';
import 'import_row.dart';

export 'import_row.dart';

class WalletCsvColumnMapping {
  const WalletCsvColumnMapping({
    this.hasHeader = false,
    this.dateColumn,
    this.accountColumn,
    this.amountColumn,
    this.categoryColumn,
    this.notesColumn,
    this.typeColumn,
    this.currencyColumn,
    this.payeeColumn,
  });

  final bool hasHeader;
  final int? dateColumn;
  final int? accountColumn;
  final int? amountColumn;
  final int? categoryColumn;
  final int? notesColumn;
  final int? typeColumn;
  final int? currencyColumn;
  final int? payeeColumn;
}

/// Reads a wallet CSV into import rows.
///
/// The day/month order of numeric dates is decided once for the whole file
/// (see [resolveImportDateOrder]); pass [dateOrder] to force it. Rows with a
/// missing or impossible date, an unreadable amount or a bad currency are
/// left out and listed in [ParsedWalletCsvResult.issues].
ParsedWalletCsvResult parseWalletCsv(
  String rawCsv, {
  String fallbackCurrency = kDefaultCurrency,
  WalletCsvColumnMapping? mapping,
  ImportDateOrder? dateOrder,
  ImportDateOrder ambiguousDateOrder = ImportDateOrder.dayFirst,
}) {
  final records = _csvRecords(rawCsv.replaceFirst('\uFEFF', ''));
  if (records.isEmpty) {
    return const ParsedWalletCsvResult(rows: []);
  }

  final delimiter = _detectDelimiter(records.first.text);
  final header = _splitCsvLine(
    records.first.text,
    delimiter,
  ).map(_normalizeHeader).toList();
  final hasHeader = mapping?.hasHeader ?? _hasKnownHeader(header);
  final startIndex = hasHeader ? 1 : 0;
  final indexes = mapping == null
      ? (hasHeader ? _headerIndexes(header) : _defaultIndexes())
      : _mappingIndexes(mapping);

  final lines = [
    for (var index = startIndex; index < records.length; index++)
      (
        rowNumber: records[index].lineNumber,
        values: _splitCsvLine(records[index].text, delimiter),
      ),
  ];
  final resolved = resolveImportDateOrder(
    lines.map((line) => _value(line.values, indexes['date'])),
    forced: dateOrder,
    fallback: ambiguousDateOrder,
  );
  final order = resolved.order ?? ambiguousDateOrder;

  final rows = <ParsedWalletCsvRow>[];
  final issues = <WalletImportIssue>[];
  for (final line in lines) {
    final values = line.values;
    final rowNumber = line.rowNumber;
    void reject(String message) =>
        issues.add(WalletImportIssue(rowNumber: rowNumber, message: message));

    final rawCurrency = _value(values, indexes['currency']).toUpperCase();
    final currency = rawCurrency.isEmpty
        ? fallbackCurrency.trim().toUpperCase()
        : rawCurrency;
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      reject('"$rawCurrency" is not a 3-letter currency code.');
      continue;
    }
    final rawAmount = _value(values, indexes['amount']);
    final amountMinor = parseImportAmountMinor(rawAmount, currency);
    if (amountMinor == null) {
      reject(
        rawAmount.isEmpty
            ? 'The amount is missing.'
            : '"$rawAmount" is not an amount.',
      );
      continue;
    }
    final rawDate = _value(values, indexes['date']);
    final date = parseImportDate(rawDate, order: order);
    if (date == null) {
      reject(unreadableDateMessage(rawDate));
      continue;
    }

    final typeValue = _value(
      values,
      indexes['type'],
    ).toLowerCase().replaceAll(' ', '_');
    // Prefer an explicit type column; only fall back to the amount sign when
    // the type column doesn't say income/expense.
    final String type;
    if (typeValue == 'transfer' ||
        typeValue == 'card_payment' ||
        typeValue == 'loan_repayment' ||
        typeValue == 'adjustment') {
      type = typeValue;
    } else if (typeValue.contains('income')) {
      type = 'income';
    } else if (typeValue.contains('expense')) {
      type = 'expense';
    } else {
      type = amountMinor > 0 ? 'income' : 'expense';
    }

    rows.add(
      ParsedWalletCsvRow(
        rowNumber: rowNumber,
        accountName: _value(values, indexes['account']),
        amount: Money(
          amountMinor: type == 'adjustment' ? amountMinor : amountMinor.abs(),
          currency: currency,
        ),
        type: type,
        categoryName: importTextOrNull(_value(values, indexes['category'])),
        notes: importTextOrNull(_value(values, indexes['notes'])),
        payee: importTextOrNull(_value(values, indexes['payee'])),
        occurredAt: date,
      ),
    );
  }

  return ParsedWalletCsvResult(
    rows: rows,
    issues: issues,
    dateOrder: resolved.order,
    dateOrderFromData: resolved.fromData,
  );
}

bool _hasKnownHeader(List<String> header) {
  return header.contains('amount') ||
      header.contains('account') ||
      header.contains('date');
}

Map<String, int> _headerIndexes(List<String> header) {
  int firstOf(List<String> names) {
    for (final name in names) {
      final index = header.indexOf(name);
      if (index != -1) return index;
    }
    return -1;
  }

  return {
    'date': firstOf(['date', 'occurredat', 'time']),
    'account': firstOf(['account', 'wallet', 'sourceaccount']),
    'amount': firstOf(['amount', 'value', 'money']),
    'category': firstOf(['category', 'label']),
    'notes': firstOf(['notes', 'note', 'description', 'memo']),
    'type': firstOf(['type', 'kind']),
    'currency': firstOf(['currency', 'ccy']),
    'payee': firstOf(['payee', 'merchant', 'name', 'counterparty']),
  };
}

Map<String, int> _defaultIndexes() {
  return {
    'date': 0,
    'account': 1,
    'amount': 2,
    'category': 3,
    'notes': 4,
    'type': 5,
    'currency': 6,
    'payee': -1,
  };
}

Map<String, int> _mappingIndexes(WalletCsvColumnMapping mapping) {
  return {
    'date': _columnToIndex(mapping.dateColumn),
    'account': _columnToIndex(mapping.accountColumn),
    'amount': _columnToIndex(mapping.amountColumn),
    'category': _columnToIndex(mapping.categoryColumn),
    'notes': _columnToIndex(mapping.notesColumn),
    'type': _columnToIndex(mapping.typeColumn),
    'currency': _columnToIndex(mapping.currencyColumn),
    'payee': _columnToIndex(mapping.payeeColumn),
  };
}

int _columnToIndex(int? column) {
  if (column == null || column <= 0) return -1;
  return column - 1;
}

String _normalizeHeader(String value) {
  return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}

/// Splits [raw] into CSV records, keeping line breaks inside quoted fields
/// and remembering the line each record starts on. Blank lines are skipped.
List<({int lineNumber, String text})> _csvRecords(String raw) {
  final records = <({int lineNumber, String text})>[];
  final buffer = StringBuffer();
  var inQuotes = false;
  var line = 1;
  var startLine = 1;
  void flush() {
    final text = buffer.toString();
    if (text.trim().isNotEmpty) {
      records.add((lineNumber: startLine, text: text.trim()));
    }
    buffer.clear();
  }

  for (var index = 0; index < raw.length; index++) {
    final char = raw[index];
    if (char == '"') inQuotes = !inQuotes;
    if ((char == '\n' || char == '\r') && !inQuotes) {
      if (char == '\r' && index + 1 < raw.length && raw[index + 1] == '\n') {
        index++;
      }
      flush();
      line++;
      startLine = line;
      continue;
    }
    if (char == '\n') line++;
    buffer.write(char);
  }
  flush();
  return records;
}

/// Comma unless the first record clearly uses semicolons or tabs, as
/// spreadsheets set to a decimal-comma locale do.
String _detectDelimiter(String firstRecord) {
  int count(String delimiter) => _splitCsvLine(firstRecord, delimiter).length;
  final commas = count(',');
  final semicolons = count(';');
  final tabs = count('\t');
  if (tabs > commas && tabs >= semicolons) return '\t';
  if (semicolons > commas) return ';';
  return ',';
}

List<String> _splitCsvLine(String line, String delimiter) {
  final values = <String>[];
  final buffer = StringBuffer();
  var inQuotes = false;
  for (var index = 0; index < line.length; index++) {
    final char = line[index];
    if (char == '"') {
      if (inQuotes && index + 1 < line.length && line[index + 1] == '"') {
        buffer.write('"');
        index++;
      } else {
        inQuotes = !inQuotes;
      }
      continue;
    }
    if (char == delimiter && !inQuotes) {
      values.add(buffer.toString().trim());
      buffer.clear();
      continue;
    }
    buffer.write(char);
  }
  values.add(buffer.toString().trim());
  return values;
}

String _value(List<String> values, int? index) {
  if (index == null || index < 0 || index >= values.length) return '';
  return values[index].trim();
}
