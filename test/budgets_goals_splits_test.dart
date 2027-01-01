import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/ledger/budget_selectors.dart';
import 'package:one_wallet_flutter/src/ledger/goal_selectors.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/ledger/split_selectors.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _GoalRepository extends StaticLedgerRepository {
  _GoalRepository(super.seed);
  final saved = <LedgerState>[];
  bool refuse = false;

  @override
  Future<void> save(LedgerState state) async {
    if (refuse) throw StateError('Synthetic storage failure');
    saved.add(state);
    await super.save(state);
  }
}

Money _inr(int minor) => Money(amountMinor: minor, currency: 'INR');

TransactionRecord _expense(
  String id,
  int minor,
  DateTime when, {
  String category = 'cat-grocery',
  Money? baseAmount,
  Money? amount,
  List<TransactionSplit> splits = const [],
}) => TransactionRecord(
  id: id,
  type: 'expense',
  status: 'cleared',
  source: 'manual',
  accountId: 'acc-bank',
  amount: amount ?? _inr(minor),
  baseAmount: baseAmount ?? _inr(minor),
  categoryId: category,
  occurredAt: when,
  splits: splits,
);

LedgerState _ledger(List<TransactionRecord> transactions) {
  final sample = sampleLedgerState();
  return sample.copyWith(
    transactions: transactions,
    preferences: sample.preferences.copyWith(baseCurrency: 'INR'),
  );
}

Budget _budget({
  String id = 'b1',
  String? category = 'cat-food',
  int limit = 10000,
  bool rollover = false,
  DateTime? created,
}) => Budget(
  id: id,
  categoryId: category,
  limitMinor: limit,
  currency: 'INR',
  rollover: rollover,
  createdAt: created ?? DateTime(2026, 1, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('codec', () {
    test('budgets, goals and splits round trip', () {
      final state =
          _ledger([
            _expense(
              'tx-split',
              3000,
              DateTime(2026, 2, 3),
              splits: const [
                TransactionSplit(
                  categoryId: 'cat-grocery',
                  amountMinor: 2000,
                  note: 'food',
                ),
                TransactionSplit(categoryId: 'cat-clothing', amountMinor: 1000),
              ],
            ),
          ]).copyWith(
            budgets: [
              _budget(rollover: true),
              _budget(id: 'b2', category: null),
            ],
            goals: [
              Goal(
                id: 'g1',
                name: 'Trip',
                targetMinor: 50000,
                currency: 'INR',
                targetDate: DateTime(2026, 12, 31),
                contributions: [
                  GoalContribution(
                    id: 'c1',
                    amountMinor: 5000,
                    date: DateTime(2026, 1, 5),
                    note: 'Bonus',
                  ),
                ],
                createdAt: DateTime(2026, 1, 1),
              ),
            ],
          );
      final decoded = decodeLedgerState(encodeLedgerState(state));
      expect(
        decoded.budgets.map(budgetToJson),
        state.budgets.map(budgetToJson),
      );
      expect(decoded.goals.map(goalToJson), state.goals.map(goalToJson));
      expect(
        decoded.transactions.single.splits,
        state.transactions.single.splits,
      );
    });

    test('wallets saved before budgets and goals still decode', () {
      final json =
          jsonDecode(encodeLedgerState(sampleLedgerState()))
                as Map<String, dynamic>
            ..remove('budgets')
            ..remove('goals');
      for (final tx in json['transactions'] as List) {
        (tx as Map).remove('splits');
      }
      final decoded = decodeLedgerState(jsonEncode(json));
      expect(decoded.budgets, isEmpty);
      expect(decoded.goals, isEmpty);
      expect(decoded.transactions.every((t) => t.splits.isEmpty), isTrue);
    });
  });

  test('merge keeps budgets and goals from both sides by id', () {
    final base = sampleLedgerState();
    final cloud = base.copyWith(budgets: [_budget(id: 'cloud')]);
    final local = base.copyWith(
      budgets: [_budget(id: 'local')],
      goals: [
        Goal(
          id: 'g',
          name: 'Laptop',
          targetMinor: 1000,
          currency: 'INR',
          createdAt: DateTime(2026),
        ),
      ],
    );
    final merged = mergeLedgerStates(cloud: cloud, local: local);
    expect(merged.budgets.map((b) => b.id).toSet(), {'cloud', 'local'});
    expect(merged.goals.single.id, 'g');
  });

  group('splits', () {
    test(
      'merging rejects split records without modifying either record',
      () async {
        final state = _ledger([
          _expense(
            'split',
            3000,
            DateTime(2026),
            splits: const [
              TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
              TransactionSplit(categoryId: 'cat-bills', amountMinor: 2000),
            ],
          ),
          _expense('other', 1000, DateTime(2026)),
        ]);
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(ledger: state),
        );
        addTearDown(container.dispose);
        container.read(ledgerProvider);
        for (var i = 0; i < 5; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        await expectLater(
          container
              .read(ledgerProvider.notifier)
              .mergeTransactions(transactionIds: {'split', 'other'}),
          throwsArgumentError,
        );
        expect(container.read(ledgerProvider).transactions, hasLength(2));
        expect(
          container.read(ledgerProvider).transactions.first.splits,
          hasLength(2),
        );
      },
    );

    test('transaction and splits save together or not at all', () async {
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(ledger: _ledger([])),
      );
      addTearDown(container.dispose);
      container.read(ledgerProvider);
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final controller = container.read(ledgerProvider.notifier);
      final before = container.read(ledgerProvider);
      final account = accountById(before, 'acc-bank')!;
      final balance = accountBalance(before, account).amountMinor;
      await expectLater(
        controller.upsertTransaction(
          type: 'expense',
          accountId: account.id,
          amountMinor: 3000,
          splits: const [
            TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
            TransactionSplit(categoryId: 'cat-bills', amountMinor: 1999),
          ],
        ),
        throwsArgumentError,
      );
      expect(container.read(ledgerProvider).transactions, isEmpty);
      await controller.upsertTransaction(
        type: 'expense',
        accountId: account.id,
        amountMinor: 3000,
        splits: const [
          TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
          TransactionSplit(categoryId: 'cat-bills', amountMinor: 2000),
        ],
      );
      final after = container.read(ledgerProvider);
      expect(after.transactions.single.splits, hasLength(2));
      expect(accountBalance(after, account).amountMinor, balance - 3000);
    });

    test('lines must add up exactly to the record amount', () {
      const lines = [
        TransactionSplit(categoryId: 'a', amountMinor: 700),
        TransactionSplit(categoryId: 'b', amountMinor: 300),
      ];
      expect(splitLinesError(lines, 1000), isNull);
      expect(splitRemainderMinor(lines, 1001), 1);
      expect(splitLinesError(lines, 1001), isNotNull);
      expect(
        splitLinesError(const [
          TransactionSplit(categoryId: 'a', amountMinor: 1000),
          TransactionSplit(categoryId: 'b', amountMinor: 0),
        ], 1000),
        isNotNull,
      );
    });

    test('allocation shares stored base amounts exactly', () {
      expect(allocateMinorUnits(100, [1, 1, 1]), [34, 33, 33]);
      final record = _expense(
        'fx',
        1000,
        DateTime(2026, 2, 1),
        amount: const Money(amountMinor: 1000, currency: 'USD'),
        baseAmount: _inr(83333),
        splits: const [
          TransactionSplit(categoryId: 'cat-grocery', amountMinor: 600),
          TransactionSplit(categoryId: 'cat-food', amountMinor: 400),
        ],
      );
      final lines = reportLinesOf(record).toList();
      expect(
        lines.map((l) => l.baseAmount.amountMinor).reduce((a, b) => a + b),
        83333,
      );
      expect(lines.map((l) => l.categoryId), ['cat-grocery', 'cat-food']);
    });

    test(
      'controller saves splits and one line restores a normal record',
      () async {
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(
            ledger: _ledger([_expense('tx', 3000, DateTime(2026, 2, 3))]),
          ),
        );
        addTearDown(container.dispose);
        container.read(ledgerProvider);
        for (var i = 0; i < 5; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        final controller = container.read(ledgerProvider.notifier);
        await expectLater(
          controller.setTransactionSplits('tx', const [
            TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
            TransactionSplit(categoryId: 'cat-bills', amountMinor: 1999),
          ]),
          throwsA(anything),
        );
        await controller.setTransactionSplits('tx', const [
          TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
          TransactionSplit(categoryId: 'cat-bills', amountMinor: 2000),
        ]);
        var tx = container.read(ledgerProvider).transactions.single;
        expect(tx.splits, hasLength(2));
        expect(tx.amount.amountMinor, 3000);
        await controller.setTransactionSplits('tx', const [
          TransactionSplit(categoryId: 'cat-bills', amountMinor: 3000),
        ]);
        tx = container.read(ledgerProvider).transactions.single;
        expect(tx.splits, isEmpty);
        expect(tx.categoryId, 'cat-bills');
      },
    );
  });

  group('budgets', () {
    test('split lines count in their own category and month boundaries', () {
      final state = _ledger([
        _expense(
          'split',
          3000,
          DateTime(2026, 2, 28, 23, 59),
          splits: const [
            TransactionSplit(categoryId: 'cat-food', amountMinor: 1000),
            TransactionSplit(categoryId: 'cat-bills', amountMinor: 2000),
          ],
        ),
        _expense('march', 500, DateTime(2026, 3, 1), category: 'cat-food'),
      ]);
      final food = _budget();
      expect(budgetSpentMinor(state, food, DateTime(2026, 2)), 1000);
      expect(budgetSpentMinor(state, food, DateTime(2026, 3)), 500);
      expect(
        budgetSpentMinor(state, _budget(category: null), DateTime(2026, 2)),
        3000,
      );
    });

    test('foreign records use the stored base amount', () {
      final state = _ledger([
        _expense(
          'usd',
          1000,
          DateTime(2026, 2, 3),
          category: 'cat-food',
          amount: const Money(amountMinor: 1000, currency: 'USD'),
          baseAmount: _inr(84000),
        ),
      ]);
      expect(budgetSpentMinor(state, _budget(), DateTime(2026, 2)), 84000);
    });

    test('foreign split budgets use allocated stored base amounts', () {
      final state = _ledger([
        _expense(
          'usd-split',
          1000,
          DateTime(2026, 2, 3),
          amount: const Money(amountMinor: 1000, currency: 'USD'),
          baseAmount: _inr(84001),
          splits: const [
            TransactionSplit(categoryId: 'cat-food', amountMinor: 600),
            TransactionSplit(categoryId: 'cat-bills', amountMinor: 400),
          ],
        ),
      ]);
      expect(budgetSpentMinor(state, _budget(), DateTime(2026, 2)), 50401);
      expect(
        budgetSpentMinor(
          state,
          _budget(category: 'cat-bills'),
          DateTime(2026, 2),
        ),
        33600,
      );
      expect(
        budgetSpentMinor(state, _budget(category: null), DateTime(2026, 2)),
        84001,
      );
    });

    test('rollover carries unspent and overspent amounts', () {
      final state = _ledger([
        _expense('jan', 6000, DateTime(2026, 1, 10), category: 'cat-food'),
        _expense('feb', 13000, DateTime(2026, 2, 10), category: 'cat-food'),
        _expense('mar', 7000, DateTime(2026, 3, 10), category: 'cat-food'),
      ]);
      final budget = _budget(rollover: true);
      final feb = budgetMonthStatus(state, budget, DateTime(2026, 2));
      expect(feb.carryInMinor, 4000);
      expect(feb.remainingMinor, 1000);
      expect(feb.health, BudgetHealth.nearLimit);
      final mar = budgetMonthStatus(state, budget, DateTime(2026, 3));
      expect(mar.carryInMinor, 1000);
      expect(mar.remainingMinor, 4000);
      final noRollover = budgetMonthStatus(state, _budget(), DateTime(2026, 2));
      expect(noRollover.carryInMinor, 0);
      expect(noRollover.health, BudgetHealth.over);
    });
  });

  group('goals', () {
    test('a goal and its initial contribution are saved atomically', () async {
      final seed = _ledger([]).copyWith(goals: []);
      final repository = _GoalRepository(seed);
      final controller = LedgerController(
        repository,
        initialState: seed,
        isPreview: true,
        setLoadState: (_) {},
      );
      addTearDown(controller.dispose);
      final wasDisabled = LedgerProvidersConfig.disableAutoBackup;
      LedgerProvidersConfig.disableAutoBackup = true;
      addTearDown(() => LedgerProvidersConfig.disableAutoBackup = wasDisabled);
      final goal = await controller.upsertGoal(
        name: 'Emergency fund',
        targetMinor: 10000,
        currency: 'INR',
        initialContributionMinor: 3000,
      );
      expect(repository.saved, hasLength(1));
      expect(
        repository.saved.single.goals.single.contributions.single.amountMinor,
        3000,
      );
      expect(goal.contributions.single.amountMinor, 3000);

      repository.refuse = true;
      await expectLater(
        controller.upsertGoal(
          name: 'Holiday',
          targetMinor: 50000,
          currency: 'INR',
          initialContributionMinor: 5000,
        ),
        throwsStateError,
      );
      expect(controller.state.goals, hasLength(1));
      expect(controller.state.goals.single.id, goal.id);
    });
    test('currency cannot relabel saved contributions', () async {
      final goal = Goal(
        id: 'g',
        name: 'Trip',
        targetMinor: 10000,
        currency: 'INR',
        createdAt: DateTime(2026),
        contributions: [
          GoalContribution(id: 'c', amountMinor: 3000, date: DateTime(2026)),
        ],
      );
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(
          ledger: _ledger([]).copyWith(goals: [goal]),
        ),
      );
      addTearDown(container.dispose);
      container.read(ledgerProvider);
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await expectLater(
        container
            .read(ledgerProvider.notifier)
            .upsertGoal(
              id: 'g',
              name: 'Trip',
              targetMinor: 10000,
              currency: 'USD',
            ),
        throwsStateError,
      );
      expect(container.read(ledgerProvider).goals.single.currency, 'INR');
      expect(
        container
            .read(ledgerProvider)
            .goals
            .single
            .contributions
            .single
            .amountMinor,
        3000,
      );
    });

    test('manual goal progress and required monthly saving', () {
      final goal = Goal(
        id: 'g',
        name: 'Trip',
        targetMinor: 100000,
        currency: 'INR',
        targetDate: DateTime(2026, 6, 30),
        contributions: [
          GoalContribution(id: 'a', amountMinor: 30000, date: DateTime(2026)),
          GoalContribution(id: 'b', amountMinor: -5000, date: DateTime(2026)),
        ],
        createdAt: DateTime(2026),
      );
      final progress = goalProgress(
        sampleLedgerState(),
        goal,
        now: DateTime(2026, 3, 15),
      );
      expect(progress.savedMinor, 25000);
      expect(progress.remainingMinor, 75000);
      expect(progress.percent, 25);
      expect(progress.monthsLeft, 4);
      expect(progress.requiredPerMonthMinor, 18750);
      expect(goalMonthsLeft(DateTime(2026, 7, 1), DateTime(2026, 6, 30)), 0);
    });

    test('linked goal follows the account balance', () {
      final state = sampleLedgerState();
      final goal = Goal(
        id: 'g',
        name: 'Fund',
        targetMinor: 1,
        currency: 'INR',
        linkedAccountId: 'acc-bank',
        createdAt: DateTime(2026),
      );
      final progress = goalProgress(state, goal);
      expect(progress.account?.id, 'acc-bank');
      expect(progress.isLinkMissing, isFalse);
    });
  });
}
