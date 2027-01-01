// Fails every single preference write of every wallet-changing operation, one
// at a time, then restarts the app and checks what is on disk.
//
// The contract: an operation that reports an error leaves the wallet, its
// owner and its sync flags exactly as they were, and succeeds when retried.
// An operation that reports success has stored the complete new wallet.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_archive.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/data/local_ledger_snapshot.dart';
import 'package:one_wallet_flutter/src/data/uncategorized_repair.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _walletKey = 'one_wallet_flutter.ledger.v1';
const _unsyncedKey = 'has_unsynced_changes';
const _modifiedKey = 'last_local_modified_at';
const _ownerKey = 'last_active_user_id';
const _walletKeys = {_walletKey, _unsyncedKey, _modifiedKey, _ownerKey};

const _google = LedgerUserIdentity(
  userId: 'synthetic-google-user',
  email: 'synthetic@example.test',
);
const _otherGoogle = LedgerUserIdentity(userId: 'synthetic-other-user');

enum _FaultKind { returnsFalse, throws }

/// Preference store that fails the n-th write to a wallet key.
class _FaultyStore extends InMemorySharedPreferencesStore {
  _FaultyStore() : super.empty();

  final writes = <String>[];
  int? failAt;
  bool failEveryLaterWrite = false;
  _FaultKind kind = _FaultKind.returnsFalse;
  void Function()? beforeWalletWrite;

  void arm({int? at, _FaultKind? kind, bool persistent = false}) {
    writes.clear();
    failAt = at;
    this.kind = kind ?? _FaultKind.returnsFalse;
    failEveryLaterWrite = persistent;
  }

  bool _accepts(String prefixedKey) {
    final key = prefixedKey.replaceFirst('flutter.', '');
    if (!_walletKeys.contains(key)) return true;
    writes.add(key);
    final target = failAt;
    if (target == null) return true;
    final fails = failEveryLaterWrite
        ? writes.length >= target
        : writes.length == target;
    if (!fails) return true;
    if (kind == _FaultKind.throws) {
      throw const FileSystemException('Synthetic disk full');
    }
    return false;
  }

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_walletKey') beforeWalletWrite?.call();
    return _accepts(key) ? super.setValue(type, key, value) : false;
  }

  @override
  Future<bool> remove(String key) async =>
      _accepts(key) ? super.remove(key) : false;
}

LedgerState _seed(String owner) => emptyLedgerState(userId: owner).copyWith(
  accounts: const [
    Account(
      id: 'checking',
      name: 'Synthetic checking',
      type: 'bank',
      currency: 'USD',
      openingBalance: Money(amountMinor: 100000, currency: 'USD'),
    ),
    Account(
      id: 'savings',
      name: 'Synthetic savings',
      type: 'savings',
      currency: 'USD',
      openingBalance: Money(amountMinor: 5000, currency: 'USD'),
    ),
  ],
  transactions: [
    TransactionRecord(
      id: 'kept',
      type: 'income',
      status: 'cleared',
      source: 'manual',
      accountId: 'checking',
      amount: const Money(amountMinor: 1234, currency: 'USD'),
      baseAmount: const Money(amountMinor: 1234, currency: 'USD'),
      occurredAt: DateTime.utc(2025, 1, 2, 12),
    ),
    TransactionRecord(
      id: 'target',
      type: 'transfer',
      status: 'cleared',
      source: 'manual',
      accountId: 'checking',
      counterAccountId: 'savings',
      amount: const Money(amountMinor: 700, currency: 'USD'),
      baseAmount: const Money(amountMinor: 700, currency: 'USD'),
      counterAmount: const Money(amountMinor: 700, currency: 'USD'),
      occurredAt: DateTime.utc(2025, 1, 3, 12),
    ),
  ],
);

LedgerState _incoming(String owner) => _seed(owner).copyWith(
  transactions: [
    ..._seed(owner).transactions,
    TransactionRecord(
      id: 'from-backup',
      type: 'expense',
      status: 'cleared',
      source: 'manual',
      accountId: 'savings',
      amount: const Money(amountMinor: 55, currency: 'USD'),
      baseAmount: const Money(amountMinor: 55, currency: 'USD'),
      occurredAt: DateTime.utc(2025, 1, 4, 12),
    ),
  ],
);

class _Device {
  _Device(this.store, this.prefs, this.mirror);

  final _FaultyStore store;
  final SharedPreferences prefs;
  final File mirror;

  LedgerRepository get repository =>
      LedgerRepository(localFile: () async => mirror);

  static Future<_Device> create(LedgerUserIdentity owner) async {
    final directory = await Directory.systemTemp.createTemp('wallet-fault-');
    addTearDown(() => directory.delete(recursive: true));
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _FaultyStore();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final device = _Device(
      store,
      prefs,
      File.fromUri(directory.uri.resolve('wallet.json')),
    );
    await device.repository.save(_seed(owner.userId));
    // Store the normalised form so an untouched wallet re-saves byte for byte.
    await device.repository.save((await device.repository.load())!);
    await prefs.setBool(_unsyncedKey, false);
    await prefs.setString(_modifiedKey, '2025-01-03T12:00:00.000Z');
    await prefs.setString(_ownerKey, owner.userId);
    await prefs.setBool(kUncategorizedRepairDoneKey, true);
    return device;
  }

  /// Opens the wallet the way a cold start does: nothing but storage survives.
  Future<LedgerController> open(LedgerUserIdentity? user) async {
    await prefs.reload();
    final loaded = Completer<LedgerLoadState>();
    final controller = LedgerController(
      repository,
      initialUser: user,
      setLoadState: (state) {
        if (state.isReady && !loaded.isCompleted) loaded.complete(state);
      },
    );
    addTearDown(() {
      if (controller.mounted) controller.dispose();
    });
    final state = await loaded.future;
    expect(state.errorMessage, isNull, reason: 'the wallet must still open');
    await controller.flushMaintenance();
    return controller;
  }

  /// What a restart would find. SharedPreferences keeps rejected values in
  /// its in-process cache, so the cache is refreshed from the store first.
  Future<Map<String, Object?>> snapshot() async {
    await prefs.reload();
    return {
      for (final key in _walletKeys) key: prefs.get(key),
      'mirror': mirror.existsSync() ? mirror.readAsStringSync() : null,
    };
  }
}

extension on LedgerController {
  /// Waits for the queued startup maintenance without writing anything.
  Future<void> flushMaintenance() async {
    await acknowledgeUploadedVersion(-1);
  }
}

class _Operation {
  const _Operation(
    this.name, {
    required this.run,
    required this.expectedIds,
    this.owner = LedgerUserIdentity.localOwner,
    this.ownerAfter,
    this.erasesWallet = false,
  });

  final String name;
  final LedgerUserIdentity owner;
  final LedgerUserIdentity? ownerAfter;
  final bool erasesWallet;
  final Future<void> Function(LedgerController controller) run;

  /// Transaction ids after success. `csv-row` stands for one generated id.
  final Set<String> expectedIds;
}

final _operations = [
  _Operation(
    'add an expense',
    expectedIds: {'kept', 'target', 'added'},
    run: (c) => c.upsertTransaction(
      id: 'added',
      type: 'expense',
      accountId: 'checking',
      amountMinor: 250,
      occurredAt: DateTime.utc(2025, 1, 5, 12),
    ),
  ),
  _Operation(
    'add an expense while signed in',
    owner: _google,
    expectedIds: {'kept', 'target', 'added'},
    run: (c) => c.upsertTransaction(
      id: 'added',
      type: 'expense',
      accountId: 'checking',
      amountMinor: 250,
      occurredAt: DateTime.utc(2025, 1, 5, 12),
    ),
  ),
  _Operation(
    'delete a transfer',
    expectedIds: {'kept'},
    run: (c) => c.deleteTransaction('target'),
  ),
  _Operation(
    'permanently delete an account',
    expectedIds: {'kept'},
    run: (c) => c.deleteAccountPermanently('savings'),
  ),
  _Operation(
    'import CSV rows',
    expectedIds: {'kept', 'target', 'csv-row'},
    run: (c) => c.importWalletCsvRows([
      ParsedWalletCsvRow(
        rowNumber: 1,
        accountName: 'Synthetic checking',
        amount: const Money(amountMinor: 300, currency: 'USD'),
        type: 'expense',
        occurredAt: DateTime.utc(2025, 1, 6, 12),
      ),
    ]),
  ),
  _Operation(
    'restore a backup',
    expectedIds: {'kept', 'target', 'from-backup'},
    run: (c) => c.importArchive(
      encodeLedgerArchive(_incoming('local-user'), source: 'test'),
      force: true,
    ),
  ),
  _Operation(
    'apply a cloud restore',
    owner: _google,
    expectedIds: {'kept', 'target', 'from-backup'},
    run: (c) => c.restoreLedgerState(
      _incoming(_google.userId),
      expectedUserId: _google.userId,
    ),
  ),
  _Operation(
    'move the offline wallet to Google',
    ownerAfter: _google,
    expectedIds: {'kept', 'target'},
    run: (c) => c.adoptLocalWalletForOwner(_google),
  ),
  _Operation(
    'replace the offline wallet with the cloud wallet',
    ownerAfter: _google,
    erasesWallet: true,
    expectedIds: const {},
    run: (c) => c.resetLocalWalletForCloudOwner(_google),
  ),
  _Operation(
    'clear local data',
    erasesWallet: true,
    expectedIds: const {},
    run: (c) => c.clearLocalWallet(),
  ),
  _Operation(
    'sign out',
    owner: _google,
    erasesWallet: true,
    expectedIds: const {},
    run: (c) => c.clearSessionOnSignOut(),
  ),
];

Set<String> _ids(LedgerState state) => {
  for (final t in state.transactions) t.source == 'import' ? 'csv-row' : t.id,
};

Future<void> _expectCompleted(
  _Device device,
  _Operation operation,
  String where,
) async {
  final owner = operation.ownerAfter ?? operation.owner;
  final reopened = await device.open(owner);
  expect(
    _ids(reopened.state),
    operation.expectedIds,
    reason: '$where: the finished operation must be complete after a restart',
  );
  if (!operation.erasesWallet) {
    expect(reopened.state.userId, owner.userId, reason: where);
    expect(
      device.prefs.getString(_walletKey),
      device.mirror.readAsStringSync(),
      reason: '$where: the cache and the mirror file must agree',
    );
  }
  reopened.dispose();
}

void main() {
  for (final operation in _operations) {
    test('${operation.name}: no single failed write loses or half-applies the '
        'change', () async {
      final probe = await _Device.create(operation.owner);
      final probeController = await probe.open(operation.owner);
      probe.store.arm();
      await operation.run(probeController);
      final writes = [...probe.store.writes];
      expect(writes, isNotEmpty);
      probeController.dispose();
      await _expectCompleted(probe, operation, 'no fault');

      for (final kind in _FaultKind.values) {
        for (var at = 1; at <= writes.length; at++) {
          final where =
              '${operation.name}, write $at of ${writes.length} '
              '(${writes[at - 1]}) ${kind.name}';
          final device = await _Device.create(operation.owner);
          final controller = await device.open(operation.owner);
          final before = await device.snapshot();
          device.store.arm(at: at, kind: kind);

          Object? failure;
          try {
            await operation.run(controller);
          } catch (error) {
            failure = error;
          }
          final idsInMemory = _ids(controller.state);
          final ownerInMemory = controller.state.userId;
          device.store.arm();

          expect(failure, isNotNull, reason: '$where: must be reported');
          expect(idsInMemory, {
            'kept',
            'target',
          }, reason: '$where: the open app must not show the failed change');
          expect(ownerInMemory, operation.owner.userId, reason: where);
          expect(
            await device.snapshot(),
            before,
            reason: '$where: storage must be exactly as before',
          );

          controller.dispose();
          final reopened = await device.open(operation.owner);
          await operation.run(reopened);
          reopened.dispose();
          await _expectCompleted(device, operation, '$where, then retried');
        }
      }
    });
  }

  // When the disk stays full even the rollback writes fail, so flags may
  // drift. The wallet itself must still be the old or the new one.
  for (final operation in _operations.where((o) => !o.erasesWallet)) {
    test('${operation.name}: a disk that stays full keeps a whole '
        'wallet', () async {
      final probe = await _Device.create(operation.owner);
      final probeController = await probe.open(operation.owner);
      probe.store.arm();
      await operation.run(probeController);
      final writes = probe.store.writes.length;
      probeController.dispose();

      for (final kind in _FaultKind.values) {
        for (var at = 1; at <= writes; at++) {
          final where = '${operation.name}, full from write $at, ${kind.name}';
          final device = await _Device.create(operation.owner);
          final controller = await device.open(operation.owner);
          device.store.arm(at: at, kind: kind, persistent: true);
          await expectLater(
            operation.run(controller),
            throwsA(anything),
            reason: where,
          );
          controller.dispose();
          device.store.arm();
          await device.prefs.reload();

          final stored = decodeLocalLedgerSnapshot(
            device.prefs.getString(_walletKey)!,
          );
          expect(_ids(stored), {'kept', 'target'}, reason: where);
          expect(stored.accounts.length, 2, reason: where);
          expect(
            device.mirror.readAsStringSync(),
            device.prefs.getString(_walletKey),
            reason: '$where: the cache and the mirror file must agree',
          );
        }
      }
    });
  }

  test(
    'the startup-preferred cache commits before a new mirror is published',
    () async {
      final device = await _Device.create(LedgerUserIdentity.localOwner);
      final before = device.mirror.readAsStringSync();
      String? mirrorAtCacheWrite;
      device.store.beforeWalletWrite = () {
        mirrorAtCacheWrite = device.mirror.readAsStringSync();
      };
      final next = _incoming('local-user').copyWith(localRevision: 42);
      await device.repository.save(next);
      expect(mirrorAtCacheWrite, before);
      expect(
        device.mirror.readAsStringSync(),
        device.prefs.getString(_walletKey),
      );
      expect((await device.repository.load())!.localRevision, 42);
    },
  );

  test('an unwritable mirror file is reported and keeps the cached '
      'wallet', () async {
    final device = await _Device.create(LedgerUserIdentity.localOwner);
    final controller = await device.open(LedgerUserIdentity.localOwner);
    final before = await device.snapshot();
    // A directory in place of the temporary file makes the atomic write fail.
    final blocker = Directory('${device.mirror.path}.tmp');
    await blocker.create();

    await expectLater(
      controller.deleteTransaction('target'),
      throwsA(isA<FileSystemException>()),
    );
    expect(_ids(controller.state), {'kept', 'target'});
    expect(await device.snapshot(), before);

    await blocker.delete();
    await controller.deleteTransaction('target');
    controller.dispose();
    final reopened = await device.open(LedgerUserIdentity.localOwner);
    expect(_ids(reopened.state), {'kept'});
  });

  test('switching Google accounts never shows the old wallet to the new '
      'account, whichever write fails', () async {
    final probe = await _Device.create(_google);
    final probeController = await probe.open(_google);
    probe.store.arm();
    await probeController.setActiveUser(_otherGoogle);
    final writes = [...probe.store.writes];
    probeController.dispose();
    expect(writes, contains(_ownerKey));

    for (final kind in _FaultKind.values) {
      for (var at = 1; at <= writes.length; at++) {
        final where = 'write $at (${writes[at - 1]}) ${kind.name}';
        final device = await _Device.create(_google);
        final controller = await device.open(_google);
        device.store.arm(at: at, kind: kind);
        await expectLater(
          controller.setActiveUser(_otherGoogle),
          throwsA(anything),
          reason: where,
        );
        device.store.arm();
        expect(
          controller.state.userId == _otherGoogle.userId &&
              controller.state.transactions.isNotEmpty,
          isFalse,
          reason: where,
        );
        controller.dispose();

        final reopened = await device.open(_otherGoogle);
        expect(reopened.state.userId, _otherGoogle.userId, reason: where);
        expect(reopened.state.accounts, isEmpty, reason: where);
        expect(reopened.state.transactions, isEmpty, reason: where);
        reopened.dispose();
      }
    }
  });
}
