import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/capture/message_parser.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';

void main() {
  group('Phase 3 BDD & unit regression tests', () {
    test('Given a v2-encrypted accountNumber or deleted card, matchAccountForStatement ignores both', () {
      const state = LedgerState(
        version: 18,
        userId: 'u1',
        preferences: LedgerPreferences(),
        accounts: [
          Account(
            id: 'acc-deleted',
            name: 'Old Card',
            type: 'credit_card',
            currency: 'INR',
            cardLast4: '4321',
            openingBalance: Money(amountMinor: 0, currency: 'INR'),
            isDeleted: true,
          ),
          Account(
            id: 'acc-encrypted',
            name: 'Cipher Card',
            type: 'credit_card',
            currency: 'INR',
            openingBalance: Money(amountMinor: 0, currency: 'INR'),
            encryptedDetails: {'accountNumber': 'v2:abc12345678904321'},
          ),
        ],
        categories: [],
        transactions: [],
        captureCandidates: [],
      );

      const notice = BillStatementNotice(
        rawText: 'Statement generated for card ending 4321 due Rs 1500',
        last4: '4321',
      );
      expect(matchAccountForStatement(state, notice), isNull);
    });

    test('Given a Phase 3 codebase, security/parity/hygiene invariants stay enforced', () {
      final loansSrc = File('lib/src/features/loans/loans_screen.dart')
          .readAsStringSync();
      expect(
        loansSrc,
        contains('prefs.forecastEmergencyCashMinor % baseMinors == 0'),
      );

      final recurringSrc = File(
        'lib/src/features/recurring/recurring_screen.dart',
      ).readAsStringSync();
      expect(
        recurringSrc,
        contains("firstActiveCategory(state, preferred: 'emi')?.id"),
      );

      final addRecordSrc = File(
        'lib/src/features/transactions/add_record_screen.dart',
      ).readAsStringSync();
      expect(
        addRecordSrc,
        contains("categoryById(state, 'cat-credit-card-payment')?.id"),
      );

      final providersSrc = File('lib/src/data/ledger_providers.dart')
          .readAsStringSync();
      expect(providersSrc, contains('String? expectedOwner'));
      expect(
        providersSrc,
        contains('if (active == null || !active.ownsDeviceWallet)'),
      );

      final offlineSrc = File(
        'lib/src/offline_mode/offline_mode_controller.dart',
      ).readAsStringSync();
      expect(offlineSrc, contains('int _upgradeGeneration = 0;'));
      expect(offlineSrc, contains('Could not finish saving your local wallet'));

      final syncSrc = File('lib/src/cloud_sync/cloud_sync_controller.dart')
          .readAsStringSync();
      expect(syncSrc, contains('int _bootstrapFailureCount = 0;'));
      expect(syncSrc, contains('Duration(seconds: 15 * (1 << shift))'));

      final glassSrc = File(
        'lib/src/features/settings/glass_effect_screen.dart',
      ).readAsStringSync();
      expect(glassSrc, isNot(contains('_commitTimer')));

      final themeSubSrc = File('lib/src/features/settings/theme_subpages.dart')
          .readAsStringSync();
      expect(themeSubSrc, isNot(contains('_commitTimer')));

      final themeModeSrc = File(
        'lib/src/features/settings/theme_mode_screen.dart',
      ).readAsStringSync();
      expect(
        themeModeSrc,
        contains('ledgerProvider.select((s) => s.preferences)'),
      );

      final attachSrc = File(
        'lib/src/features/transactions/attachment_thumbnail.dart',
      ).readAsStringSync();
      expect(attachSrc, isNot(contains("uri.startsWith('http://')")));

      final widgetsNewSrc = File('lib/src/features/home/home_widgets_new.dart')
          .readAsStringSync();
      expect(widgetsNewSrc, contains("period.replaceAll('_', ' ')"));

      final homeWidgetsSrc = File('lib/src/features/home/home_widgets.dart')
          .readAsStringSync();
      expect(homeWidgetsSrc, contains('subAbsTotal'));

      final nativeSnapSrc = File('lib/src/services/native_widget_snapshot.dart')
          .readAsStringSync();
      expect(
        nativeSnapSrc,
        contains('String.fromCharCode(weekday.runes.first)'),
      );

      final notifReceiver = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/NotificationReceiver.kt',
      ).readAsStringSync();
      expect(
        notifReceiver,
        contains('lockscreenVisibility = Notification.VISIBILITY_PRIVATE'),
      );
      expect(notifReceiver, isNot(contains('getLaunchIntentForPackage')));

      final mainActivity = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(
        mainActivity,
        matches(
          RegExp(
            r'runOnUiThread \{\s*if \(isDestroyed \|\| isFinishing\) return@runOnUiThread',
          ),
        ),
      );
      expect(mainActivity, contains('Intent.makeRestartActivityTask(target)'));
      expect(mainActivity, isNot(contains('Process.killProcess(')));

      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      final packagingStart = gradle.indexOf('packaging {');
      final packagingBlock = gradle.substring(
        packagingStart,
        gradle.indexOf('\n    }', packagingStart) + 6,
      );
      expect(packagingBlock, isNot(contains('testOptions')));

      final gitignore = File('.gitignore').readAsStringSync();
      for (final pat in [
        '*.jks',
        '*.pem',
        'key.properties',
        'service-account.json',
      ]) {
        expect(gitignore, contains(pat));
      }

      final iosUnsigned = File('.github/workflows/ios-unsigned-ipa.yml')
          .readAsStringSync();
      expect(iosUnsigned, isNot(contains('--config-only || true')));
      expect(iosUnsigned, contains('env:'));

      final mcpHandlers = File('mcp-host/src/handlers.ts').readAsStringSync();
      expect(
        mcpHandlers,
        contains(
          'ipRateLimiter.consume(`mcp-ip:\${clientIp}`, payload.length - 1)',
        ),
      );

      final mcpSnap = File('mcp-host/src/wallet-snapshot.ts')
          .readAsStringSync();
      final fnSnap = File('firebase/functions/src/wallet-snapshot.ts')
          .readAsStringSync();
      expect(mcpSnap, fnSnap);
      expect(mcpSnap, contains('invalid_loan_kind'));
      expect(mcpSnap, contains('invalid_status_transition'));
      expect(mcpSnap, contains('* 1e12'));

      final pwaSel = File('pwa/src/lib/ledgerSelectors.ts').readAsStringSync();
      expect(pwaSel, contains('export function isHiddenInterest('));
    });
  });
}
