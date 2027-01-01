import '../data/ledger_models.dart';
import '../utils/currency_utils.dart';
import '../utils/number_formatter.dart';

/// One transaction read from an import file (CSV, OFX or QIF).
class ParsedWalletCsvRow {
  const ParsedWalletCsvRow({
    required this.rowNumber,
    required this.accountName,
    required this.amount,
    required this.type,
    this.categoryName,
    this.notes,
    this.occurredAt,
    this.payee,
    this.externalId,
  });

  /// Line in the file where the row starts, as a spreadsheet shows it.
  final int rowNumber;
  final String accountName;

  /// Unsigned for income and expense rows (the [type] says which way);
  /// signed for adjustments.
  final Money amount;
  final String type;
  final String? categoryName;
  final String? notes;

  /// Null when the date was missing or unreadable; such rows are rejected.
  final DateTime? occurredAt;
  final String? payee;

  /// The bank's own id for the row (OFX FITID), when the file has one.
  final String? externalId;
}

/// A row that could not be read, with the reason shown to the user.
class WalletImportIssue {
  const WalletImportIssue({required this.rowNumber, required this.message});

  final int rowNumber;
  final String message;

  @override
  String toString() => 'Row $rowNumber: $message';
}

/// How numeric dates such as 04/05/2026 are read.
enum ImportDateOrder {
  dayFirst('Day / month / year'),
  monthFirst('Month / day / year');

  const ImportDateOrder(this.label);

  final String label;
}

enum WalletImportFormat {
  csv('CSV', 'wallet_csv'),
  ofx('OFX', 'ofx_statement'),
  qif('QIF', 'qif_statement');

  const WalletImportFormat(this.label, this.batchSource);

  final String label;

  /// [ImportBatch.source] for imports of this format.
  final String batchSource;
}

class ParsedWalletCsvResult {
  const ParsedWalletCsvResult({
    required this.rows,
    this.issues = const [],
    this.dateOrder,
    this.dateOrderFromData = false,
    this.format = WalletImportFormat.csv,
  });

  final List<ParsedWalletCsvRow> rows;

  /// Rows that were skipped because they could not be read.
  final List<WalletImportIssue> issues;

  /// The order used for numeric dates; null when the file had none.
  final ImportDateOrder? dateOrder;

  /// Whether [dateOrder] was decided by the file itself (a day above 12)
  /// rather than by the fallback.
  final bool dateOrderFromData;
  final WalletImportFormat format;
}

/// Reads an amount in [currency] as integer minor units. Accepts decimal
/// commas, dot-grouped thousands, currency symbols, trailing minus signs
/// ("50.00-") and accounting brackets ("(50.00)").
int? parseImportAmountMinor(String value, String currency) {
  final trimmed = value.trim();
  final isNegative =
      RegExp(r'-\s*$').hasMatch(trimmed) ||
      (trimmed.startsWith('(') && trimmed.endsWith(')'));
  final cleaned = trimmed
      .replaceAll(RegExp(r'[^0-9.,\-]'), '')
      .replaceAll(RegExp(r'(?<!^)-'), '');
  if (cleaned.isEmpty || cleaned == '-') return null;
  final signed = isNegative && !cleaned.startsWith('-') ? '-$cleaned' : cleaned;
  final digits = minorUnitsForCurrency(currency);
  return parseDecimalMinorUnits(normalizeDotThousands(signed, digits), digits);
}

final _isoDate = RegExp(
  r'^(\d{4})\s*[-/.]\s*(\d{1,2})\s*[-/.]\s*(\d{1,2})(?:(?:T|\s+)(.+))?$',
);
final _basicIsoDate = RegExp(r'^(\d{4})(\d{2})(\d{2})$');
final _numericDate = RegExp(
  r"^(\d{1,2})\s*[-/.']\s*(\d{1,2})\s*[-/.']\s*(\d{4}|\d{2})(?:(?:T|\s+|\s*,\s*)(.+))?$",
);
final _dayMonthNameDate = RegExp(
  r'^(\d{1,2})(?:st|nd|rd|th)?[\s\-/.]*([A-Za-z]{3,9})\.?[\s\-/.,]*(\d{4}|\d{2})(?:\s+(.+))?$',
);
final _monthNameDayDate = RegExp(
  r'^([A-Za-z]{3,9})\.?[\s\-/.]*(\d{1,2})(?:st|nd|rd|th)?[\s,\-/.]*(\d{4})(?:\s+(.+))?$',
);
final _time = RegExp(
  r'^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?\s*([AaPp][Mm])?$',
);

const _monthNames = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// Picks the day/month order for a whole file from its [rawDates], so every
/// row is read the same way. A value like 25/03/2026 can only be day-first
/// and 03/25/2026 only month-first; the order with more such rows wins.
/// [forced] overrides the data; [fallback] is used when nothing decides it.
({ImportDateOrder? order, bool fromData}) resolveImportDateOrder(
  Iterable<String> rawDates, {
  ImportDateOrder? forced,
  ImportDateOrder fallback = ImportDateOrder.dayFirst,
}) {
  var numeric = 0;
  var dayFirstVotes = 0;
  var monthFirstVotes = 0;
  for (final raw in rawDates) {
    final match = _numericDate.firstMatch(_normalizeDate(raw));
    if (match == null) continue;
    numeric++;
    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    if (first > 12 && second <= 12) dayFirstVotes++;
    if (second > 12 && first <= 12) monthFirstVotes++;
  }
  if (forced != null) return (order: forced, fromData: false);
  if (numeric == 0) return (order: null, fromData: false);
  if (dayFirstVotes > monthFirstVotes) {
    return (order: ImportDateOrder.dayFirst, fromData: true);
  }
  if (monthFirstVotes > dayFirstVotes) {
    return (order: ImportDateOrder.monthFirst, fromData: true);
  }
  return (order: fallback, fromData: false);
}

/// Reads [raw] as a local date (and time, when present). Returns null for a
/// blank value or a date that does not exist, such as 31/02/2026; callers
/// report those rows instead of guessing a date.
DateTime? parseImportDate(
  String raw, {
  ImportDateOrder order = ImportDateOrder.dayFirst,
}) {
  final value = _normalizeDate(raw);
  if (value.isEmpty) return null;

  final iso = _isoDate.firstMatch(value);
  if (iso != null) {
    final date = _validDate(
      int.parse(iso.group(1)!),
      int.parse(iso.group(2)!),
      int.parse(iso.group(3)!),
    );
    if (date == null) return null;
    final rest = iso.group(4);
    if (rest == null) return date;
    final time = _withTime(date, rest);
    if (time != null) return time;
    final parsed = DateTime.tryParse(value.replaceFirst(' ', 'T'));
    if (parsed != null) return parsed.isUtc ? parsed.toLocal() : parsed;
    return date;
  }

  final basic = _basicIsoDate.firstMatch(value);
  if (basic != null) {
    return _validDate(
      int.parse(basic.group(1)!),
      int.parse(basic.group(2)!),
      int.parse(basic.group(3)!),
    );
  }

  final numeric = _numericDate.firstMatch(value);
  if (numeric != null) {
    final first = int.parse(numeric.group(1)!);
    final second = int.parse(numeric.group(2)!);
    final dayFirst = order == ImportDateOrder.dayFirst;
    final date = _validDate(
      _fullYear(numeric.group(3)!),
      dayFirst ? second : first,
      dayFirst ? first : second,
    );
    return _timeOrDate(date, numeric.group(4));
  }

  final dayName = _dayMonthNameDate.firstMatch(value);
  if (dayName != null) {
    final month = _monthNames[dayName.group(2)!.substring(0, 3).toLowerCase()];
    if (month == null) return null;
    final date = _validDate(
      _fullYear(dayName.group(3)!),
      month,
      int.parse(dayName.group(1)!),
    );
    return _timeOrDate(date, dayName.group(4));
  }

  final nameDay = _monthNameDayDate.firstMatch(value);
  if (nameDay != null) {
    final month = _monthNames[nameDay.group(1)!.substring(0, 3).toLowerCase()];
    if (month == null) return null;
    final date = _validDate(
      int.parse(nameDay.group(3)!),
      month,
      int.parse(nameDay.group(2)!),
    );
    return _timeOrDate(date, nameDay.group(4));
  }
  return null;
}

/// Why a date cell could not be used, for [WalletImportIssue.message].
String unreadableDateMessage(String raw) => raw.trim().isEmpty
    ? 'The date is missing.'
    : '"${raw.trim()}" is not a date that exists.';

String _normalizeDate(String raw) =>
    raw.trim().replaceAll(RegExp(r'^"|"$'), '').trim();

int _fullYear(String digits) {
  final year = int.parse(digits);
  return digits.length <= 2 ? 2000 + year : year;
}

DateTime? _validDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

DateTime? _timeOrDate(DateTime? date, String? rest) {
  if (date == null) return null;
  if (rest == null) return date;
  return _withTime(date, rest) ?? date;
}

DateTime? _withTime(DateTime date, String rest) {
  final match = _time.firstMatch(rest.trim());
  if (match == null) return null;
  var hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  final second = int.tryParse(match.group(3) ?? '') ?? 0;
  final meridiem = match.group(4)?.toLowerCase();
  if (meridiem != null) {
    if (hour < 1 || hour > 12) return null;
    if (meridiem == 'pm' && hour != 12) hour += 12;
    if (meridiem == 'am' && hour == 12) hour = 0;
  }
  if (hour > 23 || minute > 59 || second > 59) return null;
  return DateTime(date.year, date.month, date.day, hour, minute, second);
}

String? importTextOrNull(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}
