import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/data/ledger_merge.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/utils/recurrence_utils.dart';

import 'offline_mode_fakes.dart';

class _ProfileAuthRepository extends FakeAuthRepository {
  _ProfileAuthRepository({super.currentUser});

  String? lastUpdatedDisplayName;

  @override
  Future<void> updateDisplayName(String displayName) async {
    lastUpdatedDisplayName = displayName;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LedgerProvidersConfig.disableAutoBackup = true;
  });

  tearDown(() {
    LedgerProvidersConfig.disableAutoBackup = false;
  });

  group('Repo-wide security & CI config invariants', () {
    test('AndroidManifest and backup rules exclude plaintext wallet and capture stores', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));

      final requiredExclusions = [
        'FlutterSharedPreferences.xml',
        'capture_queue.db',
        'capture_notification_tracker.xml',
        '1wallet_ledger_state.json',
        'HomeWidgetPreferences.xml',
        'wallet_widget_config.xml',
      ];
      for (final filePath in [
        'android/app/src/main/res/xml/widget_backup_rules.xml',
        'android/app/src/main/res/xml/widget_data_extraction_rules.xml',
      ]) {
        final xml = File(filePath).readAsStringSync();
        for (final target in requiredExclusions) {
          expect(
            xml,
            contains(target),
            reason: '$filePath must exclude $target',
          );
        }
      }
    });

    test('Native SMS and notification receivers never persist rawText for ignored messages and honor privacyMode', () {
      final helperSrc = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/CaptureNotificationHelper.kt',
      ).readAsStringSync();
      expect(
        helperSrc,
        contains('VISIBILITY_PRIVATE'),
        reason: 'CaptureNotificationHelper.kt must set VISIBILITY_PRIVATE on capture notifications',
      );
      expect(
        helperSrc,
        isNot(contains('word.length <= 3 ->')),
        reason: 'CaptureNotificationHelper.kt must apply word-boundary matching to all single words',
      );
      for (final filePath in [
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/SmsReceiver.kt',
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/NotificationReceiver.kt',
      ]) {
        final src = File(filePath).readAsStringSync();
        expect(
          src,
          contains('decision = "ignored"'),
          reason: '$filePath must retain ignored diagnostic marker',
        );
        expect(
          src,
          contains('CaptureNotificationHelper.showCaptureNotification('),
          reason:
              '$filePath must delegate notifications to CaptureNotificationHelper (which sets VISIBILITY_PRIVATE)',
        );
        for (final matcher in [
          'findMatchingTriggerWord',
          'findMatchingIgnoreWord',
        ]) {
          expect(
            src,
            contains('CaptureNotificationHelper.$matcher('),
            reason:
                '$filePath must delegate $matcher to CaptureNotificationHelper',
          );
        }
        expect(
          src,
          contains('privacyModeEnabled'),
          reason: '$filePath must honor privacyModeEnabled',
        );
        final ignoredBlock = RegExp(
          r'decision\s*=\s*"ignored"[\s\S]{0,250}rawText\s*=\s*(\w+)',
        ).firstMatch(src);
        expect(
          ignoredBlock?.group(1),
          'null',
          reason: '$filePath must not persist rawText on ignored messages',
        );
        expect(
          src,
          isNot(contains('word.length <= 3 ->')),
          reason:
              '$filePath must apply word-boundary matching to all single words',
        );
      }
    });

    test(
      'native trigger and ignore matchers use shared whole-word matching',
      () {
        final helper = File(
          'android/app/src/main/kotlin/com/joelpjoji/one/wallet/CaptureNotificationHelper.kt',
        ).readAsStringSync();
        for (final matcher in [
          'findMatchingTriggerWord',
          'findMatchingIgnoreWord',
        ]) {
          expect(
            helper,
            matches(
              RegExp('fun $matcher\\([^}]*?findMatchingWord\\(', dotAll: true),
            ),
            reason: '$matcher must use the shared whole-word matcher',
          );
        }
      },
    );

    test('ios-release.yml provides GOOGLE_WEB_CLIENT_ID and backend base URLs required by assertProductionReady', () {
      final workflow = File('.github/workflows/ios-release.yml')
          .readAsStringSync();
      for (final key in [
        'GOOGLE_WEB_CLIENT_ID',
        'FIREBASE_API_KEY',
        'FIREBASE_PROJECT_ID',
        'FIREBASE_APP_ID',
        'FIREBASE_MESSAGING_SENDER_ID',
        'MCP_BASE_URL',
        'ACCOUNT_DELETION_BASE_URL',
      ]) {
        expect(
          workflow,
          contains('$key='),
          reason: 'ios-release.yml must write $key into config.env',
        );
      }
      expect(workflow, contains('permissions:'));
      expect(workflow, contains('flutter analyze'));
    });

    test(
      'device_permissions_screen.dart does not push removed /imports route',
      () {
        final src = File(
          'lib/src/features/settings/device_permissions_screen.dart',
        ).readAsStringSync();
        expect(src, isNot(contains("'/imports'")));
        expect(src, isNot(contains('"/imports"')));
      },
    );

    test(
      'feature_guides_screen.dart covers notification-capture guide preview',
      () {
        final src = File(
          'lib/src/features/onboarding/feature_guides_screen.dart',
        ).readAsStringSync();
        expect(
          src.contains("case 'notification-capture':") ||
              src.contains("'notification-capture' =>"),
          isTrue,
        );
      },
    );

    test('MainActivity sanitizes external routes and enforces FLAG_SECURE', () {
      final src = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(src, contains('FLAG_SECURE'));
      expect(src, contains('sanitizeInternalRoute'));
      expect(src, contains('setSecureWindow'));
    });

    test(
      'sms_capture_screen.dart disables timeframe tap cleanly while scanning',
      () {
        final src = File('lib/src/features/capture/sms_capture_screen.dart')
            .readAsStringSync();
        expect(src, isNot(contains('_isScanning ? () {}')));
      },
    );

    test(
      'feedback_screen.dart no longer uses stale hardcoded 2.2.89 fallback',
      () {
        final src = File('lib/src/features/settings/feedback_screen.dart')
            .readAsStringSync();
        expect(src, isNot(contains('2.2.89')));
      },
    );

    test('release metadata versions stay synchronized across pubspec, mcp-host, release-please, and app_update_provider', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final versionMatch = RegExp(
        r'^version:\s*([^\s+]+)\+(\d+)',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(versionMatch, isNotNull);
      final versionName = versionMatch!.group(1)!;
      final versionCode = versionMatch.group(2)!;

      final mcpPkg = jsonDecode(
        File('mcp-host/package.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(mcpPkg['version'], versionName);

      final mcpLock = jsonDecode(
        File('mcp-host/package-lock.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(mcpLock['version'], versionName);
      expect(
        (mcpLock['packages'] as Map<String, dynamic>)['']['version'],
        versionName,
      );

      final pwaPkg = jsonDecode(
        File('pwa/package.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(pwaPkg['version'], versionName);

      final pwaLock = jsonDecode(
        File('pwa/package-lock.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(pwaLock['version'], versionName);
      expect(
        (pwaLock['packages'] as Map<String, dynamic>)['']['version'],
        versionName,
      );

      final manifest = jsonDecode(
        File('.release-please-manifest.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(manifest['.'], versionName);

      final changelog = File('CHANGELOG.md').readAsStringSync();
      expect(changelog, contains('## [$versionName]'));

      final updateProvider = File(
        'lib/src/features/updates/app_update_provider.dart',
      ).readAsStringSync();
      final firstEntry = updateProvider.indexOf('kBuiltInReleaseHistory');
      final firstBlock = updateProvider.substring(firstEntry, firstEntry + 600);
      expect(firstBlock, contains("versionName: '$versionName'"));
      expect(firstBlock, contains('versionCode: $versionCode'));

      final whatsNew = File('distribution/whatsnew/whatsnew-en-US')
          .readAsStringSync();
      final versionedNotes = File(
        'android/fastlane/metadata/android/en-US/changelogs/$versionCode.txt',
      ).readAsStringSync();
      final defaultNotes = File(
        'android/fastlane/metadata/android/en-US/changelogs/default.txt',
      ).readAsStringSync();
      expect(whatsNew.trim(), isNotEmpty);
      expect(whatsNew.trim().length, lessThanOrEqualTo(500));
      expect(versionedNotes.trim(), whatsNew.trim());
      expect(defaultNotes.trim(), whatsNew.trim());

      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('ONEWALLET_REQUIRE_RELEASE_SIGNING'));
      expect(gradle, contains('GradleException'));
    });
  });

  group('Auth isolation regressions', () {
    test('authenticated display name update never leaks into localDisplayName across signOut', () async {
      final prefs = await SharedPreferences.getInstance();
      final modeStore = AppModeStore(prefs);
      const alice = AuthUser(
        id: 'uid-alice',
        email: 'alice@example.test',
        displayName: 'Alice Original',
      );
      final repo = _ProfileAuthRepository(currentUser: alice);
      final controller = AuthController(repo, appModeStore: modeStore);
      await Future<void>.delayed(Duration.zero);

      await controller.updateDisplayName('Alice Custom');
      expect(repo.lastUpdatedDisplayName, 'Alice Custom');
      expect(controller.state.user?.displayName, 'Alice Custom');
      expect(modeStore.localDisplayName, isNull);

      await controller.signOut();
      expect(controller.state.phase, AuthPhase.signedOut);
      expect(controller.state.user, isNull);
      expect(controller.state.localDisplayName, isNull);
      expect(modeStore.localDisplayName, isNull);
      controller.dispose();
    });

    test('AuthState.profileUser never overrides a signed-in Google user name with stale localDisplayName', () {
      const state = AuthState(
        phase: AuthPhase.signedIn,
        googleSignInAvailable: true,
        user: AuthUser(
          id: 'uid-bob',
          email: 'bob@example.test',
          displayName: 'Bob Real',
        ),
        localDisplayName: 'Stale Alice',
      );
      expect(state.profileUser?.displayName, 'Bob Real');
    });
  });

  group('Sync & recurrence regressions', () {
    test('shouldPullCloudSnapshot ignores clock skew when both sides carry equal cloudRevision', () {
      final pull = shouldPullCloudSnapshot(
        hasLocalUserData: true,
        hasUnsyncedLocalChanges: true,
        cloudUpdatedAt: DateTime.utc(2026, 12, 25, 12, 10),
        localModifiedAt: DateTime.utc(2026, 12, 25, 12, 2),
        cloudRevision: 5,
        lastKnownCloudRevision: 5,
        cloudLastWriterDeviceId: 'device-a',
        localDeviceId: 'device-b',
      );
      expect(pull, isFalse);

      final pullWhenAhead = shouldPullCloudSnapshot(
        hasLocalUserData: true,
        hasUnsyncedLocalChanges: true,
        cloudUpdatedAt: DateTime.utc(2026, 12, 25, 12, 0),
        localModifiedAt: DateTime.utc(2026, 12, 25, 12, 10),
        cloudRevision: 6,
        lastKnownCloudRevision: 5,
        cloudLastWriterDeviceId: 'device-a',
        localDeviceId: 'device-b',
      );
      expect(pullWhenAhead, isTrue);
    });

    test('mergeLedgerStates merges automation rules, merchant rules, notification sets, and UTC FX dedupe', () {
      final nowUtc = DateTime.utc(2026, 6, 1, 10, 0);
      final nowLocalOffset = DateTime(2026, 6, 1, 10, 0).toLocal();
      final fxUtc = ExchangeRateRecord(
        base: 'USD',
        quote: 'INR',
        rate: 83.0,
        asOfDate: nowUtc,
      );
      final fxSameInstant = ExchangeRateRecord(
        base: 'usd',
        quote: 'inr',
        rate: 83.0,
        asOfDate: nowUtc.toLocal(),
      );
      final cloud = LedgerState(
        version: 1,
        userId: 'u1',
        accounts: const [],
        categories: const [],
        transactions: const [],
        captureCandidates: const [],
        exchangeRates: [fxUtc],
        preferences: const LedgerPreferences(
          merchantCategoryRules: {'coffee': 'cat-food'},
          readNotificationIds: ['n1'],
          loanPriorityIds: ['loan-1'],
        ),
      );
      const local = LedgerState(
        version: 1,
        userId: 'u1',
        accounts: [],
        categories: [],
        transactions: [],
        captureCandidates: [],
        exchangeRates: [],
        preferences: LedgerPreferences(
          merchantCategoryRules: {
            'coffee': 'cat-override',
            'uber': 'cat-travel',
          },
          readNotificationIds: ['n1', 'n2'],
          dismissedNotificationIds: ['d1'],
          loanPriorityIds: ['loan-1', 'loan-2'],
          automationRules: [
            AutomationRule(
              id: 'rule-1',
              name: 'Tag travel',
              keywords: ['uber'],
              addTags: ['travel'],
            ),
          ],
        ),
      );
      final merged = mergeLedgerStates(
        cloud: cloud,
        local: local.copyWith(
          exchangeRates: [
            fxSameInstant,
            ExchangeRateRecord(
              base: 'EUR',
              quote: 'INR',
              rate: 90.0,
              asOfDate: nowLocalOffset,
            ),
          ],
        ),
      );
      expect(merged.exchangeRates, hasLength(2));
      expect(merged.preferences.merchantCategoryRules['coffee'], 'cat-food');
      expect(merged.preferences.merchantCategoryRules['uber'], 'cat-travel');
      expect(merged.preferences.readNotificationIds, ['n1', 'n2']);
      expect(merged.preferences.dismissedNotificationIds, ['d1']);
      expect(merged.preferences.loanPriorityIds, ['loan-1', 'loan-2']);
      expect(merged.preferences.automationRules.map((r) => r.id), ['rule-1']);
    });

    test('advanceRecurrenceCursor sorts -1 last-day sentinel after positive daysOfMonth', () {
      final jan31 = DateTime(2026, 1, 31, 9, 0);
      final next = advanceRecurrenceCursor(
        current: jan31,
        frequency: 'monthly',
        daysOfMonth: const [-1, 1],
      );
      expect(next.year, 2026);
      expect(next.month, 2);
      expect(next.day, 1);

      final afterFeb1 = advanceRecurrenceCursor(
        current: next,
        frequency: 'monthly',
        daysOfMonth: const [-1, 1],
      );
      expect(afterFeb1.month, 2);
      expect(afterFeb1.day, 28);
    });
  });

  group('LedgerController currency & attachment regressions', () {
    test('mergeTransactions rejects mixed currencies and card_payment/loan_repayment, and formats JPY without /100', () async {
      final controller = LedgerController(const LedgerRepository());
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);

      await controller.upsertAccount(
        id: 'acc-jpy',
        name: 'Yen Wallet',
        type: 'cash',
        currency: 'JPY',
        openingBalanceMinor: 5000,
      );
      await controller.upsertAccount(
        id: 'acc-card',
        name: 'Card',
        type: 'credit_card',
        currency: 'JPY',
        openingBalanceMinor: 0,
      );

      final jpy1 = await controller.upsertTransaction(
        id: 'tx-j1',
        type: 'expense',
        accountId: 'acc-jpy',
        amountMinor: 500,
        name: 'Ramen',
        tags: const ['food'],
      );
      final jpy2 = await controller.upsertTransaction(
        id: 'tx-j2',
        type: 'expense',
        accountId: 'acc-jpy',
        amountMinor: 300,
        name: 'Tea',
        tags: const ['drink'],
      );
      final usd = await controller.upsertTransaction(
        id: 'tx-u1',
        type: 'expense',
        accountId: 'acc-jpy',
        amountMinor: 100,
        originalAmountMinor: 100,
        originalCurrency: 'USD',
        name: 'App',
      );
      // Force a mixed-currency transaction directly into state to verify guard.
      controller.state = controller.state.copyWith(
        transactions: controller.state.transactions
            .map(
              (t) => t.id == usd.id
                  ? t.copyWith(
                      amount: const Money(amountMinor: 100, currency: 'USD'),
                    )
                  : t,
            )
            .toList(),
      );
      final cardPay = await controller.upsertTransaction(
        id: 'tx-cp1',
        type: 'card_payment',
        accountId: 'acc-jpy',
        counterAccountId: 'acc-card',
        amountMinor: 200,
      );

      await expectLater(
        () => controller.mergeTransactions(transactionIds: {jpy1.id, usd.id}),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        () =>
            controller.mergeTransactions(transactionIds: {jpy1.id, cardPay.id}),
        throwsA(isA<ArgumentError>()),
      );

      final merged = await controller.mergeTransactions(
        transactionIds: {jpy1.id, jpy2.id},
      );
      expect(merged.amount.amountMinor, 800);
      expect(merged.tags, containsAll(['food', 'drink']));
      expect(merged.notes, isNot(contains('5.0')));
      expect(merged.notes, isNot(contains('3.0')));
    });

    test('addAttachment and removeAttachment preserve tags, postMode, and recurrence fields', () async {
      final controller = LedgerController(const LedgerRepository());
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);

      await controller.upsertAccount(
        id: 'acc-1',
        name: 'Checking',
        type: 'bank',
        currency: 'USD',
        openingBalanceMinor: 10000,
      );
      final tx = await controller.upsertTransaction(
        id: 'tx-rec',
        type: 'expense',
        status: 'scheduled',
        accountId: 'acc-1',
        amountMinor: 1500,
        tags: const ['bills', 'utilities'],
        recurrenceFrequency: 'monthly',
        recurrenceInterval: 2,
        recurrenceDaysOfMonth: const [1, -1],
        recurrenceLimit: 12,
        postMode: 'auto',
      );

      const att = TransactionAttachment(
        id: 'att-1',
        name: 'receipt.jpg',
        uri: 'file:///tmp/receipt.jpg',
        source: 'file',
      );
      await controller.addAttachment(tx.id, att);
      final withAtt = controller.state.transactions.firstWhere(
        (t) => t.id == tx.id,
      );
      expect(withAtt.attachments, hasLength(1));
      expect(withAtt.tags, ['bills', 'utilities']);
      expect(withAtt.recurrenceInterval, 2);
      expect(withAtt.recurrenceDaysOfMonth, [1, -1]);
      expect(withAtt.recurrenceLimit, 12);
      expect(withAtt.postMode, 'auto');

      await controller.removeAttachment(tx.id, att.id);
      final withoutAtt = controller.state.transactions.firstWhere(
        (t) => t.id == tx.id,
      );
      expect(withoutAtt.attachments, isEmpty);
      expect(withoutAtt.tags, ['bills', 'utilities']);
      expect(withoutAtt.recurrenceInterval, 2);
      expect(withoutAtt.recurrenceDaysOfMonth, [1, -1]);
      expect(withoutAtt.recurrenceLimit, 12);
      expect(withoutAtt.postMode, 'auto');
    });

    test('FirebaseEnv.accountDeletionBaseUrl falls back to MCP_BASE_URL without recursion', () {
      final src = File('lib/src/config/firebase_env.dart').readAsStringSync();
      expect(src, contains("accountDeletionBaseUrl =>"));
      expect(src, contains("_value('ACCOUNT_DELETION_BASE_URL')"));
      expect(src, contains("_value('MCP_BASE_URL')"));
      final mcpGetter = src.substring(
        src.indexOf('get mcpBaseUrl =>'),
        src.indexOf('get mcpServerUrl'),
      );
      expect(mcpGetter, isNot(contains('accountDeletionBaseUrl')));
    });
  });
}
