import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/capture/capture_pipeline.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('duplicate detection blocks matching notification when SMS is already captured', () async {
    final seedState = emptyLedgerState().copyWith(
      accounts: [
        const Account(
          id: 'acc-chase',
          name: 'Chase Checking',
          type: 'bank',
          currency: 'USD',
          accountLast4: '1234',
          cardLast4: '1234',
          color: Colors.blue,
          openingBalance: Money(amountMinor: 500000, currency: 'USD'),
        ),
        const Account(
          id: 'acc-cash',
          name: 'Cash',
          type: 'cash',
          currency: 'USD',
          color: Colors.green,
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        ),
      ],
      categories: [
        const Category(
          id: 'cat-subs',
          name: 'Subscriptions',
          color: Colors.purple,
          kind: 'expense',
        ),
        const Category(
          id: 'cat-dining',
          name: 'Dining',
          color: Colors.orange,
          kind: 'expense',
        ),
      ],
      preferences: const LedgerPreferences(
        baseCurrency: 'USD',
        displayCurrency: 'USD',
        enabledCurrencies: ['USD'],
        merchantCategoryRules: {'netflix': 'cat-subs'},
      ),
    );

    final controller = LedgerController(
      StaticLedgerRepository(seedState),
      setLoadState: (_) {},
      initialState: seedState,
    );

    await Future<void>.delayed(const Duration(milliseconds: 50));

    final now = DateTime.now();

    // 1. Import bank SMS
    final smsResult = await controller.importSmsMessageDetailed(
      'Chase: Your card ending in 1234 was charged \$15.99 at Netflix on 01-Sep.',
      receivedAt: now,
      forceQueue: true,
    );

    expect(smsResult.queued, isTrue);
    expect(smsResult.candidate?.suggestedAccountId, 'acc-chase');
    expect(smsResult.candidate?.suggestedCategoryId, 'cat-subs');
    expect(controller.state.captureCandidates.length, 1);

    // 2. Import Google Messages / app notification for the same transaction arriving seconds later
    // Without full account info in notification
    final notificationResult = await controller
        .importNotificationMessageDetailed(
          'Google Pay: Paid \$15.99 to Netflix',
          receivedAt: now.add(const Duration(seconds: 2)),
          forceQueue: true,
        );

    expect(notificationResult.status, CaptureImportStatus.duplicate);
    expect(notificationResult.queued, isFalse);
    expect(controller.state.captureCandidates.length, 1);
  });

  group('repeat purchases are kept (CAP-05/06)', () {
    late LedgerController controller;
    final now = DateTime.now();
    setUp(() async {
      final seed = emptyLedgerState().copyWith(
        accounts: const [
          Account(
            id: 'acc-card',
            name: 'Card',
            type: 'bank',
            currency: 'INR',
            accountLast4: '1234',
            color: Colors.blue,
            openingBalance: Money(amountMinor: 100000, currency: 'INR'),
          ),
        ],
      );
      controller = LedgerController(
        StaticLedgerRepository(seed),
        setLoadState: (_) {},
        initialState: seed,
      );
    });
    tearDown(() => controller.dispose());

    Future<CaptureImportResult> sms(String text, Duration after) =>
        controller.importSmsMessageDetailed(
          text,
          receivedAt: now.add(after),
          forceQueue: true,
        );

    test('two chai purchases minutes apart are both queued; the second is '
        'flagged as a possible duplicate', () async {
      const chai = 'Rs 20.00 debited from A/c XX1234 at CHAI POINT';
      final first = await sms(chai, Duration.zero);
      final second = await sms(
        'INR 20.00 debited from A/c XX1234 at CHAI POINT',
        const Duration(minutes: 4),
      );
      expect((first.queued, second.queued), (true, true));
      expect(second.candidate?.possibleDuplicateOfId, first.candidate?.id);
      expect(second.candidate?.possibleDuplicateOfType, 'candidate');
    });

    test(
      'different references are never duplicates; the same reference is',
      () async {
        final first = await sms(
          'Rs 250.00 debited from A/c XX1234 UPI Ref 111',
          Duration.zero,
        );
        final second = await sms(
          'Rs 250.00 debited from A/c XX1234 UPI Ref 222',
          const Duration(minutes: 10),
        );
        expect((first.queued, second.queued), (true, true));
        expect(second.candidate?.possibleDuplicateOfId, isNull);

        final repeat = await controller.importNotificationMessageDetailed(
          'Paid Rs 250.00 to SHOP. UPI Ref No 222',
          receivedAt: now.add(const Duration(hours: 2)),
          forceQueue: true,
        );
        expect(repeat.status, CaptureImportStatus.duplicate);
        expect(repeat.duplicateOfId, second.candidate?.id);
      },
    );

    test('a repeat purchase days after a posted one is queued', () async {
      await controller.upsertTransaction(
        type: 'expense',
        accountId: 'acc-card',
        amountMinor: 25000,
        name: 'STARBUCKS',
        occurredAt: now.subtract(const Duration(days: 3)),
      );
      final result = await sms(
        'Rs 250.00 debited from A/c XX1234 at STARBUCKS',
        Duration.zero,
      );
      expect(result.queued, isTrue);
      expect(result.candidate?.possibleDuplicateOfId, isNull);
    });
  });
}
