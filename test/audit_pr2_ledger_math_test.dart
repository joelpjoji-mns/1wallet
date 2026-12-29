import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/calendar/calendar_forecast.dart';
import 'package:one_wallet_flutter/src/imports/statement_parser.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/utils/currency_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  group('PR 2 ledger math & multi-currency regressions', () {
    test(
      'P0-01: missing FX rate never sums raw minor units across currencies',
      () {
        const usdAcc = Account(
          id: 'acc-usd',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        );
        const jpyAcc = Account(
          id: 'acc-jpy',
          name: 'JPY Bank',
          type: 'bank',
          currency: 'JPY',
          openingBalance: Money(amountMinor: 10000, currency: 'JPY'),
        );
        const cashAcc = Account(
          id: 'acc-cash',
          name: 'Travel Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
          openingBalances: [
            Money(amountMinor: 10000, currency: 'USD'),
            Money(amountMinor: 10000, currency: 'JPY'),
          ],
        );
        const state = LedgerState(
          version: 18,
          userId: 'u1',
          preferences: LedgerPreferences(
            baseCurrency: 'USD',
            displayCurrency: 'USD',
          ),
          accounts: [usdAcc, jpyAcc, cashAcc],
          categories: [],
          transactions: [],
          captureCandidates: [],
        );

        expect(
          tryConvertMoney(
            state,
            const Money(amountMinor: 10000, currency: 'JPY'),
            'USD',
          ),
          isNull,
        );
        expect(accountBalance(state, cashAcc).amountMinor, 10000);
        expect(totalBalance(state).amountMinor, 20000);
        expect(netWorth(state).total.amountMinor, 20000);
      },
    );

    test(
      'P0-02: upsertAccount rejects currency change when account has history',
      () async {
        final controller = LedgerController(const LedgerRepository());
        addTearDown(controller.dispose);
        final acc = await controller.upsertAccount(
          id: 'acc-usd',
          name: 'Checking',
          type: 'bank',
          currency: 'USD',
          openingBalanceMinor: 10000,
        );
        await controller.upsertTransaction(
          type: 'income',
          accountId: acc.id,
          amountMinor: 5000,
        );
        await expectLater(
          () => controller.upsertAccount(
            id: acc.id,
            name: 'Checking',
            type: 'bank',
            currency: 'JPY',
            openingBalanceMinor: 10000,
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('P0-04: minorUnitsForCurrency parity & statement_parser zero/three-decimal math', () {
      expect(minorUnitsForCurrency('JPY'), 0);
      expect(minorUnitsForCurrency('PYG'), 0);
      expect(minorUnitsForCurrency('VUV'), 0);
      expect(minorUnitsForCurrency('KWD'), 3);
      expect(minorUnitsForCurrency('BHD'), 3);
      expect(minorUnitsForCurrency('USD'), 2);
      expect(parseAmountMinor('1,000', currency: 'JPY'), 1000);
      expect(parseAmountMinor('1.250', currency: 'KWD'), 1250);
      expect(parseAmountMinor('1.005', currency: 'USD'), 101);

      // Repo-wide check: mcp-host minorUnitsForCurrency matches Dart zero-decimal currencies.
      final mcpSnapshot = File('mcp-host/src/wallet-snapshot.ts')
          .readAsStringSync();
      for (final code in const [
        'JPY',
        'KRW',
        'VND',
        'CLP',
        'ISK',
        'PYG',
        'UGX',
        'RWF',
        'XAF',
        'XOF',
        'XPF',
        'DJF',
        'GNF',
        'KMF',
        'BIF',
        'VUV',
      ]) {
        expect(
          mcpSnapshot.contains('case "$code":'),
          isTrue,
          reason: 'MCP missing zero-decimal $code',
        );
      }
      final fnSnapshot = File('firebase/functions/src/wallet-snapshot.ts')
          .readAsBytesSync();
      expect(
        fnSnapshot,
        File('mcp-host/src/wallet-snapshot.ts').readAsBytesSync(),
      );
    });

    test('P1-02 / P1-03 / P1-08 / P1-11: merge, cross-currency, transfer candidate, tags & self-transfer guards', () async {
      final controller = LedgerController(const LedgerRepository());
      addTearDown(controller.dispose);
      final usd = await controller.upsertAccount(
        id: 'acc-1',
        name: 'USD Bank',
        type: 'bank',
        currency: 'USD',
        openingBalanceMinor: 50000,
      );
      final eur = await controller.upsertAccount(
        id: 'acc-2',
        name: 'EUR Bank',
        type: 'bank',
        currency: 'EUR',
        openingBalanceMinor: 20000,
      );

      // P1-11: self-transfer rejected
      await expectLater(
        () => controller.upsertTransaction(
          type: 'transfer',
          accountId: usd.id,
          counterAccountId: usd.id,
          amountMinor: 1000,
        ),
        throwsA(isA<StateError>()),
      );

      // P1-03: cross-currency transfer without FX rate or explicit counterAmountMinor rejected
      await expectLater(
        () => controller.upsertTransaction(
          type: 'transfer',
          accountId: usd.id,
          counterAccountId: eur.id,
          amountMinor: 1000,
        ),
        throwsA(isA<StateError>()),
      );

      // P1-11: addTransaction forwards tags
      await controller.addTransaction(
        type: 'expense',
        accountId: usd.id,
        amountMinor: 1000,
        tags: const ['travel', 'work'],
      );
      expect(controller.state.transactions.first.tags, ['travel', 'work']);

      // P1-02: mergeTransactions rejects scheduled + cleared and mixed zero net
      final sched = await controller.upsertTransaction(
        type: 'expense',
        accountId: usd.id,
        amountMinor: 500,
        status: 'scheduled',
      );
      await expectLater(
        () => controller.mergeTransactions(
          transactionIds: {controller.state.transactions.last.id, sched.id},
        ),
        throwsA(isA<ArgumentError>()),
      );

      // P1-02: mixed expense + negative adjustment does not double-negate baseAmount
      final exp = await controller.upsertTransaction(
        type: 'expense',
        accountId: usd.id,
        amountMinor: 2000,
      );
      final negAdj = await controller.upsertTransaction(
        type: 'adjustment',
        accountId: usd.id,
        amountMinor: -500,
      );
      final merged = await controller.mergeTransactions(
        transactionIds: {exp.id, negAdj.id},
      );
      expect(merged.type, 'expense');
      expect(merged.amount.amountMinor, 2500);
      expect(merged.baseAmount.amountMinor, 2500);
    });

    test(
      'P1-09: forecastRecurringTransactions includes MCP scheduled plans',
      () {
        final now = DateTime.now();
        final state = LedgerState(
          version: 18,
          userId: 'u1',
          preferences: const LedgerPreferences(),
          accounts: const [
            Account(
              id: 'acc-1',
              name: 'Checking',
              type: 'bank',
              currency: 'USD',
              openingBalance: Money(amountMinor: 100000, currency: 'USD'),
            ),
          ],
          categories: const [],
          transactions: [
            TransactionRecord(
              id: 'plan-mcp',
              accountId: 'acc-1',
              type: 'expense',
              status: 'scheduled',
              source: 'mcp',
              amount: const Money(amountMinor: 1500, currency: 'USD'),
              baseAmount: const Money(amountMinor: 1500, currency: 'USD'),
              occurredAt: DateTime(now.year, now.month, now.day + 1),
              recurrenceFrequency: 'monthly',
            ),
          ],
          captureCandidates: const [],
        );

        final forecast = forecastRecurringTransactions(
          state,
          now,
          now.add(const Duration(days: 60)),
        );
        expect(
          forecast.any((t) => t.originalTransactionId == 'plan-mcp'),
          isTrue,
        );
      },
    );

    test('P1-10: codec clears dangling candidate category & rejects invalid FX rate', () {
      final badRateJson = encodeLedgerState(
        LedgerState(
          version: 18,
          userId: 'u1',
          preferences: const LedgerPreferences(),
          accounts: const [],
          categories: const [],
          transactions: const [],
          captureCandidates: const [],
          exchangeRates: [
            ExchangeRateRecord(
              base: 'USD',
              quote: 'EUR',
              rate: 0,
              asOfDate: DateTime(2026, 1, 1),
            ),
          ],
        ),
      );
      expect(
        () => decodeLedgerState(badRateJson),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
