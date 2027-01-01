/// A phone running the real auth, ledger and cloud sync controllers against a
/// [FakeFirestore]. Only storage survives [SyncDevice.stop];
/// [SyncDevice.start] is a cold start.
library;

import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/data/uncategorized_repair.dart';
import 'package:one_wallet_flutter/src/features/capture/capture_queue.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'fake_firestore.dart';
import 'offline_mode_fakes.dart';

AuthUser syntheticUser(String id) =>
    AuthUser(id: id, email: '$id@example.test', displayName: 'Synthetic $id');

class SyncLab {
  SyncLab._(this.cloud);

  final FakeFirestore cloud;
  final timers = HeldTimers();
  final _directories = <Directory>[];
  SyncDevice? _running;

  /// Call from `setUpAll`.
  static Future<void> initialize() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  }

  /// Call from `setUp`; cleans up after itself.
  static SyncLab create() {
    final previousStore = SharedPreferencesStorePlatform.instance;
    final cloud = FakeFirestore();
    cloud.install();
    final lab = SyncLab._(cloud);
    FlutterSecureStorage.setMockInitialValues({});
    CaptureQueue.client = MemoryCaptureQueue();
    LedgerProvidersConfig.disableAutoBackup = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (_) async => null,
        );
    addTearDown(() async {
      await lab._running?.stop();
      for (final directory in lab._directories) {
        directory.deleteSync(recursive: true);
      }
      SharedPreferencesStorePlatform.instance = previousStore;
      SharedPreferences.resetStatic();
      await SecureKeyStore.clear();
    });
    return lab;
  }

  SyncDevice device() => SyncDevice._(this);

  /// Runs [body] with every delay of a second or more under test control.
  Future<void> run(Future<void> Function() body) => timers.run(body);
}

class SyncDevice {
  SyncDevice._(this.lab);

  final SyncLab lab;
  final _store = InMemorySharedPreferencesStore.empty();
  late final Directory _directory = (() {
    final directory = Directory.systemTemp.createTempSync('sync-device-');
    lab._directories.add(directory);
    return directory;
  })();
  FakeAuthRepository? auth;
  ProviderContainer? _container;

  ProviderContainer get container => _container!;
  CloudSyncController get sync =>
      container.read(cloudSyncControllerProvider.notifier);
  CloudSyncState get status => container.read(cloudSyncControllerProvider);
  LedgerController get ledger => container.read(ledgerProvider.notifier);
  LedgerState get wallet => container.read(ledgerProvider);

  Future<SharedPreferences> get prefs => SharedPreferences.getInstance();
  Future<bool> get hasUnsyncedFlag async =>
      (await prefs).getBool('has_unsynced_changes') ?? false;

  /// Starts the app: signed in as [uid], in offline mode, or signed out.
  Future<void> start({String? uid, bool offlineMode = false}) async {
    await lab._running?.stop();
    lab._running = this;
    SharedPreferencesStorePlatform.instance = _store;
    SharedPreferences.resetStatic();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kUncategorizedRepairDoneKey, true);
    if (offlineMode) {
      await prefs.setString(AppModeStore.storageKey, AppMode.offline.name);
    }
    auth = FakeAuthRepository(
      currentUser: uid == null ? null : syntheticUser(uid),
    );
    _container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authRepositoryProvider.overrideWithValue(auth!),
        ledgerRepositoryProvider.overrideWithValue(
          LedgerRepository(
            localFile: () async =>
                File.fromUri(_directory.uri.resolve('wallet.json')),
          ),
        ),
      ],
    );
    container.read(cloudSyncControllerProvider);
    await until(
      () => container.read(ledgerLoadStateProvider).isReady,
      'the wallet to open',
    );
    // Queues behind the start-up maintenance, so it has finished after this.
    await ledger.acknowledgeUploadedVersion(-1);
    await ledger.acknowledgeUploadedVersion(-1);
  }

  /// Closes the app. Nothing in memory survives.
  Future<void> stop() async {
    if (_container == null) return;
    await ledger.flushPendingWrites();
    _container!.dispose();
    _container = null;
    if (lab._running == this) lab._running = null;
  }

  /// Damages both stored copies of the wallet while the app is closed, as a
  /// bad write or a downgrade would.
  Future<void> corruptStoredWallet() async {
    expect(_container, isNull, reason: 'stop the app first');
    SharedPreferencesStorePlatform.instance = _store;
    SharedPreferences.resetStatic();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('one_wallet_flutter.ledger.v1', '{"broken":');
    File.fromUri(_directory.uri.resolve('wallet.json'))
        .writeAsStringSync('not a wallet');
  }

  Future<void> signIn(String uid) async {
    auth!.signInUser = syntheticUser(uid);
    await container.read(authControllerProvider.notifier).signInWithGoogle();
    await connected();
  }

  /// Waits until the first exchange with the cloud has finished.
  Future<void> connected() =>
      until(() => status.bootstrapComplete && !busy, 'cloud sync to connect');

  bool get busy => const {
    CloudSyncPhase.checking,
    CloudSyncPhase.restoring,
    CloudSyncPhase.uploading,
  }.contains(status.phase);

  /// Lets the debounced upload, and any merge it triggers, finish.
  Future<void> synced() async {
    await ledger.flushPendingWrites();
    await until(() {
      if (!busy && !status.pendingUpload) return true;
      if (!busy && lab.timers.next != null) {
        lab.timers.elapse(const Duration(milliseconds: uploadDebounceMs));
      }
      return false;
    }, 'changes to reach the cloud');
    expect(await hasUnsyncedFlag, isFalse);
  }

  Future<void> until(bool Function() done, String what) async {
    final watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed > const Duration(seconds: 20)) {
        final state = _container == null ? null : status;
        fail(
          'Timed out waiting for $what. phase=${state?.phase}, '
          'error=${state?.errorDetails ?? state?.error}, '
          'timers=${lab.timers.pending}, requests=${lab.cloud.requests}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    // Let work that was queued by the last state change start.
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  Future<Account> addAccount(String name, {int openingMinor = 0}) =>
      ledger.upsertAccount(
        name: name,
        type: 'bank',
        currency: 'USD',
        openingBalanceMinor: openingMinor,
      );

  Future<TransactionRecord> spend(
    String accountId,
    int amountMinor, {
    String? id,
    String? notes,
    DateTime? on,
  }) => ledger.upsertTransaction(
    id: id,
    type: 'expense',
    accountId: accountId,
    amountMinor: amountMinor,
    notes: notes,
    occurredAt: on ?? DateTime(2025, 3, 14, 15, 9),
  );

  /// Entry id to minor-unit amount.
  Map<String, int> get entries => entriesOf(wallet);

  int balance(String accountId) => accountBalance(
    wallet,
    wallet.accounts.singleWhere((a) => a.id == accountId),
  ).amountMinor;
}

Map<String, int> entriesOf(LedgerState wallet) => {
  for (final t in wallet.transactions) t.id: t.amount.amountMinor,
};
