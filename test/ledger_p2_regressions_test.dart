import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/recurring/recurring_screen.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/utils/recurrence_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

void main() {
  Future<LedgerController> startWallet({
    List<TransactionRecord> transactions = const [],
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final ledger = emptyLedgerState(userId: 'ledger-user').copyWith(
      accounts: const [
        Account(
          id: 'acc-bank',
          name: 'Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 100000, currency: 'USD'),
        ),
        Account(
          id: 'acc-card',
          name: 'Card',
          type: 'credit_card',
          currency: 'USD',
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
        ),
      ],
      transactions: transactions,
    );
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: ledger, prefs: prefs),
    );
    addTearDown(container.dispose);
    final controller = container.read(ledgerProvider.notifier);
    await controller.processSpooledNotifications();
    return controller;
  }

  group('LED-5: counter-type records always have two legs', () {
    test('CSV import rejects transfer-like rows instead of one-legged '
        'records', () async {
      final controller = await startWallet();
      for (final type in counterAccountTypes) {
        final rows = parseWalletCsv(
          'date,account,amount,type,notes\n'
          '2026-06-08,Bank,-50,expense,Groceries\n'
          '2026-06-08,Bank,-200,$type,Move money\n',
        ).rows;
        expect(rows.map((row) => row.type), ['expense', type]);
        await expectLater(
          controller.importWalletCsvRows(rows),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('Row 3'),
            ),
          ),
        );
        expect(controller.state.transactions, isEmpty, reason: type);
        expect(controller.state.importBatches, isEmpty, reason: type);
      }
    });

    test('saving a transfer, card payment or loan repayment needs a '
        'destination', () async {
      final controller = await startWallet();
      for (final type in counterAccountTypes) {
        await expectLater(
          controller.upsertTransaction(
            type: type,
            accountId: 'acc-bank',
            amountMinor: 5000,
          ),
          throwsA(isA<StateError>()),
          reason: type,
        );
        await expectLater(
          controller.upsertTransaction(
            type: type,
            accountId: 'acc-bank',
            counterAccountId: 'acc-missing',
            amountMinor: 5000,
          ),
          throwsA(isA<StateError>()),
          reason: '$type with an unknown destination',
        );
      }
      expect(controller.state.transactions, isEmpty);

      final paid = await controller.upsertTransaction(
        type: cardPaymentType,
        accountId: 'acc-bank',
        counterAccountId: 'acc-card',
        amountMinor: 5000,
      );
      expect(paid.counterAccountId, 'acc-card');
      await expectLater(
        controller.upsertTransaction(
          id: paid.id,
          type: cardPaymentType,
          accountId: 'acc-bank',
          amountMinor: 5000,
        ),
        throwsA(isA<StateError>()),
        reason: 'an edit must not drop the destination',
      );
    });

    test('legacy one-legged records can still change status', () async {
      final controller = await startWallet(
        transactions: [
          TransactionRecord(
            id: 'tx-legacy',
            type: 'transfer',
            status: 'scheduled',
            source: 'import',
            accountId: 'acc-bank',
            amount: const Money(amountMinor: 2000, currency: 'USD'),
            baseAmount: const Money(amountMinor: 2000, currency: 'USD'),
            occurredAt: DateTime(2026, 6, 8),
          ),
        ],
      );
      final updated = await controller.updateTransactionStatus(
        'tx-legacy',
        'cleared',
      );
      expect(updated.status, 'cleared');
      expect(updated.counterAccountId, isNull);
    });
  });

  group('LED-6: month-end and Feb-29 plans keep their anchor day', () {
    TransactionRecord plan(String frequency, DateTime start) =>
        TransactionRecord(
          id: 'plan-$frequency',
          type: 'expense',
          status: 'scheduled',
          source: 'recurring',
          accountId: 'acc-bank',
          amount: const Money(amountMinor: 1500, currency: 'USD'),
          baseAmount: const Money(amountMinor: 1500, currency: 'USD'),
          occurredAt: start,
          recurrenceFrequency: frequency,
        );

    Future<List<DateTime>> viaPayAndSkip(TransactionRecord start, int n) async {
      final controller = await startWallet(transactions: [start]);
      final dates = <DateTime>[start.occurredAt];
      for (var i = 0; i < n; i++) {
        final current = controller.state.transactions.firstWhere(
          (t) => t.id == start.id,
        );
        final next = advanceTransactionRecurrence(current.occurredAt, current);
        final saved = await controller.updateTransactionStatus(
          start.id,
          'scheduled',
          occurredAt: next,
        );
        dates.add(saved.occurredAt);
      }
      return dates;
    }

    List<DateTime> viaStartupCatchUp(TransactionRecord start, int n) {
      var ledger = emptyLedgerState(userId: 'ledger-user')
          .copyWith(transactions: [start]);
      final dates = <DateTime>[start.occurredAt];
      for (var i = 0; i < n; i++) {
        final current = ledger.transactions.firstWhere((t) => t.id == start.id);
        ledger = fixStaleScheduledTransactions(
          ledger.copyWith(
            transactions: [
              ...ledger.transactions,
              current.copyWith(
                id: 'paid-$i',
                status: 'cleared',
                originalTransactionId: start.id,
              ),
            ],
          ),
        );
        dates.add(
          ledger.transactions.firstWhere((t) => t.id == start.id).occurredAt,
        );
      }
      return dates;
    }

    String ymd(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';

    test('day-31 monthly plan returns to the last day every month', () async {
      final start = plan('monthly', DateTime(2031, 1, 31, 9));
      final expected = [
        for (var i = 0; i <= 24; i++) ymd(DateTime(2031, 1 + i + 1, 0)),
      ];
      expect((await viaPayAndSkip(start, 24)).map(ymd).toList(), expected);
      expect(viaStartupCatchUp(start, 24).map(ymd).toList(), expected);
    });

    test('Feb-29 yearly plan returns to Feb 29 in leap years', () async {
      final start = plan('yearly', DateTime(2032, 2, 29, 9));
      final expected = [
        for (var i = 0; i <= 8; i++) ymd(DateTime(2032 + i, 3, 0)),
      ];
      expect(expected.last, '2040-02-29');
      expect((await viaPayAndSkip(start, 8)).map(ymd).toList(), expected);
      expect(viaStartupCatchUp(start, 8).map(ymd).toList(), expected);
    });
  });

  group('LED-11: plan edits only reuse converted amounts if unchanged', () {
    final plan = TransactionRecord(
      id: 'plan-eur',
      type: 'expense',
      status: 'scheduled',
      source: 'recurring',
      accountId: 'acc-bank',
      amount: const Money(amountMinor: 1100, currency: 'USD'),
      baseAmount: const Money(amountMinor: 1100, currency: 'USD'),
      originalAmount: const Money(amountMinor: 1000, currency: 'EUR'),
      occurredAt: DateTime(2031, 1, 5),
    );

    test('a changed amount, currency or account is not "unchanged"', () {
      bool unchanged(int minor, String currency, [String acc = 'acc-bank']) =>
          recurringPlanAmountUnchanged(
            plan,
            accountId: acc,
            amountMinor: minor,
            currency: currency,
          );
      expect(unchanged(1000, 'eur'), isTrue);
      expect(unchanged(2000, 'EUR'), isFalse);
      expect(unchanged(1000, 'GBP'), isFalse);
      expect(unchanged(1000, 'EUR', 'acc-card'), isFalse);
      expect(
        recurringPlanAmountUnchanged(
          null,
          accountId: 'acc-bank',
          amountMinor: 1000,
          currency: 'EUR',
        ),
        isFalse,
      );
    });
  });

  group('LED-8: copyWith clearing and compact money rounding', () {
    test('FutureGenerationRule.copyWith keeps omitted fields and clears '
        'explicit nulls', () {
      final rule = FutureGenerationRule(
        id: 'r1',
        name: 'Rent',
        enabled: true,
        type: 'expense',
        accountId: 'acc-bank',
        counterAccountId: 'acc-card',
        categoryId: 'cat-1',
        amountMinor: 5000,
        currency: 'USD',
        frequency: 'monthly',
        interval: 1,
        dayOfMonth: 31,
        startsOn: DateTime(2031),
        endsOn: DateTime(2032),
        occurrences: 12,
        notes: 'note',
        tags: const ['home'],
        createdAt: DateTime(2031),
        updatedAt: DateTime(2031),
      );
      final kept = rule.copyWith(name: 'Rent 2');
      expect(kept.endsOn, DateTime(2032));
      expect(kept.occurrences, 12);
      expect(kept.notes, 'note');
      final cleared = rule.copyWith(
        endsOn: null,
        occurrences: null,
        notes: null,
        counterAccountId: null,
        dayOfMonth: null,
        tags: null,
      );
      expect(cleared.endsOn, isNull);
      expect(cleared.occurrences, isNull);
      expect(cleared.notes, isNull);
      expect(cleared.counterAccountId, isNull);
      expect(cleared.dayOfMonth, isNull);
      expect(cleared.tags, isNull);
      expect(cleared.categoryId, 'cat-1');
    });

    test('formatCompactMoney promotes when rounding reaches the next unit', () {
      const cases = <(int, String, String, String)>[
        (99950, 'USD', 'en_US', r'$1.0k'),
        (99949, 'USD', 'en_US', r'$999'),
        (123456, 'USD', 'en_US', r'$1.2k'),
        (99995000, 'USD', 'en_US', r'$1.0M'),
        (99994000, 'USD', 'en_US', r'$999.9k'),
        (-99995000, 'USD', 'en_US', r'-$1.0M'),
        (99999950000, 'USD', 'en_US', r'$1.0B'),
        (250000000, 'USD', 'en_US', r'$2.5M'),
        (9999500, 'INR', 'en_IN', '₹1.0L'),
        (999995000, 'INR', 'en_IN', '₹1.0Cr'),
        (1250000000, 'INR', 'en_IN', '₹1.3Cr'),
      ];
      for (final (minor, currency, locale, expected) in cases) {
        expect(
          formatCompactMoney(
            Money(amountMinor: minor, currency: currency),
            locale,
          ),
          expected,
          reason: '$minor $currency',
        );
      }
    });
  });
}
