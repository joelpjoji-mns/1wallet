import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/features/transactions/transaction_detail_screen.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import '../fixtures/sample_ledger.dart';
import '../test_harness.dart';

/// A11Y-5: the amount, date, time and notes tap-to-edit areas must be
/// announced as buttons with an "Edit …" hint and offer a 48dp target.
void main() {
  testWidgets('transaction detail edit areas are 48dp buttons with hints', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();

    final base = sampleLedgerState();
    final transaction = base.transactions.first.copyWith(
      id: 'tx-a11y-detail',
      notes: 'Hi',
    );
    final ledger = base.copyWith(transactions: [transaction]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(ledger: ledger),
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: TransactionDetailScreen(transactionId: 'tx-a11y-detail'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final hint in [
      'Edit amount',
      'Edit date',
      'Edit time',
      'Edit notes',
    ]) {
      final target = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.hint == hint,
      );
      expect(target, findsOneWidget, reason: hint);
      final node = tester.getSemantics(target);
      expect(
        node,
        isSemantics(isButton: true, hint: hint, hasTapAction: true),
        reason: hint,
      );
      expect(node.rect.height, greaterThanOrEqualTo(48), reason: hint);
    }
    handle.dispose();
  });
}
