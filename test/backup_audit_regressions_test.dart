import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/data/backup_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_archive.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/backup_export_reminder.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/utils/secure_key_store.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';

const _card = '4111 1111 1111 1111';
final _ctx = SecureKeyStore.fieldContext('acc-card', 'number');

String _legacyCipher(String plain) => enc.Encrypter(
  enc.AES(
    enc.Key.fromUtf8('my32lengthsupersecretkey12345678'),
    mode: enc.AESMode.sic,
  ),
).encrypt(plain, iv: enc.IV(Uint8List(16))).base64;

LedgerState _withCard(String owner, String value) {
  final base = sampleLedgerState();
  return base.copyWith(
    userId: owner,
    accounts: [
      for (final account in base.accounts)
        account.id == 'acc-card'
            ? account.copyWith(
                encryptedDetails: {
                  'number': value,
                  'lastStatementCurrency': 'INR',
                },
              )
            : account,
    ],
  );
}

String _cardValue(LedgerState ledger) => ledger.accounts
    .firstWhere((a) => a.id == 'acc-card')
    .encryptedDetails!['number']!;

Future<String> _readCard(LedgerState ledger) => SecureKeyStore.decrypt(
  _cardValue(ledger),
  userId: ledger.userId,
  context: _ctx,
);

Future<LedgerController> _offline(MemoryLedgerRepository repository) async {
  final ledger = LedgerController(
    repository,
    initialState: repository.saved,
    initialUser: LedgerUserIdentity.localOwner,
  );
  addTearDown(ledger.dispose);
  await ledger.flushPendingWrites();
  await ledger.flushPendingWrites();
  return ledger;
}

/// A new phone or a reinstall: the device keys are gone.
Future<void> _newPhone() => SecureKeyStore.clear();

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SecureKeyStore.clear();
  });

  test('CORE-05 a password-protected export restores secure details on a '
      'new phone, legacy-key fields included', () async {
    final wallet = _withCard(localOwnerId, _legacyCipher(_card));
    final backup = await encodePortableBackup(wallet, 'fixture-pw');
    await _newPhone();

    final ledger = await _offline(MemoryLedgerRepository());
    await ledger.importArchive(backup, passphrase: 'fixture-pw');

    expect(_cardValue(ledger.state), startsWith('v2:'));
    expect(await _readCard(ledger.state), _card);
  });

  test('CORE-05 unreadable secure details are named and never imported as '
      'plaintext', () async {
    final garbage = _legacyCipher('\u0001\u0002binary');
    final wallet = _withCard(localOwnerId, garbage);

    expect(await findUnreadableSecureAccounts(wallet), ['Axis Credit Card']);
    final backup = await encodePortableBackup(wallet, 'fixture-pw');
    final ledger = await _offline(MemoryLedgerRepository());
    await ledger.importArchive(backup, passphrase: 'fixture-pw');

    final details = ledger.state.accounts
        .firstWhere((a) => a.id == 'acc-card')
        .encryptedDetails!;
    expect(details.containsKey('number'), isFalse);
    expect(details['lastStatementCurrency'], 'INR');
  });

  test('CORE-07 the unencrypted export leaves secure details out', () async {
    final wallet = _withCard(
      localOwnerId,
      await SecureKeyStore.encrypt(_card, userId: localOwnerId, context: _ctx),
    );
    final ledger = await _offline(MemoryLedgerRepository(wallet));

    final restored = decodeLedgerArchive(ledger.exportArchive());
    final details = restored.accounts
        .firstWhere((a) => a.id == 'acc-card')
        .encryptedDetails!;
    expect(details.keys, ['lastStatementCurrency']);
  });

  test('CORE-16 legacy fields migrate once to v2 and the migration is '
      'idempotent', () async {
    final wallet = _withCard(localOwnerId, _legacyCipher(_card));

    final migrated = await migrateLegacySecureFields(wallet);
    expect(_cardValue(migrated), startsWith('v2:'));
    expect(await _readCard(migrated), _card);
    expect(
      identical(await migrateLegacySecureFields(migrated), migrated),
      true,
    );

    final garbage = _withCard(localOwnerId, _legacyCipher('\u0001\u0002'));
    expect(identical(await migrateLegacySecureFields(garbage), garbage), true);
  });

  test('CORE-16 the wallet migrates legacy fields in the background after '
      'loading and saves them', () async {
    final repository = MemoryLedgerRepository(
      _withCard(localOwnerId, _legacyCipher(_card)),
    );
    final ledger = await _offline(repository);

    expect(_cardValue(ledger.state), startsWith('v2:'));
    expect(_cardValue(repository.saved!), startsWith('v2:'));
    expect(await _readCard(ledger.state), _card);
  });

  test('old backup formats still restore', () async {
    final wallet = _withCard(localOwnerId, _legacyCipher(_card));
    final formats = {
      'plain archive': encodeLedgerArchive(wallet),
      'device v2 auto-backup': await encodeDeviceBackup(wallet),
    };
    for (final MapEntry(key: label, value: source) in formats.entries) {
      final ledger = await _offline(MemoryLedgerRepository());
      await ledger.importArchive(source);
      expect(await _readCard(ledger.state), _card, reason: label);
    }

    final owner = await rekeyLedgerForOwner(wallet, 'google-uid-1');
    final preUpgrade = await encodeDeviceBackup(owner);
    final restored = await decodeBackup(
      preUpgrade,
      targetUserId: 'google-uid-1',
      rewrapForImport: true,
    );
    expect(await _readCard(restored), _card, reason: 'pre-upgrade backup');
  });

  test('restore errors are clear and leave the wallet unchanged', () async {
    final wallet = _withCard(localOwnerId, _legacyCipher(_card));
    final repository = MemoryLedgerRepository(wallet);
    final ledger = await _offline(repository);
    final before = ledger.state;
    final portable = await encodePortableBackup(wallet, 'right');
    final device = await encodeDeviceBackup(wallet);
    await _newPhone();

    for (final (source, passphrase, message) in [
      (portable, 'wrong', 'Wrong password'),
      (portable.substring(0, portable.length ~/ 2), 'right', 'damaged'),
      (device, null, 'only be restored on the phone'),
    ]) {
      Object? error;
      try {
        await ledger.importArchive(source, passphrase: passphrase, force: true);
      } catch (e) {
        error = e;
      }
      expect(describeRestoreError(error!), contains(message));
      expect(
        describeRestoreError(error),
        endsWith('Your wallet was not changed.'),
      );
      expect(identical(ledger.state, before), isTrue);
      expect(identical(repository.saved, before), isTrue);
    }
  });

  test('CORE-06 the export reminder is due when it matters', () {
    final now = DateTime(2026, 6, 1);
    bool due(PortableExportRecord record, int revision) =>
        isPortableExportReminderDue(
          record,
          currentRevision: revision,
          now: now,
        );
    final recent = PortableExportRecord(
      exportedAt: now.subtract(const Duration(days: 2)),
      revision: 100,
    );

    expect(due(PortableExportRecord.none, 1), isTrue);
    expect(due(recent, 110), isFalse);
    expect(due(recent, 150), isTrue);
    expect(due(recent, 90), isTrue, reason: 'wallet was replaced');
    expect(
      due(
        PortableExportRecord(
          exportedAt: now.subtract(const Duration(days: 31)),
          revision: 100,
        ),
        100,
      ),
      isTrue,
    );
    expect(
      due(PortableExportRecord(dismissedAt: now.subtract(_day)), 1),
      isFalse,
    );
    expect(
      due(PortableExportRecord(dismissedAt: now.subtract(_day * 8)), 1),
      isTrue,
    );
  });
}

const _day = Duration(days: 1);
