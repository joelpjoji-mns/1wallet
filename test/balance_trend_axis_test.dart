import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/privacy_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_IN');
  });

  testWidgets(
    'BalanceTrendHomeWidget renders distinct Y-axis labels and non-overlapping X-axis dates at 320px',
    (tester) async {
      final base = sampleLedgerState();
      final state = base.copyWith(
        preferences: base.preferences.copyWith(
          baseCurrency: 'INR',
          displayCurrency: 'INR',
          locale: 'en_IN',
        ),
        accounts: [
          const Account(
            id: 'acc-big',
            name: 'Main Bank',
            type: 'bank',
            currency: 'INR',
            openingBalance: Money(amountMinor: 85000000, currency: 'INR'),
          ),
        ],
        transactions: [
          TransactionRecord(
            id: 'tx-big-inc',
            type: 'income',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-big',
            amount: const Money(amountMinor: 15000000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 15000000, currency: 'INR'),
            occurredAt: DateTime.now().subtract(const Duration(days: 10)),
          ),
        ],
      );

      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        'balance_trend_period': 'Last 30 days',
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(
            theme: AppTheme.amoled(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: BalanceTrendHomeWidget(state: state),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        if (find.text('Preparing balance trend...').evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      final yLabels = tester
          .widgetList<PrivacyText>(find.byType(PrivacyText))
          .map((w) => w.text)
          .where((t) => RegExp(r'^-?\d+(?:\.\d+)?[LK]$').hasMatch(t))
          .toList();
      final allTexts = tester
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .whereType<String>()
          .toList();
      expect(yLabels, isNotEmpty, reason: 'Texts rendered: $allTexts');
      expect(
        yLabels.toSet().length,
        yLabels.length,
        reason: 'Y-axis labels must not duplicate: $yLabels',
      );

      final dateLabels = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.data != null &&
            RegExp(r'^\d{1,2}\s[A-Za-z]{3}$').hasMatch(w.data!),
      );
      final rects = <Rect>[
        for (final element in dateLabels.evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ]..sort((a, b) => a.left.compareTo(b.left));
      expect(rects.length, greaterThanOrEqualTo(2));
      for (var i = 1; i < rects.length; i++) {
        expect(
          rects[i].left,
          greaterThanOrEqualTo(rects[i - 1].right - 0.5),
          reason: 'X-axis date labels overlapped: $rects',
        );
      }
    },
  );
}
