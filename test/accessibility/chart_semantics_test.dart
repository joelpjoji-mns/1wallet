import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fixtures/sample_ledger.dart';
import '../test_harness.dart';

/// A11Y-6: the balance trend chart exposes a spoken summary, and Privacy
/// mode announces "Amount hidden" instead of masked digits.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_IN');
  });

  for (final privacy in [false, true]) {
    testWidgets(
      'balance trend chart has a semantic summary (privacy: $privacy)',
      (tester) async {
        final base = sampleLedgerState();
        final state = base.copyWith(
          preferences: base.preferences.copyWith(
            baseCurrency: 'INR',
            displayCurrency: 'INR',
            locale: 'en_IN',
            privacyModeEnabled: privacy,
          ),
        );
        tester.view.physicalSize = const Size(390, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final handle = tester.ensureSemantics();
        SharedPreferences.setMockInitialValues({
          'balance_trend_period': 'Last 30 days',
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: authenticatedSampleOverrides(ledger: state),
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: BalanceTrendHomeWidget(state: state),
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

        final chart = find.bySemanticsLabel(RegExp(r'^Balance trend, '));
        expect(chart, findsOneWidget);
        final label = tester.getSemantics(chart).label;
        expect(label, contains('latest'));
        if (privacy) {
          expect(label, contains('Amount hidden'));
          expect(label, isNot(contains('•')));
          expect(label, isNot(contains('₹')));
        } else {
          expect(label, contains('₹'));
          expect(label, isNot(contains('Amount hidden')));
        }
        handle.dispose();
      },
    );
  }
}
