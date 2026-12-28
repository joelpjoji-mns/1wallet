import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/features/settings/app_icon_catalog.dart';
import 'package:one_wallet_flutter/src/features/settings/app_icon_screen.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

void main() {
  group('App icon catalog & Android activity-alias parity', () {
    test('all 43 icons exist in assets and Android mipmap-xxxhdpi', () {
      expect(kAppIconOptions, hasLength(43));
      expect(kAppIconOptions.map((o) => o.id).toSet(), hasLength(43));

      for (final option in kAppIconOptions) {
        final assetFile = File(option.assetPath);
        expect(
          assetFile.existsSync(),
          isTrue,
          reason: 'Missing Flutter icon asset: ${option.assetPath}',
        );
        expect(assetFile.lengthSync(), greaterThan(500));

        if (!option.isDefault) {
          final mipmapFile = File(
            'android/app/src/main/res/mipmap-xxxhdpi/ic_alt_${option.id}.png',
          );
          expect(
            mipmapFile.existsSync(),
            isTrue,
            reason: 'Missing Android alternate icon: ${mipmapFile.path}',
          );
        }
      }
    });

    test('AndroidManifest declares all 43 aliases with only default enabled', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      final enabledMatches = RegExp(r'android:enabled="true"')
          .allMatches(manifest)
          .length;
      expect(enabledMatches, 1);

      for (final option in kAppIconOptions) {
        expect(
          manifest,
          contains('android:name=".${option.androidAliasName}"'),
        );
        if (option.isDefault) {
          expect(
            RegExp(
              'android:name="\\.${option.androidAliasName}"[\\s\\S]*?android:enabled="true"',
            ).hasMatch(manifest),
            isTrue,
          );
        } else {
          expect(
            manifest,
            contains('android:icon="@mipmap/ic_alt_${option.id}"'),
          );
        }
      }
    });

    test('MainActivity allowlist contains every catalog icon ID', () {
      final source = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      for (final option in kAppIconOptions) {
        expect(source, contains('"${option.id}"'));
      }
      expect(
        source.indexOf('COMPONENT_ENABLED_STATE_ENABLED'),
        lessThan(source.indexOf('COMPONENT_ENABLED_STATE_DISABLED')),
        reason: 'Enable chosen alias before disabling others.',
      );
      expect(
        source,
        contains('if (isCurrentlyActive)'),
        reason: 'Only disable currently active aliases to avoid redundant launcher broadcasts.',
      );
    });

    test('all 42 alternate icons have adaptive-icon XML and bg/fg layers', () {
      for (final option in kAppIconOptions) {
        if (option.isDefault) continue;
        final xmlFile = File(
          'android/app/src/main/res/mipmap-anydpi-v26/ic_alt_${option.id}.xml',
        );
        final bgFile = File(
          'android/app/src/main/res/drawable-nodpi/ic_alt_bg_${option.id}.png',
        );
        final fgFile = File(
          'android/app/src/main/res/drawable-nodpi/ic_alt_fg_${option.id}.png',
        );
        expect(xmlFile.existsSync(), isTrue, reason: 'Missing ${xmlFile.path}');
        expect(bgFile.existsSync(), isTrue, reason: 'Missing ${bgFile.path}');
        expect(fgFile.existsSync(), isTrue, reason: 'Missing ${fgFile.path}');
        expect(bgFile.lengthSync(), greaterThan(300));
        expect(fgFile.lengthSync(), greaterThan(300));
      }
    });

    test('App icon row in Settings is Android-only and dialog is single-button', () {
      final settings = File('lib/src/features/settings/settings_screen.dart')
          .readAsStringSync();
      expect(settings, contains('!kIsWeb &&'));
      expect(settings, contains('showAppIconPreviewProvider'));
      expect(
        RegExp(r'defaultTargetPlatform ==\s+TargetPlatform\.android')
            .hasMatch(settings),
        isTrue,
      );
      final screen = File('lib/src/features/settings/app_icon_screen.dart')
          .readAsStringSync();
      expect(screen, contains('showCancel: false'));
      expect(screen, isNot(contains("cancelLabel: 'Close'")));
      expect(screen, contains('flushPendingWrites()'));
      expect(screen, contains('offlineModeControllerProvider).isBusy'));
      expect(screen, contains('restart: _isAndroid'));
      expect(
        screen.indexOf('setString(kAppIconStorageKey, option.id)'),
        lessThan(screen.indexOf('setAndroidAppIconId(option.id')),
        reason: 'Persist chosen icon ID before calling native so an immediate launcher kill leaves prefs consistent.',
      );
      final mainActivity = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(mainActivity, contains('Intent.makeRestartActivityTask(target)'));
      expect(mainActivity, contains('finishAffinity()'));
      expect(mainActivity, isNot(contains('exitProcess(')));
      expect(mainActivity, isNot(contains('killProcess(')));
      expect(mainActivity, isNot(contains('AlarmManager')));
    });

    testWidgets('AppIconScreen renders header and icon grid cleanly', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: const MaterialApp(home: AppIconScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App icon'), findsOneWidget);
      expect(find.text('Flared 1W'), findsWidgets);
      expect(find.textContaining('43 icons'), findsOneWidget);
    });
  });

  group('Android multi-currency widget previews', () {
    test(
      'all 17 light and dark widget preview PNGs exist and are populated',
      () {
        const names = [
          'widget_preview_accounts',
          'widget_preview_account_groups',
          'widget_preview_balance',
          'widget_preview_balance_trend',
          'widget_preview_calendar',
          'widget_preview_credit_utilization',
          'widget_preview_currency_values',
          'widget_preview_no_spend_streak',
          'widget_preview_pending_review',
          'widget_preview_quick_actions',
          'widget_preview_recent',
          'widget_preview_safe_spend',
          'widget_preview_savings_rate',
          'widget_preview_tag_cloud',
          'widget_preview_top_categories',
          'widget_preview_upcoming',
          'widget_preview_weekend_weekday',
        ];
        for (final dir in const [
          'android/app/src/main/res/drawable-nodpi',
          'android/app/src/main/res/drawable-night-nodpi',
        ]) {
          for (final name in names) {
            final file = File('$dir/$name.png');
            expect(file.existsSync(), isTrue, reason: 'Missing $dir/$name.png');
            expect(file.lengthSync(), greaterThan(5000));
          }
        }
      },
    );
  });
}
