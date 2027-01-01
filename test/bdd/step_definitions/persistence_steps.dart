import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../bdd_context.dart';

const _snapshotKey = 'one_wallet_flutter.ledger.v1';
const _accountId = 'bdd-checking';
const _expenseId = 'bdd-groceries';

enum _WriteFailure { rejected, exception }

class _SnapshotStore extends InMemorySharedPreferencesStore {
  _SnapshotStore() : super.empty();

  _WriteFailure? failure;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_snapshotKey') {
      switch (failure) {
        case _WriteFailure.rejected:
          return false;
        case _WriteFailure.exception:
          throw const FileSystemException('Synthetic preferences write error');
        case null:
          break;
      }
    }
    return super.setValue(type, key, value);
  }
}

void registerPersistenceSteps(BddContext context) {
  late _SnapshotStore store;
  late SharedPreferences prefs;
  late File mirror;
  late String originalMirror;
  late String categoryId;
  late int openingMinor;
  late int expenseMinor;
  late LedgerController controller;

  LedgerRepository repository() =>
      LedgerRepository(localFile: () async => mirror);

  Future<LedgerController> openWallet() async {
    await prefs.reload();
    final loaded = Completer<LedgerLoadState>();
    final wallet = LedgerController(
      repository(),
      setLoadState: (state) {
        if (state.isReady && !loaded.isCompleted) loaded.complete(state);
      },
    );
    addTearDown(() {
      if (wallet.mounted) wallet.dispose();
    });
    final state = await loaded.future;
    expect(state.errorMessage, isNull);
    expect(state.hasPersistedLedger, isTrue);
    return wallet;
  }

  Future<TransactionRecord> saveExpense() => controller.upsertTransaction(
    id: _expenseId,
    type: 'expense',
    accountId: _accountId,
    categoryId: categoryId,
    amountMinor: expenseMinor,
    name: 'Groceries',
    occurredAt: DateTime.utc(2025, 1, 3, 12),
  );

  context.given(
    RegExp(
      r'^an offline wallet with a durably stored balance of (\d+) minor units$',
    ),
    (matches) async {
      openingMinor = int.parse(matches[1]!);
      final directory = await Directory.systemTemp.createTemp(
        'wallet-recovery-',
      );
      addTearDown(() => directory.delete(recursive: true));
      mirror = File.fromUri(directory.uri.resolve('wallet.json'));
      final previousStore = SharedPreferencesStorePlatform.instance;
      store = _SnapshotStore();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(
        () => SharedPreferencesStorePlatform.instance = previousStore,
      );
      prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      final seed = emptyLedgerState().copyWith(
        accounts: [
          Account(
            id: _accountId,
            name: 'Synthetic checking',
            type: 'bank',
            currency: 'USD',
            openingBalance: Money(amountMinor: openingMinor, currency: 'USD'),
          ),
        ],
      );
      categoryId = seed.categories.firstWhere((c) => c.kind == 'expense').id;
      await repository().save(seed);
      await prefs.setBool('has_unsynced_changes', false);
      originalMirror = await mirror.readAsString();
      controller = await openWallet();
    },
  );

  context.when(
    RegExp(
      r'^saving a (\d+) minor-unit expense is (refused by the preferences store|interrupted by a preferences write error)$',
    ),
    (matches) async {
      expenseMinor = int.parse(matches[1]!);
      final refused = matches[2] == 'refused by the preferences store';
      store.failure = refused
          ? _WriteFailure.rejected
          : _WriteFailure.exception;
      await expectLater(
        saveExpense(),
        throwsA(
          refused
              ? isA<StateError>().having(
                  (error) => error.message,
                  'message',
                  'Could not persist the local wallet.',
                )
              : isA<FileSystemException>().having(
                  (error) => error.message,
                  'message',
                  'Synthetic preferences write error',
                ),
        ),
      );
      expect(controller.state.transactions, isEmpty);
      expect(prefs.getBool('has_unsynced_changes'), isFalse);
    },
  );

  context.then(
    RegExp(
      r'^the save reports a failure and the previous wallet survives restart$',
    ),
    (_) async {
      expect(await mirror.readAsString(), originalMirror);
      controller.dispose();
      controller = await openWallet();
      final state = controller.state;
      expect(prefs.getString(_snapshotKey), originalMirror);
      expect(state.userId, 'local-user');
      expect(state.transactions, isEmpty);
      expect(
        accountBalance(state, state.accounts.single).amountMinor,
        openingMinor,
      );
      expect(prefs.getBool('has_unsynced_changes'), isFalse);
    },
  );

  context.when(RegExp(r'^I retry the same expense with storage available$'), (
    _,
  ) async {
    store.failure = null;
    final posted = await saveExpense();
    expect(posted.id, _expenseId);
  });

  context.then(
    RegExp(
      r'^the restarted wallet has one expense and a balance of (\d+) minor units$',
    ),
    (matches) async {
      controller.dispose();
      controller = await openWallet();
      final state = controller.state;
      final expense = state.transactions.single;
      expect(expense.id, _expenseId);
      expect(expense.amount.amountMinor, expenseMinor);
      expect(expense.accountId, _accountId);
      expect(expense.categoryId, categoryId);
      expect(
        accountBalance(state, state.accounts.single).amountMinor,
        int.parse(matches[1]!),
      );
      expect(prefs.getBool('has_unsynced_changes'), isTrue);
      expect(prefs.getString(_snapshotKey), await mirror.readAsString());
    },
  );
}
