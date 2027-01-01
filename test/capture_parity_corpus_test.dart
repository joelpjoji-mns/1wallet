import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/capture/capture_pipeline.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';

import 'known_issue.dart';

Map<String, dynamic>? _knownIssueOn(Map<String, dynamic> row, String side) {
  final issue = row['knownIssue'] as Map<String, dynamic>?;
  return issue != null && (issue['sides'] as List).contains(side)
      ? issue
      : null;
}

/// The same corpus is asserted against the native parser in
/// android/app/src/test/kotlin/.../CaptureParityCorpusTest.kt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final corpus = jsonDecode(
    File('test/fixtures/capture_parity_corpus.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final defaultFallback = corpus['fallbackCurrency'] as String;
  final rows = (corpus['rows'] as List).cast<Map<String, dynamic>>();

  group('capture parity corpus (Dart)', () {
    for (final row in rows) {
      test(row['id'] as String, () async {
        final text =
            'Dear customer, ' * (row['fillerRepeats'] as int? ?? 0) +
            (row['text'] as String);
        final parsed = parseTransactionMessage(
          text,
          fallbackCurrency:
              row['fallbackCurrency'] as String? ?? defaultFallback,
        );
        final issue = _knownIssueOn(row, 'dart');
        void check(String field, Object? actual) {
          if (field == issue?['field']) return;
          expect(actual, row[field], reason: '$field: $text');
        }

        check('amountMinor', parsed.amount?.amountMinor);
        if (row['amountMinor'] != null) {
          check('currency', parsed.amount?.currency);
        }
        check('accept', !parsed.ignored);
        check('direction', detectCaptureDirection(text));
        check('last4', parsed.last4);
        if (issue != null) {
          expect(issue['field'], 'last4');
          await knownIssue(
            issue['reason'] as String,
            () => expect(parsed.last4, row['last4'], reason: text),
          );
        }
        expect(isBillStatementMessage(text), isFalse, reason: text);
        if (!parsed.ignored) {
          expect(
            parsed.transactionType,
            row['direction'] == 'credit' ? 'income' : 'expense',
            reason: text,
          );
        }
      });
    }
  });

  group('bill/statement parity corpus (Dart)', () {
    final billRows = (corpus['billRows'] as List).cast<Map<String, dynamic>>();
    for (final row in billRows) {
      test(row['id'] as String, () {
        final text = row['text'] as String;
        expect(isBillStatementMessage(text), row['isBill'], reason: text);
      });
    }
  });

  group('word matching parity corpus (Dart)', () {
    final wordRows = (corpus['wordRows'] as List).cast<Map<String, dynamic>>();
    for (final row in wordRows) {
      test(row['id'] as String, () {
        expect(
          findMatchingIgnoreWord(
            (row['text'] as String).toLowerCase(),
            (row['words'] as List).cast<String>(),
          ),
          row['match'],
        );
      });
    }
  });

  group('refund capture vs. the original purchase', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LedgerProvidersConfig.disableAutoBackup = true;
    });
    tearDown(() => LedgerProvidersConfig.disableAutoBackup = false);

    test('a refund minutes after the same-amount purchase on the same card is '
        'queued, not dropped as a duplicate', () async {
      final controller = LedgerController(const LedgerRepository());
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);
      await controller.upsertAccount(
        id: 'acc-card',
        name: 'Visa',
        type: 'card',
        currency: 'INR',
        openingBalanceMinor: 0,
        cardLast4: '1234',
      );
      final purchasedAt = DateTime(2026, 3, 1, 10);

      final purchase = await controller.importSmsMessageDetailed(
        'INR 500 spent on card XX1234 at AMAZON',
        receivedAt: purchasedAt,
      );
      expect(purchase.status, CaptureImportStatus.queued);
      expect(purchase.candidate?.transactionType, 'expense');

      final refund = await controller.importSmsMessageDetailed(
        'INR 500 refunded to your card XX1234 by AMAZON',
        receivedAt: purchasedAt.add(const Duration(minutes: 1)),
      );
      expect(refund.status, CaptureImportStatus.queued);
      expect(refund.candidate?.transactionType, 'income');
      expect(controller.state.captureCandidates, hasLength(2));
    });
  });

  group('imported CSVs read dot-grouped thousands', () {
    test('wallet CSV amounts', () {
      final csv = parseWalletCsv(
        'date,account,amount,type,currency,notes\n'
        '2026-01-05,Cash,1.500,expense,JPY,Lawson\n'
        '2026-01-06,Bank,1.500.000,expense,IDR,Rent\n'
        '2026-01-07,Bank,1.50,expense,USD,Coffee',
      );
      expect(csv.rows.map((r) => r.amount.amountMinor), [1500, 150000000, 150]);
    });
  });
}
