import '../data/ledger_models.dart';
import 'import_row.dart';

final _transactionStart = RegExp(r'<STMTTRN>', caseSensitive: false);
final _transactionEnd = RegExp(
  r'</STMTTRN>|<STMTTRN>|</BANKTRANLIST>',
  caseSensitive: false,
);
final _currencyDefault = RegExp(
  r'<CURDEF>\s*([A-Za-z]{3})',
  caseSensitive: false,
);
final _ofxDate = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:(\d{2})(\d{2})(\d{2})?)?');

/// Reads the bank and card transactions of an OFX or QFX statement, in both
/// the SGML (OFX 1.x) and XML (OFX 2.x) forms. Each row keeps the bank's
/// FITID as [ParsedWalletCsvRow.externalId], which is what stops the same
/// statement from being imported twice.
ParsedWalletCsvResult parseOfx(
  String raw, {
  String fallbackCurrency = kDefaultCurrency,
}) {
  final text = raw.replaceFirst('\uFEFF', '');
  final currencyMarks = [
    for (final match in _currencyDefault.allMatches(text))
      (offset: match.start, currency: match.group(1)!.toUpperCase()),
  ];
  final rows = <ParsedWalletCsvRow>[];
  final issues = <WalletImportIssue>[];
  var lineOffset = 0;
  var line = 1;

  for (final start in _transactionStart.allMatches(text)) {
    final bodyStart = start.end;
    final end = _transactionEnd.allMatches(text, bodyStart).firstOrNull;
    final body = text.substring(bodyStart, end?.start ?? text.length);
    for (; lineOffset < start.start; lineOffset++) {
      if (text.codeUnitAt(lineOffset) == 0x0A) line++;
    }
    final rowNumber = line;
    void reject(String message) =>
        issues.add(WalletImportIssue(rowNumber: rowNumber, message: message));

    var currency = fallbackCurrency.trim().toUpperCase();
    for (final mark in currencyMarks) {
      if (mark.offset < start.start) currency = mark.currency;
    }
    final transactionCurrency = _field(body, 'CURSYM')?.toUpperCase();
    if (transactionCurrency != null &&
        RegExp(r'^[A-Z]{3}$').hasMatch(transactionCurrency)) {
      currency = transactionCurrency;
    }

    final rawAmount = _field(body, 'TRNAMT') ?? '';
    final amountMinor = parseImportAmountMinor(rawAmount, currency);
    if (amountMinor == null) {
      reject(
        rawAmount.isEmpty
            ? 'The amount is missing.'
            : '"$rawAmount" is not an amount.',
      );
      continue;
    }
    final rawDate = _field(body, 'DTPOSTED') ?? _field(body, 'DTUSER') ?? '';
    final date = _parseOfxDate(rawDate);
    if (date == null) {
      reject(unreadableDateMessage(rawDate));
      continue;
    }

    rows.add(
      ParsedWalletCsvRow(
        rowNumber: rowNumber,
        accountName: '',
        amount: Money(amountMinor: amountMinor.abs(), currency: currency),
        type: amountMinor > 0 ? 'income' : 'expense',
        payee: _field(body, 'NAME') ?? _field(body, 'PAYEE'),
        notes: _field(body, 'MEMO'),
        occurredAt: date,
        externalId: _field(body, 'FITID'),
      ),
    );
  }

  return ParsedWalletCsvResult(
    rows: rows,
    issues: issues,
    format: WalletImportFormat.ofx,
  );
}

/// The value of the first `<TAG>` in [body], for both `<TAG>value` (SGML)
/// and `<TAG>value</TAG>` (XML). Basic XML entities are decoded.
String? _field(String body, String tag) {
  final match = RegExp(
    '<$tag>\\s*([^<\\r\\n]*)',
    caseSensitive: false,
  ).firstMatch(body);
  final value = match?.group(1)?.trim();
  if (value == null || value.isEmpty) return null;
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

/// OFX dates are `YYYYMMDD[HHMMSS[.XXX]][[offset:TZ]]`. The wall-clock time
/// the bank wrote is kept, so a late-evening payment stays on its own day.
DateTime? _parseOfxDate(String raw) {
  final match = _ofxDate.firstMatch(raw.trim());
  if (match == null) return null;
  final date =
      '${match.group(1)}-${match.group(2)}-${match.group(3)}'
      '${match.group(4) == null ? '' : ' ${match.group(4)}:${match.group(5)}:${match.group(6) ?? '00'}'}';
  return parseImportDate(date);
}
