import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/offline_mode/offline_mode_controller.dart';
import 'package:one_wallet_flutter/src/startup/startup_state.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';

const _uid = 'google-uid-1';
const _user = AuthUser(
  id: _uid,
  email: 'owner@example.com',
  provider: 'google.com',
);
const _card = '4111 1111 1111 1111';
final _context = SecureKeyStore.fieldContext('acc-card', 'number');

Future<LedgerState> _walletSealedFor(String owner) async {
  final secret = await SecureKeyStore.encrypt(
    _card,
    userId: owner,
    context: _context,
  );
  final base = sampleLedgerState().copyWith(userId: owner);
  return base.copyWith(
    accounts: [
      for (final account in base.accounts)
        account.id == 'acc-card'
            ? account.copyWith(encryptedDetails: {'number': secret})
            : account,
    ],
  );
}

/// Opens the card number the way the secure details screen does: with the
/// wallet's current owner.
Future<String> _readCard(LedgerState ledger) => SecureKeyStore.decrypt(
  ledger.accounts
      .firstWhere((account) => account.id == 'acc-card')
      .encryptedDetails!['number']!,
  userId: ledger.userId,
  context: _context,
);

class _PreloadedRepository extends MemoryLedgerRepository {
  _PreloadedRepository(super.saved);

  @override
  LedgerState? loadSync(SharedPreferences preferences) => saved;
}

Future<ProviderContainer> _container({
  required Map<String, Object> prefs,
  required FakeAuthRepository auth,
  required MemoryLedgerRepository store,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final preferences = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      authRepositoryProvider.overrideWithValue(auth),
      ledgerRepositoryProvider.overrideWithValue(store),
      offlineUpgradeCloudGatewayProvider.overrideWithValue(
        FakeUpgradeGateway(),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await SecureKeyStore.clear();
  });

  group('SYN-3 claiming a device wallet re-keys its secure fields', () {
    test('an interrupted upgrade finished at startup', () async {
      final store = MemoryLedgerRepository(
        await _walletSealedFor(localOwnerId),
      );
      final container = await _container(
        prefs: {
          AppModeStore.storageKey: AppMode.offline.name,
          'last_active_user_id': _uid,
        },
        auth: FakeAuthRepository(currentUser: _user),
        store: store,
      );
      container.listen(startupStateProvider, (_, _) {});
      for (
        var i = 0;
        i < 200 && container.read(ledgerProvider).userId != _uid;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      expect(container.read(authControllerProvider).user?.id, _uid);
      final ledger = container.read(ledgerProvider);
      expect(ledger.userId, _uid);
      expect(await _readCard(ledger), _card);
      expect(store.saved?.userId, _uid);
      expect(await _readCard(store.saved!), _card);
    });

    test('a signed-in cold start that preloads an offline wallet', () async {
      final store = _PreloadedRepository(await _walletSealedFor(localOwnerId));
      final container = await _container(
        prefs: {'last_active_user_id': _uid},
        auth: FakeAuthRepository(currentUser: _user),
        store: store,
      );
      expect(container.read(authControllerProvider).user?.id, _uid);
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      final ledger = container.read(ledgerProvider);
      expect(ledger.userId, _uid);
      expect(await _readCard(ledger), _card);
      expect(await _readCard(store.saved!), _card);
    });

    test('committing an unowned wallet for a signed-in account', () async {
      final container = await _container(
        prefs: const {},
        auth: FakeAuthRepository(currentUser: _user),
        store: MemoryLedgerRepository(),
      );
      final notifier = container.read(ledgerProvider.notifier);
      await notifier.flushPendingWrites();

      await notifier.restoreLedgerState(await _walletSealedFor(localOwnerId));

      final ledger = container.read(ledgerProvider);
      expect(ledger.userId, _uid);
      expect(await _readCard(ledger), _card);
    });

    test('offline mode claiming a legacy unowned wallet', () async {
      final store = MemoryLedgerRepository(await _walletSealedFor(''));
      final container = await _container(
        prefs: {AppModeStore.storageKey: AppMode.offline.name},
        auth: FakeAuthRepository(),
        store: store,
      );
      final notifier = container.read(ledgerProvider.notifier);
      await notifier.flushPendingWrites();

      expect(await notifier.claimForLocalOwner(), isTrue);

      final ledger = container.read(ledgerProvider);
      expect(ledger.userId, localOwnerId);
      expect(await _readCard(ledger), _card);
      expect(await _readCard(store.saved!), _card);
    });

    test('upgrading a legacy unowned offline wallet to Google', () async {
      final store = MemoryLedgerRepository(await _walletSealedFor(''));
      final container = await _container(
        prefs: {AppModeStore.storageKey: AppMode.offline.name},
        auth: FakeAuthRepository(signInUser: _user),
        store: store,
      );
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      await container
          .read(offlineModeControllerProvider.notifier)
          .startGoogleUpgrade();

      expect(
        container.read(offlineModeControllerProvider).stage,
        OfflineUpgradeStage.completed,
      );
      final ledger = container.read(ledgerProvider);
      expect(ledger.userId, _uid);
      expect(await _readCard(ledger), _card);
    });
  });

  test('SYN-3 every wallet owner change goes through rekeyLedgerForOwner', () {
    // Each entry is safe without a re-key, for the reason given.
    const allowed = <String, Set<String>>{
      'backup_codec.dart': {
        // rekeyLedgerForOwner itself, after re-encrypting every field.
        'ledger.copyWith(userId: targetUserId',
      },
      'ledger_providers.dart': {
        // Sync preload: only taken when the wallet has no sealed fields.
        'candidate.copyWith(userId: initialIdentity.userId',
        // Backup import: decodeBackup already wrapped fields for the owner.
        'incoming.copyWith(userId: active.userId',
      },
      'cloud_sync_controller.dart': {
        // Another account's wallet; unclaimed wallets are re-keyed above it.
        'localLedger.copyWith(userId: userId',
        // Cloud snapshots of this same account.
        'cloudLedger.copyWith(userId: userId',
        // CloudSyncMetadata, not a wallet.
        'currentMetadata.copyWith(userId: userId',
        'metadata.copyWith(userId: userId',
        'metadata.copyWith(userId: user.id',
        // Fingerprint of the sync baseline; the copy is never stored.
        'ledger.copyWith(userId: userId',
      },
      'offline_mode_controller.dart': {
        // Cloud snapshot of the account being upgraded to.
        'cloud!.ledger.copyWith(userId: user.id',
      },
    };
    final stamp = RegExp(
      r"""([\w!.]+)\.copyWith\(\s*userId:\s*([\w.]+|'[^']*'|"[^"]*")""",
    );
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final name = file.uri.pathSegments.last;
      for (final match in stamp.allMatches(file.readAsStringSync())) {
        final site = '${match[1]}.copyWith(userId: ${match[2]}';
        if (!(allowed[name]?.contains(site) ?? false)) {
          offenders.add('$name: $site');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Changing a wallet owner must re-key its secure fields with '
          'rekeyLedgerForOwner, or they can no longer be opened.',
    );
  });
}
