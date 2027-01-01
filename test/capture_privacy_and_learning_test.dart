import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/capture/category_learner.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_diagnostics.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  LedgerController controllerFor(LedgerState seed) => LedgerController(
    StaticLedgerRepository(seed),
    setLoadState: (_) {},
    initialState: seed,
  );

  group('capture diagnostics privacy', () {
    test('keep only a masked excerpt, and nothing of ignored or private '
        'messages', () async {
      final controller = controllerFor(emptyLedgerState());
      addTearDown(controller.dispose);
      final accepted = controller.previewSmsMessage(
        'Rs 450.00 debited from A/c XX9876 at CAFE UPI Ref 612345678901',
      );
      final otp = controller.previewSmsMessage(
        'Your OTP is 482913. Do not share it with anyone.',
      );
      expect(accepted.ignored, isFalse);
      expect(otp.ignored, isTrue);

      await CaptureDiagnostics.recordResult(
        stage: 'test',
        result: accepted,
        ownerId: 'diag',
      );
      await CaptureDiagnostics.recordResult(
        stage: 'test',
        result: otp,
        ownerId: 'diag',
      );
      await CaptureDiagnostics.recordResult(
        stage: 'test',
        result: accepted,
        ownerId: 'diag-private',
        privacyMode: true,
      );

      final events = await CaptureDiagnostics.recentEvents(ownerId: 'diag');
      final ignored = events.first;
      expect(
        (ignored.rawText, ignored.merchant, ignored.amount),
        (null, null, null),
      );
      final kept = events[1].rawText!;
      expect(kept, contains('CAFE'));
      for (final secret in ['9876', '612345678901', '450']) {
        expect(kept, isNot(contains(secret)));
      }
      expect(redactCaptureDiagnosticText('x' * 400)!.runes.length, 161);

      final private = await CaptureDiagnostics.recentEvents(
        ownerId: 'diag-private',
      );
      expect((private.single.rawText, private.single.amount), (null, null));
    });
  });

  group('synced capture text is pruned', () {
    final now = DateTime(2027, 1, 1);
    CaptureCandidate candidate(String status, DateTime createdAt) =>
        CaptureCandidate(
          id: 'cap-$status',
          source: 'sms',
          status: status,
          createdAt: createdAt,
          rawText: 'Rs 10.00 debited at SHOP',
        );

    test('only pending captures younger than 30 days keep their text', () {
      final recent = now.subtract(const Duration(days: 2));
      expect(
        retainedCaptureRawText(candidate('pending', recent), now: now),
        'Rs 10.00 debited at SHOP',
      );
      for (final status in ['approved', 'rejected', 'duplicate']) {
        expect(
          retainedCaptureRawText(candidate(status, recent), now: now),
          isNull,
        );
      }
      expect(
        retainedCaptureRawText(
          candidate('pending', now.subtract(const Duration(days: 31))),
          now: now,
        ),
        isNull,
      );
    });

    test('a reviewed capture is saved and restored without its text', () {
      final state = emptyLedgerState().copyWith(
        captureCandidates: [
          candidate('approved', DateTime.now()),
          candidate('pending', DateTime.now()),
        ],
      );
      final encoded = encodeLedgerState(state);
      expect(
        RegExp('Rs 10.00 debited at SHOP').allMatches(encoded),
        hasLength(1),
      );
      final restored = decodeLedgerState(encoded).captureCandidates;
      expect(
        {for (final c in restored) c.status: c.rawText},
        {'approved': null, 'pending': 'Rs 10.00 debited at SHOP'},
      );
    });
  });

  group('message details', () {
    test('references are read from bank wording', () {
      expect(
        extractTransactionReference('Sent Rs.500 to X UPI Ref No 612345678901'),
        '612345678901',
      );
      expect(extractTransactionReference('Txn ID ab12cd done'), 'AB12CD');
      expect(extractTransactionReference('Refund of Rs 100'), isNull);
    });

    test('a date-only message keeps the arrival time and is never read as a '
        'future date', () {
      final arrived = DateTime(2026, 3, 11, 9, 30);
      final date = extractTransactionDateTime(
        'Rs 100 spent on card XX1234 on 03/11/26',
        fallbackNow: arrived,
      );
      expect(date, DateTime(2026, 3, 11, 9, 30));
    });
  });

  group('on-device category learning', () {
    final history = [
      for (var i = 0; i < 3; i++)
        (text: 'BIGBASKET ORDER', categoryId: 'cat-groceries'),
      (text: 'UBER TRIP', categoryId: 'cat-travel'),
      (text: 'UBER RIDE', categoryId: 'cat-travel'),
    ];

    test('suggests the category the user gave similar merchants', () {
      expect(
        suggestCategoryFromHistory(
          text: 'BIGBASKET DAILY',
          history: history,
        )?.categoryId,
        'cat-groceries',
      );
      expect(
        suggestCategoryFromHistory(text: 'UBER', history: history)?.categoryId,
        'cat-travel',
      );
    });

    test('stays silent without enough shared evidence', () {
      expect(
        suggestCategoryFromHistory(text: 'NEW SHOP 1234', history: history),
        isNull,
      );
      expect(
        suggestCategoryFromHistory(
          text: 'BIGBASKET',
          history: [(text: 'BIGBASKET ORDER', categoryId: 'cat-groceries')],
        ),
        isNull,
      );
    });

    test('captures get the learned category as a suggestion', () async {
      const groceries = Category(
        id: 'cat-groceries',
        name: 'Household',
        color: Colors.green,
        kind: 'expense',
      );
      final seed = emptyLedgerState().copyWith(
        accounts: const [
          Account(
            id: 'acc-card',
            name: 'Card',
            type: 'bank',
            currency: 'INR',
            cardLast4: '1234',
            color: Colors.blue,
            openingBalance: Money(amountMinor: 100000, currency: 'INR'),
          ),
        ],
        categories: const [groceries],
      );
      final controller = controllerFor(seed);
      addTearDown(controller.dispose);
      for (var i = 0; i < 3; i++) {
        await controller.upsertTransaction(
          type: 'expense',
          accountId: 'acc-card',
          amountMinor: 50000 + i,
          name: 'BIGBASKET ORDER',
          categoryId: groceries.id,
          occurredAt: DateTime.now().subtract(Duration(days: 10 + i)),
        );
      }
      final result = controller.previewSmsMessage(
        'Rs 640.00 spent on card XX1234 at BIGBASKET DAILY',
      );
      expect(result.candidate?.suggestedCategoryId, groceries.id);
      expect(
        result.candidate?.suggestedCategoryReason,
        'Learned from your history',
      );
    });
  });
}
