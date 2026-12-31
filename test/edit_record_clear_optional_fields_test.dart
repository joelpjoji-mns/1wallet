import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_screen.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  testWidgets(
    'clearing Place and Payment method on an existing record removes them',
    (tester) async {
      LedgerProvidersConfig.disableAutoBackup = true;
      addTearDown(() => LedgerProvidersConfig.disableAutoBackup = false);
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final base = sampleLedgerState();
      final sample = base.transactions.firstWhere((t) => t.type == 'expense');
      final tx = sample.copyWith(
        id: 'tx-edit-clear',
        locationLabel: 'Old cafe',
        paymentMethod: 'Visa',
      );
      final ledger = base.copyWith(
        transactions: [tx, ...base.transactions.where((t) => t != sample)],
        preferences: base.preferences.copyWith(locale: 'en_US'),
      );
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(ledger);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(
              body: AddRecordScreen(
                transactionId: 'tx-edit-clear',
                initialTab: 1,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder fieldWithText(String text) => find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == text,
      );
      final place = fieldWithText('Old cafe');
      final payment = fieldWithText('Visa');
      expect(place, findsOneWidget);
      expect(payment, findsOneWidget);
      await tester.ensureVisible(place);
      await tester.enterText(place, '');
      await tester.ensureVisible(payment);
      await tester.enterText(payment, '  ');
      await tester.pumpAndSettle();

      await tester.tap(find.byType(HeaderSaveAction));
      await tester.pumpAndSettle();

      final saved = container
          .read(ledgerProvider)
          .transactions
          .singleWhere((t) => t.id == 'tx-edit-clear');
      expect(saved.locationLabel, isNull);
      expect(saved.paymentMethod, isNull);
      expect(saved.amount, tx.amount);
    },
  );
}
