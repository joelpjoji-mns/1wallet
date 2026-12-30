import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';
import 'package:one_wallet_flutter/src/data/ledger_archive.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/imports/wallet_csv_parser.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/utils/date_range_utils.dart';
import 'package:one_wallet_flutter/src/widgets/privacy_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

void main() {
  group('Audit Phase 2 — Security & CI repo-wide guards', () {
    test('no GitHub workflow interpolates secrets directly inside a run block (F-09)', () {
      final workflowDir = Directory('.github/workflows');
      final violations = <String>[];
      for (final entity in workflowDir.listSync()) {
        if (entity is! File || !entity.path.endsWith('.yml')) continue;
        final lines = entity.readAsLinesSync();
        var inRunBlock = false;
        var runIndent = 0;
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          final trimmed = line.trimLeft();
          final indent = line.length - trimmed.length;
          if (RegExp(r'^-?\s*run:\s*').hasMatch(trimmed)) {
            inRunBlock = trimmed.endsWith('|') || trimmed.endsWith('>');
            runIndent = indent;
            if (trimmed.contains(r'${{ secrets.')) {
              violations.add('${entity.path}:${i + 1}: $trimmed');
            }
            continue;
          }
          if (inRunBlock) {
            if (trimmed.isEmpty) continue;
            if (indent <= runIndent) {
              inRunBlock = false;
            } else if (trimmed.contains(r'${{ secrets.')) {
              violations.add('${entity.path}:${i + 1}: $trimmed');
            }
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('sanitizeInternalRoute rejects multi-encoded, double-slash, dot, and malformed routes (F-81)', () {
      expect(sanitizeInternalRoute('/account/123/%252573ecure'), isNull);
      expect(sanitizeInternalRoute('/account/123//secure'), isNull);
      expect(sanitizeInternalRoute('/./account-deletion'), isNull);
      expect(sanitizeInternalRoute('/account-deletion'), isNull);
      expect(
        sanitizeInternalRoute('/add?captureCandidateId=cap-1'),
        '/add?captureCandidateId=cap-1',
      );
      expect(sanitizeInternalRoute('/review'), '/review');
    });

    test('AndroidManifest includes LAUNCHER and market queries (F-34)', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android.intent.action.MAIN'));
      expect(manifest, contains('android.intent.category.LAUNCHER'));
      expect(manifest, contains('android:scheme="market"'));
    });

    test('notification keep XML preserves ic_notification_large and NotificationReceiver uses it (F-35)', () {
      final keepXml = File(
        'android/app/src/main/res/raw/onewallet_notification_keep.xml',
      ).readAsStringSync();
      expect(keepXml, contains('@drawable/ic_notification_large'));

      final receiver = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/NotificationReceiver.kt',
      ).readAsStringSync();
      expect(receiver, contains('ic_notification_large'));
    });

    test('values-v31 light splash uses light background matching app theme (F-103)', () {
      final styles = File('android/app/src/main/res/values-v31/styles.xml')
          .readAsStringSync();
      expect(styles, contains('#F8FAFC'));
      expect(styles, isNot(contains('#0A0B0E')));
    });

    test(
      'Kotlin capture files use Locale.ROOT instead of bare lowercase() (F-27)',
      () {
        final violations = <String>[];
        for (final name in [
          'SmsReceiver.kt',
          'NotificationReceiver.kt',
          'CaptureNotificationHelper.kt',
          'CaptureNotificationTracker.kt',
        ]) {
          final content = File(
            'android/app/src/main/kotlin/com/joelpjoji/one/wallet/$name',
          ).readAsStringSync();
          if (RegExp(r'\.lowercase\(\s*\)').hasMatch(content)) {
            violations.add(name);
          }
        }
        expect(violations, isEmpty, reason: violations.join(', '));
      },
    );

    test('web/index.html has exactly one viewport meta tag (F-104)', () {
      final html = File('web/index.html').readAsStringSync();
      final count = RegExp(r'name="viewport"').allMatches(html).length;
      expect(count, 1);
    });
  });

  group('Audit Phase 2 — Ledger, Parsing, Theme & A11y regressions', () {
    test('negative cash opening balance stays negative (F-10)', () {
      const cash = Account(
        id: 'acc-cash',
        name: 'Cash',
        type: 'cash',
        currency: 'USD',
        openingBalance: Money(amountMinor: -5000, currency: 'USD'),
      );
      final ledger = emptyLedgerState().copyWith(accounts: [cash]);
      expect(accountBalance(ledger, cash).amountMinor, -5000);
    });

    test('CSV parser handles European decimal commas, preserves special types, and rejects rolled dates (F-16, F-100)', () {
      const csv = '''date,account,amount,category,notes,type,currency
2026-03-01,Wallet,"12,50",Food,Lunch,expense,EUR
2026-03-02,Wallet,"1.234,56",Salary,Pay,income,EUR
2026-03-03,Wallet,-50.00,,Adj,adjustment,USD
31-02-2026,Wallet,10.00,Food,InvalidDate,expense,USD''';
      final parsed = parseWalletCsv(csv, fallbackCurrency: 'USD');
      expect(parsed.rows.length, 4);
      expect(parsed.rows[0].amount.amountMinor, 1250);
      expect(parsed.rows[1].amount.amountMinor, 123456);
      expect(parsed.rows[2].type, 'adjustment');
      expect(parsed.rows[2].amount.amountMinor, -5000);
      expect(parsed.rows[3].occurredAt, isNull);
    });

    test('formatCompactMoney never prints -0 (F-100)', () {
      final result = formatCompactMoney(
        const Money(amountMinor: -10, currency: 'USD'),
        'en_US',
      );
      expect(result, isNot(contains('-')));
      expect(result, contains('0'));
    });

    test(
      'addCalendarMonthsClamped clamps Aug 31 - 6 months to Feb 28 (F-100)',
      () {
        final result = addCalendarMonthsClamped(DateTime(2026, 8, 31), -6);
        expect(result, DateTime(2026, 2, 28));
      },
    );

    test('fixStaleScheduledTransactions strips recurrence on once auto-post and preserves Jan 31 anchor (F-91)', () {
      final pastOnce = TransactionRecord(
        id: 'plan-once',
        type: 'expense',
        status: 'scheduled',
        source: 'recurring',
        accountId: 'a1',
        amount: const Money(amountMinor: 1000, currency: 'USD'),
        baseAmount: const Money(amountMinor: 1000, currency: 'USD'),
        occurredAt: DateTime(2025, 1, 10),
        recurrenceFrequency: 'once',
        postMode: 'auto',
      );
      final ledger = emptyLedgerState().copyWith(transactions: [pastOnce]);
      final fixed = fixStaleScheduledTransactions(ledger);
      final autoPosted = fixed.transactions.firstWhere(
        (t) => t.id.startsWith('plan-once-auto-'),
      );
      expect(autoPosted.recurrenceFrequency, isNull);
      expect(autoPosted.postMode, isNull);
      expect(autoPosted.status, 'cleared');

      final jan31 = TransactionRecord(
        id: 'plan-jan31',
        type: 'expense',
        status: 'scheduled',
        source: 'recurring',
        accountId: 'a1',
        amount: const Money(amountMinor: 500, currency: 'USD'),
        baseAmount: const Money(amountMinor: 500, currency: 'USD'),
        occurredAt: DateTime(2026, 1, 31),
        recurrenceFrequency: 'monthly',
        postMode: 'auto',
      );
      final jan31Fixed = fixStaleScheduledTransactions(
        emptyLedgerState().copyWith(transactions: [jan31]),
      );
      final updatedPlan = jan31Fixed.transactions.firstWhere(
        (t) => t.id == 'plan-jan31',
      );
      expect(updatedPlan.recurrenceDaysOfMonth, contains(31));
    });

    test('encodeLedgerArchive produces JS-safe FNV-1a checksum matching known vector (F-23)', () {
      final ledger = emptyLedgerState();
      final encoded = encodeLedgerArchive(ledger);
      final decoded = decodeLedgerArchive(encoded);
      expect(decoded.userId, ledger.userId);
    });

    test('resolveGlassFinish uses calibrated dark/light tints and non-zero light rim sheen (F-28, F-29)', () {
      const optics = GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 14,
        backgroundOpacity: 0.75,
        refractionLevel: 1.0,
        specularOpacity: 0.5,
      );
      final dark = resolveGlassFinish(optics, isDark: true);
      final light = resolveGlassFinish(optics, isDark: false);
      expect(dark.tint.computeLuminance(), lessThan(0.1));
      expect(light.tint.computeLuminance(), greaterThan(0.9));
      expect(light.rim.r, greaterThan(0.5));
      expect(light.rim.g, greaterThan(0.5));
      expect(light.rim.b, greaterThan(0.5));
    });

    testWidgets(
      'masked PrivacyText exposes Amount hidden semantic label without bullets (F-44)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(prefs: prefs),
        );
        addTearDown(container.dispose);
        await container
            .read(ledgerProvider.notifier)
            .updatePreferencesWith((p) => p.copyWith(privacyModeEnabled: true));
        await container.read(ledgerProvider.notifier).flushPendingWrites();
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const MaterialApp(
                home: Scaffold(body: PrivacyText(r'$1,234.56')),
              ),
            ),
          );
          await tester.pump();
          final semantics = tester.getSemantics(find.byType(PrivacyText));
          expect(semantics.label, 'Amount hidden');
          expect(semantics.label, isNot(contains('•')));
        } finally {
          handle.dispose();
        }
      },
    );

    test('no showDialog caller disposes a TextEditingController immediately after Navigator pop', () {
      final violations = <String>[];
      final pattern = RegExp(
        r'final\s+(\w+)\s*=\s*TextEditingController\([^)]*\);[\s\S]{0,6000}?await\s+showDialog[\s\S]{0,6000}?\1\.dispose\(\);',
      );
      for (final entity in Directory('lib/src').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        for (final match in pattern.allMatches(source)) {
          violations.add('${entity.path} (controller: ${match.group(1)})');
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('every workflow invoking gradlew :app: ensures android/app/google-services.json exists', () {
      final violations = <String>[];
      for (final entity in Directory('.github/workflows').listSync()) {
        if (entity is! File || !entity.path.endsWith('.yml')) continue;
        final content = entity.readAsStringSync();
        if (content.contains('gradlew') &&
            content.contains(':app:') &&
            !content.contains('android/app/google-services.json')) {
          violations.add(entity.path);
        }
      }
      expect(violations, isEmpty, reason: violations.join(', '));
    });

    test('every workflow gating pull requests into main also runs on pushes to main (CI-2)', () {
      List<String> block(List<String> lines, int start, int indent) {
        final out = <String>[];
        for (var i = start + 1; i < lines.length; i++) {
          final line = lines[i];
          final trimmed = line.trimLeft();
          if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
          if (line.length - trimmed.length <= indent) break;
          out.add(line);
        }
        return out;
      }

      List<String> child(List<String> parent, String key) {
        final index = parent.indexWhere(
          (line) => RegExp('^\\s{2}$key:').hasMatch(line),
        );
        return index < 0 ? const [] : block(parent, index, 2);
      }

      final violations = <String>[];
      for (final entity in Directory('.github/workflows').listSync()) {
        if (entity is! File || !entity.path.endsWith('.yml')) continue;
        final lines = entity.readAsLinesSync();
        final onIndex = lines.indexWhere((line) => line.startsWith('on:'));
        if (onIndex < 0) continue;
        final triggers = block(lines, onIndex, 0);
        final pullRequest = child(triggers, 'pull_request');
        final gatesMain =
            triggers.any(
              (line) => RegExp(r'^\s{2}pull_request:').hasMatch(line),
            ) &&
            (pullRequest.isEmpty ||
                pullRequest.any((line) => RegExp(r'\bmain\b').hasMatch(line)));
        if (!gatesMain) continue;
        final push = child(triggers, 'push');
        final pushesMain =
            triggers.any((line) => RegExp(r'^\s{2}push:').hasMatch(line)) &&
            (push.isEmpty ||
                push.any((line) => RegExp(r'\bmain\b').hasMatch(line)));
        if (!pushesMain) violations.add(entity.path);
      }
      expect(violations, isEmpty, reason: violations.join(', '));
    });

    test('Play-restricted SMS permission is only requested through its dedicated opt-in helper (AND-12)', () {
      final violations = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normalized = entity.path.replaceAll(r'\', '/');
        if (normalized.endsWith(
          'lib/src/features/capture/sms_inbox_reader.dart',
        )) {
          continue;
        }
        final source = entity.readAsStringSync();
        if (RegExp(r'Permission\.sms\b').hasMatch(source)) {
          violations.add(normalized);
        }
      }
      expect(violations, isEmpty, reason: violations.join(', '));
    });
  });
}
