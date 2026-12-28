import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/features/home/home_widget_card.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets_insights.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets_new.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class _RecordingCaptureQueue extends MemoryCaptureQueue {
  Map<String, Object?>? lastSettings;

  @override
  Future<void> configure(
    String? owner, {
    Map<String, Object?>? settings,
  }) async {
    lastSettings = settings;
    await super.configure(owner, settings: settings);
  }
}

void main() {
  testWidgets(
    'Neutral home widget header icons match theme colorScheme.primary',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final base = emptyLedgerState(userId: 'icon-test');
      const food = Category(id: 'cat-food', name: 'Food', kind: 'expense');
      final account = Account(
        id: 'acc-1',
        name: 'Checking',
        type: 'bank',
        currency: base.preferences.baseCurrency,
        openingBalance: Money(
          amountMinor: 100000,
          currency: base.preferences.baseCurrency,
        ),
      );
      // Create a spike in the current month vs 2 prior months.
      final state = base.copyWith(
        accounts: [account],
        categories: [food],
        transactions: [
          for (final monthsAgo in [2, 1])
            TransactionRecord(
              id: 'hist-$monthsAgo',
              type: 'expense',
              status: 'posted',
              source: 'manual',
              accountId: account.id,
              categoryId: food.id,
              amount: Money(
                amountMinor: 5000,
                currency: base.preferences.baseCurrency,
              ),
              baseAmount: Money(
                amountMinor: 5000,
                currency: base.preferences.baseCurrency,
              ),
              occurredAt: DateTime(now.year, now.month - monthsAgo, 1),
            ),
          TransactionRecord(
            id: 'spike-now',
            type: 'expense',
            status: 'posted',
            source: 'manual',
            accountId: account.id,
            categoryId: food.id,
            amount: Money(
              amountMinor: 50000,
              currency: base.preferences.baseCurrency,
            ),
            baseAmount: Money(
              amountMinor: 50000,
              currency: base.preferences.baseCurrency,
            ),
            tags: const ['dining'],
            occurredAt: DateTime(now.year, now.month, 1),
          ),
        ],
      );

      final theme = AppTheme.amoled(useSystemColor: false);
      late Color expectedPrimary;

      await tester.pumpWidget(
        ProviderScope(
          overrides: authenticatedSampleOverrides(ledger: state, prefs: prefs),
          child: MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) {
                expectedPrimary = Theme.of(context).colorScheme.primary;
                return Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        TagCloudHomeWidget(state: state, onTabSelected: (_) {}),
                        NoSpendStreakHomeWidget(state: state),
                        WeekendWeekdayRatioHomeWidget(
                          state: state,
                          onTabSelected: (_) {},
                        ),
                        CategorySpikesHomeWidget(
                          state: state,
                          onTabSelected: (_) {},
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cards = tester.widgetList<HomeWidgetCard>(
        find.byType(HomeWidgetCard),
      );
      expect(cards.length, 4);
      for (final card in cards) {
        expect(
          card.iconColor ?? expectedPrimary,
          expectedPrimary,
          reason: '${card.title} iconColor must match colorScheme.primary',
        );
      }
    },
  );

  test('Capture queue uses deterministic candidateId, drains dismissals even when empty, and publishes smsBlockPatterns', () async {
    final previousClient = CaptureQueue.client;
    final queue = _RecordingCaptureQueue();
    CaptureQueue.client = queue;
    addTearDown(() => CaptureQueue.client = previousClient);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final base = emptyLedgerState(userId: 'notif-user');
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
    );
    addTearDown(container.dispose);

    final notifier = container.read(ledgerProvider.notifier);
    // Wait for initial async load/publish.
    await container
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (p) => p.copyWith(smsBlockPatterns: const ['promo|cashback']),
        );
    expect(queue.lastSettings?['smsBlockPatterns'], ['promo|cashback']);

    // Enqueue a notification with a native deterministic candidateId.
    await queue.append('notif-user', 'notification', {
      'candidateId': 'cap_native_123',
      'sender': 'Bank',
      'body': 'USD 25.00 debited at Cafe',
      'nativeMatchedAmount': 'USD 25.00',
      'nativeMatchedTriggerWord': 'debited',
      'timestamp': DateTime.now().toIso8601String(),
    });
    await notifier.processSpooledNotifications();

    var state = container.read(ledgerProvider);
    expect(
      state.captureCandidates.any(
        (c) => c.id == 'cap_native_123' && c.status == 'pending',
      ),
      isTrue,
    );

    // Simulate user tapping Dismiss in the Android notification shade after
    // the app had already drained the entry (pending entries list is empty).
    queue.dismissedCandidates['cap_native_123'] = 'notif-user';
    await notifier.processSpooledNotifications();

    state = container.read(ledgerProvider);
    expect(
      state.captureCandidates
          .firstWhere((c) => c.id == 'cap_native_123')
          .status,
      'rejected',
    );
    expect(await queue.pendingDismissals('notif-user'), isEmpty);
  });
}
