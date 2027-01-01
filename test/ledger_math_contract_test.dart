import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/utils/currency_utils.dart';
import 'package:one_wallet_flutter/src/utils/number_formatter.dart';

import 'known_issue.dart';

void main() {
  final contract = jsonDecode(
    File('test/fixtures/ledger_math_contract.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('shared contract: currency minor units', () {
    final expected = contract['minorUnits'] as Map<String, dynamic>;
    expect({
      for (final code in expected.keys) code: minorUnitsForCurrency(code),
    }, expected);
  });

  test('shared contract: typed amounts become exact minor units', () {
    final wrong = <String>[];
    for (final row in (contract['amountParsing'] as List).cast<Map>()) {
      final input = row['input'] as String;
      final currency = row['currency'] as String;
      final actual = parseDecimalMinorUnits(
        input,
        minorUnitsForCurrency(currency),
      );
      if (actual != row['minor']) {
        wrong.add('"$input" $currency: expected ${row['minor']}, got $actual');
      }
    }
    expect(wrong, isEmpty);
  });

  for (final wallet in (contract['wallets'] as List).cast<Map>()) {
    final issue = (wallet['knownIssues'] as Map?)?['flutter'] as String?;
    test('shared contract: ${wallet['name']}', () async {
      void verify() {
        final state = decodeLedgerState(
          jsonEncode(_withDefaults(wallet['snapshot'] as Map)),
        );
        expect(
          {
            for (final account in state.accounts)
              account.id: {
                'amountMinor': accountBalance(state, account).amountMinor,
                'currency': account.currency,
              },
          },
          wallet['balances'],
          reason: wallet['why'] as String,
        );
        for (final entry
            in ((wallet['cashPockets'] as Map?) ?? const {}).entries) {
          final account = state.accounts.singleWhere((a) => a.id == entry.key);
          expect(
            {
              for (final pocket in cashCurrencyBalancesForAccount(
                state,
                account,
              ))
                if (pocket.amountMinor != 0)
                  pocket.currency: pocket.amountMinor,
            },
            entry.value,
            reason: 'Cash pockets of ${entry.key}',
          );
        }
        final worth = netWorth(state);
        expect(
          {
            'total': worth.total.amountMinor,
            'assets': worth.assets.amountMinor,
            'liabilities': worth.liabilities.amountMinor,
            'currency': worth.total.currency,
          },
          wallet['netWorth'],
          reason: 'Net worth',
        );
      }

      if (issue == null) {
        verify();
      } else {
        await knownIssue(issue, verify);
      }
    });
  }
}

/// Fills in the fields every stored transaction has, so fixture rows only
/// state what matters to the scenario.
Map<String, Object?> _withDefaults(Map snapshot) => {
  ...snapshot.cast<String, Object?>(),
  'transactions': [
    for (final row in (snapshot['transactions'] as List).cast<Map>())
      {
        'status': 'cleared',
        'source': 'manual',
        'occurredAt': '2026-01-05T12:00:00.000Z',
        'baseAmount': row['amount'],
        ...row,
      },
  ],
};
