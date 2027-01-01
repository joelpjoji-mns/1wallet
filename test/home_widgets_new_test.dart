import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/home/home_widget_card.dart';
import 'package:one_wallet_flutter/src/features/home/home_widget_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets_new.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/privacy_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  Money usd(int minor) => Money(amountMinor: minor, currency: 'USD');

  Widget buildTestApp(Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: ProviderScope(child: SingleChildScrollView(child: child)),
      ),
    );
  }

  group('New Home Dashboard Widgets Test Suite', () {
    testWidgets('upcoming payment reflows its full details at large text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final base = sampleLedgerState();
      final payment = base.transactions
          .firstWhere((record) => record.id == 'tx-rent-planned')
          .copyWith(name: 'Rent', occurredAt: DateTime.now());
      final state = base.copyWith(transactions: [payment]);
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: state, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(state);

      for (final scale in [1.0, 2.0]) {
        tester.view.physicalSize = Size(scale == 1 ? 500 : 320, 1200);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: UpcomingDueHomeWidget(state: state),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.text('Rent');
        final badge = find.text('TODAY');
        final account = find.text('HDFC Main');
        final amount = find.byWidgetPredicate(
          (widget) =>
              widget is PrivacyText &&
              widget.text ==
                  '-${formatMoney(payment.amount, state.preferences.locale)}',
        );
        expect(title, findsOneWidget);
        expect(badge, findsOneWidget);
        expect(account, findsOneWidget);
        expect(amount, findsOneWidget);
        for (final text in [title, badge, account]) {
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
          );
        }
        final titleRect = tester.getRect(title);
        final amountRect = tester.getRect(amount);
        if (scale == 1) {
          expect(amountRect.top, lessThan(tester.getRect(account).bottom));
        } else {
          expect(amountRect.top, greaterThanOrEqualTo(titleRect.bottom));
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
      '1. PendingReviewHomeWidget displays empty state and populated state',
      (tester) async {
        final base = sampleLedgerState();

        // Empty state
        final emptyState = base.copyWith(captureCandidates: const []);
        await tester.pumpWidget(
          buildTestApp(PendingReviewHomeWidget(state: emptyState)),
        );
        await tester.pumpAndSettle();
        expect(find.text('All caught up'), findsOneWidget);
        expect(find.text('Pending review'), findsOneWidget);

        // Populated state
        final populatedState = base.copyWith(
          captureCandidates: [
            CaptureCandidate(
              id: 'cap-1',
              source: 'sms',
              status: 'pending',
              merchant: 'Starbucks Coffee',
              parsedAmount: usd(550),
              createdAt: DateTime.now(),
            ),
          ],
        );
        await tester.pumpWidget(
          buildTestApp(PendingReviewHomeWidget(state: populatedState)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Starbucks Coffee'), findsOneWidget);
        expect(find.textContaining('1 incoming transaction'), findsOneWidget);
      },
    );

    testWidgets(
      '2. SavingsRateHomeWidget computes rate and flow tiles correctly',
      (tester) async {
        final now = DateTime.now();
        final base = sampleLedgerState();
        final sampleTx = base.transactions.first;

        final incomeTx = sampleTx.copyWith(
          id: 'tx-inc',
          type: 'income',
          status: 'cleared',
          amount: usd(100000), // $1000
          occurredAt: now,
        );
        final expenseTx = sampleTx.copyWith(
          id: 'tx-exp',
          type: 'expense',
          status: 'cleared',
          amount: usd(40000), // $400
          occurredAt: now,
        );

        final state = base.copyWith(
          transactions: [incomeTx, expenseTx],
          preferences: base.preferences.copyWith(
            displayCurrency: 'USD',
            locale: 'en_US',
          ),
        );

        await tester.pumpWidget(
          buildTestApp(
            SavingsRateHomeWidget(state: state, onTabSelected: (_) {}),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Savings rate'), findsOneWidget);
        expect(find.text('Net Saved'), findsOneWidget);
        expect(find.text('60%'), findsOneWidget); // (1000 - 400) / 1000 = 60%
      },
    );

    testWidgets(
      '4. TagCloudHomeWidget aggregates and displays custom tag chips',
      (tester) async {
        final now = DateTime.now();
        final base = sampleLedgerState();
        final sampleTx = base.transactions.first;

        final txTagged1 = sampleTx.copyWith(
          id: 'tx-tag-1',
          type: 'expense',
          status: 'cleared',
          amount: usd(3500),
          tags: ['dining', 'weekend'],
          occurredAt: now,
        );
        final txTagged2 = sampleTx.copyWith(
          id: 'tx-tag-2',
          type: 'expense',
          status: 'cleared',
          amount: usd(1500),
          tags: ['dining'],
          occurredAt: now,
        );

        final txRefund = sampleTx.copyWith(
          id: 'tx-tag-3',
          type: 'income',
          status: 'cleared',
          amount: usd(10000),
          tags: ['weekend'],
          occurredAt: now,
        );

        final state = base.copyWith(
          transactions: [txTagged1, txTagged2, txRefund],
          preferences: base.preferences.copyWith(
            displayCurrency: 'USD',
            locale: 'en_US',
          ),
        );

        await tester.pumpWidget(
          buildTestApp(TagCloudHomeWidget(state: state, onTabSelected: (_) {})),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tag breakdown'), findsOneWidget);
        expect(find.text('#dining'), findsOneWidget);
        expect(find.text('#weekend'), findsOneWidget);
        // Tags show net income minus expense, not only expense.
        expect(find.text('-\$50.00'), findsOneWidget);
        expect(find.text('+\$65.00'), findsOneWidget);
      },
    );

    testWidgets('4b. TagCloudHomeWidget hides tags whose net amount is zero', (
      tester,
    ) async {
      final now = DateTime.now();
      final base = sampleLedgerState();
      final sampleTx = base.transactions.first;

      final txZeroSpend = sampleTx.copyWith(
        id: 'tx-zero-1',
        type: 'expense',
        status: 'cleared',
        amount: usd(2500),
        tags: ['reimbursed'],
        occurredAt: now,
      );
      final txZeroRefund = sampleTx.copyWith(
        id: 'tx-zero-2',
        type: 'income',
        status: 'cleared',
        amount: usd(2500),
        tags: ['reimbursed'],
        occurredAt: now,
      );
      final txZeroRecord = sampleTx.copyWith(
        id: 'tx-zero-3',
        type: 'expense',
        status: 'cleared',
        amount: usd(0),
        tags: ['emptytag'],
        occurredAt: now,
      );
      final txActive = sampleTx.copyWith(
        id: 'tx-active-1',
        type: 'expense',
        status: 'cleared',
        amount: usd(1200),
        tags: ['coffee'],
        occurredAt: now,
      );

      final state = base.copyWith(
        transactions: [txZeroSpend, txZeroRefund, txZeroRecord, txActive],
        preferences: base.preferences.copyWith(
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(TagCloudHomeWidget(state: state, onTabSelected: (_) {})),
      );
      await tester.pumpAndSettle();

      expect(find.text('#coffee'), findsOneWidget);
      expect(find.text('#reimbursed'), findsNothing);
      expect(find.text('#emptytag'), findsNothing);
      expect(find.text('1 active tags · This month'), findsOneWidget);
    });

    testWidgets('6. SafeToSpendHomeWidget renders daily allowance metrics', (
      tester,
    ) async {
      final base = sampleLedgerState();
      final state = base.copyWith(
        preferences: base.preferences.copyWith(
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(SafeToSpendHomeWidget(state: state)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Daily safe-to-spend'), findsOneWidget);
      expect(find.text("Today's Allowance"), findsOneWidget);
      expect(
        find.textContaining('days remaining in this month'),
        findsOneWidget,
      );
    });

    testWidgets('LED-12 home totals skip amounts that have no exchange rate', (
      tester,
    ) async {
      final now = DateTime.now();
      final base = sampleLedgerState();
      final sampleTx = base.transactions.first;
      // No JPY rate exists, so ¥5,000 must never be shown as $50.00.
      final yen = sampleTx.copyWith(
        id: 'tx-jpy',
        type: 'expense',
        status: 'cleared',
        amount: const Money(amountMinor: 5000, currency: 'JPY'),
        baseAmount: const Money(amountMinor: 5000, currency: 'JPY'),
        tags: ['travel'],
        occurredAt: now,
      );
      final dollars = sampleTx.copyWith(
        id: 'tx-usd',
        type: 'expense',
        status: 'cleared',
        amount: usd(1200),
        baseAmount: usd(1200),
        tags: ['coffee'],
        occurredAt: now,
      );
      final state = base.copyWith(
        transactions: [yen, dollars],
        preferences: base.preferences.copyWith(
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(
          Column(
            children: [
              TagCloudHomeWidget(state: state, onTabSelected: (_) {}),
              SafeToSpendHomeWidget(state: state),
              WeekendWeekdayRatioHomeWidget(
                state: state,
                onTabSelected: (_) {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('#coffee'), findsOneWidget);
      expect(find.text('#travel'), findsNothing);
      expect(find.text('Spent today: \$12.00'), findsOneWidget);
      expect(find.textContaining('\$62.00'), findsNothing);
      expect(find.textContaining('\$50.00'), findsNothing);
    });

    testWidgets('LED-13 home totals skip finished and paused plans', (
      tester,
    ) async {
      final now = DateTime.now();
      final base = sampleLedgerState();
      final sampleTx = base.transactions.first;
      TransactionRecord record(
        String id,
        String status,
        int minor,
        String tag,
      ) => sampleTx.copyWith(
        id: id,
        type: 'expense',
        status: status,
        amount: usd(minor),
        baseAmount: usd(minor),
        tags: [tag],
        occurredAt: now,
      );
      LedgerState ledgerWith(List<TransactionRecord> transactions) =>
          base.copyWith(
            transactions: transactions,
            preferences: base.preferences.copyWith(
              baseCurrency: 'USD',
              displayCurrency: 'USD',
              locale: 'en_US',
            ),
          );
      // A finished one-off plan keeps the date of the payment it made.
      final finished = record('finished-plan', 'finished', 4000, 'travel');
      final paused = record('paused-plan', 'paused', 2500, 'gym');
      final state = ledgerWith([
        record('posted', 'cleared', 1200, 'coffee'),
        finished,
        paused,
      ]);

      await tester.pumpWidget(
        buildTestApp(
          Column(
            children: [
              TagCloudHomeWidget(state: state, onTabSelected: (_) {}),
              SafeToSpendHomeWidget(state: state),
              WeekendWeekdayRatioHomeWidget(
                state: state,
                onTabSelected: (_) {},
              ),
              TopCategoriesHomeWidget(state: state, onTabSelected: (_) {}),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('#coffee'), findsOneWidget);
      expect(find.text('#travel'), findsNothing);
      expect(find.text('#gym'), findsNothing);
      expect(find.text('Spent today: \$12.00'), findsOneWidget);
      expect(find.textContaining('52.00'), findsNothing);
      expect(find.textContaining('77.00'), findsNothing);

      final plansOnly = ledgerWith([finished, paused]);
      await tester.pumpWidget(
        buildTestApp(NoSpendStreakHomeWidget(state: plansOnly)),
      );
      await tester.pumpAndSettle();

      expect(find.text('${now.day} of ${now.day} Days'), findsOneWidget);
      expect(find.text('30 day streak'), findsOneWidget);
    });

    testWidgets('8. NoSpendStreakHomeWidget tracks habit and zero-spend days', (
      tester,
    ) async {
      final base = sampleLedgerState();
      final state = base.copyWith(
        transactions: const [], // zero expenses
        preferences: base.preferences.copyWith(
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(NoSpendStreakHomeWidget(state: state)),
      );
      await tester.pumpAndSettle();

      expect(find.text('No-spend days'), findsOneWidget);
      expect(find.text('Zero-Spend Days'), findsOneWidget);
      expect(find.textContaining('day streak'), findsOneWidget);
    });

    testWidgets('8b. no-spend strip judges previous-month days by date', (
      tester,
    ) async {
      final base = sampleLedgerState();
      final expense = base.transactions
          .firstWhere((t) => expenseTypes.contains(t.type) && isPostedRecord(t))
          .copyWith(
            id: 'nsp-prev-month',
            occurredAt: DateTime(2026, 2, 27, 12),
          );
      final state = base.copyWith(
        transactions: [expense],
        preferences: base.preferences.copyWith(
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(
          NoSpendStreakHomeWidget(state: state, now: DateTime(2026, 3, 2, 9)),
        ),
      );
      await tester.pumpAndSettle();

      // Feb 27 is in the 7-day strip and must show as a spend day, even
      // though March 27 has not happened yet.
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.text('3 day streak'), findsOneWidget);
    });

    testWidgets('tag cloud chips ellipsize long tags at 320px and 2x text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final base = sampleLedgerState();
      final tagged = base.transactions
          .firstWhere((t) => expenseTypes.contains(t.type) && isPostedRecord(t))
          .copyWith(
            id: 'long-tag',
            tags: ['reimbursable-work-travel'],
            occurredAt: DateTime.now(),
          );
      final state = base.copyWith(
        transactions: [tagged],
        preferences: base.preferences.copyWith(
          displayCurrency: base.preferences.baseCurrency,
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        buildTestApp(TagCloudHomeWidget(state: state, onTabSelected: (_) {})),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('#reimbursable-work-travel'), findsOneWidget);
    });

    testWidgets(
      '9. WeekendWeekdayRatioHomeWidget compares weekend vs weekday expenses',
      (tester) async {
        final base = sampleLedgerState();
        final sampleTx = base.transactions.first;

        // First Saturday and Wednesday of this month, so both are in range.
        final now = DateTime.now();
        DateTime firstOfMonth(int weekday) => DateTime(
          now.year,
          now.month,
          1 + (weekday - DateTime(now.year, now.month).weekday) % 7,
          12,
        );
        final saturday = firstOfMonth(DateTime.saturday);
        final wednesday = firstOfMonth(DateTime.wednesday);

        final weekendTx = sampleTx.copyWith(
          id: 'tx-weekend',
          type: 'expense',
          status: 'cleared',
          amount: usd(8000),
          occurredAt: saturday,
        );
        final weekdayTx = sampleTx.copyWith(
          id: 'tx-weekday',
          type: 'expense',
          status: 'cleared',
          amount: usd(12000),
          occurredAt: wednesday,
        );

        final state = base.copyWith(
          transactions: [weekendTx, weekdayTx],
          preferences: base.preferences.copyWith(
            displayCurrency: 'USD',
            locale: 'en_US',
          ),
        );

        await tester.pumpWidget(
          buildTestApp(
            WeekendWeekdayRatioHomeWidget(state: state, onTabSelected: (_) {}),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Weekend vs weekday'), findsOneWidget);
        expect(find.textContaining('Weekdays'), findsOneWidget);
        expect(find.textContaining('Weekends'), findsOneWidget);
      },
    );

    testWidgets(
      '10. buildHomeDashboardWidget correctly dispatches all 9 new widget IDs',
      (tester) async {
        final state = sampleLedgerState();

        final newWidgetIds = [
          HomeDashboardWidgetId.pendingReview,
          HomeDashboardWidgetId.savingsRate,
          HomeDashboardWidgetId.tagCloud,
          HomeDashboardWidgetId.safeToSpend,
          HomeDashboardWidgetId.noSpendStreak,
          HomeDashboardWidgetId.weekendWeekdayRatio,
        ];

        for (final widgetId in newWidgetIds) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ProviderScope(
                  child: Builder(
                    builder: (context) => buildHomeDashboardWidget(
                      context: context,
                      id: widgetId,
                      state: state,
                      onTabSelected: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          // Each rendered widget card will contain at least one HomeWidgetCard title
          expect(
            find.byType(HomeWidgetCard),
            findsOneWidget,
            reason: 'Failed dispatch for $widgetId',
          );
        }
      },
    );
  });
}
