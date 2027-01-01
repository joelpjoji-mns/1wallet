// Regression tests for the ledger core audit findings (CORE-01 to CORE-17):
// plan automation and end dates, exchange rates, unconverted balances,
// recorded report values, loan repayment caps, card due status, exact money
// formatting and the loan/plan save flows. All data is fictitious.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/calendar/calendar_forecast.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/features/currencies/currencies_screen.dart';
import 'package:one_wallet_flutter/src/features/loans/loans_screen.dart';
import 'package:one_wallet_flutter/src/features/recurring/recurring_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';
import 'test_harness.dart';

Money _m(int minor, String currency) =>
    Money(amountMinor: minor, currency: currency);

Account _account(
  String id,
  String currency,
  int opening, {
  String type = 'bank',
  String? name,
  int? dueDay,
  String? lastPaidBillMonth,
}) => Account(
  id: id,
  name: name ?? id,
  type: type,
  currency: currency,
  openingBalance: _m(opening, currency),
  dueDay: dueDay,
  lastPaidBillMonth: lastPaidBillMonth,
);

TransactionRecord _record(
  String id, {
  String type = 'expense',
  String status = 'cleared',
  String source = 'manual',
  String accountId = 'usd',
  String? counterAccountId,
  required Money amount,
  Money? baseAmount,
  Money? counterAmount,
  Money? originalAmount,
  required DateTime occurredAt,
  String? frequency,
  List<int>? daysOfWeek,
  List<int>? daysOfMonth,
  DateTime? endDate,
  String? postMode,
}) => TransactionRecord(
  id: id,
  type: type,
  status: status,
  source: source,
  accountId: accountId,
  counterAccountId: counterAccountId,
  amount: amount,
  baseAmount: baseAmount ?? amount,
  counterAmount: counterAmount,
  originalAmount: originalAmount,
  occurredAt: occurredAt,
  recurrenceFrequency: frequency,
  recurrenceDaysOfWeek: daysOfWeek,
  recurrenceDaysOfMonth: daysOfMonth,
  recurrenceEndDate: endDate,
  postMode: postMode,
);

TransactionRecord _plan(
  String id, {
  required DateTime start,
  required String frequency,
  DateTime? endDate,
  String? postMode = 'auto',
  List<int>? daysOfWeek,
  List<int>? daysOfMonth,
  int amountMinor = 1000,
}) => _record(
  id,
  status: 'scheduled',
  source: 'recurring',
  amount: _m(amountMinor, 'USD'),
  occurredAt: start,
  frequency: frequency,
  daysOfWeek: daysOfWeek,
  daysOfMonth: daysOfMonth,
  endDate: endDate,
  postMode: postMode,
);

ExchangeRateRecord _rate(
  String base,
  String quote,
  double rate,
  DateTime updatedAt, {
  String? provider,
}) => ExchangeRateRecord(
  base: base,
  quote: quote,
  rate: rate,
  asOfDate: updatedAt,
  updatedAt: updatedAt,
  provider: provider,
);

LedgerState _wallet({
  List<Account>? accounts,
  List<TransactionRecord> transactions = const [],
  List<ExchangeRateRecord> rates = const [],
}) {
  final empty = emptyLedgerState();
  return empty.copyWith(
    accounts: accounts ?? [_account('usd', 'USD', 1000000)],
    transactions: transactions,
    exchangeRates: rates,
    preferences: empty.preferences.copyWith(
      baseCurrency: 'USD',
      displayCurrency: 'USD',
      locale: 'en-US',
    ),
  );
}

DateTime _daysFromToday(int days, [int hour = 0, int minute = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + days, hour, minute);
}

List<TransactionRecord> _postedFrom(LedgerState state, String planId) =>
    state.transactions.where((t) => t.originalTransactionId == planId).toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

Future<LedgerController> _controller(LedgerState state) async {
  final controller = LedgerController(
    MemoryLedgerRepository(state),
    initialUser: LedgerUserIdentity.localOwner,
  );
  addTearDown(controller.dispose);
  // Queued behind the initial load and startup maintenance.
  await controller.acknowledgeUploadedVersion(-1);
  await controller.acknowledgeUploadedVersion(-1);
  return controller;
}

/// A wallet store whose saves fail once [failSaves] is set.
class _FailingSaveRepository extends StaticLedgerRepository {
  _FailingSaveRepository(super.seed);

  bool failSaves = false;

  @override
  Future<void> save(LedgerState state) async {
    if (failSaves) throw StateError('The disk is full.');
    await super.save(state);
  }
}

Future<ProviderContainer> _pumpRoutes(
  WidgetTester tester, {
  required LedgerState ledger,
  LedgerRepository? repository,
  required List<RouteBase> routes,
  required String home,
  required String location,
}) async {
  await tester.binding.setSurfaceSize(const Size(1080, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await initializeDateFormatting('en_US');
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: repository == null
        ? authenticatedSampleOverrides(ledger: ledger, prefs: prefs)
        : authenticatedSampleOverrides(repository: repository, prefs: prefs),
  );
  addTearDown(container.dispose);
  await container.read(ledgerProvider.notifier).restoreLedgerState(ledger);
  final router = GoRouter(initialLocation: home, routes: routes);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        // NoSplash avoids the ink_sparkle shader, unavailable in tests.
        theme: ThemeData(
          useMaterial3: true,
          splashFactory: NoSplash.splashFactory,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  unawaited(router.push(location));
  await tester.pumpAndSettle();
  return container;
}

final _recurringRoutes = <RouteBase>[
  GoRoute(
    path: '/recurring',
    builder: (context, state) => const RecurringScreen(),
  ),
  GoRoute(
    path: '/recurring/:id/edit',
    builder: (context, state) =>
        RecurringScreen(mode: 'edit', recordId: state.pathParameters['id']),
  ),
  GoRoute(
    path: '/recurring/:id',
    builder: (context, state) =>
        RecurringScreen(recordId: state.pathParameters['id']),
  ),
];

LedgerState _sampleWithAutoRentPlan() {
  final sample = sampleLedgerState();
  return sample.copyWith(
    transactions: [
      for (final t in sample.transactions)
        if (t.id == 'tx-rent-planned')
          t.copyWith(
            source: 'recurring',
            recurrenceFrequency: 'monthly',
            postMode: 'auto',
          )
        else
          t,
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CORE-01 plan automation', () {
    testWidgets('switching an auto-post plan to Manual review stops it', (
      tester,
    ) async {
      final container = await _pumpRoutes(
        tester,
        ledger: _sampleWithAutoRentPlan(),
        routes: _recurringRoutes,
        home: '/recurring',
        location: '/recurring/tx-rent-planned/edit',
      );
      final selected = find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.text('Auto-post'),
      );
      await tester.ensureVisible(selected.first);
      await tester.pumpAndSettle();
      await tester.tap(selected.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manual review').last);
      await tester.pumpAndSettle();

      await tester
          .widget<HeaderSaveAction>(find.byType(HeaderSaveAction))
          .onPressed();
      await tester.pumpAndSettle();

      final plan = container
          .read(ledgerProvider)
          .transactions
          .firstWhere((t) => t.id == 'tx-rent-planned');
      expect(plan.postMode, 'manual');
    });
  });

  group('CORE-02 end date includes the whole end day', () {
    test('isWithinRecurrenceEnd compares local calendar days', () {
      expect(
        isWithinRecurrenceEnd(DateTime(2026, 3, 31, 10, 30), null),
        isTrue,
      );
      for (final day in [29, 30, 31]) {
        final end = DateTime(2026, 1, day);
        expect(
          isWithinRecurrenceEnd(DateTime(2026, 1, day, 23, 59), end),
          isTrue,
          reason: 'day $day',
        );
        expect(
          isWithinRecurrenceEnd(DateTime(2026, 1, day + 1), end),
          isFalse,
          reason: 'day $day',
        );
      }
      // An end date that went through UTC (sync, backups) keeps its day.
      final utcEnd = DateTime(2026, 3, 29).toUtc();
      expect(isWithinRecurrenceEnd(DateTime(2026, 3, 29, 20), utcEnd), isTrue);
      expect(isWithinRecurrenceEnd(DateTime(2026, 3, 30, 1), utcEnd), isFalse);
    });

    test('auto-post posts the occurrence on the end day', () {
      final daily = _plan(
        'daily',
        start: _daysFromToday(-3, 10, 30),
        frequency: 'daily',
        endDate: _daysFromToday(-1),
      );
      final weekly = _plan(
        'weekly',
        start: _daysFromToday(-15, 10, 30),
        frequency: 'weekly',
        endDate: _daysFromToday(-1),
      );
      final next = fixStaleScheduledTransactions(
        _wallet(transactions: [daily, weekly]),
      );

      expect(_postedFrom(next, 'daily').map((t) => t.occurredAt), [
        _daysFromToday(-3, 10, 30),
        _daysFromToday(-2, 10, 30),
        _daysFromToday(-1, 10, 30),
      ]);
      expect(_postedFrom(next, 'weekly').map((t) => t.occurredAt), [
        _daysFromToday(-15, 10, 30),
        _daysFromToday(-8, 10, 30),
        _daysFromToday(-1, 10, 30),
      ]);
      for (final id in ['daily', 'weekly']) {
        expect(
          next.transactions.firstWhere((t) => t.id == id).status,
          'finished',
        );
      }
    });

    test('a manual plan due on its end date is not finished early', () {
      final plan = _plan(
        'manual',
        start: _daysFromToday(2, 10, 30),
        frequency: 'monthly',
        endDate: _daysFromToday(2),
        postMode: 'manual',
      );
      final next = fixStaleScheduledTransactions(_wallet(transactions: [plan]));
      expect(
        next.transactions.firstWhere((t) => t.id == 'manual').status,
        'scheduled',
      );
    });

    test('the forecast includes the end-day occurrence', () {
      for (final day in [29, 30, 31]) {
        final plan = _plan(
          'month-end-$day',
          start: DateTime(2026, 1, day, 10, 30),
          frequency: 'monthly',
          daysOfMonth: [day],
          endDate: DateTime(2026, 5, day),
        );
        final forecast = forecastRecurringTransactions(
          _wallet(transactions: [plan]),
          DateTime(2026, 1, 1),
          DateTime(2026, 6, 30),
        );
        expect(forecast, hasLength(5), reason: 'day $day');
        expect(forecast.last.occurredAt.month, 5, reason: 'day $day');
        expect(forecast.last.occurredAt.day, day, reason: 'day $day');
      }

      // Mon, Wed and Fri from Monday 2 March 2026 to Friday 13 March.
      final weekdays = _plan(
        'weekdays',
        start: DateTime(2026, 3, 2, 9),
        frequency: 'weekly',
        daysOfWeek: [1, 3, 5],
        endDate: DateTime(2026, 3, 13),
      );
      // Daily across the March daylight-saving changes (US 8th, EU 29th).
      final dst = _plan(
        'dst',
        start: DateTime(2026, 3, 27, 10, 30),
        frequency: 'daily',
        endDate: DateTime(2026, 3, 30),
      );
      final forecast = forecastRecurringTransactions(
        _wallet(transactions: [weekdays, dst]),
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 30),
      );
      List<int> days(String id) => [
        for (final t in forecast)
          if (t.originalTransactionId == id) t.occurredAt.day,
      ];
      expect(days('weekdays'), [2, 4, 6, 9, 11, 13]);
      expect(days('dst'), [27, 28, 29, 30]);
    });
  });

  group('CORE-08 manual rates win', () {
    test('a newer fetched inverse rate does not override a manual rate', () {
      final state = _wallet(
        accounts: [_account('eur', 'EUR', 10000)],
        rates: [
          _rate('EUR', 'USD', 2.0, DateTime(2026, 1, 1)),
          _rate(
            'USD',
            'EUR',
            0.9,
            DateTime(2026, 2, 1),
            provider: 'fawazahmed0',
          ),
        ],
      );
      expect(rateBetween(state, 'EUR', 'USD'), 2.0);
      expect(netWorth(state).total, _m(20000, 'USD'));

      final inverseManual = _wallet(
        accounts: [_account('eur', 'EUR', 10000)],
        rates: [
          _rate('USD', 'EUR', 0.5, DateTime(2026, 1, 1)),
          _rate(
            'EUR',
            'USD',
            1.1,
            DateTime(2026, 2, 1),
            provider: 'fawazahmed0',
          ),
        ],
      );
      expect(rateBetween(inverseManual, 'EUR', 'USD'), 2.0);
    });
  });

  group('CORE-09 balances with no rate', () {
    LedgerState noRateWallet() => _wallet(
      accounts: [
        _account('usd', 'USD', 5000),
        _account('jpy', 'JPY', 1000000, name: 'Tokyo Savings'),
      ],
    );

    test('unconvertedBalances lists what totals leave out', () {
      final state = noRateWallet();
      expect(totalBalance(state), _m(5000, 'USD'));
      for (final missing in [
        unconvertedBalances(state),
        unconvertedBalances(state, forNetWorth: true),
        unconvertedBalances(state, accountId: 'jpy'),
      ]) {
        expect(missing, hasLength(1));
        expect(missing.single.account.id, 'jpy');
        expect(missing.single.balance, _m(1000000, 'JPY'));
      }
      expect(unconvertedBalances(state, accountId: 'usd'), isEmpty);

      final withRate = state.copyWith(
        exchangeRates: [_rate('JPY', 'USD', 0.0067, DateTime(2026, 1, 1))],
      );
      expect(unconvertedBalances(withRate), isEmpty);
    });

    testWidgets('the home balance warns about the left-out balance', (
      tester,
    ) async {
      final state = noRateWallet();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: state),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(state);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: BalanceHomeWidget(state: state, onTabSelected: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final warning = find.byKey(const ValueKey('home-unconverted-warning'));
      expect(warning, findsOneWidget);
      expect(
        find.descendant(
          of: warning,
          matching: find.textContaining('Tokyo Savings'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: warning,
          matching: find.textContaining('JPY → USD'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the currencies total names the missing exchange rate', (
      tester,
    ) async {
      final state = noRateWallet();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: state),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(state);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const CurrenciesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('currencies-unconverted-warning')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('currencies-unconverted-warning')),
            )
            .data,
        contains('JPY to USD'),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('CORE-10 inferred rates', () {
    test('robustRecentRate ignores a single outlier', () {
      expect(robustRecentRate([90.0, 0.9, 0.91, 0.89]), 0.9);
      expect(robustRecentRate([0.25, 0.2]), 0.25);
      expect(robustRecentRate([1.2]), 1.2);
      expect(robustRecentRate([]), isNull);
    });

    test('one mistyped transfer does not set the inferred rate', () {
      TransactionRecord transfer(String id, int days, int eurMinor) => _record(
        id,
        type: 'transfer',
        accountId: 'usd',
        counterAccountId: 'eur',
        amount: _m(10000, 'USD'),
        counterAmount: _m(eurMinor, 'EUR'),
        occurredAt: _daysFromToday(days, 12),
      );
      final state = _wallet(
        accounts: [_account('usd', 'USD', 100000), _account('eur', 'EUR', 0)],
        transactions: [
          transfer('t1', -30, 9000),
          transfer('t2', -20, 9100),
          transfer('t3', -10, 8900),
          transfer('typo', -1, 900000),
        ],
      );
      expect(rateBetween(state, 'USD', 'EUR'), closeTo(0.89, 1e-9));
    });
  });

  group('CORE-11 reports keep recorded values', () {
    test('flowForPeriod uses the stored base amount', () {
      final state = _wallet(
        accounts: [_account('usd', 'USD', 0), _account('eur', 'EUR', 50000)],
        transactions: [
          _record(
            'trip',
            accountId: 'eur',
            amount: _m(10000, 'EUR'),
            baseAmount: _m(11000, 'USD'),
            occurredAt: DateTime(2025, 6, 10, 12),
          ),
        ],
        rates: [_rate('EUR', 'USD', 1.5, DateTime(2026, 1, 1))],
      );
      expect(flowForPeriod(state, 'All time').expense, _m(11000, 'USD'));
      expect(
        recordedTransactionValue(
          state,
          state.transactions.single,
          _m(10000, 'EUR'),
          'USD',
        ),
        _m(11000, 'USD'),
      );
    });
  });

  group('CORE-12 loan repayments', () {
    Account loan(int opening) => Account(
      id: 'loan',
      name: 'Car Loan',
      type: 'loan',
      currency: 'USD',
      openingBalance: _m(opening, 'USD'),
      loanDetails: AccountLoanDetails(
        loanKind: 'loan',
        principal: _m(-opening, 'USD'),
      ),
    );

    test('the final auto-posted repayment is capped at what is owed', () {
      final now = DateTime.now();
      final emi = _record(
        'emi',
        type: 'loan_repayment',
        status: 'scheduled',
        source: 'recurring',
        accountId: 'usd',
        counterAccountId: 'loan',
        amount: _m(1500, 'USD'),
        occurredAt: DateTime(now.year, now.month - 3, 1, 0, 1),
        frequency: 'monthly',
        postMode: 'auto',
      );
      final state = _wallet(
        accounts: [_account('usd', 'USD', 1000000), loan(-2000)],
        transactions: [emi],
      );
      final next = fixStaleScheduledTransactions(state);
      expect(_postedFrom(next, 'emi').map((t) => t.amount.amountMinor), [
        1500,
        500,
      ]);
      expect(accountBalance(next, loan(-2000)).amountMinor, 0);

      final forecast = forecastRecurringTransactions(
        state,
        emi.occurredAt,
        DateTime(now.year + 1, now.month),
      );
      expect(forecast.map((t) => t.amount.amountMinor), [1500, 500]);
    });

    test('a cross-currency repayment shrinks both sides', () {
      final capped = capLoanRepayment(
        _record(
          'emi',
          type: 'loan_repayment',
          accountId: 'eur',
          counterAccountId: 'loan',
          amount: _m(1400, 'EUR'),
          counterAmount: _m(1500, 'USD'),
          occurredAt: DateTime(2026, 1, 1),
        ),
        loan(-2000),
        500,
      );
      expect(capped.counterAmount, _m(500, 'USD'));
      expect(capped.amount, _m(467, 'EUR'));
    });

    test('an overpaid loan is not archived and stays in net worth', () async {
      final controller = await _controller(
        _wallet(accounts: [_account('usd', 'USD', 1000000), loan(-2000)]),
      );
      await controller.upsertTransaction(
        type: 'loan_repayment',
        accountId: 'usd',
        counterAccountId: 'loan',
        amountMinor: 2500,
        occurredAt: _daysFromToday(-1, 12),
      );
      final state = controller.state;
      final saved = state.accounts.firstWhere((a) => a.id == 'loan');
      expect(saved.isArchived, isFalse);
      expect(accountBalance(state, saved).amountMinor, 500);
      expect(netWorth(state).total, _m(1000000 - 2500 + 500, 'USD'));
    });
  });

  group('CORE-13 card due status', () {
    LedgerState cardWallet(String lastPaid) => _wallet(
      accounts: [
        _account(
          'card',
          'USD',
          0,
          type: 'credit_card',
          dueDay: 10,
          lastPaidBillMonth: lastPaid,
        ),
      ],
      transactions: [
        _record(
          'groceries',
          accountId: 'card',
          amount: _m(5000, 'USD'),
          occurredAt: DateTime(2026, 2, 20, 12),
        ),
      ],
    );

    test('an unpaid bill stays overdue after the next cycle starts', () {
      final state = cardWallet('2026-01');
      final status = creditCardDueStatus(
        state,
        state.accounts.single,
        now: DateTime(2026, 3, 5, 9),
      )!;
      expect(status.cycleKey, '2026-02');
      expect(status.isOverdue, isTrue);
      expect(status.isPaid, isFalse);
    });

    test('a paid bill moves on to this month', () {
      final state = cardWallet('2026-02');
      final status = creditCardDueStatus(
        state,
        state.accounts.single,
        now: DateTime(2026, 3, 5, 9),
      )!;
      expect(status.cycleKey, '2026-03');
      expect(status.isOverdue, isFalse);
    });
  });

  group('CORE-14 exact money formatting', () {
    test('amounts show every minor-unit digit of their currency', () {
      expect(formatMoney(_m(123456, 'IDR'), 'en-US'), contains('1,234.56'));
      expect(formatMoney(_m(1234567, 'IQD'), 'en-US'), contains('1,234.567'));
      expect(formatMoney(_m(1234567, 'KWD'), 'en-US'), contains('1,234.567'));
      expect(formatMoney(_m(123456, 'JPY'), 'en-US'), contains('123,456'));
      expect(formatMoney(_m(-123456, 'USD'), 'en-US'), contains('1,234.56'));
      expect(
        formatMoney(_m(kMaxSafeMinorUnits, 'USD'), 'en-US'),
        contains('90,071,992,547,409.91'),
      );
    });
  });

  group('CORE-17 forecast matches auto-post', () {
    test('a foreign-currency plan forecasts the amounts it posts', () {
      final plan = _record(
        'fx-plan',
        status: 'scheduled',
        source: 'recurring',
        amount: _m(11000, 'USD'),
        baseAmount: _m(11000, 'USD'),
        originalAmount: _m(10000, 'EUR'),
        occurredAt: _daysFromToday(-2, 9),
        frequency: 'once',
        postMode: 'auto',
      );
      final state = _wallet(
        transactions: [plan],
        rates: [_rate('EUR', 'USD', 1.5, DateTime(2026, 1, 1))],
      );
      final forecast = forecastRecurringTransactions(
        state,
        _daysFromToday(-3),
        _daysFromToday(0),
      ).single;
      final posted = _postedFrom(
        fixStaleScheduledTransactions(state),
        'fx-plan',
      ).single;
      expect(forecast.amount, _m(11000, 'USD'));
      expect(forecast.baseAmount, _m(11000, 'USD'));
      expect(forecast.originalAmount, _m(10000, 'EUR'));
      expect(posted.amount, forecast.amount);
      expect(posted.baseAmount, forecast.baseAmount);
      expect(posted.originalAmount, forecast.originalAmount);
    });
  });

  group('CORE-03 saves are all or nothing', () {
    testWidgets('a loan whose plan cannot be saved creates nothing', (
      tester,
    ) async {
      final container = await _pumpRoutes(
        tester,
        ledger: _wallet(accounts: [_account('jpy', 'JPY', 1000000)]),
        routes: [
          GoRoute(
            path: '/loans',
            builder: (context, state) => const LoansScreen(),
          ),
          GoRoute(
            path: '/loans/new',
            builder: (context, state) => const LoansScreen(mode: 'new'),
          ),
        ],
        home: '/loans',
        location: '/loans/new',
      );
      final fields = find.byType(CupertinoTextField);
      await tester.enterText(fields.at(0), 'Car Loan');
      await tester.enterText(fields.at(2), '2000');
      await tester.enterText(fields.at(4), '100');
      await tester.pumpAndSettle();

      await tester
          .widget<HeaderSaveAction>(find.byType(HeaderSaveAction))
          .onPressed();
      await tester.pumpAndSettle();

      final state = container.read(ledgerProvider);
      expect(state.accounts.where((a) => a.type == 'loan'), isEmpty);
      expect(find.text('Cannot save loan'), findsOneWidget);
      expect(find.textContaining('No exchange rate'), findsOneWidget);
    });

    testWidgets('a failed plan save tells the user and keeps the form', (
      tester,
    ) async {
      final repository = _FailingSaveRepository(_sampleWithAutoRentPlan());
      await _pumpRoutes(
        tester,
        ledger: _sampleWithAutoRentPlan(),
        repository: repository,
        routes: _recurringRoutes,
        home: '/recurring',
        location: '/recurring/tx-rent-planned/edit',
      );
      repository.failSaves = true;

      unawaited(
        tester
            .widget<HeaderSaveAction>(find.byType(HeaderSaveAction))
            .onPressed(),
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not save plan'), findsOneWidget);
      expect(find.textContaining('The disk is full.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(HeaderSaveAction), findsOneWidget);
      expect(find.text('Automation'), findsOneWidget);
    });

    test('revertLoanSave restores the loan and its records', () async {
      final original = Account(
        id: 'loan',
        name: 'Car Loan',
        type: 'loan',
        currency: 'USD',
        openingBalance: _m(-2000, 'USD'),
      );
      final emi = _record(
        'emi',
        type: 'loan_repayment',
        status: 'scheduled',
        source: 'recurring',
        accountId: 'usd',
        counterAccountId: 'loan',
        amount: _m(100, 'USD'),
        occurredAt: _daysFromToday(10, 9),
        frequency: 'monthly',
      );
      final controller = await _controller(
        _wallet(
          accounts: [_account('usd', 'USD', 1000000), original],
          transactions: [emi],
        ),
      );
      await controller.upsertAccount(
        id: 'loan',
        name: 'Renamed Loan',
        type: 'loan',
        currency: 'USD',
        openingBalanceMinor: -3000,
      );
      await controller.deleteTransaction('emi');
      await controller.revertLoanSave(
        'loan',
        previous: original,
        previousRecords: [emi],
      );
      var state = controller.state;
      expect(state.accounts.firstWhere((a) => a.id == 'loan').name, 'Car Loan');
      expect(
        state.transactions.firstWhere((t) => t.id == 'emi').amount,
        _m(100, 'USD'),
      );

      final created = await controller.upsertAccount(
        name: 'New Loan',
        type: 'loan',
        currency: 'USD',
        openingBalanceMinor: -500,
      );
      await controller.revertLoanSave(created.id);
      state = controller.state;
      expect(state.accounts.where((a) => a.id == created.id), isEmpty);
    });
  });

  group('safe-integer guard', () {
    test('tryConvertMoney refuses results it cannot store exactly', () {
      final state = _wallet(
        rates: [_rate('USD', 'JPY', 150, DateTime(2026, 1, 1))],
      );
      expect(
        tryConvertMoney(state, _m(kMaxSafeMinorUnits, 'USD'), 'JPY'),
        isNull,
      );
      expect(tryConvertMoney(state, _m(100, 'USD'), 'JPY'), _m(150, 'JPY'));
    });
  });
}
