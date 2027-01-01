import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/budgets/budgets_screen.dart';
import 'package:one_wallet_flutter/src/features/goals/goal_editor_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  setUpAll(ensureInterFontLoadedForTests);

  testWidgets('budget and goal counter labels fit on narrow phones', (
    tester,
  ) async {
    final now = DateTime.now();
    final state = sampleLedgerState().copyWith(
      budgets: [
        Budget(
          id: 'budget',
          limitMinor: 100000,
          currency: 'INR',
          createdAt: now,
        ),
      ],
      goals: [
        Goal(
          id: 'goal',
          name: 'Holiday',
          targetMinor: 100000,
          currency: 'INR',
          createdAt: now,
        ),
      ],
    );
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    void expectFullLabel(String label) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      expect(
        paragraph.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(paragraph.size.width + 0.5),
        reason: '$label must be fully visible on one line',
      );
    }

    for (final width in [320.0, 360.0, 390.0, 416.0, 420.0]) {
      for (final theme in [AppTheme.light(), AppTheme.amoled()]) {
        tester.view.physicalSize = Size(width, 1200);
        for (final screen in [
          const BudgetsScreen(),
          const GoalEditorScreen(goalId: 'goal'),
        ]) {
          await tester.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: authenticatedSampleOverrides(ledger: state),
              child: MaterialApp(theme: theme, home: screen),
            ),
          );
          await tester.pumpAndSettle();
          for (final label
              in screen is BudgetsScreen
                  ? ['On track', 'Near limit', 'Over']
                  : ['Saved', 'To go']) {
            expectFullLabel(label);
          }
        }
      }
    }
  });
}
