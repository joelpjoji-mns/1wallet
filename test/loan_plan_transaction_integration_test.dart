import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/accounts/account_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/accounts/accounts_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/features/loans/loans_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_widgets.dart';
import 'package:one_wallet_flutter/src/features/transactions/transaction_row.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final baseDate = DateTime(2026, 6, 1);

  Account makeBank({int balance = 500000}) {
    return Account(
      id: 'acc-bank',
      name: 'Checking Bank',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: balance, currency: 'USD'),
    );
  }

  Account makeLoan({
    int principal = 100000,
    int balance = -100000,
    int emi = 50000,
    int tenure = 2,
  }) {
    return Account(
      id: 'acc-loan',
      name: 'Auto Loan',
      type: 'loan',
      currency: 'USD',
      openingBalance: Money(amountMinor: balance, currency: 'USD'),
      loanDetails: AccountLoanDetails(
        loanKind: 'loan',
        principal: Money(amountMinor: principal, currency: 'USD'),
        repaymentAmount: Money(amountMinor: emi, currency: 'USD'),
        repaymentCount: tenure,
        recurrenceLimit: tenure,
        repaymentStartsOn: baseDate,
        repaymentSourceAccountId: 'acc-bank',
        recurrenceFrequency: 'monthly',
        recurrenceInterval: 1,
      ),
    );
  }

  TransactionRecord makeEmiPlan({
    int emi = 50000,
    int tenure = 2,
    DateTime? date,
  }) {
    final amt = Money(amountMinor: emi, currency: 'USD');
    return TransactionRecord(
      id: 'plan-loan-emi',
      type: 'loan_repayment',
      accountId: 'acc-bank',
      counterAccountId: 'acc-loan',
      amount: amt,
      baseAmount: amt,
      status: 'scheduled',
      source: 'recurring',
      categoryId: 'cat-emi',
      recurrenceFrequency: 'monthly',
      recurrenceInterval: 1,
      recurrenceLimit: tenure,
      occurredAt: date ?? baseDate,
      notes: 'Scheduled EMI for Auto Loan',
    );
  }

  Category makeCategory() {
    return const Category(
      id: 'cat-emi',
      name: 'EMI & Loans',
      kind: 'expense',
      color: Color(0xFF2196F3),
    );
  }

  group('Loan, Plan & Transaction Integration', () {
    test('loan Paid counts posted repayments even when principal is stale', () {
      // Principal equals the outstanding balance (e.g. principal was edited
      // after payments), so principal - remaining would show Paid: 0.
      final loan = makeLoan(principal: 100000, balance: -130000);
      final plan = makeEmiPlan(emi: 10000);
      final state = emptyLedgerState().copyWith(
        accounts: [makeBank(), loan],
        transactions: [
          plan,
          for (var i = 0; i < 3; i++)
            plan.copyWith(
              id: 'paid-$i',
              status: 'cleared',
              originalTransactionId: plan.id,
            ),
          plan.copyWith(
            id: 'skipped',
            status: 'void',
            originalTransactionId: plan.id,
          ),
        ],
      );
      final repaid = loanRepaidMinor(state, loan);
      expect(repaid, 30000);
      expect(accountBalance(state, loan).amountMinor, -100000);
      expect(loanRepaidProgress(repaid, 100000), closeTo(30000 / 130000, 1e-9));
      expect(loanRepaidProgress(0, 0), 0);
    });

    testWidgets('finished and paused EMI plans are not posted repayments', (
      tester,
    ) async {
      final bank = makeBank();
      final loan = makeLoan();
      final plan = makeEmiPlan();
      final state = emptyLedgerState().copyWith(
        accounts: [bank, loan],
        categories: [makeCategory()],
        transactions: [
          plan.copyWith(status: 'finished'),
          plan.copyWith(id: 'paused-plan', status: 'paused'),
          plan.copyWith(
            id: 'payment-1',
            status: 'cleared',
            originalTransactionId: plan.id,
          ),
          plan.copyWith(
            id: 'payment-2',
            status: 'posted',
            occurredAt: DateTime(2026, 7, 1),
            originalTransactionId: plan.id,
          ),
          plan.copyWith(
            id: 'skipped-1',
            status: 'void',
            notes: 'Skipped',
            occurredAt: DateTime(2026, 8, 1),
            originalTransactionId: plan.id,
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ledgerProvider.overrideWith(
              (ref) => LedgerController(
                StaticLedgerRepository(state),
                initialState: state,
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: LoanDetailView(loan: loan)),
            ),
          ),
        ),
      );
      expect(find.text('2 posted repayments'), findsOneWidget);
      expect(find.textContaining('4 posted repayments'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test(
      'Loan EMI plan reduces loan liability and advances or finishes plan',
      () async {
        final bank = makeBank(balance: 500000);
        final loan = makeLoan(
          principal: 100000,
          balance: -100000,
          emi: 50000,
          tenure: 2,
        );
        final plan = makeEmiPlan(emi: 50000, tenure: 2);
        final category = makeCategory();

        final initialLedger = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [plan],
          categories: [category],
        );

        final container = ProviderContainer(
          overrides: [
            ledgerProvider.overrideWith(
              (ref) => LedgerController(
                StaticLedgerRepository(initialLedger),
                initialState: initialLedger,
              ),
            ),
          ],
        );

        // Verify initial state
        var state = container.read(ledgerProvider);
        expect(accountBalance(state, bank).amountMinor, 500000);
        expect(accountBalance(state, loan).amountMinor, -100000);
        expect(isPastLoan(state, loan), isFalse);

        final scheduledEmi = existingLoanEmi(state, loan.id);
        expect(scheduledEmi, isNotNull);
        expect(scheduledEmi!.id, plan.id);
        expect(scheduledEmi.recurrenceLimit, 2);

        // Post first payment of 50000
        await container
            .read(ledgerProvider.notifier)
            .upsertTransaction(
              type: 'loan_repayment',
              accountId: bank.id,
              counterAccountId: loan.id,
              amountMinor: 50000,
              categoryId: 'cat-emi',
              status: 'cleared',
              originalTransactionId: plan.id,
              occurredAt: baseDate,
            );

        // Advance scheduled transaction
        await container
            .read(ledgerProvider.notifier)
            .updateTransactionStatus(
              plan.id,
              'scheduled',
              occurredAt: DateTime(2026, 7, 1),
            );

        state = container.read(ledgerProvider);
        // Bank balance reduced by 50,000 -> 450,000
        expect(accountBalance(state, bank).amountMinor, 450000);
        // Loan liability reduced by 50,000 -> -50,000
        expect(accountBalance(state, loan).amountMinor, -50000);
        expect(isPastLoan(state, loan), isFalse);

        // Post second payment of 50000 (pays off loan)
        await container
            .read(ledgerProvider.notifier)
            .upsertTransaction(
              type: 'loan_repayment',
              accountId: bank.id,
              counterAccountId: loan.id,
              amountMinor: 50000,
              categoryId: 'cat-emi',
              status: 'cleared',
              originalTransactionId: plan.id,
              occurredAt: DateTime(2026, 7, 1),
            );

        // Plan should now finish because loan is paid off and limit reached
        await container
            .read(ledgerProvider.notifier)
            .updateTransactionStatus(plan.id, 'finished');

        state = container.read(ledgerProvider);
        expect(accountBalance(state, bank).amountMinor, 400000);
        expect(accountBalance(state, loan).amountMinor, 0);
        expect(isPastLoan(state, loan), isTrue);

        // No scheduled EMI remains
        expect(existingLoanEmi(state, loan.id), isNull);
      },
    );

    testWidgets('AddRecordSelectorGrid shows Loan account for loan_repayment', (
      tester,
    ) async {
      final bank = makeBank();
      final loan = makeLoan();
      final state = emptyLedgerState().copyWith(accounts: [bank, loan]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AddRecordSelectorGrid(
              state: state,
              sourceAccount: bank,
              counterAccount: loan,
              category: null,
              type: 'loan_repayment',
              onSelectAccount: () {},
              onSelectCounter: () {},
              onSelectCategory: () {},
            ),
          ),
        ),
      );

      expect(find.text('Loan account'), findsOneWidget);
      expect(find.text('Auto Loan'), findsOneWidget);
      expect(find.text('Category'), findsNothing);
    });

    testWidgets(
      'AddRecordTypeTabs includes Loan tab when value is loan_repayment',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AddRecordTypeTabs(
                value: 'loan_repayment',
                onChanged: (_) {},
              ),
            ),
          ),
        );

        expect(find.text('Expense'), findsOneWidget);
        expect(find.text('Income'), findsOneWidget);
        expect(find.text('Transfer'), findsOneWidget);
        expect(find.text('Loan'), findsOneWidget);
      },
    );

    testWidgets('TransactionRow displays source -> loan for loan_repayment', (
      tester,
    ) async {
      final bank = makeBank();
      final loan = makeLoan();
      final category = makeCategory();
      const amt = Money(amountMinor: 50000, currency: 'USD');
      final tx = TransactionRecord(
        id: 'tx-loan-1',
        type: 'loan_repayment',
        accountId: bank.id,
        counterAccountId: loan.id,
        amount: amt,
        baseAmount: amt,
        status: 'cleared',
        source: 'manual',
        categoryId: category.id,
        occurredAt: baseDate,
      );

      final state = emptyLedgerState().copyWith(
        accounts: [bank, loan],
        transactions: [tx],
        categories: [category],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ledgerProvider.overrideWith(
              (ref) => LedgerController(
                StaticLedgerRepository(state),
                initialState: state,
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                child: TransactionRow(
                  state: state,
                  transaction: tx,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Checking Bank → Auto Loan'), findsOneWidget);
      expect(find.text('Repayment to Auto Loan'), findsOneWidget);
    });

    testWidgets(
      'LoanDetailView renders Pay EMI and Custom Repayment buttons when EMI scheduled',
      (tester) async {
        final bank = makeBank();
        final loan = makeLoan(
          principal: 100000,
          balance: -100000,
          emi: 50000,
          tenure: 2,
        );
        final plan = makeEmiPlan(emi: 50000, tenure: 2);
        final category = makeCategory();

        final state = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [plan],
          categories: [category],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ledgerProvider.overrideWith(
                (ref) => LedgerController(
                  StaticLedgerRepository(state),
                  initialState: state,
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: LoanDetailView(loan: loan)),
              ),
            ),
          ),
        );

        expect(find.textContaining('Pay EMI'), findsOneWidget);
        expect(find.text('Part payment'), findsOneWidget);
        expect(find.text('Pay off'), findsOneWidget);
        expect(find.text('View plan'), findsOneWidget);
      },
    );

    testWidgets(
      'Pay off opens a repayment prefilled with the full outstanding balance',
      (tester) async {
        final bank = makeBank();
        final loan = makeLoan(
          principal: 100000,
          balance: -100000,
          emi: 50000,
          tenure: 2,
        );
        final state = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [makeEmiPlan(emi: 50000, tenure: 2)],
          categories: [makeCategory()],
        );
        Uri? opened;
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: SingleChildScrollView(child: LoanDetailView(loan: loan)),
              ),
            ),
            GoRoute(
              path: '/add',
              builder: (context, routeState) {
                opened = routeState.uri;
                return const SizedBox();
              },
            ),
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ledgerProvider.overrideWith(
                (ref) => LedgerController(
                  StaticLedgerRepository(state),
                  initialState: state,
                ),
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Pay off'));
        await tester.tap(find.text('Pay off'));
        await tester.pumpAndSettle();

        expect(opened, isNotNull);
        expect(opened!.queryParameters['type'], 'loan_repayment');
        expect(opened!.queryParameters['counterAccountId'], loan.id);
        expect(
          opened!.queryParameters['amountMinor'],
          '${-accountBalance(state, loan).amountMinor}',
        );
      },
    );

    testWidgets(
      'a lent loan is active and Pay off moves the receivable into an account',
      (tester) async {
        final base = makeLoan(balance: 80000);
        final lent = base.copyWith(
          loanDetails: base.loanDetails!.copyWith(loanKind: 'lent'),
        );
        final state = emptyLedgerState().copyWith(
          accounts: [makeBank(), lent],
          categories: [makeCategory()],
        );
        Uri? opened;
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: SingleChildScrollView(child: LoanDetailView(loan: lent)),
              ),
            ),
            GoRoute(
              path: '/add',
              builder: (context, routeState) {
                opened = routeState.uri;
                return const SizedBox();
              },
            ),
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ledgerProvider.overrideWith(
                (ref) => LedgerController(
                  StaticLedgerRepository(state),
                  initialState: state,
                ),
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('ACTIVE ·'), findsOneWidget);
        await tester.ensureVisible(find.text('Pay off'));
        await tester.tap(find.text('Pay off'));
        await tester.pumpAndSettle();

        expect(opened, isNotNull);
        expect(opened!.queryParameters['type'], 'transfer');
        expect(opened!.queryParameters['accountId'], lent.id);
        expect(opened!.queryParameters['amountMinor'], '80000');
      },
    );

    testWidgets(
      'saving a lent loan with a repayment schedules a transfer out of it',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        await initializeDateFormatting('en_IN');
        await tester.binding.setSurfaceSize(const Size(1080, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final base = makeLoan(balance: 100000);
        final lent = base.copyWith(
          loanDetails: base.loanDetails!.copyWith(loanKind: 'lent'),
        );
        final initial = emptyLedgerState().copyWith(
          accounts: [makeBank(), lent],
          categories: [makeCategory()],
        );
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: initial,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);
        final router = GoRouter(
          initialLocation: '/loans/acc-loan/edit',
          routes: [
            GoRoute(
              path: '/loans',
              builder: (context, _) => const LoansScreen(),
            ),
            GoRoute(
              path: '/loans/:id/edit',
              builder: (context, routeState) => LoansScreen(
                mode: 'edit',
                accountId: routeState.pathParameters['id'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(HeaderSaveAction));
        await tester.pumpAndSettle();

        final after = container.read(ledgerProvider);
        final plans = after.transactions
            .where((t) => t.status == 'scheduled')
            .toList();
        expect(plans, hasLength(1));
        expect(plans.single.type, 'transfer');
        expect(plans.single.accountId, lent.id);
        expect(plans.single.counterAccountId, 'acc-bank');
        expect(plans.single.amount.amountMinor, 50000);
        expect(existingLoanEmi(after, lent.id)?.id, plans.single.id);
        expect(
          accountBalance(after, accountById(after, lent.id)!).amountMinor,
          100000,
        );
      },
    );

    testWidgets(
      'LoanDetailView renders Record repayment when no EMI is scheduled',
      (tester) async {
        final bank = makeBank();
        const loan = Account(
          id: 'acc-loan-no-emi',
          name: 'Personal Loan',
          type: 'loan',
          currency: 'USD',
          openingBalance: Money(amountMinor: -50000, currency: 'USD'),
        );
        final category = makeCategory();

        final state = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: const [],
          categories: [category],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ledgerProvider.overrideWith(
                (ref) => LedgerController(
                  StaticLedgerRepository(state),
                  initialState: state,
                ),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: LoanDetailView(loan: loan)),
              ),
            ),
          ),
        );

        expect(find.text('Record repayment'), findsOneWidget);
        expect(find.text('Not scheduled'), findsOneWidget);
      },
    );

    testWidgets(
      'LoanForm creates a visible account on Home and Accounts with cross-currency EMI conversion',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        await initializeDateFormatting('en_IN');
        await tester.binding.setSurfaceSize(const Size(1080, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const usdBank = Account(
          id: 'acc-usd-bank',
          name: 'USD Checking',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 500000, currency: 'USD'),
        );
        final initial = emptyLedgerState().copyWith(
          accounts: [usdBank],
          categories: [makeCategory()],
          preferences: const LedgerPreferences(
            baseCurrency: 'INR',
            displayCurrency: 'INR',
          ),
          exchangeRates: [
            ExchangeRateRecord(
              base: 'INR',
              quote: 'USD',
              rate: 0.012,
              asOfDate: DateTime(2026, 6, 1),
            ),
          ],
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: initial,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);

        final router = GoRouter(
          initialLocation: '/loans/new',
          routes: [
            GoRoute(
              path: '/loans',
              builder: (context, _) => const LoansScreen(),
            ),
            GoRoute(
              path: '/loans/new',
              builder: (context, _) => const LoansScreen(mode: 'new'),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              routerConfig: router,
              theme: ThemeData(
                useMaterial3: true,
                splashFactory: NoSplash.splashFactory,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(CupertinoTextField).at(0),
          'Visible Car Loan',
        );
        await tester.enterText(find.byType(CupertinoTextField).at(2), '100000');
        await tester.enterText(find.byType(CupertinoTextField).at(4), '10000');
        await tester.pumpAndSettle();

        await tester.tap(find.byType(HeaderSaveAction));
        await tester.pumpAndSettle();

        final savedState = container.read(ledgerProvider);
        final createdLoan = savedState.accounts.firstWhere(
          (a) => a.name == 'Visible Car Loan',
        );
        expect(createdLoan.showOnHome, isTrue);
        expect(createdLoan.type, 'loan');

        final emiPlan = existingLoanEmi(savedState, createdLoan.id);
        expect(emiPlan, isNotNull);
        expect(emiPlan!.accountId, usdBank.id);
        expect(emiPlan.amount.currency, 'USD');
        expect(emiPlan.amount.amountMinor, 12000);
        expect(emiPlan.counterAmount?.currency, 'INR');
        expect(emiPlan.counterAmount?.amountMinor, 1000000);
        expect(emiPlan.originalAmount?.currency, 'INR');
        expect(emiPlan.originalAmount?.amountMinor, 1000000);

        // Appears in Home "All accounts" and in AccountsScreen.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: AccountGridHomeWidget(
                    state: savedState,
                    onTabSelected: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel(RegExp('Visible Car Loan')),
          findsOneWidget,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AccountsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Visible Car Loan'), findsOneWidget);
      },
    );

    testWidgets(
      'LoanDetailView Delete loan removes a loan with no transactions and its EMI plan permanently',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        final bank = makeBank();
        final loan = makeLoan();
        final plan = makeEmiPlan();
        final initial = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [plan],
          categories: [makeCategory()],
          preferences: const LedgerPreferences(loanPriorityIds: ['acc-loan']),
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: initial,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);

        final router = GoRouter(
          initialLocation: '/loans/acc-loan',
          routes: [
            GoRoute(
              path: '/loans',
              builder: (context, _) => const LoansScreen(),
            ),
            GoRoute(
              path: '/loans/:id',
              builder: (context, routeState) => LoansScreen(
                mode: 'detail',
                accountId: routeState.pathParameters['id'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        final deleteBtn = find.byKey(
          const ValueKey('loan-detail-delete-forever'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        // No 0-record transactions checkbox when there are no posted transactions.
        expect(find.textContaining('Delete transactions'), findsNothing);
        expect(find.text('Delete planned payments'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('confirm-delete-forever-account')),
        );
        await tester.pumpAndSettle();

        final after = container.read(ledgerProvider);
        expect(accountById(after, loan.id), isNull);
        expect(after.transactions.any((t) => t.id == plan.id), isFalse);
        expect(after.preferences.loanPriorityIds, isNot(contains(loan.id)));
        expect(find.text('No loans yet'), findsOneWidget);
      },
    );

    testWidgets(
      'Closed loan hides its plan, reopening keeps plan paused, editing closed loan does not duplicate plan, and LoanForm Delete removes it',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        await initializeDateFormatting('en_IN');
        await tester.binding.setSurfaceSize(const Size(1080, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final bank = makeBank();
        final loan = makeLoan().copyWith(isArchived: true);
        final pausedPlan = makeEmiPlan().copyWith(status: 'paused');
        final initial = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [pausedPlan],
          categories: [makeCategory()],
        );

        // Closed loan hides its EMI plan from scheduledTransactions.
        expect(scheduledTransactions(initial), isEmpty);
        expect(
          existingLoanEmi(initial, loan.id, includeHidden: true)?.id,
          pausedPlan.id,
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: initial,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);

        final router = GoRouter(
          initialLocation: '/loans/acc-loan/edit',
          routes: [
            GoRoute(
              path: '/loans',
              builder: (context, _) => const LoansScreen(),
            ),
            GoRoute(
              path: '/loans/:id',
              builder: (context, routeState) => LoansScreen(
                mode: 'detail',
                accountId: routeState.pathParameters['id'],
              ),
            ),
            GoRoute(
              path: '/loans/:id/edit',
              builder: (context, routeState) => LoansScreen(
                mode: 'edit',
                accountId: routeState.pathParameters['id'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              routerConfig: router,
              theme: ThemeData(
                useMaterial3: true,
                splashFactory: NoSplash.splashFactory,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Saving a closed loan updates the existing paused plan without creating a duplicate.
        await tester.tap(find.byType(HeaderSaveAction));
        await tester.pumpAndSettle();

        final afterEdit = container.read(ledgerProvider);
        final plans = afterEdit.transactions
            .where(
              (t) =>
                  t.type == 'loan_repayment' && t.counterAccountId == loan.id,
            )
            .toList();
        expect(plans, hasLength(1));
        expect(plans.single.id, pausedPlan.id);
        expect(plans.single.status, 'paused');

        // Reopening shows Paused in LoanDetailView and uses Record repayment instead of Pay EMI.
        await container
            .read(ledgerProvider.notifier)
            .setAccountArchived(loan.id, false);
        router.go('/loans/acc-loan');
        await tester.pumpAndSettle();
        expect(find.textContaining('Paused ·'), findsOneWidget);
        expect(find.text('Record repayment'), findsOneWidget);
        expect(find.text('Pay EMI'), findsNothing);

        // Deleting from LoanForm permanently deletes the loan and navigates to /loans.
        router.go('/loans/acc-loan/edit');
        await tester.pumpAndSettle();
        final formDeleteBtn = find.byKey(
          const ValueKey('loan-form-delete-forever'),
        );
        await tester.ensureVisible(formDeleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(formDeleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm-delete-forever-account')),
        );
        await tester.pumpAndSettle();

        final afterDelete = container.read(ledgerProvider);
        expect(accountById(afterDelete, loan.id), isNull);
        expect(afterDelete.transactions, isEmpty);
        expect(find.text('No loans yet'), findsOneWidget);
      },
    );

    for (final scenario in <({String label, int balance, String kind})>[
      (label: 'a lent loan (receivable)', balance: 50000, kind: 'lent'),
      (label: 'an overpaid borrowed loan', balance: 2000, kind: 'loan'),
      (label: 'a borrowed loan', balance: -60000, kind: 'loan'),
    ]) {
      testWidgets(
        'saving ${scenario.label} unchanged keeps its balance sign and loan kind',
        (tester) async {
          LedgerProvidersConfig.disableAutoBackup = true;
          SharedPreferences.setMockInitialValues({});
          await initializeDateFormatting('en_IN');
          await tester.binding.setSurfaceSize(const Size(1080, 2400));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final base = makeLoan(balance: scenario.balance);
          final loan = base.copyWith(
            loanDetails: base.loanDetails!.copyWith(loanKind: scenario.kind),
          );
          final initial = emptyLedgerState().copyWith(
            accounts: [makeBank(), loan],
            transactions: [makeEmiPlan()],
            categories: [makeCategory()],
          );
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: authenticatedSampleOverrides(
              ledger: initial,
              prefs: prefs,
            ),
          );
          addTearDown(container.dispose);
          await container
              .read(ledgerProvider.notifier)
              .restoreLedgerState(initial);

          final router = GoRouter(
            initialLocation: '/loans/acc-loan/edit',
            routes: [
              GoRoute(
                path: '/loans',
                builder: (context, _) => const LoansScreen(),
              ),
              GoRoute(
                path: '/loans/:id',
                builder: (context, routeState) => LoansScreen(
                  mode: 'detail',
                  accountId: routeState.pathParameters['id'],
                ),
              ),
              GoRoute(
                path: '/loans/:id/edit',
                builder: (context, routeState) => LoansScreen(
                  mode: 'edit',
                  accountId: routeState.pathParameters['id'],
                ),
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byType(HeaderSaveAction));
          await tester.pumpAndSettle();

          final after = container.read(ledgerProvider);
          final saved = accountById(after, loan.id)!;
          expect(accountBalance(after, saved).amountMinor, scenario.balance);
          expect(saved.loanDetails?.loanKind, scenario.kind);
        },
      );
    }

    testWidgets(
      'clearing the EMI days of the month in the loan form clears them on the plan and loan',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        await initializeDateFormatting('en_IN');
        await tester.binding.setSurfaceSize(const Size(1080, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final base = makeLoan();
        final loan = base.copyWith(
          loanDetails: base.loanDetails!.copyWith(
            recurrenceDaysOfMonth: const [15],
          ),
        );
        final plan = makeEmiPlan().copyWith(recurrenceDaysOfMonth: const [15]);
        final initial = emptyLedgerState().copyWith(
          accounts: [makeBank(), loan],
          transactions: [plan],
          categories: [makeCategory()],
        );
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: initial,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(initial);

        final router = GoRouter(
          initialLocation: '/loans/acc-loan/edit',
          routes: [
            GoRoute(
              path: '/loans',
              builder: (context, _) => const LoansScreen(),
            ),
            GoRoute(
              path: '/loans/:id/edit',
              builder: (context, routeState) => LoansScreen(
                mode: 'edit',
                accountId: routeState.pathParameters['id'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        final day15 = find.widgetWithText(GlassToggle, '15');
        await tester.ensureVisible(day15);
        await tester.pumpAndSettle();
        expect(tester.widget<GlassToggle>(day15).value, isTrue);
        await tester.tap(day15);
        await tester.pumpAndSettle();
        expect(tester.widget<GlassToggle>(day15).value, isFalse);

        await tester.tap(find.byType(HeaderSaveAction));
        await tester.pumpAndSettle();

        final after = container.read(ledgerProvider);
        final savedPlan = after.transactions.singleWhere(
          (t) => t.id == plan.id,
        );
        expect(savedPlan.recurrenceDaysOfMonth, isNull);
        expect(
          accountById(after, loan.id)!.loanDetails!.recurrenceDaysOfMonth,
          isNull,
        );
      },
    );

    for (final scenario in const [
      (name: 'changing', input: '4', planLimit: 2, expected: 4),
      (name: 'clearing', input: '', planLimit: 2, expected: null),
      (name: 'keeping', input: '2', planLimit: 5, expected: 5),
    ]) {
      testWidgets(
        '${scenario.name} the tenure in the loan form sets the EMI occurrence '
        'limit to ${scenario.expected}',
        (tester) async {
          LedgerProvidersConfig.disableAutoBackup = true;
          SharedPreferences.setMockInitialValues({});
          await initializeDateFormatting('en_IN');
          await tester.binding.setSurfaceSize(const Size(1080, 2400));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final base = makeLoan();
          final loan = base.copyWith(
            loanDetails: base.loanDetails!.copyWith(
              recurrenceLimit: scenario.planLimit,
            ),
          );
          final plan = makeEmiPlan().copyWith(
            recurrenceLimit: scenario.planLimit,
          );
          final initial = emptyLedgerState().copyWith(
            accounts: [makeBank(), loan],
            transactions: [plan],
            categories: [makeCategory()],
          );
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: authenticatedSampleOverrides(
              ledger: initial,
              prefs: prefs,
            ),
          );
          addTearDown(container.dispose);
          await container
              .read(ledgerProvider.notifier)
              .restoreLedgerState(initial);

          final router = GoRouter(
            initialLocation: '/loans/acc-loan/edit',
            routes: [
              GoRoute(
                path: '/loans',
                builder: (context, _) => const LoansScreen(),
              ),
              GoRoute(
                path: '/loans/:id/edit',
                builder: (context, routeState) => LoansScreen(
                  mode: 'edit',
                  accountId: routeState.pathParameters['id'],
                ),
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          final tenureField = find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is GlassTextField && w.placeholder == 'Tenure count',
            ),
            matching: find.byType(EditableText),
          );
          await tester.ensureVisible(tenureField);
          expect(tester.widget<EditableText>(tenureField).controller.text, '2');
          await tester.enterText(tenureField, scenario.input);
          await tester.pumpAndSettle();

          await tester.tap(find.byType(HeaderSaveAction));
          await tester.pumpAndSettle();

          final after = container.read(ledgerProvider);
          final savedPlan = after.transactions.singleWhere(
            (t) => t.id == plan.id,
          );
          expect(savedPlan.recurrenceLimit, scenario.expected);
          expect(
            accountById(after, loan.id)!.loanDetails!.recurrenceLimit,
            scenario.expected,
          );
        },
      );
    }

    test(
      'deleting paying bank account clears loan repaymentSourceAccountId',
      () async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        final bank = makeBank();
        final loan = makeLoan();
        final plan = makeEmiPlan();
        final initial = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [plan],
          categories: [makeCategory()],
        );

        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: initial),
        );
        addTearDown(container.dispose);
        final controller = container.read(ledgerProvider.notifier);
        await controller.restoreLedgerState(initial);

        await controller.deleteAccountPermanently(bank.id);

        final after = container.read(ledgerProvider);
        expect(accountById(after, bank.id), isNull);
        final updatedLoan = accountById(after, loan.id)!;
        expect(updatedLoan.loanDetails?.repaymentSourceAccountId, isNull);
      },
    );

    testWidgets(
      'Home All accounts Manage opens /loans/:id for overdraft and AccountEditor links to loan details',
      (tester) async {
        LedgerProvidersConfig.disableAutoBackup = true;
        SharedPreferences.setMockInitialValues({});
        const overdraft = Account(
          id: 'acc-od-1',
          name: 'Business Overdraft',
          type: 'overdraft',
          currency: 'USD',
          openingBalance: Money(amountMinor: -25000, currency: 'USD'),
          showOnHome: true,
        );
        final state = emptyLedgerState().copyWith(accounts: const [overdraft]);

        final container = ProviderContainer(
          overrides: [
            ...authenticatedSampleOverrides(ledger: state),
            homeSelectedAccountProvider.overrideWith((ref) => 'acc-od-1'),
          ],
        );
        addTearDown(container.dispose);

        String? pushedRoute;
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: AccountGridHomeWidget(
                  state: state,
                  onTabSelected: (_) {},
                ),
              ),
            ),
            GoRoute(
              path: '/loans/:id',
              builder: (context, routeState) {
                pushedRoute = '/loans/${routeState.pathParameters['id']}';
                return Scaffold(body: Text('Loan: $pushedRoute'));
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage'));
        await tester.pumpAndSettle();
        expect(pushedRoute, '/loans/acc-od-1');

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AccountEditorScreen(accountId: 'acc-od-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Loan schedule & payoff'), findsOneWidget);
      },
    );
  });
}
