import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import '../fixtures/sample_ledger.dart';
import '../test_harness.dart';

/// A11Y-7: expandable Top categories rows expose their expanded state and
/// keep a 48dp tap target.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_IN');
  });

  testWidgets('top category rows expose expanded state and 48dp targets', (
    tester,
  ) async {
    final base = sampleLedgerState();
    final expenses =
        base.transactions
            .where(
              (tx) =>
                  tx.type == 'expense' &&
                  tx.categoryId != null &&
                  isPostedRecord(tx) &&
                  !tx.isExcludedFromReports &&
                  tx.occurredAt.isBefore(DateTime.now()),
            )
            .toList()
          ..sort(
            (a, b) => b.amount.amountMinor.abs().compareTo(
              a.amount.amountMinor.abs(),
            ),
          );
    final parentTx = expenses.first;
    final parent = base.categories.firstWhere(
      (c) => c.id == parentTx.categoryId,
    );
    // Home rows group by root category; deeper levels roll into its child.
    final byId = {for (final c in base.categories) c.id: c};
    var root = parent;
    var subName = 'A11y sub';
    while (byId[root.parentId] != null) {
      subName = root.name;
      root = byId[root.parentId]!;
    }
    final state = base.copyWith(
      preferences: base.preferences.copyWith(
        homeWidgetFilters: {'topCategories': 'All time'},
      ),
      categories: [
        ...base.categories,
        Category(
          id: 'cat-a11y-sub',
          name: 'A11y sub',
          kind: parent.kind,
          parentId: parent.id,
        ),
      ],
      transactions: [
        ...base.transactions,
        parentTx.copyWith(id: 'tx-a11y-sub', categoryId: 'cat-a11y-sub'),
      ],
    );
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();

    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: state),
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TopCategoriesHomeWidget(
                state: state,
                onTabSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final expandable = find.ancestor(
      of: find.text(root.name),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.expanded != null,
      ),
    );
    expect(expandable, findsWidgets);
    final node = tester.getSemantics(expandable.first);
    expect(node, isSemantics(hasExpandedState: true, isExpanded: false));
    expect(node.rect.height, greaterThanOrEqualTo(48));

    await tester.tap(expandable.first);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(expandable.first),
      isSemantics(hasExpandedState: true, isExpanded: true),
    );

    for (final row in [find.text('All ${root.name}'), find.text(subName)]) {
      final inkWell = find.ancestor(of: row, matching: find.byType(InkWell));
      expect(inkWell, findsWidgets, reason: '$row');
      expect(tester.getSize(inkWell.first).height, greaterThanOrEqualTo(48));
    }
    handle.dispose();
  });
}
