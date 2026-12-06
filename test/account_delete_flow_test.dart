import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/accounts/account_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/accounts/deleted_accounts_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/transactions_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

void main() {
  setUp(() {
    LedgerProvidersConfig.disableAutoBackup = true;
    SharedPreferences.setMockInitialValues({});
  });

  group('Account Deletion Behavior', () {
    testWidgets('Deleted accounts screen restores a deleted account', (
      tester,
    ) async {
      final sample = sampleLedgerState();
      final base = sample.copyWith(
        accounts: [
          for (final a in sample.accounts)
            a.id == 'acc-bank'
                ? a.copyWith(isDeleted: true, isArchived: true)
                : a,
        ],
      );
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(base);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: DeletedAccountsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.byKey(const ValueKey('deleted-account-acc-bank'));
      expect(tile, findsOneWidget);
      await tester.tap(
        find.descendant(of: tile, matching: find.text('Restore')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Restore').last);
      await tester.pumpAndSettle();

      final restored = accountById(container.read(ledgerProvider), 'acc-bank')!;
      expect(restored.isDeleted, isFalse);
      expect(restored.isArchived, isFalse);
      expect(tile, findsNothing);
      expect(find.text('No deleted accounts'), findsOneWidget);
    });

    testWidgets('Deleted accounts screen deletes an account permanently', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sample = sampleLedgerState();
      final base = sample.copyWith(
        accounts: [
          for (final a in sample.accounts)
            a.id == 'acc-bank'
                ? a.copyWith(isDeleted: true, isArchived: true)
                : a,
        ],
      );
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(base);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: DeletedAccountsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('purge-account-acc-bank')));
      await tester.pumpAndSettle();
      expect(find.textContaining('cannot be undone'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-purge-account')));
      await tester.pumpAndSettle();

      final state = container.read(ledgerProvider);
      expect(accountById(state, 'acc-bank'), isNull);
      expect(
        state.transactions.where(
          (t) => t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
        ),
        isEmpty,
      );
      expect(find.text('No deleted accounts'), findsOneWidget);
    });
    testWidgets('tapping a deleted account opens its History', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sample = sampleLedgerState();
      final base = sample.copyWith(
        accounts: [
          for (final a in sample.accounts)
            a.id == 'acc-bank'
                ? a.copyWith(isDeleted: true, isArchived: true)
                : a,
        ],
      );
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(base);
      container.read(transactionsDateFilterProvider.notifier).state = 'month';
      container.read(transactionsTypeFilterProvider.notifier).state = 'income';
      final router = GoRouter(
        initialLocation: '/deleted',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) =>
                Text('tab ${state.uri.queryParameters['tab'] ?? ''}'),
          ),
          GoRoute(
            path: '/deleted',
            builder: (context, state) => const DeletedAccountsScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final bankName = accountById(base, 'acc-bank')!.name;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('deleted-account-acc-bank')),
          matching: find.text(bankName),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('tab 1'), findsOneWidget);
      expect(container.read(homeSelectedAccountProvider), 'acc-bank');
      expect(container.read(transactionsDateFilterProvider), 'all');
      expect(container.read(transactionsTypeFilterProvider), 'all');
    });
    testWidgets(
      'hide checkbox keeps the account off All accounts and danger actions share a row',
      (tester) async {
        final base = sampleLedgerState();
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
        );
        addTearDown(container.dispose);
        await container.read(ledgerProvider.notifier).restoreLedgerState(base);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AccountEditorScreen(accountId: 'acc-bank'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final close = find.widgetWithText(OutlinedButton, 'Archive account');
        final delete = find.widgetWithText(OutlinedButton, 'Delete account');
        await tester.ensureVisible(delete);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(close).dy,
          closeTo(tester.getTopLeft(delete).dy, 0.5),
        );
        expect(
          tester.getTopLeft(close).dx,
          lessThan(tester.getTopLeft(delete).dx),
        );

        final hide = find.text('Hide from All accounts');
        await tester.ensureVisible(hide);
        await tester.pumpAndSettle();
        await tester.tap(hide);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AppSwitchListTile>(
                find.ancestor(
                  of: hide,
                  matching: find.byType(AppSwitchListTile),
                ),
              )
              .value,
          isTrue,
        );

        await tester.tap(find.byType(HeaderSaveAction));
        await tester.pumpAndSettle();

        final saved = container
            .read(ledgerProvider)
            .accounts
            .firstWhere((a) => a.id == 'acc-bank');
        expect(saved.showOnHome, isFalse);
      },
    );

    testWidgets('danger actions use short one-line labels on narrow phones', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final base = sampleLedgerState();
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(base);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AccountEditorScreen(accountId: 'acc-bank'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final close = find.widgetWithText(OutlinedButton, 'Archive');
      final delete = find.widgetWithText(OutlinedButton, 'Delete');
      await tester.ensureVisible(delete);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(close).dy,
        closeTo(tester.getTopLeft(delete).dy, 0.5),
      );
      expect(
        find.descendant(
          of: delete,
          matching: find.bySemanticsLabel('Delete account'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Delete account dialog offers checkboxes for transactions and planned payments and keeps transactions when unchecked',
      (tester) async {
        final base = sampleLedgerState();
        final plan = TransactionRecord(
          id: 'plan-test-1',
          type: 'expense',
          status: 'scheduled',
          source: 'recurring',
          accountId: 'acc-bank',
          amount: const Money(amountMinor: 50000, currency: 'INR'),
          baseAmount: const Money(amountMinor: 50000, currency: 'INR'),
          occurredAt: DateTime.now().add(const Duration(days: 3)),
        );
        final stateWithPlan = base.copyWith(
          transactions: [...base.transactions, plan],
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: stateWithPlan,
            prefs: prefs,
          ),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(stateWithPlan);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AccountEditorScreen(accountId: 'acc-bank'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final deleteBtn = find.widgetWithText(OutlinedButton, 'Delete account');
        await tester.ensureVisible(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('Delete transactions'), findsOneWidget);
        expect(find.text('Delete planned payments'), findsOneWidget);

        // Uncheck "Delete transactions" so past transactions are preserved.
        await tester.tap(find.textContaining('Delete transactions'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('confirm-delete-forever-account')),
        );
        await tester.pumpAndSettle();

        final finalLedger = container.read(ledgerProvider);
        expect(accountById(finalLedger, 'acc-bank'), isNull);
        expect(
          finalLedger.transactions.where(
            (t) =>
                t.accountId == 'acc-bank' &&
                t.status != 'scheduled' &&
                t.status != 'paused',
          ),
          isNotEmpty,
        );
        expect(
          finalLedger.transactions.any((t) => t.id == 'plan-test-1'),
          isFalse,
        );
      },
    );

    test(
      'archived accounts are excluded from totalBalance and netWorth while keeping history in reports',
      () {
        final base = sampleLedgerState();
        final withArchivedLoan = base.copyWith(
          accounts: [
            ...base.accounts,
            const Account(
              id: 'acc-arch-loan',
              name: 'Archived Overpaid Loan',
              type: 'loan',
              currency: 'INR',
              openingBalance: Money(amountMinor: 415548, currency: 'INR'),
              isArchived: true,
              includeInTotals: true,
              includeInReports: true,
              includeInNetWorth: true,
            ),
          ],
        );
        expect(
          totalBalance(withArchivedLoan).amountMinor,
          totalBalance(base).amountMinor,
        );
        expect(
          netWorth(withArchivedLoan).total.amountMinor,
          netWorth(base).total.amountMinor,
        );
        expect(
          accountById(withArchivedLoan, 'acc-arch-loan')!.countsInReports,
          isTrue,
        );
      },
    );
  });

  group('Deleted accounts stay deleted', () {
    test('saving a deleted account does not resurrect it', () async {
      final base = sampleLedgerState();
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      final controller = container.read(ledgerProvider.notifier);
      await controller.restoreLedgerState(base);

      await controller.deleteAccount('acc-bank');
      final deleted = container
          .read(ledgerProvider)
          .accounts
          .firstWhere((a) => a.id == 'acc-bank');
      expect(deleted.isDeleted, isTrue);

      await controller.upsertAccount(
        id: deleted.id,
        name: 'Renamed',
        type: deleted.type,
        currency: deleted.currency,
        isArchived: deleted.isArchived,
      );
      final after = container
          .read(ledgerProvider)
          .accounts
          .firstWhere((a) => a.id == 'acc-bank');
      expect(after.isDeleted, isTrue);
    });

    test('plans tied to deleted accounts are not listed as planned', () async {
      final base = sampleLedgerState();
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
      );
      addTearDown(container.dispose);
      final controller = container.read(ledgerProvider.notifier);
      await controller.restoreLedgerState(base);
      final linkedBefore = scheduledTransactions(container.read(ledgerProvider))
          .where(
            (t) =>
                t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
          );
      expect(linkedBefore, isNotEmpty, reason: 'fixture needs bank plans');

      await controller.deleteAccount('acc-bank');
      final state = container.read(ledgerProvider);
      expect(
        scheduledTransactions(state).where(
          (t) => t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
        ),
        isEmpty,
      );
      expect(visiblePlansLinkedToAccount(state, 'acc-bank'), isEmpty);
    });

    testWidgets(
      'AccountEditorScreen does not show delete button in header and keeps bottom delete button',
      (tester) async {
        final base = sampleLedgerState();
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
        );
        addTearDown(container.dispose);
        await container.read(ledgerProvider.notifier).restoreLedgerState(base);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AccountEditorScreen(accountId: 'acc-bank'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.bySemanticsLabel('Archive or delete account'),
          findsNothing,
        );
        expect(find.text('Delete account'), findsOneWidget);
      },
    );
  });

  group('Hard delete (Delete forever) removes the account and its records', () {
    test(
      'deleteAccountPermanently removes the account, its transactions and its planned-payment templates',
      () async {
        final now = DateTime.now();
        final base = sampleLedgerState().copyWith(
          preferences: const LedgerPreferences().copyWith(
            futureGenerationRules: [
              FutureGenerationRule(
                id: 'rule-bank',
                name: 'Bank plan',
                enabled: true,
                type: 'expense',
                accountId: 'acc-bank',
                amountMinor: 10000,
                currency: 'INR',
                frequency: 'monthly',
                interval: 1,
                startsOn: now,
                createdAt: now,
                updatedAt: now,
              ),
            ],
          ),
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
        );
        addTearDown(container.dispose);
        final controller = container.read(ledgerProvider.notifier);
        await controller.restoreLedgerState(base);

        final removed = await controller.deleteAccountPermanently('acc-bank');
        expect(removed, greaterThan(0));

        final state = container.read(ledgerProvider);
        expect(accountById(state, 'acc-bank'), isNull);
        expect(
          state.transactions.where(
            (t) =>
                t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
          ),
          isEmpty,
        );
        expect(state.preferences.futureGenerationRules, isEmpty);
        // Soft delete alone would have kept the account and its history.
        expect(
          totalBalance(state).amountMinor,
          isNot(totalBalance(base).amountMinor),
        );
      },
    );

    test(
      'purgeAccount removes planned-payment templates for the purged account',
      () async {
        final now = DateTime.now();
        final base = sampleLedgerState().copyWith(
          preferences: const LedgerPreferences().copyWith(
            futureGenerationRules: [
              FutureGenerationRule(
                id: 'rule-bank',
                name: 'Bank plan',
                enabled: true,
                type: 'expense',
                accountId: 'acc-bank',
                amountMinor: 10000,
                currency: 'INR',
                frequency: 'monthly',
                interval: 1,
                startsOn: now,
                createdAt: now,
                updatedAt: now,
              ),
            ],
          ),
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
        );
        addTearDown(container.dispose);
        final controller = container.read(ledgerProvider.notifier);
        await controller.restoreLedgerState(base);

        await controller.deleteAccount('acc-bank');
        expect(
          accountById(container.read(ledgerProvider), 'acc-bank')!.isDeleted,
          isTrue,
        );
        await controller.purgeAccount('acc-bank');

        final state = container.read(ledgerProvider);
        expect(accountById(state, 'acc-bank'), isNull);
        expect(
          state.transactions.where(
            (t) =>
                t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
          ),
          isEmpty,
        );
        expect(state.preferences.futureGenerationRules, isEmpty);
      },
    );

    testWidgets(
      'AccountEditorScreen Delete removes the account and its transactions by default',
      (tester) async {
        final base = sampleLedgerState();
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: base, prefs: prefs),
        );
        addTearDown(container.dispose);
        await container.read(ledgerProvider.notifier).restoreLedgerState(base);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: AccountEditorScreen(accountId: 'acc-bank'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final deleteBtn = find.widgetWithText(OutlinedButton, 'Delete account');
        await tester.ensureVisible(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('Delete transactions'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('confirm-delete-forever-account')),
        );
        await tester.pumpAndSettle();

        final state = container.read(ledgerProvider);
        expect(accountById(state, 'acc-bank'), isNull);
        expect(
          state.transactions.where(
            (t) =>
                t.accountId == 'acc-bank' || t.counterAccountId == 'acc-bank',
          ),
          isEmpty,
        );
      },
    );

    test(
      'zeroOutAccountOpeningBalance zeroes opening balance and adds balancing Uncategorized tx 1 day before earliest tx',
      () async {
        final base = sampleLedgerState();
        final earliestDate = DateTime(2023, 12, 30, 10, 0);
        final seeded = base.copyWith(
          accounts: [
            const Account(
              id: 'acc-bank',
              name: 'HDFC Main',
              type: 'bank',
              currency: 'INR',
              openingBalance: Money(amountMinor: 50000, currency: 'INR'),
            ),
          ],
          transactions: [
            TransactionRecord(
              id: 'tx-first',
              type: 'expense',
              status: 'cleared',
              source: 'manual',
              accountId: 'acc-bank',
              amount: const Money(amountMinor: 12000, currency: 'INR'),
              baseAmount: const Money(amountMinor: 12000, currency: 'INR'),
              occurredAt: earliestDate,
            ),
          ],
        );

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: seeded, prefs: prefs),
        );
        addTearDown(container.dispose);

        await container
            .read(ledgerProvider.notifier)
            .restoreLedgerState(seeded);
        final beforeBalance = accountBalanceMap(
          container.read(ledgerProvider),
        )['acc-bank']!.amountMinor;
        expect(beforeBalance, 38000);

        final changed = await container
            .read(ledgerProvider.notifier)
            .zeroOutAccountOpeningBalance('acc-bank');
        expect(changed, isTrue);

        final afterState = container.read(ledgerProvider);
        final updatedAcc = accountById(afterState, 'acc-bank')!;
        expect(updatedAcc.openingBalance.amountMinor, 0);
        expect(
          accountBalanceMap(afterState)['acc-bank']!.amountMinor,
          beforeBalance,
        );

        final balancingTx = afterState.transactions.firstWhere(
          (t) => t.id != 'tx-first',
        );
        expect(balancingTx.type, 'income');
        expect(balancingTx.amount.amountMinor, 50000);
        expect(balancingTx.categoryId, 'cat-uncategorized');
        expect(
          balancingTx.occurredAt,
          earliestDate.subtract(const Duration(days: 1)),
        );
      },
    );
  });
}
