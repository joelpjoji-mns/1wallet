import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/calendar/calendar_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CalendarScreen Day Selection', () {
    testWidgets('desktop view opens centered dialog with close button', (
      tester,
    ) async {
      await initializeDateFormatting();
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = sampleLedgerState();

      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(
            home: Scaffold(body: CalendarScreen(onMenuPressed: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap on day 15 cell
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();

      // Desktop uses a Dialog, not a ModalBottomSheet
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);

      // Verify close button dismisses dialog
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('mobile view opens constrained bottom sheet', (tester) async {
      await initializeDateFormatting();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = sampleLedgerState();

      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(
            home: Scaffold(body: CalendarScreen(onMenuPressed: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap on day 15 cell
      await tester.tap(find.text('15').first);
      await tester.pumpAndSettle();

      // Mobile uses BottomSheet
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets(
      'AMOLED theme renders pure black card without GlassCard in sheet',
      (tester) async {
        await initializeDateFormatting();
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final state = sampleLedgerState();

        await tester.pumpWidget(
          ProviderScope(
            overrides: authenticatedSampleOverrides(ledger: state),
            child: MaterialApp(
              theme: AppTheme.amoled(),
              home: Scaffold(body: CalendarScreen(onMenuPressed: () {})),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap on day 15 cell
        await tester.tap(find.text('15').first);
        await tester.pumpAndSettle();

        // In AMOLED mode, the day popup should not wrap in a GlassCard
        final dialogFinder = find.byType(Dialog);
        expect(dialogFinder, findsOneWidget);
        expect(
          find.descendant(
            of: dialogFinder,
            matching: find.byType(GlassContainer),
          ),
          findsNothing,
        );
      },
    );
  });

  group('LED-13 calendar month totals', () {
    testWidgets('count posted records and each plan once', (tester) async {
      await initializeDateFormatting();
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9);
      final base = sampleLedgerState();
      final sampleTx = base.transactions.first;
      Money usd(int minor) => Money(amountMinor: minor, currency: 'USD');
      TransactionRecord expense(
        String id,
        String status,
        int minor, {
        String source = 'manual',
        String? frequency,
      }) => TransactionRecord(
        id: id,
        type: 'expense',
        status: status,
        source: source,
        accountId: sampleTx.accountId,
        categoryId: sampleTx.categoryId,
        amount: usd(minor),
        baseAmount: usd(minor),
        occurredAt: today,
        recurrenceFrequency: frequency,
      );
      final state = base.copyWith(
        transactions: [
          expense('posted', 'cleared', 1200),
          // A finished one-off plan keeps the date of the payment it made.
          expense(
            'finished-plan',
            'finished',
            4000,
            source: 'recurring',
            frequency: 'once',
          ),
          expense(
            'paused-plan',
            'paused',
            2500,
            source: 'recurring',
            frequency: 'monthly',
          ),
          // Plans added over MCP or import are forecast like any other plan.
          expense(
            'mcp-plan',
            'scheduled',
            3000,
            source: 'mcp',
            frequency: 'monthly',
          ),
        ],
        preferences: base.preferences.copyWith(
          baseCurrency: 'USD',
          displayCurrency: 'USD',
          locale: 'en_US',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(
            home: Scaffold(body: CalendarScreen(onMenuPressed: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pill = tester.widget<SummaryPill>(
        find.byWidgetPredicate((w) => w is SummaryPill && w.label == 'Expense'),
      );
      expect(pill.money, usd(4200));
    });
  });
}
