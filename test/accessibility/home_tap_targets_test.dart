import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/features/home/home_widget_card.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/user_identity_widgets.dart';

/// A11Y-2: the home profile avatar (41dp) and the Balance card's
/// "View records" tile (32dp) were below the 48dp tap target.
void main() {
  Future<void> pumpRow(WidgetTester tester, List<Widget> children) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            // UnconstrainedBox mirrors the home header, which lets the avatar
            // pick its own size.
            child: UnconstrainedBox(
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('profile avatar button has a 48dp tap target and keeps its '
      '41dp circle', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpRow(tester, [
        AuthUserActionButton(
          user: AuthUser.local(displayName: 'Joel'),
          tooltip: 'Open profile and settings',
          onPressed: () {},
        ),
      ]);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      final circle = tester.getSize(
        find
            .descendant(
              of: find.byType(AuthUserActionButton),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(circle, const Size(41, 41));
    } finally {
      handle.dispose();
    }
  });

  testWidgets('home card icon tiles keep a 48dp tap target at every size', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpRow(tester, [
        HomeWidgetReorderableIcon(
          icon: Icons.account_balance_wallet_outlined,
          iconColor: Colors.teal,
          size: 32,
          iconSize: 18,
          onTap: () {},
          tooltip: 'View records',
        ),
        const SizedBox(width: 16),
        HomeWidgetReorderableIcon(
          icon: Icons.pie_chart_outline_rounded,
          iconColor: Colors.indigo,
          onTap: () {},
          tooltip: 'Spending',
        ),
        const SizedBox(width: 16),
        HomeWidgetCardReorderScope(
          reorderMode: false,
          index: 0,
          label: 'Balance',
          onEnterReorderMode: () {},
          canMoveUp: false,
          canMoveDown: true,
          onMoveUp: () {},
          onMoveDown: () {},
          child: HomeWidgetReorderableIcon(
            icon: Icons.account_balance_wallet_outlined,
            iconColor: Colors.teal,
            size: 32,
            iconSize: 18,
            onTap: () {},
            tooltip: 'View records',
          ),
        ),
      ]);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      // The visible tile itself is unchanged.
      final tile = find.descendant(
        of: find.byTooltip('View records'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Container && widget.decoration != null,
        ),
      );
      expect(tester.getSize(tile), const Size(32, 32));
    } finally {
      handle.dispose();
    }
  });
}
