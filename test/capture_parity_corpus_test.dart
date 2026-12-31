import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/capture/capture_pipeline.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';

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
      test(row['id'] as String, () {
        final text = row['text'] as String;
        final parsed = parseTransactionMessage(
          text,
          fallbackCurrency:
              row['fallbackCurrency'] as String? ?? defaultFallback,
        );
        expect(parsed.amount?.amountMinor, row['amountMinor'], reason: text);
        if (row['amountMinor'] != null) {
          expect(parsed.amount?.currency, row['currency'], reason: text);
        }
        expect(!parsed.ignored, row['accept'], reason: text);
        expect(detectCaptureDirection(text), row['direction'], reason: text);
        expect(parsed.last4, row['last4'], reason: text);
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
