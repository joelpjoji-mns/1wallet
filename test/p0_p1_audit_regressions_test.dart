import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/features/transactions/add_record_screen.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/offline_mode/offline_mode_controller.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/number_formatter.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'offline_mode_fakes.dart';

class _FailingSaveRepo extends LedgerRepository {
  bool failSave = false;
  LedgerState? stored;

  @override
  Future<LedgerState?> load() async => stored;

  @override
  Future<void> save(LedgerState state) async {
    if (failSave) throw const FileSystemException('disk full');
    stored = state;
  }

  @override
  Future<void> clear() async {
    stored = null;
  }
}

class _SelectiveFailPrefsStore extends SharedPreferencesStorePlatform {
  _SelectiveFailPrefsStore(this.failSetKeys, this.failRemoveKeys);
  final Set<String> failSetKeys;
  final Set<String> failRemoveKeys;
  final Map<String, Object> data = {};

  @override
  Future<bool> clear() async {
    data.clear();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async => Map<String, Object>.from(data);

  @override
  Future<bool> remove(String key) async {
    if (failRemoveKeys.contains(key)) return false;
    data.remove(key);
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failSetKeys.contains(key)) return false;
    data[key] = value;
    return true;
  }
}

class _RecordingCaptureQueueClient implements CaptureQueueClient {
  final List<String?> owners = [];

  @override
  Future<void> configure(
    String? owner, {
    Map<String, Object?>? settings,
  }) async {
    owners.add(owner);
  }

  @override
  Future<void> acknowledge(String owner, List<String> ids) async {}

  @override
  Future<void> acknowledgeDismissals(
    String owner,
    List<String> candidateIds,
  ) async {}

  @override
  Future<void> cancelNotifications(List<String> candidateIds) async {}

  @override
  Future<void> append(
    String owner,
    String source,
    Map<String, dynamic> payload,
  ) async {}

  @override
  Future<void> assignLegacy(String owner) async {}

  @override
  Future<List<QueuedCapture>> pending(String owner, String source) async =>
      const [];

  @override
  Future<List<String>> pendingDismissals(String owner) async => const [];

  @override
  Future<void> purge(String owner) async {}

  @override
  Future<void> quarantine(String owner, String id, String reason) async {}

  @override
  Future<int> quarantineCount(String owner) async => 0;

  @override
  Future<int> unassigned() async => 0;
}

class _DelayedProbeCloudGateway implements OfflineUpgradeCloudGateway {
  _DelayedProbeCloudGateway(this.fetchCompleter);
  final Completer<CloudWalletSnapshot> fetchCompleter;

  @override
  Future<CloudWalletProbe> probe(String userId) async {
    return const CloudWalletProbe(exists: true, live: CloudWriteState.unknown);
  }

  @override
  Future<CloudWalletSnapshot> fetchSnapshot(String userId) =>
      fetchCompleter.future;

  @override
  Future<void> primeOwner(String userId, {CloudWriteState? baseline}) async {}
}

class _CorruptBackupFile implements File {
  _CorruptBackupFile(this.path);
  @override
  final String path;
  bool deleted = false;

  @override
  Future<bool> exists() async => !deleted;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async =>
      '{not-valid-backup';

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    deleted = true;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  test('F-01: MainActivity checkBatteryOptimizationExemption never opens Settings or returns true on catch', () {
    final source = File(
      'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
    ).readAsStringSync();
    final match = RegExp(
      r'"checkBatteryOptimizationExemption"\s*->\s*\{[\s\S]*?result\.success\(ignoring\)',
    ).firstMatch(source);
    expect(match, isNotNull);
    final block = match!.group(0)!;
    expect(block, isNot(contains('startActivity')));
    expect(block, isNot(contains('ACTION_SETTINGS')));
    final catchBlock = RegExp(r'catch\s*\([^)]*\)\s*\{([\s\S]*?)\}')
        .firstMatch(block)
        ?.group(1);
    expect(catchBlock, isNotNull);
    expect(RegExp(r'\btrue\b').hasMatch(catchBlock!), isFalse);
  });

  test('F-02: _commit rolls back unsynced prefs and keeps state unchanged when repository.save fails', () async {
    final repo = _FailingSaveRepo();
    final controller = LedgerController(
      repo,
      setLoadState: (_) {},
      initialState: emptyLedgerState(),
    );
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('has_unsynced_changes'), isNot(isTrue));
    final beforeLocale = controller.state.preferences.locale;

    repo.failSave = true;
    await expectLater(
      () => controller.setLocale('en_GB'),
      throwsA(isA<FileSystemException>()),
    );
    expect(controller.state.preferences.locale, beforeLocale);
    expect(prefs.getBool('has_unsynced_changes'), isNot(isTrue));
    expect(prefs.getString('last_local_modified_at'), isNull);
  });

  test('F-03: cancelling OfflineModeController upgrade mid-fetch never enters awaitingChoice', () async {
    SharedPreferences.setMockInitialValues({
      AppModeStore.storageKey: AppMode.offline.name,
      'one_wallet_flutter.permissions_setup.completed.local-user': true,
      'one_wallet_flutter.onboarding.completed.local-user': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final completer = Completer<CloudWalletSnapshot>();
    final fakeAuth = FakeAuthRepository(
      signInUser: const AuthUser(
        id: 'uid-google',
        email: 'u@example.com',
        displayName: 'User',
        provider: 'google.com',
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(fakeAuth),
        offlineUpgradeCloudGatewayProvider.overrideWithValue(
          _DelayedProbeCloudGateway(completer),
        ),
        ledgerRepositoryProvider.overrideWithValue(_FailingSaveRepo()),
      ],
    );
    addTearDown(container.dispose);
    await Future<void>.delayed(Duration.zero);

    final ledger = container.read(ledgerProvider.notifier);
    await ledger.upsertAccount(
      name: 'Wallet',
      type: 'bank',
      currency: 'USD',
      openingBalanceMinor: 1000,
    );

    final notifier = container.read(offlineModeControllerProvider.notifier);
    final upgradeFuture = notifier.startGoogleUpgrade();
    await Future<void>.delayed(Duration.zero);
    await notifier.cancelUpgrade();
    completer.complete(
      CloudWalletSnapshot(
        ledger: emptyLedgerState(userId: 'uid-google'),
        version: CloudWriteState.unknown,
      ),
    );
    await upgradeFuture;

    expect(
      container.read(offlineModeControllerProvider).stage,
      isNot(OfflineUpgradeStage.awaitingChoice),
    );
  });

  test('F-04: adoptLocalWalletForOwner restores capture configuration when transform throws', () async {
    final prevClient = CaptureQueue.client;
    final recorder = _RecordingCaptureQueueClient();
    CaptureQueue.client = recorder;
    addTearDown(() => CaptureQueue.client = prevClient);

    final controller = LedgerController(
      _FailingSaveRepo(),
      initialUser: LedgerUserIdentity.localOwner,
      initialState: emptyLedgerState(),
      setLoadState: (_) {},
    );
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);
    recorder.owners.clear();

    await expectLater(
      () => controller.adoptLocalWalletForOwner(
        const LedgerUserIdentity(userId: 'google-1'),
        transform: (_) => throw StateError('transform failed'),
      ),
      throwsA(isA<StateError>()),
    );

    expect(recorder.owners, isNotEmpty);
    expect(recorder.owners.last, 'local-user');
    expect(controller.state.userId, 'local-user');
  });

  test('F-05: clearLocalWallet keeps previous state and restores disk wallet if prefs.remove fails', () async {
    final prevStore = SharedPreferencesStorePlatform.instance;
    final store = _SelectiveFailPrefsStore(const {}, const {
      'flutter.has_unsynced_changes',
    });
    store.data['flutter.has_unsynced_changes'] = true;
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = prevStore);

    final initial = emptyLedgerState().copyWith(
      accounts: const [
        Account(
          id: 'a1',
          name: 'Checking',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 500, currency: 'USD'),
        ),
      ],
    );
    final repo = _FailingSaveRepo()..stored = initial;
    final controller = LedgerController(
      repo,
      initialUser: LedgerUserIdentity.localOwner,
      initialState: initial,
      setLoadState: (_) {},
    );
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);

    await expectLater(
      () => controller.clearLocalWallet(),
      throwsA(isA<StateError>()),
    );
    expect(controller.state.accounts, hasLength(1));
    expect(repo.stored?.accounts, hasLength(1));
  });

  test('F-08: acknowledgeUploadedVersion and isIncomingLedgerSafer respect non-account/tx data', () async {
    final withOnlyTags = emptyLedgerState().copyWith(
      preferences: const LedgerPreferences(savedTags: ['work']),
    );
    final controller = LedgerController(
      _FailingSaveRepo(),
      initialState: withOnlyTags,
      setLoadState: (_) {},
    );
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);

    await controller.acknowledgeUploadedVersion(controller.state.localRevision);
    expect(controller.state.hasAuthoritativeEmptyWallet, isFalse);

    expect(
      LedgerState.isIncomingLedgerSafer(withOnlyTags, emptyLedgerState()),
      isFalse,
    );
    expect(
      LedgerState.isIncomingLedgerSafer(
        emptyLedgerState().copyWith(
          importBatches: [
            ImportBatch(
              id: 'b1',
              source: 'wallet_csv',
              status: 'posted',
              createdAt: DateTime(2026),
              rowCount: 1,
              importedCount: 1,
              duplicateCount: 0,
            ),
          ],
        ),
        emptyLedgerState(),
      ),
      isFalse,
    );
  });

  test('F-09: deleteAllAutoBackupFiles skips corrupt legacy backups and deletes corrupt self backups', () async {
    final files = <String, _CorruptBackupFile>{};
    final controller = LedgerController(
      MemoryLedgerRepository(),
      initialUser: const LedgerUserIdentity(
        userId: 'uid-123',
        email: 'a@example.com',
      ),
      setLoadState: (_) {},
    );
    addTearDown(controller.dispose);

    await IOOverrides.runZoned(
      () => expectLater(
        controller.deleteAllAutoBackupFiles(
          searchDirectoriesOverride: ['/tmp/1w-corrupt-test'],
        ),
        completes,
      ),
      createFile: (path) =>
          files.putIfAbsent(path, () => _CorruptBackupFile(path)),
    );

    final legacyNames = {
      for (final variant in const ['', 'safety', 'previous'])
        buildAutoBackupFileName(variant: variant),
    };
    bool isLegacy(String path) =>
        legacyNames.contains(path.split(RegExp(r'[\\/]')).last);
    final selfFiles = files.entries.where((e) => !isLegacy(e.key)).toList();
    final legacyFiles = files.entries.where((e) => isLegacy(e.key)).toList();
    expect(selfFiles, isNotEmpty);
    expect(legacyFiles, hasLength(legacyNames.length));
    expect(selfFiles.every((e) => e.value.deleted), isTrue);
    expect(
      legacyFiles.where((e) => e.value.deleted).map((e) => e.key),
      isEmpty,
    );
  });

  test('F-10: fixStaleScheduledTransactions skips auto-posting on deleted accounts and past loans', () {
    final now = DateTime.now();
    final state = emptyLedgerState().copyWith(
      accounts: const [
        Account(
          id: 'del-acc',
          name: 'Deleted Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
          isDeleted: true,
        ),
        Account(
          id: 'bank',
          name: 'Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 10000, currency: 'USD'),
        ),
        Account(
          id: 'loan-paid',
          name: 'Paid Loan',
          type: 'loan',
          currency: 'USD',
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
          isArchived: true,
        ),
      ],
      transactions: [
        TransactionRecord(
          id: 'plan-del',
          type: 'expense',
          status: 'scheduled',
          postMode: 'auto',
          source: 'manual',
          accountId: 'del-acc',
          amount: const Money(amountMinor: 500, currency: 'USD'),
          baseAmount: const Money(amountMinor: 500, currency: 'USD'),
          occurredAt: now.subtract(const Duration(days: 2)),
          recurrenceFrequency: 'monthly',
        ),
        TransactionRecord(
          id: 'plan-loan',
          type: 'loan_repayment',
          status: 'scheduled',
          postMode: 'auto',
          source: 'manual',
          accountId: 'bank',
          counterAccountId: 'loan-paid',
          amount: const Money(amountMinor: 500, currency: 'USD'),
          baseAmount: const Money(amountMinor: 500, currency: 'USD'),
          occurredAt: now.subtract(const Duration(days: 2)),
          recurrenceFrequency: 'monthly',
        ),
      ],
    );

    final fixed = fixStaleScheduledTransactions(state);
    expect(fixed.transactions.where((t) => t.status == 'cleared'), isEmpty);
  });

  test('F-11: accountBalanceMap, cashCurrencyBalancesForAccount, and loanRepaidMinor honor currency boundaries and signs', () {
    final state = emptyLedgerState().copyWith(
      accounts: const [
        Account(
          id: 'usd-bank',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 1000, currency: 'USD'),
        ),
        Account(
          id: 'cash',
          name: 'Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 1000, currency: 'USD'),
          openingBalances: [Money(amountMinor: 1000, currency: 'USD')],
        ),
        Account(
          id: 'loan',
          name: 'Loan',
          type: 'loan',
          currency: 'USD',
          openingBalance: Money(amountMinor: -5000, currency: 'USD'),
        ),
      ],
      transactions: [
        TransactionRecord(
          id: 'bad-fx',
          type: 'expense',
          status: 'cleared',
          source: 'manual',
          accountId: 'usd-bank',
          amount: const Money(amountMinor: 500, currency: 'EUR'),
          baseAmount: const Money(amountMinor: 500, currency: 'EUR'),
          occurredAt: DateTime(2026, 1, 2),
        ),
        TransactionRecord(
          id: 'neg-income',
          type: 'income',
          status: 'cleared',
          source: 'manual',
          accountId: 'cash',
          amount: const Money(amountMinor: -200, currency: 'USD'),
          baseAmount: const Money(amountMinor: -200, currency: 'USD'),
          occurredAt: DateTime(2026, 1, 3),
        ),
        TransactionRecord(
          id: 'cash-repay',
          type: 'loan_repayment',
          status: 'cleared',
          source: 'manual',
          accountId: 'usd-bank',
          counterAccountId: 'cash',
          amount: const Money(amountMinor: 300, currency: 'USD'),
          baseAmount: const Money(amountMinor: 300, currency: 'USD'),
          counterAmount: const Money(amountMinor: 300, currency: 'USD'),
          occurredAt: DateTime(2026, 1, 4),
        ),
        TransactionRecord(
          id: 'loan-bad-fx',
          type: 'loan_repayment',
          status: 'cleared',
          source: 'manual',
          accountId: 'usd-bank',
          counterAccountId: 'loan',
          amount: const Money(amountMinor: 100, currency: 'EUR'),
          baseAmount: const Money(amountMinor: 100, currency: 'EUR'),
          counterAmount: const Money(amountMinor: 100, currency: 'EUR'),
          occurredAt: DateTime(2026, 1, 5),
        ),
      ],
    );

    final balances = accountBalanceMap(state);
    expect(balances['usd-bank']!.amountMinor, 700);
    final cashPockets = cashCurrencyBalancesForAccount(
      state,
      state.accounts[1],
    );
    expect(
      cashPockets.firstWhere((m) => m.currency == 'USD').amountMinor,
      1100,
    );
    expect(loanRepaidMinor(state, state.accounts[2]), 0);
  });

  test('F-14: cross-currency edit requires counterAmountMinor, cash edit updates pocket, approve skips deleted accounts', () async {
    final initial = emptyLedgerState().copyWith(
      accounts: const [
        Account(
          id: 'usd',
          name: 'USD Bank',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 5000, currency: 'USD'),
        ),
        Account(
          id: 'eur',
          name: 'EUR Bank',
          type: 'bank',
          currency: 'EUR',
          openingBalance: Money(amountMinor: 5000, currency: 'EUR'),
        ),
        Account(
          id: 'cash',
          name: 'Cash',
          type: 'cash',
          currency: 'USD',
          openingBalance: Money(amountMinor: 1000, currency: 'USD'),
          openingBalances: [Money(amountMinor: 1000, currency: 'USD')],
        ),
        Account(
          id: 'del',
          name: 'Deleted',
          type: 'bank',
          currency: 'USD',
          openingBalance: Money(amountMinor: 0, currency: 'USD'),
          isDeleted: true,
        ),
      ],
      transactions: [
        TransactionRecord(
          id: 'tx-xfer',
          type: 'transfer',
          status: 'cleared',
          source: 'manual',
          accountId: 'usd',
          counterAccountId: 'eur',
          amount: const Money(amountMinor: 1000, currency: 'USD'),
          baseAmount: const Money(amountMinor: 1000, currency: 'USD'),
          counterAmount: const Money(amountMinor: 900, currency: 'EUR'),
          occurredAt: DateTime(2026, 1, 1),
        ),
      ],
      captureCandidates: [
        CaptureCandidate(
          id: 'cap-1',
          source: 'sms',
          status: 'pending',
          createdAt: DateTime(2026, 1, 2),
          rawText: 'Spent USD 10.00 at Cafe',
          parsedAmount: const Money(amountMinor: 1000, currency: 'USD'),
          merchant: 'Cafe',
          transactionType: 'expense',
          suggestedAccountId: 'del',
        ),
      ],
    );
    final controller = LedgerController(
      _FailingSaveRepo(),
      initialState: initial,
      setLoadState: (_) {},
    );
    addTearDown(controller.dispose);
    await Future<void>.delayed(Duration.zero);

    await expectLater(
      () => controller.upsertTransaction(
        id: 'tx-xfer',
        type: 'transfer',
        accountId: 'usd',
        counterAccountId: 'eur',
        amountMinor: 2000,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Enter the destination amount explicitly'),
        ),
      ),
    );

    await controller.upsertAccount(
      id: 'cash',
      name: 'Cash',
      type: 'cash',
      currency: 'USD',
      openingBalanceMinor: 2500,
    );
    final updatedCash = controller.state.accounts.firstWhere(
      (a) => a.id == 'cash',
    );
    expect(updatedCash.openingBalances.first.amountMinor, 2500);

    final approved = await controller.approveCaptureCandidate('cap-1');
    expect(approved.accountId, isNot('del'));
  });

  test(
    'F-15: 3-decimal comma and CSV trailing minus / currency validation',
    () {
      expect(parseDecimalMinorUnits('1,234', 3), 1234);

      final csv = parseWalletCsv(
        'date,account,amount,type,currency,notes\n'
        '2026-01-05,Checking,50.00-,,USD,TrailingMinus\n'
        '2026-01-06,Checking,(25.00),,USD,Parens\n'
        '2026-01-07,Checking,10.00,expense,INVALID,BadCurr',
      );
      expect(csv.rows.length, 2);
      expect(csv.rows[0].type, 'expense');
      expect(csv.rows[0].amount.amountMinor, 5000);
      expect(csv.rows[1].type, 'expense');
      expect(csv.rows[1].amount.amountMinor, 2500);
    },
  );

  test('F-16: message_parser prefers CNY before JPY, supports KWD, and bounds action keyword gap', () {
    final cny = parseTransactionMessage('Paid CNY ¥100.50 at Shop');
    expect(cny.amount?.currency, 'CNY');
    expect(cny.amount?.amountMinor, 10050);

    final kwd = parseTransactionMessage('Debited KWD 5.500 at Market');
    expect(kwd.amount?.currency, 'KWD');
    expect(kwd.amount?.amountMinor, 5500);

    // The old unbounded gap read the masked account digits as the amount.
    final maskedAccount = parseTransactionMessage(
      'received in your account XX4455 via NEFT',
    );
    expect(maskedAccount.amount, isNull);
    final longGap = parseTransactionMessage(
      'debited from your savings account on Jan twelfth ref 98765',
    );
    expect(longGap.amount, isNull);
  });

  test('F-20: detectLedgerMergeConflicts flags importBatches and preference diffs; ExchangeRateService has timeouts', () {
    final cloud = emptyLedgerState().copyWith(
      importBatches: [
        ImportBatch(
          id: 'imp-1',
          source: 'wallet_csv',
          status: 'posted',
          createdAt: DateTime(2026),
          rowCount: 1,
          importedCount: 1,
          duplicateCount: 0,
        ),
      ],
      preferences: const LedgerPreferences(startDayOfMonth: 1),
    );
    final local = emptyLedgerState().copyWith(
      importBatches: [
        ImportBatch(
          id: 'imp-1',
          source: 'wallet_csv',
          status: 'rolled_back',
          createdAt: DateTime(2026),
          rowCount: 1,
          importedCount: 1,
          duplicateCount: 0,
        ),
      ],
      preferences: const LedgerPreferences(startDayOfMonth: 15),
    );
    final conflicts = detectLedgerMergeConflicts(cloud: cloud, local: local);
    expect(conflicts, contains('importBatch:imp-1'));
    expect(conflicts, contains('preference:startDayOfMonth'));

    final svcSource = File('lib/src/data/exchange_rate_service.dart')
        .readAsStringSync();
    expect(svcSource, contains('receiveTimeout'));
    expect(svcSource, contains('sendTimeout'));
  });

  test('F-21: ThemeController rolls back and throws when SharedPreferences returns false', () async {
    final prevStore = SharedPreferencesStorePlatform.instance;
    final store = _SelectiveFailPrefsStore(const {
      'flutter.one_wallet_flutter.theme.preference.v1',
    }, const {});
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = prevStore);

    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    addTearDown(theme.dispose);
    final before = theme.state.preference;

    await expectLater(
      () => theme.setPreference(AppThemePreference.light),
      throwsA(isA<StateError>()),
    );
    expect(theme.state.preference, before);
  });

  test(
    'F-22: Android-only routes guard non-Android platforms in app_router.dart',
    () {
      final routerSource = File('lib/src/routing/app_router.dart')
          .readAsStringSync();
      for (final route in [
        '/settings/app-icon',
        '/import-sms',
        '/notification-capture',
        '/notification-capture/apps',
        '/auto-capture',
        '/auto-capture/debug',
      ]) {
        final idx = routerSource.indexOf("path: '$route'");
        expect(idx, greaterThan(-1), reason: 'Missing route $route');
        final snippet = routerSource.substring(idx, idx + 220);
        expect(
          snippet,
          contains('TargetPlatform.android'),
          reason: 'Route $route missing Android platform guard',
        );
      }
    },
  );

  testWidgets(
    'F-17: AddRecordScreen warns on rejected captureCandidateId and never flips it to approved',
    (tester) async {
      final base = emptyLedgerState();
      // An expense needs a category, otherwise Save returns before posting.
      final expenseCategoryId = base.categories
          .firstWhere((c) => c.kind == 'expense')
          .id;
      final ledger = LedgerController(
        MemoryLedgerRepository(),
        initialState: base.copyWith(
          accounts: const [
            Account(
              id: 'a1',
              name: 'Bank',
              type: 'bank',
              currency: 'USD',
              openingBalance: Money(amountMinor: 1000, currency: 'USD'),
            ),
          ],
          captureCandidates: [
            CaptureCandidate(
              id: 'cap-rej',
              source: 'sms',
              status: 'rejected',
              createdAt: DateTime(2026, 1, 2),
              rawText: 'Spent USD 10.00',
              parsedAmount: const Money(amountMinor: 1000, currency: 'USD'),
              merchant: 'Cafe',
              transactionType: 'expense',
              suggestedAccountId: 'a1',
              suggestedCategoryId: expenseCategoryId,
            ),
          ],
        ),
        setLoadState: (_) {},
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [ledgerProvider.overrideWith((_) => ledger)],
          child: const MaterialApp(
            home: AddRecordScreen(captureCandidateId: 'cap-rej'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('already rejected'), findsOneWidget);

      final save = tester.widget<HeaderSaveAction>(
        find.byType(HeaderSaveAction),
      );
      final saving = save.onPressed();
      await tester.pump(const Duration(seconds: 1));
      await saving;
      await tester.pump();

      expect(ledger.state.transactions, hasLength(1));
      expect(ledger.state.transactions.single.amount.amountMinor, 1000);
      expect(ledger.state.captureCandidates.single.status, 'rejected');
    },
  );
}
