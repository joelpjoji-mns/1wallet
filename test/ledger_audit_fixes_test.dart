import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/calendar/calendar_forecast.dart';
import 'package:one_wallet_flutter/src/features/home/home_insight_selectors.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

import 'test_harness.dart';

const _eurAccount = Account(
  id: 'acc-eur',
  name: 'EUR Card',
  type: 'bank',
  currency: 'EUR',
  color: Colors.blue,
  openingBalance: Money(amountMinor: 0, currency: 'EUR'),
);

LedgerController _controllerFor(LedgerState seed) => LedgerController(
  StaticLedgerRepository(seed),
  setLoadState: (_) {},
  initialState: seed,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });
  tearDown(() => LedgerProvidersConfig.disableAutoBackup = false);

  group('LED-1 Money value equality', () {
    test('equal amount and currency compare and hash equal', () {
      const a = Money(amountMinor: 1250, currency: 'EUR');
      const b = Money(amountMinor: 1250, currency: 'EUR');
      expect(Money(amountMinor: a.amountMinor, currency: 'EUR'), b);
      expect(
        a.hashCode,
        Money(amountMinor: a.amountMinor, currency: 'EUR').hashCode,
      );
      expect(a == const Money(amountMinor: 1250, currency: 'USD'), isFalse);
      expect(a == const Money(amountMinor: 1251, currency: 'EUR'), isFalse);
    });

    test('editing only the note keeps the historical base amount', () async {
      final record = TransactionRecord(
        id: 'tx-eur',
        type: 'expense',
        status: 'cleared',
        source: 'manual',
        accountId: 'acc-eur',
        categoryId: 'cat-food',
        amount: const Money(amountMinor: 1000, currency: 'EUR'),
        // Booked at 90 INR/EUR in January.
        baseAmount: const Money(amountMinor: 90000, currency: 'INR'),
        occurredAt: DateTime(2026, 1, 10),
      );
      final seed = emptyLedgerState().copyWith(
        preferences: const LedgerPreferences(
          baseCurrency: 'INR',
          displayCurrency: 'INR',
          enabledCurrencies: ['INR', 'EUR'],
        ),
        accounts: [_eurAccount],
        transactions: [record],
        // Today's rate differs from the booking rate.
        exchangeRates: [
          ExchangeRateRecord(
            base: 'EUR',
            quote: 'INR',
            rate: 100,
            asOfDate: DateTime(2026, 5, 1),
          ),
        ],
      );
      final controller = _controllerFor(seed);
      addTearDown(controller.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final saved = await controller.upsertTransaction(
        id: record.id,
        type: 'expense',
        accountId: 'acc-eur',
        categoryId: 'cat-food',
        amountMinor: 1000,
        occurredAt: record.occurredAt,
        notes: 'Added a note',
      );

      expect(saved.notes, 'Added a note');
      expect(saved.baseAmount.amountMinor, 90000);
      expect(saved.baseAmount.currency, 'INR');
    });
  });

  group('LED-3 lent loans run in the receivable direction', () {
    const bank = Account(
      id: 'acc-bank',
      name: 'Checking',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 100000, currency: 'USD'),
    );
    // MCP `create_account` stores a lent loan with a positive balance.
    const lent = Account(
      id: 'acc-lent',
      name: 'Loan to Sam',
      type: 'loan',
      currency: 'USD',
      openingBalance: Money(amountMinor: 50000, currency: 'USD'),
      loanDetails: AccountLoanDetails(
        loanKind: 'lent',
        principal: Money(amountMinor: 50000, currency: 'USD'),
      ),
    );
    TransactionRecord received(String id, int minor, {String? status}) =>
        TransactionRecord(
          id: id,
          type: 'transfer',
          status: status ?? 'cleared',
          source: 'manual',
          accountId: lent.id,
          counterAccountId: bank.id,
          amount: Money(amountMinor: minor, currency: 'USD'),
          baseAmount: Money(amountMinor: minor, currency: 'USD'),
          occurredAt: DateTime(2026, 6, 1),
        );

    test('an outstanding receivable is active and settles at zero', () {
      final open = emptyLedgerState().copyWith(accounts: [bank, lent]);
      expect(isPastLoan(open, lent), isFalse);
      expect(loanOutstandingMinor(open, lent), 50000);

      final partly = open.copyWith(transactions: [received('r1', 20000)]);
      expect(isPastLoan(partly, lent), isFalse);
      expect(loanOutstandingMinor(partly, lent), 30000);
      expect(loanRepaidMinor(partly, lent), 20000);

      final settled = open.copyWith(
        transactions: [received('r1', 20000), received('r2', 30000)],
      );
      expect(isPastLoan(settled, lent), isTrue);
      expect(loanOutstandingMinor(settled, lent), 0);
      expect(loanRepaidMinor(settled, lent), 50000);
    });

    test('a scheduled repayment plan is found and hidden once settled', () {
      final plan = received('plan', 25000, status: 'scheduled');
      final open = emptyLedgerState().copyWith(
        accounts: [bank, lent],
        transactions: [plan],
      );
      expect(existingLoanEmi(open, lent.id)?.id, plan.id);
      expect(loanForPlan(open, plan)?.id, lent.id);
      expect(scheduledTransactions(open).map((t) => t.id), [plan.id]);

      final settled = open.copyWith(
        transactions: [plan, received('r1', 50000)],
      );
      expect(scheduledTransactions(settled), isEmpty);
    });

    test('borrowed loans keep their existing direction', () {
      const borrowed = Account(
        id: 'acc-borrowed',
        name: 'Car loan',
        type: 'loan',
        currency: 'USD',
        openingBalance: Money(amountMinor: -40000, currency: 'USD'),
        loanDetails: AccountLoanDetails(
          loanKind: 'loan',
          principal: Money(amountMinor: 40000, currency: 'USD'),
        ),
      );
      final state = emptyLedgerState().copyWith(accounts: [bank, borrowed]);
      expect(isPastLoan(state, borrowed), isFalse);
      expect(loanOutstandingMinor(state, borrowed), 40000);
    });

    test(
      'receiving the last repayment archives the lent loan and pauses its plan',
      () async {
        final plan = received('plan', 25000, status: 'scheduled');
        final seed = emptyLedgerState().copyWith(
          accounts: [bank, lent],
          transactions: [plan, received('r1', 20000)],
        );
        final controller = _controllerFor(seed);
        addTearDown(controller.dispose);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        await controller.upsertTransaction(
          type: 'transfer',
          accountId: lent.id,
          counterAccountId: bank.id,
          amountMinor: 30000,
          occurredAt: DateTime(2026, 6, 2),
        );

        final after = controller.state;
        expect(accountById(after, lent.id)!.isArchived, isTrue);
        expect(
          after.transactions.firstWhere((t) => t.id == plan.id).status,
          'paused',
        );
      },
    );

    test('editing a lent repayment plan updates the loan details', () async {
      final plan = received('plan', 25000, status: 'scheduled');
      final seed = emptyLedgerState().copyWith(
        accounts: [bank, lent],
        transactions: [plan],
      );
      final controller = _controllerFor(seed);
      addTearDown(controller.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await controller.upsertTransaction(
        id: plan.id,
        type: 'transfer',
        status: 'scheduled',
        accountId: lent.id,
        counterAccountId: bank.id,
        amountMinor: 10000,
        occurredAt: plan.occurredAt,
        recurrenceFrequency: 'weekly',
      );

      final details = accountById(controller.state, lent.id)!.loanDetails!;
      expect(details.repaymentAmount?.amountMinor, 10000);
      expect(details.recurrenceFrequency, 'weekly');
      expect(details.loanKind, 'lent');
    });
  });

  group('LED-9 recurrence days', () {
    test('null keeps the stored days and an empty list clears them', () async {
      const bank = Account(
        id: 'acc-bank',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 0, currency: 'USD'),
      );
      final plan = TransactionRecord(
        id: 'plan',
        type: 'expense',
        status: 'scheduled',
        source: 'recurring',
        accountId: bank.id,
        amount: const Money(amountMinor: 1000, currency: 'USD'),
        baseAmount: const Money(amountMinor: 1000, currency: 'USD'),
        occurredAt: DateTime(2026, 6, 5),
        recurrenceFrequency: 'monthly',
        recurrenceDaysOfWeek: const [1],
        recurrenceDaysOfMonth: const [5, 20],
      );
      final controller = _controllerFor(
        emptyLedgerState().copyWith(accounts: [bank], transactions: [plan]),
      );
      addTearDown(controller.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      Future<TransactionRecord> save({List<int>? week, List<int>? month}) =>
          controller.upsertTransaction(
            id: plan.id,
            type: 'expense',
            status: 'scheduled',
            accountId: bank.id,
            amountMinor: 1000,
            occurredAt: plan.occurredAt,
            recurrenceDaysOfWeek: week,
            recurrenceDaysOfMonth: month,
          );

      final kept = await save();
      expect(kept.recurrenceDaysOfWeek, [1]);
      expect(kept.recurrenceDaysOfMonth, [5, 20]);

      final cleared = await save(week: const [], month: const []);
      expect(cleared.recurrenceDaysOfWeek, isNull);
      expect(cleared.recurrenceDaysOfMonth, isNull);
    });

    test('optional text fields: null keeps the stored value and blank clears '
        'it', () async {
      const bank = Account(
        id: 'acc-bank',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 0, currency: 'USD'),
      );
      final tx = TransactionRecord(
        id: 'tx',
        type: 'expense',
        status: 'cleared',
        source: 'manual',
        accountId: bank.id,
        amount: const Money(amountMinor: 1000, currency: 'USD'),
        baseAmount: const Money(amountMinor: 1000, currency: 'USD'),
        occurredAt: DateTime(2026, 6, 5),
        name: 'Rent',
        locationLabel: 'Old cafe',
        paymentMethod: 'Visa',
      );
      final controller = _controllerFor(
        emptyLedgerState().copyWith(accounts: [bank], transactions: [tx]),
      );
      addTearDown(controller.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      Future<TransactionRecord> save({
        String? name,
        String? location,
        String? payment,
      }) => controller.upsertTransaction(
        id: tx.id,
        type: 'expense',
        accountId: bank.id,
        amountMinor: 1000,
        occurredAt: tx.occurredAt,
        name: name,
        locationLabel: location,
        paymentMethod: payment,
      );

      final kept = await save();
      expect(kept.name, 'Rent');
      expect(kept.locationLabel, 'Old cafe');
      expect(kept.paymentMethod, 'Visa');

      final cleared = await save(name: '', location: ' ', payment: '');
      expect(cleared.name, isNull);
      expect(cleared.locationLabel, isNull);
      expect(cleared.paymentMethod, isNull);
    });
  });

  group('LED-10 auto-post catch-up stops at loan payoff', () {
    const bank = Account(
      id: 'acc-bank',
      name: 'Checking',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 1000000, currency: 'USD'),
    );
    final start = DateTime.now().subtract(const Duration(days: 200));

    Account loanAccount({required String kind, required int openingMinor}) =>
        Account(
          id: 'loan',
          name: 'Loan',
          type: 'loan',
          currency: 'USD',
          openingBalance: Money(amountMinor: openingMinor, currency: 'USD'),
          loanDetails: AccountLoanDetails(
            loanKind: kind,
            principal: Money(amountMinor: openingMinor.abs(), currency: 'USD'),
          ),
        );

    TransactionRecord plan(
      String id, {
      required String type,
      required String from,
      required String to,
      int amountMinor = 10000,
      DateTime? occurredAt,
    }) => TransactionRecord(
      id: id,
      type: type,
      status: 'scheduled',
      source: 'recurring',
      postMode: 'auto',
      accountId: from,
      counterAccountId: to,
      amount: Money(amountMinor: amountMinor, currency: 'USD'),
      baseAmount: Money(amountMinor: amountMinor, currency: 'USD'),
      occurredAt: occurredAt ?? start,
      recurrenceFrequency: 'monthly',
      recurrenceInterval: 1,
    );

    LedgerState run(Account loan, List<TransactionRecord> plans) =>
        fixStaleScheduledTransactions(
          emptyLedgerState().copyWith(
            accounts: [bank, loan],
            transactions: plans,
          ),
        );

    int posted(LedgerState state) =>
        state.transactions.where((t) => t.originalTransactionId != null).length;

    test('a borrowed loan with 3 EMIs left posts 3, not 6+', () {
      final loan = loanAccount(kind: 'borrowed', openingMinor: -30000);
      final result = run(loan, [
        plan('emi', type: 'loan_repayment', from: bank.id, to: loan.id),
      ]);
      expect(posted(result), 3);
      expect(accountBalance(result, loan).amountMinor, 0);
    });

    test('a lent loan with 3 repayments left posts 3, not 6+', () {
      final loan = loanAccount(kind: 'lent', openingMinor: 30000);
      final result = run(loan, [
        plan('emi', type: 'transfer', from: loan.id, to: bank.id),
      ]);
      expect(posted(result), 3);
      expect(accountBalance(result, loan).amountMinor, 0);
    });

    test('plans sharing a loan stop together once it is settled', () {
      final loan = loanAccount(kind: 'borrowed', openingMinor: -30000);
      final result = run(loan, [
        plan('emi-a', type: 'loan_repayment', from: bank.id, to: loan.id),
        plan(
          'emi-b',
          type: 'loan_repayment',
          from: bank.id,
          to: loan.id,
          amountMinor: 5000,
        ),
      ]);
      expect(accountBalance(result, loan).amountMinor, greaterThanOrEqualTo(0));
      expect(accountBalance(result, loan).amountMinor, lessThan(10000));
    });

    test('a loan with nothing outstanding up front is not capped', () {
      const loan = Account(
        id: 'loan',
        name: 'Loan',
        type: 'loan',
        currency: 'USD',
        openingBalance: Money(amountMinor: 0, currency: 'USD'),
      );
      final result = run(loan, [
        plan('emi', type: 'loan_repayment', from: bank.id, to: loan.id),
      ]);
      expect(posted(result), greaterThanOrEqualTo(6));
    });

    test('calendar forecast and payday bills stop at loan payoff', () {
      final now = DateTime.now();
      final firstDue = DateTime(now.year, now.month, now.day + 3);
      for (final (kind, opening, type, from, to) in [
        ('borrowed', -30000, 'loan_repayment', bank.id, 'loan'),
        ('lent', 30000, 'transfer', 'loan', bank.id),
      ]) {
        final loan = loanAccount(kind: kind, openingMinor: opening);
        final state = emptyLedgerState().copyWith(
          accounts: [bank, loan],
          transactions: [
            plan('emi', type: type, from: from, to: to, occurredAt: firstDue),
          ],
        );
        final forecast = forecastRecurringTransactions(
          state,
          now,
          now.add(const Duration(days: 400)),
        );
        expect(forecast, hasLength(3), reason: '$kind forecast');
        if (type == 'loan_repayment') {
          final bills = paydayBillsBefore(
            state,
            now.add(const Duration(days: 400)),
            today: now,
          );
          expect(bills, hasLength(3), reason: '$kind payday bills');
        }
      }
    });
  });

  group('LED-12 totals never add another currency\'s minor units', () {
    const usdBank = Account(
      id: 'acc-usd',
      name: 'Checking',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 0, currency: 'USD'),
    );
    final rates = [
      ExchangeRateRecord(
        base: 'EUR',
        quote: 'USD',
        rate: 1.1,
        asOfDate: DateTime(2026, 5, 1),
      ),
    ];
    LedgerState walletWith(List<TransactionRecord> transactions) =>
        emptyLedgerState().copyWith(
          preferences: const LedgerPreferences(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
            enabledCurrencies: ['USD', 'EUR', 'JPY'],
          ),
          accounts: [usdBank, _eurAccount],
          transactions: transactions,
          exchangeRates: rates,
        );
    TransactionRecord expense(
      String id,
      Money amount,
      Money baseAmount, {
      DateTime? at,
    }) => TransactionRecord(
      id: id,
      type: 'expense',
      status: 'cleared',
      source: 'manual',
      accountId: amount.currency == 'EUR' ? _eurAccount.id : usdBank.id,
      amount: amount,
      baseAmount: baseAmount,
      occurredAt: at ?? DateTime(2026, 5, 10),
    );

    test('transactionBaseMinor keeps, converts or rejects baseAmount', () {
      const eur = Money(amountMinor: 1000, currency: 'EUR');
      final state = walletWith(const []);
      // Stored in the base currency: keep the booking-time value.
      expect(
        transactionBaseMinor(
          state,
          expense('a', eur, const Money(amountMinor: 1050, currency: 'USD')),
        ),
        1050,
      );
      // Saved without a rate (baseAmount fell back to EUR): convert now.
      expect(transactionBaseMinor(state, expense('b', eur, eur)), 1100);
      // No JPY rate at all: excluded instead of read as cents.
      const yen = Money(amountMinor: 5000, currency: 'JPY');
      expect(transactionBaseMinor(state, expense('c', yen, yen)), isNull);
      expect(convertedMinorOrZero(state, yen, 'USD'), 0);
      expect(convertMoneyForDisplay(state, yen, 'USD').amountMinor, 5000);
    });

    test('automation amount bounds and foreign-only use the base currency', () {
      const yen = Money(amountMinor: 5000, currency: 'JPY');
      final state = walletWith(const []);
      final record = expense('jpy', yen, yen);
      const bigSpend = AutomationRule(
        id: 'r1',
        name: 'Big spend',
        minAmountMinor: 1000,
        addTags: ['big'],
      );
      const foreign = AutomationRule(
        id: 'r2',
        name: 'Foreign',
        foreignCurrencyOnly: true,
        addTags: ['fx'],
      );
      // ¥5,000 has no USD value without a rate, so it is not "over $10".
      expect(automationRuleMatches(bigSpend, record, ledger: state), isFalse);
      // JPY is foreign to a USD wallet even though baseAmount fell back.
      expect(automationRuleMatches(foreign, record, ledger: state), isTrue);
      final usdRecord = expense(
        'usd',
        const Money(amountMinor: 5000, currency: 'USD'),
        const Money(amountMinor: 5000, currency: 'USD'),
      );
      expect(automationRuleMatches(bigSpend, usdRecord, ledger: state), isTrue);
      expect(automationRuleMatches(foreign, usdRecord, ledger: state), isFalse);
    });

    test(
      'merging keeps the summed foreign original of cash-pocket records',
      () async {
        TransactionRecord pocketSpend(String id, int usd, int eur, int day) =>
            expense(
              id,
              Money(amountMinor: usd, currency: 'USD'),
              Money(amountMinor: usd, currency: 'USD'),
              at: DateTime(2026, 5, day),
            ).copyWith(
              originalAmount: Money(amountMinor: eur, currency: 'EUR'),
            );
        final controller = _controllerFor(
          walletWith([
            pocketSpend('p1', 1100, 1000, 10),
            pocketSpend('p2', 2200, 2000, 9),
          ]),
        );
        addTearDown(controller.dispose);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final merged = await controller.mergeTransactions(
          transactionIds: {'p1', 'p2'},
        );

        expect(merged.amount, const Money(amountMinor: 3300, currency: 'USD'));
        expect(
          merged.originalAmount,
          const Money(amountMinor: 3000, currency: 'EUR'),
        );

        final mixed = _controllerFor(
          walletWith([
            pocketSpend('q1', 1100, 1000, 10),
            expense(
              'q2',
              const Money(amountMinor: 500, currency: 'USD'),
              const Money(amountMinor: 500, currency: 'USD'),
            ),
          ]),
        );
        addTearDown(mixed.dispose);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await expectLater(
          mixed.mergeTransactions(transactionIds: {'q1', 'q2'}),
          throwsArgumentError,
        );
      },
    );

    test('merging converts an old-base baseAmount via the amount', () async {
      const eur = Money(amountMinor: 1000, currency: 'EUR');
      final latest = expense(
        'm1',
        eur,
        const Money(amountMinor: 1100, currency: 'USD'),
        at: DateTime(2026, 5, 10),
      );
      // Booked while JPY was the base currency; no JPY rate exists now.
      final older = expense(
        'm2',
        const Money(amountMinor: 2000, currency: 'EUR'),
        const Money(amountMinor: 30000, currency: 'JPY'),
        at: DateTime(2026, 5, 1),
      );
      final controller = _controllerFor(walletWith([latest, older]));
      addTearDown(controller.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final merged = await controller.mergeTransactions(
        transactionIds: {'m1', 'm2'},
      );

      expect(merged.amount, const Money(amountMinor: 3000, currency: 'EUR'));
      expect(
        merged.baseAmount,
        const Money(amountMinor: 3300, currency: 'USD'),
      );
    });

    test('no lib code sums convertMoneyForDisplay or raw baseAmount', () {
      final offenders = <String>[];
      final directSum = RegExp(
        r'(\+=|-=|\bsum\s*[+-])\s*-?\s*convertMoneyForDisplay\(',
      );
      final assigned = RegExp(
        r'(?:final|var)\s+(\w+)\s*=\s*convertMoneyForDisplay\(',
      );
      final rawBaseSum = RegExp(
        r'(\+=|-=|\bsum\s*[+-])\s*\(?-?\s*\w+\.baseAmount\.amountMinor|'
        r'\?\?\s*\w+\.baseAmount\.amountMinor|'
        r'(?:final|var|int)\s+\w+\s*=\s*\w+\.baseAmount\.amountMinor',
      );
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        final path = entity.path.replaceAll(r'\', '/');
        for (final match in directSum.allMatches(source)) {
          offenders.add('$path@${match.start}: ${match[0]}');
        }
        for (final match in rawBaseSum.allMatches(source)) {
          // A raw read is fine right after the code has checked which
          // currency the stored baseAmount is in.
          final before = source.substring(
            match.start < 300 ? 0 : match.start - 300,
            match.start,
          );
          if (before.contains('.baseAmount.currency')) continue;
          offenders.add('$path@${match.start}: ${match[0]}');
        }
        for (final match in assigned.allMatches(source)) {
          final name = match[1]!;
          final rest = source.substring(match.end);
          final next = rest.indexOf('convertMoneyForDisplay(');
          final window = rest.substring(
            0,
            [
              rest.length,
              800,
              if (next >= 0) next,
            ].reduce((a, b) => a < b ? a : b),
          );
          final summed = RegExp(
            '(\\+=|-=|\\bsum\\s*[+-]|[Ff]low\\w*\\s*=)\\s*-?\\s*'
            '$name\\.amountMinor',
          ).hasMatch(window);
          if (summed && !window.contains('$name.currency')) {
            offenders.add('$path@${match.start}: $name summed unchecked');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'convertMoneyForDisplay keeps the original currency when no rate '
            'exists. Sum with convertedMinorOrZero / transactionBaseMinor.',
      );
    });
  });

  group('LED-13 finished and paused plans never count as posted', () {
    test('isPostedRecord matches the account balance rule', () {
      for (final status in ['cleared', 'pending', 'posted']) {
        expect(isPostedRecord(_statusRecord(status)), isTrue, reason: status);
      }
      for (final status in nonPostedTransactionStatuses) {
        expect(isPostedRecord(_statusRecord(status)), isFalse, reason: status);
      }
    });

    test('no lib status filter drops void and scheduled but not the rest', () {
      const comparison = r"\w+\.status\s*[!=]=\s*'\w+'";
      final chain = RegExp('(?:$comparison\\s*(?:\\|\\||&&)\\s*)+$comparison');
      final statusOf = RegExp(r"'(\w+)'");
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        final path = entity.path.replaceAll(r'\', '/');
        for (final match in chain.allMatches(source)) {
          final statuses = {
            for (final s in statusOf.allMatches(match[0]!)) s[1]!,
          };
          if (statuses.contains('void') &&
              statuses.contains('scheduled') &&
              !statuses.containsAll(nonPostedTransactionStatuses)) {
            final line = '\n'.allMatches(source.substring(0, match.start));
            offenders.add('$path:${line.length + 1} $statuses');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'Finished and paused plans are templates, not payments. Use '
            'isPostedRecord so totals skip every non-posted status.',
      );
    });
  });
}

TransactionRecord _statusRecord(String status) => TransactionRecord(
  id: 'status-$status',
  type: 'expense',
  status: status,
  source: 'manual',
  accountId: 'a',
  amount: const Money(amountMinor: 100, currency: 'USD'),
  baseAmount: const Money(amountMinor: 100, currency: 'USD'),
  occurredAt: DateTime(2026),
);
