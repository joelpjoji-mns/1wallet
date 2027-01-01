import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/backup_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_mode_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('User-scoped local backup filenames', () {
    const joel = LedgerUserIdentity(
      userId: 'uid-joel-1',
      email: 'joel@example.com',
      displayName: 'Joel Thomas',
    );

    bool revealsOwner(String name) =>
        name.contains('@') ||
        name.toLowerCase().contains('joel') ||
        name.contains('uid-joel-1');

    test('CORE-07 backup file names never contain name, email or user id', () {
      final suffix = buildUserBackupFileSuffix(userId: joel.userId);

      expect(suffix, backupOwnerTag('uid-joel-1'));
      expect(suffix, matches(RegExp(r'^u[0-9a-f]{16}$')));
      expect(buildUserBackupFileSuffix(userId: 'uid-2'), isNot(suffix));
      for (final variant in ['', 'previous', 'safety', 'pre_upgrade']) {
        final name = buildAutoBackupFileName(suffix: suffix, variant: variant);
        expect(revealsOwner(name), isFalse, reason: name);
        expect(name, endsWith('_$suffix.onewallet'));
      }
      final testDate = DateTime(2026, 11, 1);
      expect(
        buildManualBackupFileName(date: testDate),
        '1wallet_backup_2026-11-01.onewallet',
      );
      expect(
        buildManualBackupFileName(date: testDate, encrypted: false),
        '1wallet_unencrypted_export_2026-11-01.json',
      );
    });

    test('older name and email file names stay discoverable', () {
      final suffixes = buildCandidateUserBackupSuffixes(
        userId: joel.userId,
        email: joel.email,
        displayName: joel.displayName,
      );
      expect(suffixes.first, backupOwnerTag('uid-joel-1'));
      expect(
        suffixes,
        containsAll([
          'Joel_Thomas_joel@example.com',
          'joel@example.com',
          'Joel_Thomas',
          'uid-joel-1',
        ]),
      );
    });

    test('the offline owner keeps the unsuffixed file name', () {
      expect(buildUserBackupFileSuffix(userId: 'local-user'), isEmpty);
      expect(
        buildAutoBackupFileName(
          suffix: buildUserBackupFileSuffix(userId: 'local-user'),
        ),
        '1wallet_auto_backup.onewallet',
      );
    });

    test('CORE-07 auto-backups use opaque names and rename older named files', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await SecureKeyStore.clear();
      LedgerProvidersConfig.disableAutoBackup = true;
      final dir = Directory.systemTemp.createTempSync('opaque_backup_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ledger = emptyLedgerState(userId: joel.userId).copyWith(
        accounts: const [
          Account(
            id: 'acc-a',
            name: 'Fake Savings',
            type: 'bank',
            currency: 'INR',
            openingBalance: Money(amountMinor: 100000, currency: 'INR'),
            color: Colors.teal,
            sortOrder: 1,
          ),
        ],
      );
      final controller = LedgerController(
        MemoryLedgerRepository(ledger),
        initialState: ledger,
        initialUser: joel,
      );
      addTearDown(controller.dispose);
      await controller.flushPendingWrites();
      final legacy = File(
        '${dir.path}/1wallet_auto_backup_previous_Joel_Thomas_joel@example.com.onewallet',
      )..writeAsStringSync(await encodeDeviceBackup(ledger));

      await controller.writeAutoBackupToDirectoryForTesting(dir, ledger);

      final names = dir
          .listSync()
          .map((file) => file.uri.pathSegments.last)
          .toList();
      expect(legacy.existsSync(), isFalse);
      expect(names, hasLength(2));
      for (final name in names) {
        expect(revealsOwner(name), isFalse, reason: name);
      }
      final found = await controller.getLatestAutoBackupFile(
        searchDirectoriesOverride: [dir.path],
      );
      expect(found, isNotNull);
      expect(revealsOwner(found!.path.split('/').last), isFalse);
    });

    test('a backup written by an older version is still found', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await SecureKeyStore.clear();
      final dir = Directory.systemTemp.createTempSync('legacy_backup_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ledger = emptyLedgerState(userId: joel.userId);
      final controller = LedgerController(
        MemoryLedgerRepository(ledger),
        initialState: ledger,
        initialUser: joel,
      );
      addTearDown(controller.dispose);
      await controller.flushPendingWrites();
      final legacy = File(
        '${dir.path}/1wallet_auto_backup_Joel_Thomas_joel@example.com.onewallet',
      )..writeAsStringSync(await encodeDeviceBackup(ledger));

      final found = await controller.getLatestAutoBackupFile(
        searchDirectoriesOverride: [dir.path],
      );

      expect(found?.path, legacy.path);
    });
  });

  group('Sign-out and cross-account isolation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LedgerProvidersConfig.disableAutoBackup = true;
    });

    test(
      'clearSessionOnSignOut wipes active local ledger and unsynced flags',
      () async {
        const repo = LedgerRepository();
        const userA = LedgerUserIdentity(
          userId: 'user-a',
          email: 'usera@example.com',
          displayName: 'User A',
        );

        final ready = Completer<void>();
        final controller = LedgerController(
          repo,
          setLoadState: (state) {
            if (state.isReady && !ready.isCompleted) ready.complete();
          },
          initialUser: userA,
        );
        addTearDown(controller.dispose);
        await ready.future;

        final testDate = DateTime(2026, 11, 1);
        expect(
          controller.defaultManualBackupFileName(date: testDate),
          '1wallet_backup_2026-11-01.onewallet',
        );

        await controller.createStarterWallet(
          userId: 'user-a',
          accountName: 'User A Checking',
          currency: 'INR',
          accountColor: Colors.blue,
          openingBalanceMinor: 50000,
        );

        expect(controller.state.userId, 'user-a');
        expect(controller.state.accounts, isNotEmpty);

        await controller.clearSessionOnSignOut();

        expect(controller.state.userId, 'local-user');
        expect(controller.state.accounts, isEmpty);
        expect(controller.state.transactions, isEmpty);

        final persistedAfterSignOut = await repo.load();
        expect(persistedAfterSignOut, isNull);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('has_unsynced_changes'), isNull);
        expect(prefs.getString('last_local_modified_at'), isNull);
        expect(prefs.getString('last_active_user_id'), isNull);
      },
    );

    test(
      'switching to a different user discards previous user persisted ledger',
      () async {
        const repo = LedgerRepository();
        // Seed SharedPreferences with User A's wallet
        final userALedger = emptyLedgerState(userId: 'user-a').copyWith(
          accounts: const [
            Account(
              id: 'acc-a',
              name: 'User A Private Account',
              type: 'bank',
              currency: 'INR',
              openingBalance: Money(amountMinor: 100000, currency: 'INR'),
              color: Colors.teal,
              sortOrder: 1,
            ),
          ],
        );
        await repo.save(userALedger);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('last_active_user_id', 'user-a');
        await prefs.setBool('has_unsynced_changes', true);

        // Now User B signs in
        const userB = LedgerUserIdentity(
          userId: 'user-b',
          email: 'userb@example.com',
          displayName: 'User B',
        );
        final ready = Completer<void>();
        final controller = LedgerController(
          repo,
          setLoadState: (state) {
            if (state.isReady && !ready.isCompleted) ready.complete();
          },
          initialUser: userB,
        );
        addTearDown(controller.dispose);
        await ready.future;

        expect(controller.state.userId, 'user-b');
        expect(controller.state.accounts, isEmpty);
        expect(prefs.getBool('has_unsynced_changes'), isNull);
        expect(prefs.getString('last_active_user_id'), 'user-b');
      },
    );

    test(
      'importArchive rejects backup from a different account unless forced',
      () async {
        const repo = LedgerRepository();
        const userA = LedgerUserIdentity(
          userId: 'user-a',
          email: 'usera@example.com',
          displayName: 'User A',
        );
        const userB = LedgerUserIdentity(
          userId: 'user-b',
          email: 'userb@example.com',
          displayName: 'User B',
        );

        final ready = Completer<void>();
        final controllerA = LedgerController(
          repo,
          setLoadState: (state) {
            if (state.isReady && !ready.isCompleted) ready.complete();
          },
          initialUser: userA,
        );
        addTearDown(controllerA.dispose);
        await ready.future;

        await controllerA.createStarterWallet(
          userId: 'user-a',
          accountName: 'User A Savings',
          currency: 'INR',
          accountColor: Colors.indigo,
          openingBalanceMinor: 25000,
        );
        final archiveFromA = controllerA.exportArchive();
        await controllerA.clearSessionOnSignOut();

        // User B logs in and attempts to import User A's archive
        await controllerA.setActiveUser(userB);
        await expectLater(
          controllerA.importArchive(archiveFromA),
          throwsA(predicate((e) => e.toString().contains('different account'))),
        );
        expect(controllerA.state.accounts, isEmpty);

        // Force restore succeeds and re-stamps userId to User B
        await controllerA.importArchive(archiveFromA, force: true);
        expect(controllerA.state.userId, 'user-b');
        expect(controllerA.state.accounts.single.name, 'User A Savings');
      },
    );
  });
}
