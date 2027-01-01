import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/widgets/privacy_text.dart';

import '../fixtures/sample_ledger.dart';

/// Source-level accessibility guards that apply to every file under `lib/`.
void main() {
  Iterable<File> libDartFiles() =>
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));

  String relative(File file) => file.path.replaceAll(r'\', '/');

  test('no interactive widget shrinks its tap target with a compact '
      'visual density', () {
    // Negative densities also shrink Material's padded tap target below 48dp
    // (48 + baseSizeAdjustment). Use AppButtonStyles.compact / compactIcon,
    // which keep compact visuals with a 48dp hit area.
    const allowlist = <String, String>{
      // Tag InputChip (shrinkWrap, delete icon only) is owned by the add-record
      // screen rework; tracked in the a11y audit report.
      'lib/src/features/transactions/add_record_screen.dart': 'A11Y tag chip',
    };
    final pattern = RegExp(r'VisualDensity\.(compact|comfortable)');
    final offenders = <String>[];
    for (final file in libDartFiles()) {
      final path = relative(file);
      if (allowlist.containsKey(path)) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].trimLeft();
        if (code.startsWith('//')) continue;
        if (pattern.hasMatch(code)) {
          offenders.add('$path:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('backup and restore status is announced as a live region', () {
    final source = File('lib/src/features/settings/data_backup_screen.dart')
        .readAsStringSync();
    expect(
      source,
      contains('Semantics(liveRegion: true, child: Text(_status!))'),
    );
  });

  test('masked amounts are spoken as "Amount hidden", never as bullets', () {
    final base = sampleLedgerState();
    final private = base.copyWith(
      preferences: base.preferences.copyWith(privacyModeEnabled: true),
    );
    expect(spokenMoneyIfPrivate(private, '₹1,234.00'), 'Amount hidden');
    expect(spokenMoneyIfPrivate(base, '₹1,234.00'), '₹1,234.00');
    expect(
      maskedAmountSemanticsLabel('Due: ${maskAmountDigits(r'$1,234.56')}'),
      'Due: Amount hidden',
    );
    expect(maskedAmountSemanticsLabel(r'$1,234.56'), isNull);
    expect(maskedAmountSemanticsLabel('•••• 1234'), isNull);
  });

  // Every maskMoneyIfPrivate call site, keyed by file, with the sink that
  // announces it as "Amount hidden" (PremiumRow/MetricTile/InfoRow/
  // HomeMetricTile/MiniFlowStat/_MetaChip/AddRecordSelectorBox apply
  // maskedAmountSemanticsLabel; PickerOption renders via PremiumRow; direct
  // texts use MaskedAmountText or PrivacyText). A new call site fails here
  // until its sink is checked and the count is updated.
  test('every masked amount site is routed to "Amount hidden" semantics', () {
    const expected = {
      'accounts/account_editor_screen.dart': 1, // InfoRow
      'accounts/accounts_screen.dart': 4, // PremiumRow meta
      'accounts/reconcile_balance_dialog.dart': 1, // MaskedAmountText
      'calendar/calendar_screen.dart': 1, // PickerOption
      'capture/capture_detail_screen.dart': 1, // PickerOption
      'capture/capture_diagnostics_screen.dart': 1, // _MetaChip
      'capture/notification_capture_screen.dart': 2, // InfoRow, Masked
      'capture/sms_capture_screen.dart': 2, // InfoRow, MaskedAmountText
      'cards/cards_screen.dart': 1, // MaskedAmountText
      'common/minor_units_input.dart': 1, // MetricTile, PremiumRow, Masked
      'currencies/currencies_screen.dart': 1, // MetricTile
      'home/home_widgets_new.dart': 5, // HomeMetricTile, MaskedAmountText
      // Chart tooltip (painted, not in semantics), HomeMetricTile, a width
      // measurement, MaskedAmountText.
      'home/home_widgets.dart': 4,
      'loans/loans_screen.dart': 5, // MetricTile, PickerOption, Masked
      'recurring/recurring_screen.dart': 7, // MiniFlowRail, PickerOption,
      // PrivacyText
      'transactions/add_record_screen.dart': 1, // PickerOption
      'transactions/add_record_widgets.dart': 2, // AddRecordSelectorBox
      'transactions/transaction_detail_screen.dart': 2, // PremiumRow meta
      'transactions/transactions_screen.dart': 1, // PickerOption
      'workflows/workflow_editor_screen.dart': 1, // PickerOption
    };
    final actual = <String, int>{};
    for (final file in Directory(
      'lib/src/features',
    ).listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final count = 'maskMoneyIfPrivate('
          .allMatches(file.readAsStringSync())
          .length;
      if (count == 0) continue;
      final rel = file.path
          .replaceAll(r'\', '/')
          .split('lib/src/features/')
          .last;
      actual[rel] = count;
    }
    expect(actual, expected);
    final kit = File('lib/src/widgets/app_kit.dart').readAsStringSync();
    expect('maskedAmountSemanticsLabel('.allMatches(kit).length, 7);
  });
}
