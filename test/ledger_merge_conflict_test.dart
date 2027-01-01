import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_metadata.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/features/settings/mcp_api.dart';

class _FakeMcpTokensApi implements McpTokensApi {
  _FakeMcpTokensApi({required this.removedCount, required this.listResult});

  final int removedCount;
  final McpTokenListResult listResult;
  int listCalls = 0;

  @override
  String? get mcpServerUrl => 'https://example.invalid/mcp';

  @override
  String? get configErrorMessage => null;

  @override
  Future<int> cleanupInactiveTokens(String idToken) async => removedCount;

  @override
  Future<McpTokenListResult> listTokens(String idToken) async {
    listCalls += 1;
    return listResult;
  }

  @override
  Future<CreatedMcpToken> createToken({
    required String idToken,
    required String name,
    required McpTokenScope scope,
    int? expiresInMinutes,
    int? expiresInDays,
    DateTime? expiresAt,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteToken(String idToken, String tokenId) =>
      throw UnimplementedError();

  @override
  Future<McpTokenRecord> revokeToken(String idToken, String tokenId) =>
      throw UnimplementedError();
}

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
  group('three-way sync merge', () {
    Account account(String id, {String name = 'Cash'}) => Account(
      id: id,
      name: name,
      type: 'cash',
      currency: 'USD',
      openingBalance: const Money(amountMinor: 0, currency: 'USD'),
    );

    LedgerState wallet(
      List<Account> accounts, {
      LedgerPreferences preferences = const LedgerPreferences(),
    }) => _baseState(accounts: accounts, preferences: preferences);

    Map<String, String> names(LedgerState state) => {
      for (final a in state.accounts) a.id: a.name,
    };

    final base = wallet([account('a'), account('b'), account('c')]);
    final fingerprint = ledgerFingerprint(base);

    test('an entry added elsewhere restores its purged account archived', () {
      final entry = TransactionRecord(
        id: 'late',
        type: 'expense',
        status: 'cleared',
        source: 'manual',
        accountId: 'a',
        amount: const Money(amountMinor: 125, currency: 'USD'),
        baseAmount: const Money(amountMinor: 125, currency: 'USD'),
        occurredAt: DateTime(2026, 1, 1),
      );
      final result = mergeLedgerStatesWithReport(
        local: wallet([account('b'), account('c')]),
        cloud: _baseState(accounts: base.accounts, transactions: [entry]),
        base: fingerprint,
        preferLocal: true,
      );
      expect(result.ledger.transactions.single.id, 'late');
      expect(
        result.ledger.accounts.singleWhere((a) => a.id == 'a').isArchived,
        isTrue,
      );
      expect(
        result.conflicts,
        contains(
          const LedgerMergeConflict(
            'account:a',
            LedgerConflictResolution.restoredArchivedAccount,
          ),
        ),
      );
    });

    test('keeps each side\'s own edits, deletions and additions', () {
      final local = wallet([
        account('a', name: 'Local edit'),
        account('c'),
        account('local-new'),
      ]);
      final cloud = wallet([
        account('a'),
        account('b'),
        account('c', name: 'Cloud edit'),
        account('cloud-new'),
      ]);

      final merged = mergeLedgerStates(
        cloud: cloud,
        local: local,
        base: fingerprint,
        preferLocal: true,
      );

      expect(names(merged), {
        'a': 'Local edit',
        'c': 'Cloud edit',
        'local-new': 'Cash',
        'cloud-new': 'Cash',
      });
    });

    test('prefers this device when both sides changed a record', () {
      final result = mergeLedgerStatesWithReport(
        cloud: wallet([account('a', name: 'Cloud')]),
        local: wallet([account('a', name: 'Local')]),
        base: fingerprint,
        preferLocal: true,
      );

      expect(names(result.ledger)['a'], 'Local');
      expect(
        result.conflicts,
        contains(
          const LedgerMergeConflict(
            'account:a',
            LedgerConflictResolution.keptThisDevice,
          ),
        ),
      );
    });

    test('account extension fields survive both merge modes', () {
      final local = wallet([
        account(
          'a',
          name: 'Local',
        ).copyWith(extraFields: const {'localOnly': 1, 'shared': 'local'}),
      ]);
      final cloud = wallet([
        account(
          'a',
          name: 'Cloud',
        ).copyWith(extraFields: const {'cloudOnly': 2, 'shared': 'cloud'}),
      ]);
      for (final preferLocal in [false, true]) {
        final merged = mergeLedgerStates(
          cloud: cloud,
          local: local,
          base: preferLocal ? fingerprint : null,
          preferLocal: preferLocal,
        );
        final account = merged.accounts.single;
        expect(account.name, preferLocal ? 'Local' : 'Cloud');
        expect(account.extraFields, {
          'localOnly': 1,
          'cloudOnly': 2,
          'shared': preferLocal ? 'local' : 'cloud',
        });
      }
    });

    test('reports only divergent edits when a baseline is known', () {
      final result = mergeLedgerStatesWithReport(
        cloud: wallet([account('a'), account('b', name: 'Cloud')]),
        local: wallet([
          account('a', name: 'Local'),
          account('b', name: 'Cloud'),
        ]),
        base: fingerprint,
        preferLocal: true,
      );
      expect(result.conflicts, isEmpty);
      expect(names(result.ledger), {'a': 'Local', 'b': 'Cloud'});
    });

    test('reports divergent edits to a preference map entry', () {
      LedgerState rules(String category) => wallet(
        [],
        preferences: LedgerPreferences(
          merchantCategoryRules: {'coffee': category},
        ),
      );
      final result = mergeLedgerStatesWithReport(
        cloud: rules('cloud'),
        local: rules('local'),
        base: ledgerFingerprint(rules('original')),
        preferLocal: true,
      );
      expect(
        result.ledger.preferences.merchantCategoryRules['coffee'],
        'local',
      );
      expect(
        result.conflicts,
        contains(
          const LedgerMergeConflict(
            'pref:merchantCategoryRules:coffee',
            LedgerConflictResolution.keptThisDevice,
          ),
        ),
      );
    });

    test(
      'missing baseline preserves additions and reports same-id conflicts',
      () {
        final result = mergeLedgerStatesWithReport(
          cloud: wallet([account('new', name: 'Cloud'), account('theirs')]),
          local: wallet([account('new', name: 'Local'), account('mine')]),
          base: const {},
          preferLocal: true,
        );
        expect(names(result.ledger), {
          'new': 'Local',
          'theirs': 'Cash',
          'mine': 'Cash',
        });
        expect(
          result.conflicts,
          contains(
            const LedgerMergeConflict(
              'account:new',
              LedgerConflictResolution.keptThisDevice,
            ),
          ),
        );
      },
    );

    test('preferences with no baseline retain additions from both sides', () {
      for (final base in <LedgerFingerprint?>[null, const {}]) {
        final merged = mergeLedgerStates(
          cloud: wallet(
            [],
            preferences: const LedgerPreferences(savedTags: ['cloud']),
          ),
          local: wallet(
            [],
            preferences: const LedgerPreferences(savedTags: ['local']),
          ),
          base: base,
          preferLocal: true,
        );
        expect(merged.preferences.savedTags.toSet(), {'cloud', 'local'});
      }
    });

    test('id-less map elements use canonical value identity', () {
      final elements = preferenceElementsForTesting([
        {
          'name': 'one',
          'options': {'a': 1, 'b': 2},
        },
        {'name': 'two'},
        {
          'options': {'b': 2, 'a': 1},
          'name': 'one',
        },
        {'id': null, 'name': 'third'},
      ]);
      expect(elements[0].key, elements[2].key);
      expect({for (final element in elements) element.key}, hasLength(3));
    });

    test(
      'content hash ignores map and record order but includes nested data',
      () {
        final first = <String, dynamic>{
          'accounts': [
            {
              'id': 'a',
              'future': {'one': 1, 'two': 2},
            },
            {'id': 'b'},
          ],
          'schemaVersion': 1,
          'syncSettings': {'interval': 1},
        };
        final reordered = <String, dynamic>{
          'syncSettings': {'interval': 2},
          'accounts': [
            {'id': 'b'},
            {
              'future': {'two': 2, 'one': 1},
              'id': 'a',
            },
          ],
          'schemaVersion': 1,
        };
        expect(
          canonicalSnapshotContentHash(first),
          canonicalSnapshotContentHash(reordered),
        );
        (reordered['accounts'] as List)[1]['future']['one'] = 3;
        expect(
          canonicalSnapshotContentHash(first),
          isNot(canonicalSnapshotContentHash(reordered)),
        );
      },
    );

    test('prefers this device when there is no baseline yet', () {
      final merged = mergeLedgerStates(
        cloud: wallet([account('a', name: 'Cloud'), account('only-cloud')]),
        local: wallet([account('a', name: 'Local')]),
        preferLocal: true,
      );

      expect(names(merged), {'a': 'Local', 'only-cloud': 'Cash'});
    });

    test('merges preferences setting by setting', () {
      final start = wallet(const []);
      final merged = mergeLedgerStates(
        cloud: wallet(
          const [],
          preferences: const LedgerPreferences(savedTags: ['cloud-tag']),
        ),
        local: wallet(
          const [],
          preferences: const LedgerPreferences(baseCurrency: 'EUR'),
        ),
        base: ledgerFingerprint(start),
        preferLocal: true,
      );

      expect(merged.preferences.baseCurrency, 'EUR');
      expect(merged.preferences.savedTags, ['cloud-tag']);
    });

    test(
      'SYN-1: a clean synced device adopts its wallet as baseline',
      () async {
        SharedPreferences.setMockInitialValues({});
        const synced = CloudSyncMetadata(
          deviceId: 'd',
          userId: 'u1',
          lastCloudRevision: 3,
        );

        // Unsynced edits or a device that never synced must not become a base.
        await CloudSyncMetadata.adoptBaseIfMissing(
          metadata: const CloudSyncMetadata(deviceId: 'd', userId: 'u1'),
          ledger: base,
        );
        expect(await CloudSyncMetadata.loadBase('u1'), isNull);
        SharedPreferences.setMockInitialValues({'has_unsynced_changes': true});
        await CloudSyncMetadata.adoptBaseIfMissing(
          metadata: synced,
          ledger: base,
        );
        expect(await CloudSyncMetadata.loadBase('u1'), isNull);

        SharedPreferences.setMockInitialValues({});
        await CloudSyncMetadata.adoptBaseIfMissing(
          metadata: synced,
          ledger: base,
        );
        final merged = mergeLedgerStates(
          cloud: base,
          local: wallet([account('a'), account('c')]),
          base: await CloudSyncMetadata.loadBase('u1'),
          preferLocal: true,
        );
        expect(names(merged).keys, ['a', 'c']);
      },
    );

    test('SYN-3: automatic merge retries back off and stay bounded', () {
      expect([0, 1, 2, 3].map((n) => autoMergeDelay(n).inSeconds), [
        0,
        5,
        10,
        20,
      ]);
      expect(autoMergeDelay(1000), const Duration(seconds: 320));
    });
  });

  test('future rule conflicts are detected without losing local edits', () {
    final rule = FutureGenerationRule(
      id: 'rule-1',
      name: 'Rent',
      enabled: true,
      type: 'expense',
      accountId: 'acc-1',
      amountMinor: 10000,
      currency: 'USD',
      frequency: 'monthly',
      interval: 1,
      startsOn: DateTime.utc(2026, 1, 1),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    LedgerState stateFor(FutureGenerationRule value) => _baseState(
      preferences: LedgerPreferences(futureGenerationRules: [value]),
    );

    expect(
      detectLedgerMergeConflicts(cloud: stateFor(rule), local: stateFor(rule)),
      isEmpty,
    );
    expect(
      detectLedgerMergeConflicts(
        cloud: stateFor(rule),
        local: stateFor(rule.copyWith(amountMinor: 12000)),
      ),
      contains('futureRule:rule-1'),
    );
    expect(
      detectLedgerMergeConflicts(cloud: _baseState(), local: stateFor(rule)),
      isEmpty,
    );
  });

  test('detectLedgerMergeConflicts returns empty for additive-only merges', () {
    const acc1 = Account(
      id: 'acc-1',
      name: 'Bank',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 1000, currency: 'USD'),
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

  test('detectLedgerMergeConflicts flags concurrent edits to existing records and merchant rules', () {
    const accCloud = Account(
      id: 'acc-1',
      name: 'Bank Cloud',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 1000, currency: 'USD'),
    );
    final accLocal = accCloud.copyWith(name: 'Bank Local');

    const catCloud = Category(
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
  });

  test('cloud sync controller does not read legacy disallowed user count fields and drains pendingRemotePull', () {
    final src = File('lib/src/cloud_sync/cloud_sync_controller.dart')
        .readAsStringSync();
    expect(src, isNot(contains("data['transactionCount']")));
    expect(src, isNot(contains("data['accountCount']")));
    expect(src, isNot(contains("data['latestTransactionAt']")));
    expect(
      src,
      contains(
        'cloudState.updatedAt == null && cloudState.cloudRevision == null',
      ),
    );
    expect(src, contains('mergeLedgerStatesWithReport'));
  });

  test('McpTokensController.cleanupInactive refreshes from listTokens instead of local clock filter', () async {
    final serverToken = McpTokenRecord(
      id: 'tok-active',
      name: 'Server active token',
      tokenPrefix: '1w_test',
      scope: McpTokenScope.read,
      status: McpTokenStatus.active,
      createdAt: DateTime.utc(2026, 6, 1),
      // Intentionally in the past relative to local clock to prove the
      // controller trusts the server listTokens() response rather than
      // filtering locally with DateTime.now().
      expiresAt: DateTime.utc(2020, 1, 1),
      revokedAt: null,
      lastUsedAt: null,
    );
    final fakeApi = _FakeMcpTokensApi(
      removedCount: 2,
      listResult: McpTokenListResult(
        tokens: [serverToken],
        maxActiveTokens: 7,
        maxTotalTokens: 25,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        mcpTokensApiProvider.overrideWithValue(fakeApi),
        mcpPreviewConnectedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);

    final removed = await container
        .read(mcpTokensControllerProvider.notifier)
        .cleanupInactive();
    final state = container.read(mcpTokensControllerProvider);

    expect(removed, 2);
    expect(fakeApi.listCalls, 1);
    expect(state.tokens, [serverToken]);
    expect(state.maxActiveTokens, 7);
    expect(state.maxTotalTokens, 25);
    expect(state.loaded, isTrue);
    expect(state.submitting, isFalse);
    expect(state.error, isNull);
  });

  test('config.env templates never include server secrets or MCP tokens', () {
    final envExample = File('.env.example').readAsStringSync();
    final playWorkflow = File('.github/workflows/play-store-publish.yml')
        .readAsStringSync();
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
