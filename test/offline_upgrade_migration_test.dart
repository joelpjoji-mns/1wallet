import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_metadata.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/offline_mode/offline_mode_controller.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';

const _uid = 'google-uid-1';
const _googleUser = AuthUser(
  id: _uid,
  email: 'owner@example.com',
  displayName: 'Owner',
  provider: 'google.com',
);
const _cardNumber = '4111 1111 1111 1111';
final _cardContext = SecureKeyStore.fieldContext('acc-card', 'number');
final _cloudVersion = CloudWriteState(
  cloudRevision: 7,
  updatedAt: DateTime.utc(2026, 1, 2),
  transactionCount: 1,
  accountCount: 1,
);

class _Harness {
  _Harness(this.container, this.prefs, this.auth, this.gateway, this.store);

  final ProviderContainer container;
  final SharedPreferences prefs;
  final FakeAuthRepository auth;
  final FakeUpgradeGateway gateway;
  final MemoryLedgerRepository store;

  OfflineModeController get offline =>
      container.read(offlineModeControllerProvider.notifier);
  OfflineModeState get upgrade => container.read(offlineModeControllerProvider);
  AuthState get authState => container.read(authControllerProvider);
  LedgerState get ledger => container.read(ledgerProvider);
  AppMode get persistedMode => AppModeStore(prefs).mode;
}

Future<LedgerState> _localWallet() async {
  final secret = await SecureKeyStore.encrypt(
    _cardNumber,
    userId: localOwnerId,
    context: _cardContext,
  );
  final base = sampleLedgerState();
  return base.copyWith(
    accounts: [
      for (final account in base.accounts)
        account.id == 'acc-card'
            ? account.copyWith(encryptedDetails: {'number': secret})
            : account,
    ],
  );
}

LedgerState _cloudWallet() {
  final base = emptyLedgerState(userId: _uid);
  return base.copyWith(
    accounts: const [
      Account(
        id: 'acc-cloud',
        name: 'Cloud savings',
        type: 'bank',
        currency: 'USD',
        openingBalance: Money(amountMinor: 50000, currency: 'USD'),
      ),
    ],
    transactions: [
      TransactionRecord(
        id: 'tx-cloud',
        type: 'income',
        status: 'cleared',
        source: 'manual',
        accountId: 'acc-cloud',
        amount: const Money(amountMinor: 12345, currency: 'USD'),
        baseAmount: const Money(amountMinor: 12345, currency: 'USD'),
        occurredAt: DateTime.utc(2025, 12, 1),
      ),
    ],
  );
}

Future<_Harness> _setUp({
  Map<String, Object> extraPrefs = const {},
  LedgerState? initialLedger,
  bool expectLocalUserId = true,
  bool offlineMode = true,
  FakeUpgradeGateway? gatewayOverride,
}) async {
  SharedPreferences.setMockInitialValues({
    if (offlineMode) AppModeStore.storageKey: AppMode.offline.name,
    'one_wallet_flutter.permissions_setup.completed.local-user': true,
    'one_wallet_flutter.onboarding.completed.local-user': true,
    ...extraPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final auth = FakeAuthRepository(signInUser: _googleUser);
  final gateway = gatewayOverride ?? FakeUpgradeGateway();
  final store = MemoryLedgerRepository(initialLedger ?? await _localWallet());
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      authRepositoryProvider.overrideWithValue(auth),
      ledgerRepositoryProvider.overrideWithValue(store),
      offlineUpgradeCloudGatewayProvider.overrideWithValue(gateway),
    ],
  );
  addTearDown(container.dispose);
  if (offlineMode) {
    expect(container.read(authControllerProvider).isLocalOnly, isTrue);
  }
  await container.read(ledgerProvider.notifier).flushPendingWrites();
  if (expectLocalUserId) {
    expect(container.read(ledgerProvider).userId, localOwnerId);
  }
  return _Harness(container, prefs, auth, gateway, store);
}

class _PersistingUpgradeGateway extends FakeUpgradeGateway {
  @override
  Future<void> primeOwner(String userId, {CloudWriteState? baseline}) async {
    await super.primeOwner(userId, baseline: baseline);
    await primeCloudSyncOwnerForUpgrade(userId, baseline: baseline);
  }
}

class _ThrowingCaptureQueue extends MemoryCaptureQueue {
  @override
  Future<List<QueuedCapture>> pending(String owner, String source) async {
    throw StateError('capture queue unavailable');
  }

  @override
  Future<void> configure(
    String? owner, {
    Map<String, Object?>? settings,
  }) async {
    throw StateError('capture configure unavailable');
  }
}

Set<String> _ids(Iterable<TransactionRecord> txs) => {
  for (final tx in txs) tx.id,
};

Future<String> _readCard(LedgerState ledger, String owner) {
  final card = ledger.accounts.firstWhere((a) => a.id == 'acc-card');
  return SecureKeyStore.decrypt(
    card.encryptedDetails!['number']!,
    userId: owner,
    context: _cardContext,
  );
}

void _expectStillOffline(_Harness h, Set<String> localIds) {
  expect(h.authState.isLocalOnly, isTrue);
  expect(h.authState.user, isNull);
  expect(h.persistedMode, AppMode.offline);
  expect(h.ledger.userId, localOwnerId);
  expect(_ids(h.ledger.transactions), localIds);
}

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await SecureKeyStore.clear();
  });

  test('no cloud wallet: the offline wallet moves to the account', () async {
    final h = await _setUp();
    final localIds = _ids(h.ledger.transactions);

    await h.offline.startGoogleUpgrade();

    expect(h.upgrade.stage, OfflineUpgradeStage.completed);
    expect(h.upgrade.resolvedChoice, CloudWalletChoice.keepLocal);
    expect(h.authState.phase, AuthPhase.signedIn);
    expect(h.authState.user?.id, _uid);
    expect(h.persistedMode, AppMode.online);
    expect(h.ledger.userId, _uid);
    expect(_ids(h.ledger.transactions), localIds);
    expect(h.store.saved?.userId, _uid);
    expect(await _readCard(h.ledger, _uid), _cardNumber);
    expect(h.prefs.getBool('has_unsynced_changes'), isTrue);
    expect(h.prefs.getString('last_active_user_id'), _uid);
    expect(h.gateway.primed, [(_uid, null)]);
    expect(
      h.prefs.getBool('one_wallet_flutter.permissions_setup.completed.$_uid'),
      isTrue,
    );
    expect(
      h.prefs.getBool('one_wallet_flutter.onboarding.completed.$_uid'),
      isTrue,
    );
  });

  group('existing cloud wallet', () {
    Future<(_Harness, Set<String>)> awaitingChoice() async {
      final h = await _setUp();
      h.gateway.probeResult = CloudWalletProbe(
        exists: true,
        live: _cloudVersion,
      );
      final localIds = _ids(h.ledger.transactions);
      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.awaitingChoice);
      expect(h.upgrade.cloudTransactionCount, 1);
      expect(h.upgrade.localTransactionCount, localIds.length);
      // Nothing changes before an explicit choice.
      _expectStillOffline(h, localIds);
      expect(h.gateway.primed, isEmpty);
      return (h, localIds);
    }

    test(
      'keep local uploads this device over the observed cloud version',
      () async {
        final (h, localIds) = await awaitingChoice();

        await h.offline.resolveCloudWalletChoice(CloudWalletChoice.keepLocal);

        expect(h.upgrade.stage, OfflineUpgradeStage.completed);
        expect(h.authState.user?.id, _uid);
        expect(h.ledger.userId, _uid);
        expect(_ids(h.ledger.transactions), localIds);
        expect(await _readCard(h.ledger, _uid), _cardNumber);
        expect(h.prefs.getBool('has_unsynced_changes'), isTrue);
        expect(h.gateway.primed.single.$1, _uid);
        expect(h.gateway.primed.single.$2?.cloudRevision, 7);
      },
    );

    test('keep cloud resets the device so the cloud wallet restores', () async {
      final (h, _) = await awaitingChoice();

      await h.offline.resolveCloudWalletChoice(CloudWalletChoice.keepCloud);

      expect(h.upgrade.stage, OfflineUpgradeStage.completed);
      expect(h.authState.user?.id, _uid);
      expect(h.persistedMode, AppMode.online);
      expect(h.ledger.userId, _uid);
      expect(h.ledger.accounts, isEmpty);
      expect(h.ledger.transactions, isEmpty);
      expect(h.ledger.hasAuthoritativeEmptyWallet, isFalse);
      expect(h.prefs.getBool('has_unsynced_changes'), isNull);
      expect(h.gateway.primed, [(_uid, null)]);
    });

    Directory useBackupDirectory() {
      TestWidgetsFlutterBinding.ensureInitialized();
      final docs = Directory.systemTemp.createTempSync('pre_upgrade_');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => docs.path);
      LedgerProvidersConfig.disableAutoBackup = false;
      addTearDown(() {
        LedgerProvidersConfig.disableAutoBackup = true;
        messenger.setMockMethodCallHandler(channel, null);
        if (docs.existsSync()) docs.deleteSync(recursive: true);
      });
      return docs;
    }

    test('keep cloud keeps the offline wallet restorable for the Google owner (SYN-4)', () async {
      final (h, localIds) = await awaitingChoice();
      final docs = useBackupDirectory();

      await h.offline.resolveCloudWalletChoice(CloudWalletChoice.keepCloud);
      expect(h.ledger.transactions, isEmpty);

      final ledger = h.container.read(ledgerProvider.notifier);
      final copy = await ledger.getPreUpgradeBackupFile();
      expect(
        copy,
        isNotNull,
        reason: 'the keep-cloud confirmation promises this copy',
      );
      expect(copy!.path, startsWith(docs.path));

      await ledger.restoreFromAutoBackup(copy);
      expect(h.ledger.userId, _uid);
      expect(_ids(h.ledger.transactions), localIds);
      expect(await _readCard(h.ledger, _uid), _cardNumber);

      // Deleting the account's backups must include the set-aside copy.
      await ledger.deleteAllAutoBackupFiles();
      expect(await ledger.getPreUpgradeBackupFile(), isNull);
    });

    test(
      'merge keeps both wallets and supersedes the fetched version',
      () async {
        final (h, localIds) = await awaitingChoice();
        h.gateway.snapshot = CloudWalletSnapshot(
          ledger: _cloudWallet(),
          version: const CloudWriteState(cloudRevision: 8),
        );

        await h.offline.resolveCloudWalletChoice(CloudWalletChoice.merge);

        expect(h.upgrade.stage, OfflineUpgradeStage.completed);
        expect(h.ledger.userId, _uid);
        expect(_ids(h.ledger.transactions), {...localIds, 'tx-cloud'});
        expect(
          h.ledger.accounts.map((a) => a.id),
          containsAll(['acc-cloud', 'acc-bank', 'acc-card']),
        );
        expect(await _readCard(h.ledger, _uid), _cardNumber);
        expect(h.gateway.fetchCalls, 1);
        expect(h.gateway.primed.single.$2?.cloudRevision, 8);
        expect(h.prefs.getBool('has_unsynced_changes'), isTrue);
      },
    );

    test(
      'merge reuses the cloud wallet downloaded for the choice sheet (SYN-6)',
      () async {
        final h = await _setUp();
        // Live probes never carry counts, so the sheet downloads the wallet.
        h.gateway.probeResult = CloudWalletProbe(
          exists: true,
          live: CloudWriteState(
            cloudRevision: 8,
            updatedAt: DateTime.utc(2026),
          ),
        );
        h.gateway.snapshot = CloudWalletSnapshot(
          ledger: _cloudWallet(),
          version: const CloudWriteState(cloudRevision: 8),
        );
        final localIds = _ids(h.ledger.transactions);

        await h.offline.startGoogleUpgrade();
        expect(h.upgrade.stage, OfflineUpgradeStage.awaitingChoice);
        expect(h.upgrade.cloudTransactionCount, 1);
        expect(h.gateway.fetchCalls, 1);

        await h.offline.resolveCloudWalletChoice(CloudWalletChoice.merge);

        expect(h.upgrade.stage, OfflineUpgradeStage.completed);
        expect(_ids(h.ledger.transactions), {...localIds, 'tx-cloud'});
        expect(h.gateway.fetchCalls, 1, reason: 'one cloud download per merge');
        expect(h.gateway.primed.single.$2?.cloudRevision, 8);
      },
    );

    test('cancel signs out of Google and keeps everything offline', () async {
      final (h, localIds) = await awaitingChoice();

      await h.offline.cancelUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.idle);
      expect(h.auth.signOutCalls, 1);
      _expectStillOffline(h, localIds);
      expect(h.gateway.primed, isEmpty);
    });
  });

  test(
    'an empty offline wallet adopts the cloud wallet without asking',
    () async {
      final h = await _setUp();
      await h.container.read(ledgerProvider.notifier).clearLocalWallet();
      h.gateway.probeResult = CloudWalletProbe(
        exists: true,
        live: _cloudVersion,
      );

      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.completed);
      expect(h.upgrade.resolvedChoice, CloudWalletChoice.keepCloud);
      expect(h.ledger.userId, _uid);
    },
  );

  test('a failed cloud check changes nothing and ends the session', () async {
    final h = await _setUp();
    final localIds = _ids(h.ledger.transactions);
    h.gateway.probeError = StateError('network unavailable');

    await h.offline.startGoogleUpgrade();

    expect(h.upgrade.stage, OfflineUpgradeStage.idle);
    expect(h.upgrade.errorMessage, contains('Nothing was changed'));
    expect(h.auth.signOutCalls, 1);
    _expectStillOffline(h, localIds);
  });

  test('a cancelled Google sign-in keeps offline mode', () async {
    final h = await _setUp();
    final localIds = _ids(h.ledger.transactions);
    h.auth.signInUser = null;

    await h.offline.startGoogleUpgrade();

    expect(h.upgrade.errorMessage, contains('cancelled'));
    expect(h.gateway.probeCalls, 0);
    _expectStillOffline(h, localIds);
  });

  test(
    'cloud sync stays inert until the upgrade publishes the account',
    () async {
      final h = await _setUp();
      final sync = h.container.read(cloudSyncControllerProvider);
      expect(sync.phase, CloudSyncPhase.disabled);
      expect(sync.disabledReason, offlineModeSyncDisabledReason);
    },
  );

  group('edge cases', () {
    test('succeeds when offline wallet has null activeUser (e.g. after clear data)', () async {
      final h = await _setUp();
      final ledgerNotifier = h.container.read(ledgerProvider.notifier);
      await ledgerNotifier.purgeAllLocalData();
      // Recreate an entry while _activeUser is still null (simulating the
      // pre-fix Clear all wallet data state).
      await ledgerNotifier.createStarterWallet(
        userId: localOwnerId,
        accountName: 'Cash',
        currency: 'USD',
        accountColor: const Color(0xFF00AA55),
      );
      expect(ledgerNotifier.activeUser, isNull);

      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.completed);
      expect(h.authState.phase, AuthPhase.signedIn);
      expect(h.authState.user?.id, _uid);
      expect(h.ledger.userId, _uid);
      expect(h.ledger.accounts.map((a) => a.name), contains('Cash'));
    });

    test(
      'succeeds when offline wallet userId is empty or has surrounding spaces',
      () async {
        for (final rawOwner in const ['', ' local-user ']) {
          final rawWallet = (await _localWallet()).copyWith(userId: rawOwner);
          final h = await _setUp(
            initialLedger: rawWallet,
            expectLocalUserId: false,
          );
          final localIds = _ids(h.ledger.transactions);

          await h.offline.startGoogleUpgrade();

          expect(
            h.upgrade.stage,
            OfflineUpgradeStage.completed,
            reason: 'rawOwner="$rawOwner"',
          );
          expect(h.ledger.userId, _uid);
          expect(_ids(h.ledger.transactions), localIds);
          expect(h.prefs.getString('last_active_user_id'), _uid);
        }
      },
    );

    test(
      'claimForLocalOwner normalizes empty and untrimmed userId to local-user',
      () async {
        for (final rawOwner in const ['', ' local-user ']) {
          final rawWallet = (await _localWallet()).copyWith(userId: rawOwner);
          final h = await _setUp(
            initialLedger: rawWallet,
            expectLocalUserId: false,
          );
          final claimed = await h.container
              .read(ledgerProvider.notifier)
              .claimForLocalOwner();
          expect(claimed, isTrue);
          expect(h.ledger.userId, localOwnerId);
          expect(h.store.saved?.userId, localOwnerId);
        }
      },
    );

    test('enterOfflineMode re-claims local owner even when already in offline mode', () async {
      final h = await _setUp();
      final ledgerNotifier = h.container.read(ledgerProvider.notifier);
      await ledgerNotifier.purgeAllLocalData();
      expect(ledgerNotifier.activeUser, isNull);

      final result = await h.offline.enterOfflineMode();

      expect(result, OfflineEntryResult.entered);
      expect(ledgerNotifier.activeUser?.isLocalOwner, isTrue);
    });

    test('completes idempotently when wallet already belongs to the same Google account', () async {
      final sameOwnerWallet = sampleLedgerState().copyWith(userId: _uid);
      final h = await _setUp(
        initialLedger: sameOwnerWallet,
        expectLocalUserId: false,
      );
      final localIds = _ids(h.ledger.transactions);

      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.completed);
      expect(h.authState.phase, AuthPhase.signedIn);
      expect(h.authState.user?.id, _uid);
      expect(h.ledger.userId, _uid);
      expect(_ids(h.ledger.transactions), localIds);
      expect(h.prefs.getBool('has_unsynced_changes'), isTrue);
    });

    test('refuses to move a wallet owned by a different Google account without poisoning metadata', () async {
      const foreignUid = 'different-google-uid';
      final foreignWallet = sampleLedgerState().copyWith(userId: foreignUid);
      final gateway = _PersistingUpgradeGateway();
      final h = await _setUp(
        initialLedger: foreignWallet,
        expectLocalUserId: false,
        gatewayOverride: gateway,
      );
      final localIds = _ids(h.ledger.transactions);
      final beforeMetadata = await CloudSyncMetadata.load();

      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.idle);
      expect(h.upgrade.errorMessage, contains('different Google account'));
      expect(h.gateway.primed, isEmpty);
      expect(h.auth.signOutCalls, 1);
      expect(h.authState.isLocalOnly, isTrue);
      expect(h.ledger.userId, foreignUid);
      expect(_ids(h.ledger.transactions), localIds);
      final afterMetadata = await CloudSyncMetadata.load();
      expect(afterMetadata.userId, beforeMetadata.userId);
    });

    test(
      'failed migration after priming restores previous CloudSyncMetadata',
      () async {
        final gateway = _PersistingUpgradeGateway();
        final h = await _setUp(gatewayOverride: gateway);
        const prior = CloudSyncMetadata(
          deviceId: 'device-1',
          userId: 'previous-owner',
          lastCloudRevision: 4,
        );
        await prior.save();
        h.gateway.probeResult = CloudWalletProbe(
          exists: true,
          live: _cloudVersion,
        );
        // Cause adoptLocalWalletForOwner to fail before committing by making
        // the ledger repository reject the upgrade save.
        final localIds = _ids(h.ledger.transactions);
        final failingStore = _FailingSaveLedgerRepository(await _localWallet());
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(h.prefs),
            authRepositoryProvider.overrideWithValue(h.auth),
            ledgerRepositoryProvider.overrideWithValue(failingStore),
            offlineUpgradeCloudGatewayProvider.overrideWithValue(gateway),
          ],
        );
        addTearDown(container.dispose);
        await container.read(ledgerProvider.notifier).flushPendingWrites();
        final offline = container.read(offlineModeControllerProvider.notifier);

        final previousLastActiveUserId = h.prefs.getString(
          'last_active_user_id',
        );
        await offline.startGoogleUpgrade();
        expect(
          container.read(offlineModeControllerProvider).stage,
          OfflineUpgradeStage.awaitingChoice,
        );
        failingStore.shouldFail = true;
        await offline.resolveCloudWalletChoice(CloudWalletChoice.keepLocal);

        final afterState = container.read(offlineModeControllerProvider);
        expect(afterState.stage, OfflineUpgradeStage.idle);
        expect(afterState.errorMessage, contains('Could not move your wallet'));
        expect(container.read(ledgerProvider).userId, localOwnerId);
        expect(_ids(container.read(ledgerProvider).transactions), localIds);
        final restored = await CloudSyncMetadata.load();
        expect(restored.userId, prior.userId);
        expect(restored.lastCloudRevision, prior.lastCloudRevision);
        expect(
          h.prefs.getString('last_active_user_id'),
          previousLastActiveUserId,
        );
      },
    );

    test(
      'startGoogleUpgrade surfaces an error when offline mode is not active',
      () async {
        final h = await _setUp(offlineMode: false, expectLocalUserId: false);

        await h.offline.startGoogleUpgrade();

        expect(h.upgrade.stage, OfflineUpgradeStage.idle);
        expect(h.upgrade.errorMessage, contains('Offline mode is not active'));
      },
    );

    test('offline wallet with only custom categories asks before choosing cloud wallet', () async {
      final base = emptyLedgerState();
      final customCategoryWallet = base.copyWith(
        categories: [
          ...base.categories,
          const Category(
            id: 'cat-custom-offline',
            name: 'Custom Offline',
            kind: 'expense',
            color: Color(0xFF2563EB),
          ),
        ],
      );
      final h = await _setUp(initialLedger: customCategoryWallet);
      h.gateway.probeResult = CloudWalletProbe(
        exists: true,
        live: _cloudVersion,
      );

      await h.offline.startGoogleUpgrade();

      expect(h.upgrade.stage, OfflineUpgradeStage.awaitingChoice);
    });

    test(
      'offline wallet with only saved tags asks before choosing cloud wallet',
      () async {
        final tagOnlyWallet = emptyLedgerState().copyWith(
          preferences: const LedgerPreferences(savedTags: ['vacation']),
        );
        final h = await _setUp(initialLedger: tagOnlyWallet);
        h.gateway.probeResult = CloudWalletProbe(
          exists: true,
          live: _cloudVersion,
        );

        await h.offline.startGoogleUpgrade();

        expect(h.upgrade.stage, OfflineUpgradeStage.awaitingChoice);
      },
    );

    test(
      'capture queue errors during upgrade do not abort moving the wallet',
      () async {
        final previousQueue = CaptureQueue.client;
        CaptureQueue.client = _ThrowingCaptureQueue();
        addTearDown(() => CaptureQueue.client = previousQueue);
        final h = await _setUp();
        final localIds = _ids(h.ledger.transactions);

        await h.offline.startGoogleUpgrade();

        expect(h.upgrade.stage, OfflineUpgradeStage.completed);
        expect(h.ledger.userId, _uid);
        expect(_ids(h.ledger.transactions), localIds);
      },
    );
  });

  group('mergeLedgerStates', () {
    test('keeps cloud records on id clashes and appends local-only ones', () {
      final cloud = _cloudWallet();
      final local = sampleLedgerState().copyWith(
        userId: _uid,
        accounts: [
          ...sampleLedgerState().accounts,
          const Account(
            id: 'acc-cloud',
            name: 'Local copy (ignored)',
            type: 'bank',
            currency: 'EUR',
            openingBalance: Money(amountMinor: 1, currency: 'EUR'),
          ),
        ],
      );

      final merged = mergeLedgerStates(cloud: cloud, local: local);

      expect(merged.userId, _uid);
      expect(
        merged.accounts.firstWhere((a) => a.id == 'acc-cloud').name,
        'Cloud savings',
      );
      expect(merged.accounts.where((a) => a.id == 'acc-cloud'), hasLength(1));
      expect(_ids(merged.transactions), {
        ..._ids(local.transactions),
        'tx-cloud',
      });
      expect(merged.preferences.enabledCurrencies, contains('USD'));
      for (final account in merged.accounts) {
        expect(
          merged.preferences.enabledCurrencies,
          contains(account.currency.toUpperCase()),
        );
      }
    });

    test('refuses to merge wallets of different owners', () {
      expect(
        () => mergeLedgerStates(
          cloud: _cloudWallet(),
          local: sampleLedgerState(),
        ),
        throwsArgumentError,
      );
    });

    test('restoreLedgerState blocks unmerged cloud restore when unsynced changes exist, but allows allowUnsyncedMerge', () async {
      SharedPreferences.setMockInitialValues({'has_unsynced_changes': true});
      final prefs = await SharedPreferences.getInstance();
      final repo = MemoryLedgerRepository(_cloudWallet());
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(
              currentUser: const AuthUser(id: _uid, email: 'cloud@test.com'),
            ),
          ),
          ledgerRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(ledgerProvider.notifier);
      await notifier.restoreLedgerState(_cloudWallet());

      await expectLater(
        () => notifier.restoreLedgerState(_cloudWallet(), expectedUserId: _uid),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Local changes are waiting to be uploaded.'),
          ),
        ),
      );

      final mergedRevision = await notifier.restoreLedgerState(
        _cloudWallet(),
        expectedUserId: _uid,
        allowUnsyncedMerge: true,
      );
      expect(mergedRevision, greaterThan(0));
    });
  });
}

class _FailingSaveLedgerRepository extends MemoryLedgerRepository {
  _FailingSaveLedgerRepository(super.saved);

  bool shouldFail = false;

  @override
  Future<void> save(LedgerState state) async {
    if (shouldFail) throw StateError('disk full');
    await super.save(state);
  }
}
