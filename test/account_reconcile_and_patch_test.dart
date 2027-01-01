import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/accounts/account_editor_screen.dart';
import 'package:one_wallet_flutter/src/features/accounts/reconcile_balance_dialog.dart';
import 'package:one_wallet_flutter/src/features/transactions/transaction_detail_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _FailingRepository extends StaticLedgerRepository {
  _FailingRepository(super.seed);

  bool failSaves = false;

  @override
  Future<void> save(LedgerState state) async {
    if (failSaves) throw const FileSystemExceptionLike();
    await super.save(state);
  }
}

class FileSystemExceptionLike implements Exception {
  const FileSystemExceptionLike();
}

Account _account(ProviderContainer container, String id) =>
    accountById(container.read(ledgerProvider), id)!;

LedgerState _withAccount(
  LedgerState base,
  String id,
  Account Function(Account) change,
) => base.copyWith(
  accounts: [
    for (final account in base.accounts)
      account.id == id ? change(account) : account,
  ],
);

Future<ProviderContainer> _container(LedgerState ledger) async {
  final container = ProviderContainer(
    overrides: authenticatedSampleOverrides(ledger: ledger),
  );
  await container.read(ledgerProvider.notifier).restoreLedgerState(ledger);
  return container;
}

void main() {
  setUp(() {
    LedgerProvidersConfig.disableAutoBackup = true;
    SharedPreferences.setMockInitialValues({});
  });

  group('upsertAccount patches an existing account', () {
    test('an editor save keeps fields it does not own', () async {
      final ledger = _withAccount(
        sampleLedgerState(),
        'acc-bank',
        (account) => account.copyWith(
          cardLast4: '4321',
          accountLast4: '9876',
          includeInReports: false,
          extraFields: const {
            'webOnlyNote': 'set in the web app',
            'webFlags': {'pinned': true},
          },
        ),
      );
      final container = await _container(ledger);
      addTearDown(container.dispose);

      // What the account editor sends: no group, last 4 or secure details.
      await container
          .read(ledgerProvider.notifier)
          .upsertAccount(
            id: 'acc-bank',
            name: 'HDFC Salary',
            type: 'bank',
            currency: 'INR',
            institution: 'HDFC Bank',
          );

      final saved = _account(container, 'acc-bank');
      expect(saved.name, 'HDFC Salary');
      expect(saved.groupName, 'Banking');
      expect(saved.cardLast4, '4321');
      expect(saved.accountLast4, '9876');
      expect(saved.includeInReports, isFalse);
      expect(saved.extraFields, {
        'webOnlyNote': 'set in the web app',
        'webFlags': {'pinned': true},
      });
    });

    test('a loan save keeps the last 4 digits; blank text clears', () async {
      final ledger = _withAccount(
        sampleLedgerState(),
        'acc-loan',
        (account) => account.copyWith(accountLast4: '5555'),
      );
      final container = await _container(ledger);
      addTearDown(container.dispose);
      final controller = container.read(ledgerProvider.notifier);

      await controller.upsertAccount(
        id: 'acc-loan',
        name: 'Home Loan',
        type: 'loan',
        currency: 'INR',
        institution: 'SBI',
        groupName: '',
        includeInTotals: false,
        showOnHome: false,
      );
      final saved = _account(container, 'acc-loan');
      expect(saved.accountLast4, '5555');
      expect(saved.groupName, isNull);
      expect(saved.loanDetails, isNotNull);
    });

    test('an empty secure map deletes the stored secure details', () async {
      final ledger = _withAccount(
        sampleLedgerState(),
        'acc-card',
        (account) => account.copyWith(
          encryptedDetails: const {
            'number': 'ciphertext',
            'lastStatementAmountMinor': '100',
          },
        ),
      );
      final container = await _container(ledger);
      addTearDown(container.dispose);
      final controller = container.read(ledgerProvider.notifier);

      await controller.upsertAccount(
        id: 'acc-card',
        name: 'Axis Credit Card',
        type: 'credit_card',
      );
      expect(_account(container, 'acc-card').encryptedDetails, isNotNull);

      await controller.upsertAccount(
        id: 'acc-card',
        name: 'Axis Credit Card',
        type: 'credit_card',
        encryptedDetails: const {},
      );
      expect(_account(container, 'acc-card').encryptedDetails, isNull);
    });
  });

  test('unknown account fields and reconcile dates survive the codec', () {
    final at = DateTime.utc(2026, 3, 14, 9, 30);
    final state = _withAccount(
      sampleLedgerState(),
      'acc-bank',
      (account) => account.copyWith(
        reconciledAt: {'INR': at},
        extraFields: const {'webOnlyNote': 'kept', 'webCount': 3},
      ),
    );
    final json = jsonDecode(encodeLedgerState(state)) as Map<String, dynamic>;
    final accountJson = (json['accounts'] as List).cast<Map>().firstWhere(
      (item) => item['id'] == 'acc-bank',
    );
    expect(accountJson['webOnlyNote'], 'kept');

    final restored = decodeLedgerState(encodeLedgerState(state));
    final account = accountById(restored, 'acc-bank')!;
    expect(account.extraFields, {'webOnlyNote': 'kept', 'webCount': 3});
    expect(account.reconciledAt.keys, ['INR']);
    expect(account.reconciledAt['INR']!.isAtSameMomentAs(at), isTrue);
    expect(account.lastReconciledAt!.isAtSameMomentAs(at), isTrue);
    expect(accountById(restored, 'acc-cash')!.extraFields, isEmpty);
  });

  group('reconcileAccountBalance', () {
    test('records the difference as an adjustment and keeps history', () async {
      final container = await _container(sampleLedgerState());
      addTearDown(container.dispose);
      final controller = container.read(ledgerProvider.notifier);
      final before = container.read(ledgerProvider);
      final bank = _account(container, 'acc-bank');
      final recorded = accountBalance(before, bank).amountMinor;
      final at = DateTime(2026, 5, 2, 18);

      final adjustment = await controller.reconcileAccountBalance(
        accountId: 'acc-bank',
        actual: Money(amountMinor: recorded - 12345, currency: 'INR'),
        at: at,
      );

      final after = container.read(ledgerProvider);
      expect(adjustment, isNotNull);
      expect(adjustment!.type, 'adjustment');
      expect(
        adjustment.amount,
        const Money(amountMinor: -12345, currency: 'INR'),
      );
      expect(adjustment.occurredAt, at);
      expect(adjustment.isExcludedFromReports, isTrue);
      expect(after.transactions.length, before.transactions.length + 1);
      final afterIds = {for (final tx in after.transactions) tx.id};
      expect(afterIds, containsAll(before.transactions.map((tx) => tx.id)));
      final saved = _account(container, 'acc-bank');
      expect(saved.openingBalance, bank.openingBalance);
      expect(accountBalance(after, saved).amountMinor, recorded - 12345);
      expect(saved.reconciledAt, {'INR': at});
    });

    test('a matching balance only marks the account reconciled', () async {
      final container = await _container(sampleLedgerState());
      addTearDown(container.dispose);
      final state = container.read(ledgerProvider);
      final card = _account(container, 'acc-card');

      final adjustment = await container
          .read(ledgerProvider.notifier)
          .reconcileAccountBalance(
            accountId: 'acc-card',
            actual: accountBalance(state, card),
          );

      expect(adjustment, isNull);
      expect(
        container.read(ledgerProvider).transactions.map((tx) => tx.id),
        state.transactions.map((tx) => tx.id),
      );
      expect(_account(container, 'acc-card').lastReconciledAt, isNotNull);
    });

    test(
      'a cash account is reconciled one currency pocket at a time',
      () async {
        final ledger = _withAccount(
          sampleLedgerState(),
          'acc-cash',
          (account) => account.copyWith(
            openingBalances: const [
              Money(amountMinor: 185000, currency: 'INR'),
              Money(amountMinor: 5000, currency: 'EUR'),
            ],
          ),
        );
        final container = await _container(ledger);
        addTearDown(container.dispose);
        final cash = _account(container, 'acc-cash');
        Map<String, int> pockets() => {
          for (final pocket in cashCurrencyBalancesForAccount(
            container.read(ledgerProvider),
            _account(container, 'acc-cash'),
          ))
            pocket.currency: pocket.amountMinor,
        };
        final inrBefore = pockets()['INR'];

        await container
            .read(ledgerProvider.notifier)
            .reconcileAccountBalance(
              accountId: 'acc-cash',
              actual: const Money(amountMinor: 7250, currency: 'EUR'),
            );

        expect(pockets()['EUR'], 7250);
        expect(pockets()['INR'], inrBefore);
        final saved = _account(container, 'acc-cash');
        expect(saved.openingBalances, cash.openingBalances);
        expect(saved.reconciledAt.keys, ['EUR']);
      },
    );

    test('a non-cash account only takes its own currency', () async {
      final container = await _container(sampleLedgerState());
      addTearDown(container.dispose);
      await expectLater(
        container
            .read(ledgerProvider.notifier)
            .reconcileAccountBalance(
              accountId: 'acc-bank',
              actual: const Money(amountMinor: 100, currency: 'USD'),
            ),
        throwsStateError,
      );
    });
  });

  group('account page', () {
    Future<ProviderContainer> pumpEditor(
      WidgetTester tester,
      LedgerRepository repository,
      LedgerState ledger,
    ) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(repository: repository),
      );
      addTearDown(container.dispose);
      await container.read(ledgerProvider.notifier).restoreLedgerState(ledger);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AccountEditorScreen(accountId: 'acc-bank'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('a failed save says so and keeps the form', (tester) async {
      final ledger = sampleLedgerState();
      final repository = _FailingRepository(ledger);
      final container = await pumpEditor(tester, repository, ledger);

      final name = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.controller?.text == 'HDFC Main',
      );
      await tester.enterText(name, 'HDFC Renamed');
      repository.failSaves = true;
      await tester.tap(find.byType(HeaderSaveAction));
      await tester.pumpAndSettle();

      expect(find.text('Account not saved'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountEditorScreen), findsOneWidget);
      expect(find.text('HDFC Renamed'), findsOneWidget);
      expect(container.read(ledgerProvider).accounts, isNotEmpty);
    });

    testWidgets('Set current balance adds an adjustment and shows the date', (
      tester,
    ) async {
      final ledger = sampleLedgerState();
      final container = await pumpEditor(
        tester,
        StaticLedgerRepository(ledger),
        ledger,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('last-reconciled')),
          matching: find.text('Never'),
        ),
        findsOneWidget,
      );
      final recorded = accountBalance(
        container.read(ledgerProvider),
        _account(container, 'acc-bank'),
      ).amountMinor;

      await tester.ensureVisible(
        find.byKey(const ValueKey('set-current-balance')),
      );
      await tester.tap(find.byKey(const ValueKey('set-current-balance')));
      await tester.pumpAndSettle();
      final actualMinor = recorded + 50000;
      await tester.enterText(
        find.byKey(const ValueKey('reconcile-amount')),
        '${actualMinor ~/ 100}.${(actualMinor % 100).toString().padLeft(2, '0')}',
      );
      await tester.pump();
      expect(find.textContaining('Adds an adjustment of +'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-reconcile')));
      await tester.pumpAndSettle();

      final state = container.read(ledgerProvider);
      final bank = _account(container, 'acc-bank');
      expect(accountBalance(state, bank).amountMinor, actualMinor);
      expect(
        state.transactions.where((tx) => tx.type == 'adjustment').single.amount,
        const Money(amountMinor: 50000, currency: 'INR'),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('last-reconciled')),
          matching: find.text('Never'),
        ),
        findsNothing,
      );
    });
  });

  testWidgets('a cash pocket is reconciled in the currency picked', (
    tester,
  ) async {
    final ledger = _withAccount(
      sampleLedgerState(),
      'acc-cash',
      (account) => account.copyWith(
        openingBalances: const [
          Money(amountMinor: 185000, currency: 'INR'),
          Money(amountMinor: 5000, currency: 'EUR'),
        ],
      ),
    );
    final container = await _container(ledger);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Material(
            child: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showReconcileBalanceDialog(
                    context,
                    ref,
                    _account(container, 'acc-cash'),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reconcile-currency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EUR').last);
    await tester.pumpAndSettle();
    expect(find.text('Actual balance (EUR)'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('reconcile-amount')),
      '40',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('confirm-reconcile')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final adjustment = container
        .read(ledgerProvider)
        .transactions
        .where((tx) => tx.type == 'adjustment')
        .single;
    expect(adjustment.amount, const Money(amountMinor: -1000, currency: 'EUR'));
    expect(_account(container, 'acc-cash').reconciledAt.keys, ['EUR']);
  });

  testWidgets('an adjustment is explained and cannot be opened as an '
      'expense in the record editor', (tester) async {
    final base = sampleLedgerState();
    final ledger = base.copyWith(
      transactions: [
        ...base.transactions,
        TransactionRecord(
          id: 'tx-adjust',
          type: 'adjustment',
          status: 'cleared',
          source: 'manual',
          accountId: 'acc-bank',
          amount: const Money(amountMinor: -2500, currency: 'INR'),
          baseAmount: const Money(amountMinor: -2500, currency: 'INR'),
          name: 'Balance reconciliation',
          isExcludedFromReports: true,
          occurredAt: DateTime(2026, 5, 2),
        ),
      ],
    );
    final container = await _container(ledger);
    addTearDown(container.dispose);
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: TransactionDetailScreen(transactionId: 'tx-adjust'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Balance adjustment'), findsOneWidget);
    expect(find.byKey(const ValueKey('adjustment-explainer')), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });
}
