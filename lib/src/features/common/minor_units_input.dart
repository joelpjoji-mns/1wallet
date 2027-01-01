import '../../data/ledger_models.dart';
import '../../ledger/ledger_selectors.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/privacy_text.dart';

/// Editable text for [minor] units of [currency], without grouping:
/// `125000 INR` -> `1250`, `125050 INR` -> `1250.50`, `1250 JPY` -> `1250`.
String minorUnitsInputText(int minor, String currency) {
  final digits = minorUnits(currency);
  final sign = minor < 0 ? '-' : '';
  final value = minor.abs();
  if (digits <= 0) return '$sign$value';
  var factor = 1;
  for (var i = 0; i < digits; i++) {
    factor *= 10;
  }
  final fraction = value % factor;
  if (fraction == 0) return '$sign${value ~/ factor}';
  return '$sign${value ~/ factor}.${'$fraction'.padLeft(digits, '0')}';
}

/// Parses a typed amount into minor units of [currency] with integer maths.
/// Empty text is `0`; anything that is not a number is `null`.
int? parseMinorUnitsInput(String text, String currency) {
  final digits = minorUnits(currency);
  return parseDecimalMinorUnits(
    normalizeDotThousands(text.trim(), digits),
    digits,
  );
}

/// [minor] units of [currency] formatted for display, masked in Privacy mode.
String formatMinorUnits(LedgerState state, int minor, String currency) =>
    maskMoneyIfPrivate(
      state,
      formatMoney(
        Money(amountMinor: minor, currency: currency),
        state.preferences.locale,
      ),
    );
