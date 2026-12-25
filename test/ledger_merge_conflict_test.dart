import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';

LedgerState _baseState({
  List<Account> accounts = const [],
  List<Category> categories = const [],
  List<TransactionRecord> transactions = const [],
  LedgerPreferences preferences = const LedgerPreferences(),
}) => LedgerState(
  version: 1,
  userId: 'u1',
  accounts: accounts,
  categories: categories,
  transactions: transactions,
  captureCandidates: const [],
  preferences: preferences,
);

void main() {
  test('detectLedgerMergeConflicts returns empty for additive-only merges', () {
    final acc1 = Account(
      id: 'acc-1',
      name: 'Bank',
      type: 'bank',
      currency: 'USD',
      openingBalance: const Money(amountMinor: 1000, currency: 'USD'),
    );
    final txCloud = TransactionRecord(
      id: 'tx-cloud',
      type: 'expense',
      status: 'cleared',
      source: 'manual',
      accountId: 'acc-1',
      amount: const Money(amountMinor: 500, currency: 'USD'),
      baseAmount: const Money(amountMinor: 500, currency: 'USD'),
      occurredAt: DateTime.utc(2026, 6, 1),
    );
    final txLocal = TransactionRecord(
      id: 'tx-local',
      type: 'expense',
      status: 'cleared',
      source: 'manual',
      accountId: 'acc-1',
      amount: const Money(amountMinor: 300, currency: 'USD'),
      baseAmount: const Money(amountMinor: 300, currency: 'USD'),
      occurredAt: DateTime.utc(2026, 6, 2),
    );

    final conflicts = detectLedgerMergeConflicts(
      cloud: _baseState(accounts: [acc1], transactions: [txCloud]),
      local: _baseState(accounts: [acc1], transactions: [txLocal]),
    );
    expect(conflicts, isEmpty);
  });

  test(
    'detectLedgerMergeConflicts flags concurrent edits to existing records and merchant rules',
    () {
      final accCloud = Account(
        id: 'acc-1',
        name: 'Bank Cloud',
        type: 'bank',
        currency: 'USD',
        openingBalance: const Money(amountMinor: 1000, currency: 'USD'),
      );
      final accLocal = accCloud.copyWith(name: 'Bank Local');

      final catCloud = const Category(
        id: 'cat-1',
        name: 'Food',
        kind: 'expense',
        color: Color(0xFF000000),
      );
      final catLocal = catCloud.copyWith(name: 'Dining');

      final txCloud = TransactionRecord(
        id: 'tx-1',
        type: 'expense',
        status: 'cleared',
        source: 'manual',
        accountId: 'acc-1',
        amount: const Money(amountMinor: 500, currency: 'USD'),
        baseAmount: const Money(amountMinor: 500, currency: 'USD'),
        occurredAt: DateTime.utc(2026, 6, 1),
        notes: 'cloud',
      );
      final txLocal = txCloud.copyWith(
        amount: const Money(amountMinor: 750, currency: 'USD'),
        notes: 'local',
      );

      final conflicts = detectLedgerMergeConflicts(
        cloud: _baseState(
          accounts: [accCloud],
          categories: [catCloud],
          transactions: [txCloud],
          preferences: const LedgerPreferences(
            merchantCategoryRules: {'coffee': 'cat-1'},
          ),
        ),
        local: _baseState(
          accounts: [accLocal],
          categories: [catLocal],
          transactions: [txLocal],
          preferences: const LedgerPreferences(
            merchantCategoryRules: {'coffee': 'cat-2'},
          ),
        ),
      );

      expect(
        conflicts,
        containsAll([
          'account:acc-1',
          'category:cat-1',
          'transaction:tx-1',
          'merchantRule:coffee',
        ]),
      );
    },
  );

  test(
    'cloud sync controller does not read legacy disallowed user count fields and drains pendingRemotePull',
    () {
      final src = File(
        'lib/src/cloud_sync/cloud_sync_controller.dart',
      ).readAsStringSync();
      expect(src, isNot(contains("data['transactionCount']")));
      expect(src, isNot(contains("data['accountCount']")));
      expect(src, isNot(contains("data['latestTransactionAt']")));
      expect(
        src,
        contains(
          'cloudState.updatedAt == null && cloudState.cloudRevision == null',
        ),
      );
      expect(src, contains('detectLedgerMergeConflicts'));
    },
  );

  test(
    'McpTokensController.cleanupInactive refreshes from listTokens instead of local clock filter',
    () {
      final src = File(
        'lib/src/features/settings/mcp_api.dart',
      ).readAsStringSync();
      expect(
        src,
        contains('final refreshed = await _api.listTokens(idToken);'),
      );
    },
  );

  test('config.env templates never include server secrets or MCP tokens', () {
    final envExample = File('.env.example').readAsStringSync();
    final playWorkflow = File(
      '.github/workflows/play-store-publish.yml',
    ).readAsStringSync();
    for (final forbidden in [
      'FIREBASE_SERVICE_ACCOUNT',
      'PRIVATE_KEY',
      'MCP_TOKEN=',
    ]) {
      expect(envExample, isNot(contains(forbidden)));
      expect(playWorkflow, isNot(contains('$forbidden=')));
    }
  });
}
