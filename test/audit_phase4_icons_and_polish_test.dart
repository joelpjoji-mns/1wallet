import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

(int width, int height) _readPngSize(File file) {
  final bytes = file.readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  // PNG IHDR width/height are big-endian uint32 at offsets 16 and 20.
  return (data.getUint32(16), data.getUint32(20));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  group('Phase 4 adaptive icons, P1/P2 edge fixes, and hygiene', () {
    test('All 43 adaptive icon XMLs declare monochrome layers and PNGs are 432x432', () {
      final xmls = Directory('android/app/src/main/res/mipmap-anydpi-v26')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.xml'))
          .toList();
      expect(xmls.length, 43);
      for (final xml in xmls) {
        expect(
          xml.readAsStringSync(),
          contains('<monochrome'),
          reason: '${xml.path} must declare <monochrome> for Android 13+',
        );
      }

      final altPngs = Directory('android/app/src/main/res/drawable-nodpi')
          .listSync()
          .whereType<File>()
          .where((f) => f.uri.pathSegments.last.startsWith('ic_alt_'))
          .toList();
      expect(altPngs.length, 84);
      for (final png in altPngs) {
        expect(_readPngSize(png), (
          432,
          432,
        ), reason: '${png.path} must be 432x432 xxxhdpi');
      }

      final notifLarge = File(
        'android/app/src/main/res/drawable-nodpi/ic_notification_large.png',
      );
      expect(notifLarge.existsSync(), isTrue);
      expect(_readPngSize(notifLarge), (192, 192));
    });

    test(
      'upsertAccount clear flags clear nullable credit card fields',
      () async {
        final controller = LedgerController(const LedgerRepository());
        addTearDown(controller.dispose);
        final created = await controller.upsertAccount(
          id: 'acc-card',
          name: 'Visa',
          type: 'credit_card',
          currency: 'USD',
          openingBalanceMinor: 0,
          creditLimit: const Money(amountMinor: 500000, currency: 'USD'),
          statementDay: 15,
          dueDay: 5,
          notifyDaysBeforeDue: 3,
          lastPaidBillMonth: '2026-12',
        );
        expect(created.statementDay, 15);
        expect(created.creditLimit?.amountMinor, 500000);

        final cleared = await controller.upsertAccount(
          id: created.id,
          name: created.name,
          type: created.type,
          currency: created.currency,
          clearCreditLimit: true,
          clearStatementDay: true,
          clearDueDay: true,
          clearNotifyDaysBeforeDue: true,
          clearLastPaidBillMonth: true,
        );
        expect(cleared.creditLimit, isNull);
        expect(cleared.statementDay, isNull);
        expect(cleared.dueDay, isNull);
        expect(cleared.notifyDaysBeforeDue, isNull);
        expect(cleared.lastPaidBillMonth, isNull);
      },
    );

    test('ledger_codec decodes untyped maps in openingBalances and futureGenerationRules', () {
      final decoded = decodeLedgerState(
        '{"version":18,"userId":"u1","preferences":{"futureGenerationRules":[{"id":"r1","kind":"recurring","enabled":true,"horizonDays":60}]},"accounts":[{"id":"a1","name":"Cash","type":"cash","currency":"USD","openingBalance":{"amountMinor":100,"currency":"USD"},"openingBalances":[{"amountMinor":100,"currency":"USD"},{"amountMinor":200,"currency":"EUR"}]}],"categories":[],"transactions":[],"captureCandidates":[]}',
      );
      expect(decoded.accounts.single.openingBalances.length, 2);
      expect(decoded.preferences.futureGenerationRules?.length, 1);
    });

    test('Repo-wide Phase 4 security, gating, release script, and deprecation guards', () {
      final handlers = File('mcp-host/src/handlers.ts').readAsStringSync();
      expect(handlers, contains('deletionRateLimiter'));
      expect(handlers, contains('del-req:'));
      expect(handlers, contains('del-status:'));

      final releaseScript = File('scripts/mobile-release-notes.mjs')
          .readAsStringSync();
      final reqIdx = releaseScript.indexOf('if (\n  requireChangelog');
      final fallbackIdx = releaseScript.indexOf(
        'Core ledger and transaction management enhancements',
      );
      expect(reqIdx, greaterThan(-1));
      expect(reqIdx, lessThan(fallbackIdx));

      final onboardingSrc = File(
        'lib/src/features/onboarding/onboarding_screen.dart',
      ).readAsStringSync();
      expect(
        onboardingSrc,
        contains('defaultTargetPlatform == TargetPlatform.android'),
      );

      final notifSvc = File('lib/src/services/notification_service.dart')
          .readAsStringSync();
      expect(notifSvc, contains("androidLargeIcon = 'ic_notification_large'"));

      final perfTest = File('integration_test/perf_timeline_test.dart')
          .readAsStringSync();
      expect(perfTest, contains('package:one_wallet_flutter/'));

      final backupSrc = File('lib/src/data/backup_codec.dart')
          .readAsStringSync();
      expect(backupSrc, contains('userId: targetUserId =='));

      final syncSrc = File('lib/src/cloud_sync/cloud_sync_controller.dart')
          .readAsStringSync();
      expect(syncSrc, contains('isCloudSyncVersionStable('));
      expect(syncSrc, contains("import 'cloud_backup_chunks.dart'"));
      expect(syncSrc, contains('decodeCloudBackupBytes('));
      final chunksSrc = File('lib/src/cloud_sync/cloud_backup_chunks.dart')
          .readAsStringSync();
      expect(chunksSrc, contains('64 * 1024 * 1024'));
    });
  });
}
