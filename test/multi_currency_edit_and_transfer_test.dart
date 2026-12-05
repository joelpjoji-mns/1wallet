import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/home/home_async_providers.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_widgets.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _NoOpLedgerRepo extends LedgerRepository {
  const _NoOpLedgerRepo();
  @override
  Future<void> save(LedgerState state) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  Future<void> tapKey(WidgetTester tester, String label) async {
    final target = find.byWidgetPredicate(
      (widget) => widget is AddRecordCalcKey && widget.label == label,
    );
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    final viewport = tester.getRect(find.byType(CustomScrollView).first);
    final key = tester.getRect(target);
    final offset = key.bottom > viewport.bottom
        ? key.bottom - viewport.bottom
        : key.top < viewport.top
        ? key.top - viewport.top
        : 0.0;
    scrollable.position.jumpTo(
      (scrollable.position.pixels + offset).clamp(
        scrollable.position.minScrollExtent,
        scrollable.position.maxScrollExtent,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<ProviderContainer> pumpAddRecord(
    WidgetTester tester, {
    required LedgerState ledger,
    String? transactionId,
    String? initialAccountId,
    String? initialCounterAccountId,
    String? initialType,
  }) async {
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger),
    );
    addTearDown(container.dispose);
    await container.read(ledgerProvider.notifier).restoreLedgerState(ledger);

    final router = GoRouter(
      initialLocation: '/edit',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: SizedBox.shrink()),
        ),
        GoRoute(
          path: '/edit',
          builder: (context, state) => AddRecordScreen(
            transactionId: transactionId,
            initialAccountId: initialAccountId,
            initialCounterAccountId: initialCounterAccountId,
            initialType: initialType,
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light().copyWith(
            splashFactory: NoSplash.splashFactory,
          ),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  group('Multi-currency edit & transfer regression tests', () {
    testWidgets(
      'editing foreign expense preserves custom Charged amount when FX rate changed, and allows updating Charged with expression',
      (tester) async {
        const usdAccount = Account(
          id: 'acc-usd',
          name: 'USD Main',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        final existing = TransactionRecord(
          id: 'tx-gbp-exp',
          type: 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-usd',
          categoryId: 'cat-grocery',
          // Custom rate 1.35 used when recorded: 10 GBP = 13.50 USD
          amount: const Money(amountMinor: 1350, currency: 'USD'),
          baseAmount: const Money(amountMinor: 1350, currency: 'USD'),
          originalAmount: const Money(amountMinor: 1000, currency: 'GBP'),
          originalFxRate: 1.35,
          occurredAt: DateTime(2026, 5, 1),
          notes: 'London purchase',
        );
        final ledger = sampleLedgerState().copyWith(
          preferences: sampleLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'GBP'],
          ),
          accounts: [usdAccount],
          transactions: [existing],
          // Current live rate is 1.20 (different from 1.35)
          exchangeRates: [
            ExchangeRateRecord(
              base: 'GBP',
              quote: 'USD',
              rate: 1.20,
              asOfDate: DateTime(2026, 5, 8),
            ),
          ],
        );

        final container = await pumpAddRecord(
          tester,
          ledger: ledger,
          transactionId: existing.id,
        );

        // Must preserve 13.5 USD, not overwrite with 12 USD
        expect(find.text('13.5 USD'), findsOneWidget);

        // Save without touching amounts -> main account stays 100 - 13.50 = 86.50
        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        var updatedState = container.read(ledgerProvider);
        expect(accountBalance(updatedState, usdAccount).amountMinor, 8650);

        // Re-open and update Charged amount using an expression without '='
        final container2 = await pumpAddRecord(
          tester,
          ledger: updatedState,
          transactionId: existing.id,
        );
        await tester.tap(find.text('Charged'));
        await tester.pumpAndSettle();

        await tapKey(tester, 'AC');
        await tapKey(tester, '1');
        await tapKey(tester, '4');
        await tapKey(tester, '+');
        await tapKey(tester, '1');

        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        updatedState = container2.read(ledgerProvider);
        final saved = updatedState.transactions.singleWhere(
          (t) => t.id == existing.id,
        );
        expect(saved.amount.amountMinor, 1500);
        expect(saved.originalAmount?.amountMinor, 1000);
        expect(accountBalance(updatedState, usdAccount).amountMinor, 8500);
      },
    );

    testWidgets(
      'editing Original amount scales Charged proportionally using saved FX ratio when Charged was not manually edited',
      (tester) async {
        const usdAccount = Account(
          id: 'acc-usd',
          name: 'USD Main',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        final existing = TransactionRecord(
          id: 'tx-gbp-exp-scale',
          type: 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-usd',
          categoryId: 'cat-grocery',
          // 10 GBP -> 13 USD (ratio 1.3)
          amount: const Money(amountMinor: 1300, currency: 'USD'),
          baseAmount: const Money(amountMinor: 1300, currency: 'USD'),
          originalAmount: const Money(amountMinor: 1000, currency: 'GBP'),
          originalFxRate: 1.3,
          occurredAt: DateTime(2026, 5, 1),
        );
        final ledger = sampleLedgerState().copyWith(
          preferences: sampleLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'GBP'],
          ),
          accounts: [usdAccount],
          transactions: [existing],
          exchangeRates: const [],
        );

        final container = await pumpAddRecord(
          tester,
          ledger: ledger,
          transactionId: existing.id,
        );

        // Change Original from 10 to 20 GBP
        await tapKey(tester, 'AC');
        await tapKey(tester, '2');
        await tapKey(tester, '0');

        expect(find.text('26 USD'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        final updatedState = container.read(ledgerProvider);
        expect(accountBalance(updatedState, usdAccount).amountMinor, 7400);
      },
    );

    testWidgets(
      'cross-currency transfer entered in counter currency shows Charged for main account and updates main account on edit',
      (tester) async {
        const usdAccount = Account(
          id: 'acc-usd',
          name: 'Account A',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        const gbpAccount = Account(
          id: 'acc-gbp',
          name: 'Account B',
          type: 'bank',
          currency: 'GBP',
          openingBalance: Money(amountMinor: 0, currency: 'GBP'),
        );
        final ledger = sampleLedgerState().copyWith(
          preferences: sampleLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'GBP'],
          ),
          accounts: [usdAccount, gbpAccount],
          transactions: const [],
          exchangeRates: const [], // No explicit FX rate
        );

        final container = await pumpAddRecord(
          tester,
          ledger: ledger,
          initialType: 'transfer',
          initialAccountId: 'acc-usd',
          initialCounterAccountId: 'acc-gbp',
        );

        // Select GBP (Account B's currency) in currency pill
        await tester.tap(find.byType(GlassDropdownPill<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('GBP').last);
        await tester.pumpAndSettle();

        // Enter 10 GBP
        await tapKey(tester, '1');
        await tapKey(tester, '0');

        // Both Charged (Account A in USD) and Received (Account B in GBP) must be shown
        expect(find.text('Charged'), findsOneWidget);
        expect(find.text('Received'), findsOneWidget);
        expect(find.text('10 GBP'), findsOneWidget);

        // Enter 13 USD as equivalent in Account A
        await tester.tap(find.text('Charged'));
        await tester.pumpAndSettle();
        // Active currency badge next to the main display must show USD (not GBP)
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(const Key('addRecordActiveFieldCurrency')),
                  matching: find.byType(Text),
                ),
              )
              .data,
          'USD',
        );
        await tapKey(tester, '1');
        await tapKey(tester, '3');

        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        var state = container.read(ledgerProvider);
        expect(state.transactions.length, 1);
        final created = state.transactions.first;
        expect(created.amount.amountMinor, 1300);
        expect(created.amount.currency, 'USD');
        expect(created.counterAmount?.amountMinor, 1000);
        expect(created.counterAmount?.currency, 'GBP');
        expect(accountBalance(state, usdAccount).amountMinor, 8700);
        expect(accountBalance(state, gbpAccount).amountMinor, 1000);

        // A week later, edit the transfer and update Charged from 13 USD -> 15 USD
        final container2 = await pumpAddRecord(
          tester,
          ledger: state,
          transactionId: created.id,
        );
        expect(find.text('13 USD'), findsOneWidget);
        expect(find.text('10 GBP'), findsOneWidget);

        await tester.tap(find.text('Charged'));
        await tester.pumpAndSettle();
        await tapKey(tester, 'AC');
        await tapKey(tester, '1');
        await tapKey(tester, '5');

        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        state = container2.read(ledgerProvider);
        expect(accountBalance(state, usdAccount).amountMinor, 8500);
        expect(accountBalance(state, gbpAccount).amountMinor, 1000);
      },
    );

    testWidgets(
      '3-currency transfer renders all 3 FX cards cleanly at 320dp width',
      (tester) async {
        tester.view.physicalSize = const Size(320, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        const usdAccount = Account(
          id: 'acc-usd',
          name: 'Account A',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        const gbpAccount = Account(
          id: 'acc-gbp',
          name: 'Account B',
          type: 'bank',
          currency: 'GBP',
          openingBalance: Money(amountMinor: 0, currency: 'GBP'),
        );
        final ledger = sampleLedgerState().copyWith(
          preferences: sampleLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'GBP', 'EUR'],
          ),
          accounts: [usdAccount, gbpAccount],
          transactions: const [],
        );

        await pumpAddRecord(
          tester,
          ledger: ledger,
          initialType: 'transfer',
          initialAccountId: 'acc-usd',
          initialCounterAccountId: 'acc-gbp',
        );

        await tester.tap(find.byType(GlassDropdownPill<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('EUR').last);
        await tester.pumpAndSettle();

        expect(find.text('Original'), findsOneWidget);
        expect(find.text('Charged'), findsOneWidget);
        expect(find.text('Received'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cross-currency card_payment shows Received, saves counterAmount, and updates counter account balance',
      (tester) async {
        const usdBank = Account(
          id: 'acc-usd',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 50000, currency: 'USD'),
        );
        const gbpCard = Account(
          id: 'acc-gbp-card',
          name: 'UK Card',
          type: 'credit_card',
          currency: 'GBP',
          openingBalance: Money(amountMinor: -2000, currency: 'GBP'),
        );
        final existing = TransactionRecord(
          id: 'tx-card-pay',
          type: 'card_payment',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-usd',
          counterAccountId: 'acc-gbp-card',
          amount: const Money(amountMinor: 1300, currency: 'USD'),
          counterAmount: const Money(amountMinor: 1000, currency: 'GBP'),
          baseAmount: const Money(amountMinor: 1300, currency: 'USD'),
          occurredAt: DateTime(2026, 5, 1),
        );
        final ledger = sampleLedgerState().copyWith(
          preferences: sampleLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'GBP'],
          ),
          accounts: [usdBank, gbpCard],
          transactions: [existing],
        );

        final container = await pumpAddRecord(
          tester,
          ledger: ledger,
          transactionId: existing.id,
        );

        expect(find.text('Received'), findsOneWidget);
        expect(find.text('10 GBP'), findsOneWidget);

        // Update Received from 10 GBP to 15 GBP
        await tester.tap(find.text('Received'));
        await tester.pumpAndSettle();
        await tapKey(tester, 'AC');
        await tapKey(tester, '1');
        await tapKey(tester, '5');

        await tester.tap(find.byIcon(Icons.check_rounded).first);
        await tester.pumpAndSettle();

        final state = container.read(ledgerProvider);
        final saved = state.transactions.singleWhere(
          (t) => t.id == existing.id,
        );
        expect(saved.counterAmount?.amountMinor, 1500);
        expect(accountBalance(state, usdBank).amountMinor, 48700);
        // -2000 + 1500 = -500 GBP (counterDelta uses counterAmount!)
        expect(accountBalance(state, gbpCard).amountMinor, -500);
      },
    );

    test(
      'counterDelta uses counterAmount for loan_repayment across currencies',
      () {
        const usdBank = Account(
          id: 'acc-usd',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 50000, currency: 'USD'),
        );
        const gbpLoan = Account(
          id: 'acc-gbp-loan',
          name: 'UK Loan',
          type: 'loan',
          currency: 'GBP',
          openingBalance: Money(amountMinor: -10000, currency: 'GBP'),
        );
        final repayment = TransactionRecord(
          id: 'tx-loan-pay',
          type: 'loan_repayment',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-usd',
          counterAccountId: 'acc-gbp-loan',
          amount: const Money(amountMinor: 2600, currency: 'USD'),
          counterAmount: const Money(amountMinor: 2000, currency: 'GBP'),
          baseAmount: const Money(amountMinor: 2600, currency: 'USD'),
          occurredAt: DateTime(2026, 5, 1),
        );
        final state = emptyLedgerState().copyWith(
          accounts: [usdBank, gbpLoan],
          transactions: [repayment],
        );

        final balances = accountBalanceMap(state);
        expect(balances['acc-usd']!.amountMinor, 47400);
        expect(balances['acc-gbp-loan']!.amountMinor, -8000);
      },
    );

    test(
      'single-currency cash account respects updated Charged amount while multi-currency cash wallet tracks held currency pocket',
      () {
        const singleCurrencyCash = Account(
          id: 'acc-cash-usd',
          name: 'USD Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        const multiCurrencyCash = Account(
          id: 'acc-cash-multi',
          name: 'Travel Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
          openingBalances: [
            Money(amountMinor: 10000, currency: 'USD'),
            Money(amountMinor: 5000, currency: 'GBP'),
          ],
        );
        final singleExpense = TransactionRecord(
          id: 'tx-cash-single',
          type: 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-cash-usd',
          // Custom Charged = 15 USD for 10 GBP expense
          amount: const Money(amountMinor: 1500, currency: 'USD'),
          originalAmount: const Money(amountMinor: 1000, currency: 'GBP'),
          baseAmount: const Money(amountMinor: 1500, currency: 'USD'),
          occurredAt: DateTime(2026, 5, 1),
        );
        final multiExpense = TransactionRecord(
          id: 'tx-cash-multi',
          type: 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-cash-multi',
          amount: const Money(amountMinor: 1500, currency: 'USD'),
          originalAmount: const Money(amountMinor: 1000, currency: 'GBP'),
          baseAmount: const Money(amountMinor: 1500, currency: 'USD'),
          occurredAt: DateTime(2026, 5, 1),
        );
        final state = emptyLedgerState().copyWith(
          preferences: emptyLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
          ),
          accounts: [singleCurrencyCash, multiCurrencyCash],
          transactions: [singleExpense, multiExpense],
          exchangeRates: [
            ExchangeRateRecord(
              base: 'GBP',
              quote: 'USD',
              rate: 1.20,
              asOfDate: DateTime(2026, 5, 1),
            ),
          ],
        );

        // Single-currency cash account has no GBP pocket -> deducts 15 USD
        expect(accountBalance(state, singleCurrencyCash).amountMinor, 8500);

        // Multi-currency cash account holds GBP -> deducts 10 GBP (50 - 10 = 40 GBP = 48 USD + 100 USD = 148 USD)
        final multiBuckets = cashCurrencyBalancesForAccount(
          state,
          multiCurrencyCash,
        );
        expect(
          multiBuckets.any((m) => m.currency == 'GBP' && m.amountMinor == 4000),
          isTrue,
        );
        expect(accountBalance(state, multiCurrencyCash).amountMinor, 14800);
      },
    );

    test(
      'setExchangeRate and rateBetween use newer inverse rate and invalidate homeAccountBalanceMapProvider',
      () async {
        const cashWallet = Account(
          id: 'acc-cash',
          name: 'Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
          openingBalances: [Money(amountMinor: 1000, currency: 'GBP')],
        );
        final t1 = DateTime(2026, 5, 1);
        final initial = emptyLedgerState().copyWith(
          preferences: emptyLedgerState().preferences.copyWith(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
          ),
          accounts: [cashWallet],
          exchangeRates: [
            ExchangeRateRecord(
              base: 'GBP',
              quote: 'USD',
              rate: 1.20,
              asOfDate: t1,
              provider: 'fawazahmed0',
            ),
            ExchangeRateRecord(
              base: 'USD',
              quote: 'GBP',
              rate: 1 / 1.20,
              asOfDate: t1,
              provider: 'fawazahmed0',
            ),
          ],
        );

        // Even if only the inverse record is newer in state, rateBetween picks newer
        final t2 = DateTime(2026, 5, 8);
        final manualNewerInverse = initial.copyWith(
          exchangeRates: [
            initial.exchangeRates[0], // GBP -> USD = 1.20 (T1)
            ExchangeRateRecord(
              base: 'USD',
              quote: 'GBP',
              rate: 0.5, // 1 USD = 0.5 GBP => 1 GBP = 2.0 USD (T2)
              asOfDate: t2,
              updatedAt: t2,
            ),
          ],
        );
        expect(
          rateBetween(manualNewerInverse, 'GBP', 'USD'),
          closeTo(2.0, 1e-6),
        );

        // Controller setExchangeRate synchronizes pre-existing inverse and updates home provider
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: initial),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);

        expect(
          container
              .read(homeAccountBalanceMapProvider)['acc-cash']!
              .amountMinor,
          1200,
        );

        await container
            .read(ledgerProvider.notifier)
            .setExchangeRate(base: 'GBP', quote: 'USD', rate: 1.50);

        final updatedState = container.read(ledgerProvider);
        expect(
          rateBetween(updatedState, 'USD', 'GBP'),
          closeTo(1 / 1.50, 1e-6),
        );
        expect(
          container
              .read(homeAccountBalanceMapProvider)['acc-cash']!
              .amountMinor,
          1500,
        );
      },
    );

    test(
      'upsertTransaction and approveCaptureCandidate never tag missing-rate fallback with wrong account currency',
      () async {
        const usdAccount = Account(
          id: 'acc-usd',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        const jpyAccount = Account(
          id: 'acc-jpy',
          name: 'JPY Bank',
          type: 'bank',
          currency: 'JPY',
          openingBalance: Money(amountMinor: 0, currency: 'JPY'),
        );
        final candidate = CaptureCandidate(
          id: 'cap-jpy',
          source: 'sms',
          status: 'pending',
          createdAt: DateTime(2026, 5, 1),
          merchant: 'Tokyo Cafe',
          parsedAmount: const Money(amountMinor: 1000, currency: 'JPY'),
          suggestedAccountId: 'acc-usd',
          transactionType: 'expense',
        );
        final initial = emptyLedgerState().copyWith(
          accounts: [usdAccount, jpyAccount],
          captureCandidates: [candidate],
          exchangeRates: const [],
        );
        final controller = LedgerController(
          const _NoOpLedgerRepo(),
          initialState: initial,
        );
        addTearDown(controller.dispose);

        final transfer = await controller.upsertTransaction(
          type: 'transfer',
          accountId: 'acc-usd',
          counterAccountId: 'acc-jpy',
          amountMinor: 1000,
        );
        expect(transfer.counterAmount?.currency, 'JPY');
        expect(transfer.counterAmount?.amountMinor, 0);

        final approved = await controller.approveCaptureCandidate('cap-jpy');
        expect(approved.amount.currency, 'USD');
        expect(approved.amount.amountMinor, 0);
        expect(approved.originalAmount?.currency, 'JPY');
        expect(approved.originalAmount?.amountMinor, 1000);
      },
    );
  });
}
