import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_metadata.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/account_deletion_api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _FailingWritePrefsStore extends SharedPreferencesStorePlatform {
  _FailingWritePrefsStore(this.failKeys);
  final Set<String> failKeys;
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
    if (failKeys.contains(key)) return false;
    data.remove(key);
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failKeys.contains(key)) return false;
    data[key] = value;
    return true;
  }
}

class _FailingDeleteFile implements File {
  _FailingDeleteFile(this._delegate);

  final File _delegate;

  @override
  String get path => _delegate.path;

  @override
  Future<bool> exists() async => true;

  @override
  Future<File> rename(String newPath) async {
    throw FileSystemException('Simulated rename failure', _delegate.path);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    throw FileSystemException('Simulated delete failure', _delegate.path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  group('PR 3 offline, sync & deletion atomicity regressions', () {
    test('P0-07: LedgerRepository.save() leaves SharedPreferences untouched if file write fails', () async {
      final tempDir = await Directory.systemTemp.createTemp('1w_pr3_save_');
      addTearDown(() => tempDir.delete(recursive: true));
      // Use a directory path where a file is expected so writeAsString fails.
      final badTarget = File(tempDir.path);
      final repo = LedgerRepository(localFile: () async => badTarget);

      const initial = LedgerState(
        version: 18,
        userId: 'local-user',
        preferences: LedgerPreferences(),
        accounts: [],
        categories: [],
        transactions: [],
        captureCandidates: [],
      );
      await expectLater(
        () => repo.save(initial),
        throwsA(isA<FileSystemException>()),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('one_wallet_flutter.ledger.v1'), isNull);
    });

    test('P0-07: LedgerRepository.clear() leaves SharedPreferences untouched if file delete fails', () async {
      final tempDir = await Directory.systemTemp.createTemp('1w_pr3_clear_');
      addTearDown(() => tempDir.delete(recursive: true));
      final target = File('${tempDir.path}/ledger.json');
      await target.writeAsString('{"keep":true}');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('one_wallet_flutter.ledger.v1', '{"keep":true}');

      // Use an injectable failing File so delete() fails deterministically on
      // POSIX (Linux/macOS) as well as Windows, where open handles still unlink.
      final repo = LedgerRepository(
        localFile: () async => _FailingDeleteFile(target),
      );
      await expectLater(
        () => repo.clear(),
        throwsA(isA<FileSystemException>()),
      );
      expect(prefs.getString('one_wallet_flutter.ledger.v1'), '{"keep":true}');
      expect(await target.exists(), isTrue);
    });

    test(
      'P1-12: hasWalletUserData detects every non-empty user data collection',
      () {
        const base = LedgerState(
          version: 18,
          userId: 'local-user',
          preferences: LedgerPreferences(),
          accounts: [],
          categories: [],
          transactions: [],
          captureCandidates: [],
        );
        expect(hasWalletUserData(base), isFalse);
        expect(
          hasWalletUserData(
            base.copyWith(
              preferences: const LedgerPreferences(savedTags: ['work']),
            ),
          ),
          isTrue,
        );
        expect(
          hasWalletUserData(
            base.copyWith(
              exchangeRates: [
                ExchangeRateRecord(
                  base: 'USD',
                  quote: 'EUR',
                  rate: 0.9,
                  asOfDate: DateTime(2026, 1, 1),
                ),
              ],
            ),
          ),
          isTrue,
        );
        expect(
          hasWalletUserData(
            base.copyWith(
              preferences: const LedgerPreferences(
                merchantCategoryRules: {'coffee shop': 'cat-food'},
              ),
            ),
          ),
          isTrue,
        );
        expect(
          LedgerState.isIncomingLedgerSafer(
            base.copyWith(
              accounts: const [
                Account(
                  id: 'a1',
                  name: 'Bank',
                  type: 'bank',
                  currency: 'USD',
                  openingBalance: Money(amountMinor: 100, currency: 'USD'),
                ),
              ],
            ),
            base,
          ),
          isFalse,
        );
      },
    );

    test('P1-22: CloudSyncMetadata.save() and clear() throw when SharedPreferences returns false', () async {
      final prev = SharedPreferencesStorePlatform.instance;
      SharedPreferencesStorePlatform.instance = _FailingWritePrefsStore({
        'flutter.one_wallet_flutter.cloud_sync.v1',
      });
      addTearDown(() => SharedPreferencesStorePlatform.instance = prev);
      const meta = CloudSyncMetadata(deviceId: 'dev-1');
      await expectLater(() => meta.save(), throwsA(isA<StateError>()));
      await expectLater(
        () => CloudSyncMetadata.clear(),
        throwsA(isA<StateError>()),
      );
    });

    test('P0-08: AccountDeletionRetryableFailureException is distinct from StateError', () {
      const ex = AccountDeletionRetryableFailureException('retry');
      expect(ex, isNot(isA<StateError>()));
    });

    test('P0-05 / P1-24 / P1-23 source guards', () {
      final syncSrc = File('lib/src/cloud_sync/cloud_sync_controller.dart')
          .readAsStringSync();
      // P0-05: overwriteCloudWithLocal must not regress committed metadata with adopted.save()
      expect(syncSrc.contains('await adopted.save();'), isFalse);
      // P1-24: circuit breaker applies to retry too
      expect(
        syncSrc.contains("if (reason == 'auto' || reason == 'retry')"),
        isTrue,
      );
      // P1-23: handleSignOut resets _autoMergeAttemptCount and _pendingRemotePull
      expect(syncSrc.contains('_autoMergeAttemptCount = 0;'), isTrue);
      expect(syncSrc.contains('_pendingRemotePull = false;'), isTrue);

      // P1-12: no duplicate private _hasWalletData logic
      final startupSrc = File('lib/src/startup/startup_state.dart')
          .readAsStringSync();
      final offlineSrc = File(
        'lib/src/offline_mode/offline_mode_controller.dart',
      ).readAsStringSync();
      expect(startupSrc.contains('hasWalletUserData(ledger)'), isTrue);
      expect(offlineSrc.contains('hasWalletUserData('), isTrue);
    });
  });
}
