import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_write_guard.dart';
import 'package:one_wallet_flutter/src/utils/recurrence_utils.dart';

import '../bdd_context.dart';

void registerAuditSteps(BddContext context) {
  context.given(RegExp(r'^the repository configuration files are loaded$'), (
    _,
  ) async {
    expect(Directory('lib').existsSync(), isTrue);
  });

  context.then(
    RegExp(
      r'^AndroidManifest disables allowBackup and both backup XML rules exclude plaintext stores$',
    ),
    (_) async {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));
      const required = [
        'FlutterSharedPreferences.xml',
        'capture_queue.db',
        'capture_notification_tracker.xml',
        '1wallet_ledger_state.json',
        'HomeWidgetPreferences.xml',
        'wallet_widget_config.xml',
      ];
      for (final path in [
        'android/app/src/main/res/xml/widget_backup_rules.xml',
        'android/app/src/main/res/xml/widget_data_extraction_rules.xml',
      ]) {
        final xml = File(path).readAsStringSync();
        for (final entry in required) {
          expect(xml, contains(entry), reason: '$path must exclude $entry');
        }
      }
    },
  );

  context.then(
    RegExp(
      r'^SMS and notification receivers redact ignored rawText, set VISIBILITY_PRIVATE, and match whole words$',
    ),
    (_) async {
      final helperSrc = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/CaptureNotificationHelper.kt',
      ).readAsStringSync();
      expect(helperSrc, contains('VISIBILITY_PRIVATE'));
      expect(helperSrc, isNot(contains('word.length <= 3 ->')));
      for (final path in [
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/SmsReceiver.kt',
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/NotificationReceiver.kt',
      ]) {
        final src = File(path).readAsStringSync();
        expect(
          src,
          contains('CaptureNotificationHelper.showCaptureNotification('),
        );
        expect(src, contains('CaptureNotificationHelper.findMatchingWord('));
        expect(src, contains('privacyModeEnabled'));
        expect(src, isNot(contains('word.length <= 3 ->')));
        final ignoredMatch = RegExp(
          r'decision\s*=\s*"ignored"[\s\S]{0,250}rawText\s*=\s*(\w+)',
        ).firstMatch(src);
        expect(ignoredMatch?.group(1), 'null', reason: path);
      }
    },
  );

  context.then(
    RegExp(
      r'^ios-release workflow provides GOOGLE_WEB_CLIENT_ID, backend URLs, permissions, and analyze checks$',
    ),
    (_) async {
      final workflow = File('.github/workflows/ios-release.yml')
          .readAsStringSync();
      for (final key in [
        'GOOGLE_WEB_CLIENT_ID=',
        'FIREBASE_API_KEY=',
        'FIREBASE_PROJECT_ID=',
        'FIREBASE_APP_ID=',
        'FIREBASE_MESSAGING_SENDER_ID=',
        'FUNCTIONS_BASE_URL=',
        'MCP_BASE_URL=',
        'ACCOUNT_DELETION_BASE_URL=',
        'permissions:',
        'flutter analyze',
      ]) {
        expect(workflow, contains(key));
      }
    },
  );

  context.then(
    RegExp(
      r'^device permissions never routes to removed imports and every GlassAppBar disables automatic blur$',
    ),
    (_) async {
      final perms = File(
        'lib/src/features/settings/device_permissions_screen.dart',
      ).readAsStringSync();
      expect(perms, isNot(contains("'/imports'")));
      expect(perms, isNot(contains('"/imports"')));

      final files = Directory('lib/src')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in files) {
        final content = file.readAsStringSync();
        for (final match in RegExp(r'\bGlassAppBar\s*\(').allMatches(content)) {
          final end = (match.start + 600).clamp(0, content.length);
          final snippet = content.substring(match.start, end);
          expect(
            snippet,
            contains('backgroundColor: Colors.transparent'),
            reason: file.path,
          );
          expect(
            snippet,
            contains('surfaceStyle: GlassAppBarSurfaceStyle.transparent'),
            reason: file.path,
          );
          expect(
            snippet,
            contains('automaticSurfaceVisibility: false'),
            reason: file.path,
          );
        }
      }
    },
  );

  context.then(
    RegExp(
      r'^MainActivity validates internal routes and configures FLAG_SECURE$',
    ),
    (_) async {
      final src = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(src, contains('FLAG_SECURE'));
      expect(src, contains('sanitizeInternalRoute'));
      expect(src, contains('setSecureWindow'));
    },
  );

  context.then(
    RegExp(
      r'^both MCP packages require Node 24\+, override jwks-rsa to 3\.2\.2, keep jose below 6, and share identical core files$',
    ),
    (_) async {
      // Firebase deploys `nodejs${engines.node}`, so functions need a bare
      // major; mcp-host deploys to Vercel and accepts a range.
      const expectedNodeEngine = {
        'mcp-host': '>=24',
        'firebase/functions': '24',
      };
      for (final dir in ['mcp-host', 'firebase/functions']) {
        final pkg = jsonDecode(
          File('$dir/package.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final engines = pkg['engines'] as Map<String, dynamic>?;
        final overrides = pkg['overrides'] as Map<String, dynamic>?;
        expect(
          engines?['node'],
          expectedNodeEngine[dir],
          reason: '$dir engines.node',
        );
        expect(overrides?['jwks-rsa'], '3.2.2', reason: '$dir overrides');

        final lock = jsonDecode(
          File('$dir/package-lock.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final packages = lock['packages'] as Map<String, dynamic>;
        for (final entry in packages.entries) {
          if (RegExp(r'(^|/)jose$').hasMatch(entry.key)) {
            final version =
                (entry.value as Map<String, dynamic>)['version'] as String;
            final major = int.parse(version.split('.').first);
            expect(major, lessThan(6), reason: '$dir ${entry.key}=$version');
          }
        }
      }
      final mcpPkg = jsonDecode(
        File('mcp-host/package.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(mcpPkg['main'], 'lib/src/cli.js');
      for (final file in [
        'mcp-tokens.ts',
        'wallet-snapshot.ts',
        'mcp-server.ts',
        'mcp-firestore.ts',
      ]) {
        final hashA = sha256.convert(
          File('mcp-host/src/$file').readAsBytesSync(),
        );
        final hashB = sha256.convert(
          File('firebase/functions/src/$file').readAsBytesSync(),
        );
        expect(hashA, hashB, reason: '$file must match byte-for-byte');
      }
    },
  );

  context.then(
    RegExp(
      r'^equal cloudRevision with a newer peer timestamp does not trigger a false pull$',
    ),
    (_) async {
      final result = shouldPullCloudSnapshot(
        hasLocalUserData: true,
        hasUnsyncedLocalChanges: true,
        cloudUpdatedAt: DateTime.utc(2026, 12, 25, 12, 10),
        localModifiedAt: DateTime.utc(2026, 12, 25, 12, 2),
        cloudRevision: 5,
        lastKnownCloudRevision: 5,
        cloudLastWriterDeviceId: 'device-a',
        localDeviceId: 'device-b',
      );
      expect(result, isFalse);
    },
  );

  context.then(
    RegExp(
      r'^advancing monthly recurrence with days -1 and 1 from January 31 lands on February 1$',
    ),
    (_) async {
      final next = advanceRecurrenceCursor(
        current: DateTime(2026, 1, 31, 9, 0),
        frequency: 'monthly',
        daysOfMonth: const [-1, 1],
      );
      expect(next.year, 2026);
      expect(next.month, 2);
      expect(next.day, 1);
    },
  );
}
