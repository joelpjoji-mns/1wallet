import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/budgets/budgets_screen.dart';
import 'package:one_wallet_flutter/src/features/goals/goal_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/goals/goals_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/split_editor.dart';

import '../fixtures/sample_ledger.dart';
import '../test_harness.dart';

void main() {
  testWidgets('budget, goal and split amounts have private spoken labels', (
    tester,
  ) async {
    final now = DateTime.now();
    final sample = sampleLedgerState();
    final state = sample.copyWith(
      transactions: const [],
      preferences: sample.preferences.copyWith(
        baseCurrency: 'INR',
        privacyModeEnabled: true,
      ),
      budgets: [
        Budget(
          id: 'budget',
          limitMinor: 100000,
          currency: 'INR',
          rollover: true,
          createdAt: DateTime(now.year, now.month - 1),
        ),
      ],
      goals: [
        Goal(
          id: 'goal',
          name: 'Holiday',
          targetMinor: 100000,
          currency: 'INR',
          targetDate: DateTime(now.year + 1, now.month),
          createdAt: now,
          contributions: [
            GoalContribution(id: 'contribution', amountMinor: 5000, date: now),
          ],
        ),
      ],
    );
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();

    Future<void> check(Widget screen, List<String> expected) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: authenticatedSampleOverrides(ledger: state),
          child: MaterialApp(home: screen),
        ),
      );
      await tester.pumpAndSettle();
      final masked = tester
          .widgetList<Text>(find.byType(Text))
          .where((text) => text.data?.contains('•') ?? false)
          .toList();
      for (final part in expected) {
        expect(
          masked.any((text) => text.data!.contains(part)),
          isTrue,
          reason: '$part: ${masked.map((text) => text.data).toList()}',
        );
      }
      for (final text in masked) {
        expect(
          text.semanticsLabel,
          contains('Amount hidden'),
          reason: text.data,
        );
        expect(text.semanticsLabel, isNot(contains('•')), reason: text.data);
        final label = tester.getSemantics(find.byWidget(text)).label;
        expect(label, contains('Amount hidden'), reason: text.data);
        expect(label, isNot(contains('•')), reason: text.data);
      }
    }

    await check(const BudgetsScreen(), [' of ', 'left', 'rolled over']);
    await check(const GoalsScreen(), [' of ', 'to go', '/month']);
    await check(const GoalEditorScreen(goalId: 'goal'), ['Added ', '/month']);
    await check(
      Scaffold(
        body: SplitLinesSummary(
          lines: const [
            TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
            TransactionSplit(categoryId: 'cat-bills', amountMinor: 2000),
          ],
          totalMinor: 4000,
          currency: 'INR',
          onEdit: () {},
        ),
      ),
      ['not assigned yet'],
    );
    semantics.dispose();
  });
}
