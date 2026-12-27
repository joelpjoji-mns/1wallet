import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_components.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

void main() {
  for (final isDark in [false, true]) {
    final mode = isDark ? 'dark' : 'light';
    final theme = isDark
        ? AppTheme.amoled(useSystemColor: false)
        : AppTheme.light(useSystemColor: false);

    testWidgets(
      'Account groups and Categories match Savings rate positiveTone in $mode',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final now = DateTime.now();
        final base = emptyLedgerState(userId: 'color-test');
        final account = Account(
          id: 'acc-1',
          name: 'Checking',
          type: 'bank',
          currency: base.preferences.baseCurrency,
          openingBalance: Money(
            amountMinor: 500000,
            currency: base.preferences.baseCurrency,
          ),
        );
        const salary = Category(
          id: 'cat-sal',
          name: 'Salary',
          kind: 'income',
          color: Color(0xFF8B5CF6),
        );
        const food = Category(
          id: 'cat-food',
          name: 'Food',
          kind: 'expense',
          color: Color(0xFFF59E0B),
        );
        final state = base.copyWith(
          accounts: [account],
          categories: [salary, food],
          transactions: [
            TransactionRecord(
              id: 't1',
              type: 'income',
              status: 'posted',
              source: 'manual',
              accountId: account.id,
              categoryId: salary.id,
              amount: Money(
                amountMinor: 200000,
                currency: base.preferences.baseCurrency,
              ),
              baseAmount: Money(
                amountMinor: 200000,
                currency: base.preferences.baseCurrency,
              ),
              occurredAt: now,
            ),
            TransactionRecord(
              id: 't2',
              type: 'expense',
              status: 'posted',
              source: 'manual',
              accountId: account.id,
              categoryId: food.id,
              amount: Money(
                amountMinor: 40000,
                currency: base.preferences.baseCurrency,
              ),
              baseAmount: Money(
                amountMinor: 40000,
                currency: base.preferences.baseCurrency,
              ),
              occurredAt: now,
            ),
          ],
        );

        late Color expectedPositive;
        late Color expectedNegative;

        await tester.pumpWidget(
          ProviderScope(
            overrides: authenticatedSampleOverrides(
              ledger: state,
              prefs: prefs,
            ),
            child: MaterialApp(
              theme: theme,
              home: Builder(
                builder: (context) {
                  expectedPositive = positiveTone(context);
                  expectedNegative = Theme.of(context).colorScheme.error;
                  return Scaffold(
                    body: SingleChildScrollView(
                      child: Column(
                        children: [
                          AccountGroupsHomeWidget(state: state),
                          TopCategoriesHomeWidget(
                            state: state,
                            onTabSelected: (_) {},
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Account groups: positive balance text & progress bar match positiveTone.
        final groupWidget = find.byType(AccountGroupsHomeWidget);
        final groupBar = tester.widget<HomeLiveProgressBar>(
          find.descendant(
            of: groupWidget,
            matching: find.byType(HomeLiveProgressBar),
          ),
        );
        expect(groupBar.color, expectedPositive);
        final groupTexts = tester.widgetList<Text>(
          find.descendant(of: groupWidget, matching: find.byType(Text)),
        );
        final groupAmount = groupTexts.firstWhere(
          (t) => t.data != null && t.data!.contains('6,600'),
        );
        expect(groupAmount.style?.color, expectedPositive);

        // Categories: positive net text & bar use positiveTone; negative use error
        // (ignoring custom category colors 0xFF8B5CF6 / 0xFFF59E0B).
        final catWidget = find.byType(TopCategoriesHomeWidget);
        final catBars = tester
            .widgetList<HomeLiveProgressBar>(
              find.descendant(
                of: catWidget,
                matching: find.byType(HomeLiveProgressBar),
              ),
            )
            .toList();
        expect(catBars.length, 2);
        expect(catBars[0].color, expectedPositive);
        expect(catBars[1].color, expectedNegative);

        final catTexts = tester.widgetList<Text>(
          find.descendant(of: catWidget, matching: find.byType(Text)),
        );
        final salaryAmount = catTexts.firstWhere(
          (t) => t.data != null && t.data!.startsWith('+'),
        );
        expect(salaryAmount.style?.color, expectedPositive);
        final foodAmount = catTexts.firstWhere(
          (t) => t.data != null && t.data!.startsWith('-'),
        );
        expect(foodAmount.style?.color, expectedNegative);
      },
    );
  }
}
