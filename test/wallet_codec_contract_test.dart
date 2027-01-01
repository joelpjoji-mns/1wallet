import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';

void main() {
  test(
    'shared wallet keeps each transfer leg, date, and minor-unit balance',
    () {
      final fixture = jsonDecode(
        File('test/fixtures/wallet_codec_contract.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final input = fixture['snapshot'] as Map<String, dynamic>;
      final state = decodeLedgerState(jsonEncode(input));
      final serialized =
          jsonDecode(encodeLedgerState(state)) as Map<String, dynamic>;
      final roundTrip = decodeLedgerState(jsonEncode(serialized));

      expect({
        for (final account in roundTrip.accounts)
          account.id: {
            'amountMinor': accountBalance(roundTrip, account).amountMinor,
            'currency': account.currency,
          },
      }, fixture['balances']);

      final transactions = serialized['transactions'] as List<dynamic>;
      final transfer = transactions.singleWhere(
        (tx) => tx['id'] == 'foreign-transfer',
      ) as Map<String, dynamic>;
      final inputTransfer =
          (input['transactions'] as List<dynamic>).first as Map;
      for (final field in [
        'accountId',
        'counterAccountId',
        'amount',
        'counterAmount',
        'baseAmount',
        'occurredAt',
        'notes',
        'tags',
      ]) {
        expect(
          transfer[field],
          inputTransfer[field],
          reason: 'Transfer $field',
        );
      }
      final instant = roundTrip.transactions
          .singleWhere((tx) => tx.id == 'expense')
          .occurredAt;
      expect(instant.toUtc().toIso8601String(), '2024-03-01T00:00:00.005Z');
      expect(roundTrip.accounts.first.encryptedDetails, {
        'label': 'synthetic-ciphertext-not-for-clients',
      });
    },
  );
}
