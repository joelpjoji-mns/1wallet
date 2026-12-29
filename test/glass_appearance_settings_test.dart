import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/glass_effect_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/settings_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_mode_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_subpages.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Glass intensity and component optics preferences model & codec', () {
    test('default preferences have regular finish, medium intensity and standard values', () {
      const prefs = LedgerPreferences();
      expect(prefs.glassFinish, AppGlassFinish.regular);
      expect(prefs.glassIntensity, GlassIntensity.medium);
      expect(prefs.glassBlurLevel, 14.0);
      expect(prefs.glassBackgroundOpacity, 0.16);
      expect(prefs.glassRefractionLevel, 1.0);
      expect(prefs.glassInteractionStrength, 0.35);
      expect(prefs.glassSpecularOpacity, 0.45);
      expect(prefs.glassComponentOptics, isEmpty);
    });

    test('withGlassFinish updates glass finish to regular and clear, frosted migrates to regular', () {
      const base = LedgerPreferences();
      expect(
        base.withGlassFinish(AppGlassFinish.regular).glassFinish,
        AppGlassFinish.regular,
      );
      expect(
        base.withGlassFinish(AppGlassFinish.clear).glassFinish,
        AppGlassFinish.clear,
      );
      expect(AppGlassFinish.fromString('frosted'), AppGlassFinish.regular);
    });

    test(
      'per-component optics customization works independently for each target',
      () {
        const base = LedgerPreferences();

        // Every component defaults to the Regular finish.
        for (final target in GlassComponentTarget.values) {
          expect(
            base.opticsFor(target).finish,
            AppGlassFinish.regular,
            reason: target.name,
          );
        }
        final defaultIsland = base.opticsFor(GlassComponentTarget.islandBar);
        expect(defaultIsland.blur, 14.0);

        final defaultFab = base.opticsFor(GlassComponentTarget.fab);
        expect(defaultFab.finish, AppGlassFinish.regular);
        expect(defaultFab.blur, 14.0);

        // Customize Island Bar
        final updatedIsland = base.withComponentOptics(
          GlassComponentTarget.islandBar,
          finish: AppGlassFinish.clear,
          blur: 10.0,
          backgroundOpacity: 0.18,
        );
        expect(
          updatedIsland.opticsFor(GlassComponentTarget.islandBar).finish,
          AppGlassFinish.clear,
        );
        expect(
          updatedIsland.opticsFor(GlassComponentTarget.islandBar).blur,
          10.0,
        );
        expect(
          updatedIsland
              .opticsFor(GlassComponentTarget.islandBar)
              .backgroundOpacity,
          0.18,
        );
        // FAB remains unchanged
        expect(updatedIsland.opticsFor(GlassComponentTarget.fab).blur, 14.0);

        // Customize Dropdown Menu
        final updatedMenu = updatedIsland.withComponentOptics(
          GlassComponentTarget.dropdownMenu,
          blur: 22.0,
          backgroundOpacity: 0.30,
        );
        expect(
          updatedMenu.opticsFor(GlassComponentTarget.dropdownMenu).blur,
          22.0,
        );
        expect(
          updatedMenu
              .opticsFor(GlassComponentTarget.dropdownMenu)
              .backgroundOpacity,
          0.30,
        );
        expect(
          updatedMenu.opticsFor(GlassComponentTarget.islandBar).blur,
          10.0,
        );

        // Reset Island Bar to defaults
        final resetIsland = updatedMenu.resetComponentOptics(
          GlassComponentTarget.islandBar,
        );
        expect(
          resetIsland.opticsFor(GlassComponentTarget.islandBar).blur,
          14.0,
        );
        expect(
          resetIsland.opticsFor(GlassComponentTarget.islandBar).finish,
          AppGlassFinish.regular,
        );
        // Menu still retains its custom optics
        expect(
          resetIsland.opticsFor(GlassComponentTarget.dropdownMenu).blur,
          22.0,
        );
      },
    );

    test('withGlassIntensity updates all glass parameters for light, medium, and heavy', () {
      const base = LedgerPreferences();

      final light = base.withGlassIntensity(GlassIntensity.light);
      expect(light.glassIntensity, GlassIntensity.light);
      expect(light.glassBlurLevel, 4.0);
      expect(light.glassBackgroundOpacity, 0.08);
      expect(light.glassRefractionLevel, 0.5);
      expect(light.glassInteractionStrength, 0.20);
      expect(light.glassSpecularOpacity, 0.60);

      final heavy = base.withGlassIntensity(GlassIntensity.heavy);
      expect(heavy.glassIntensity, GlassIntensity.heavy);
      expect(heavy.glassBlurLevel, 16.0);
      expect(heavy.glassBackgroundOpacity, 0.28);
      expect(heavy.glassRefractionLevel, 1.0);
      expect(heavy.glassInteractionStrength, 0.50);
      expect(heavy.glassSpecularOpacity, 1.0);

      final medium = heavy.withGlassIntensity(GlassIntensity.medium);
      expect(medium.glassIntensity, GlassIntensity.medium);
      expect(medium.glassBlurLevel, 9.0);
      expect(medium.glassBackgroundOpacity, 0.15);
      expect(medium.glassRefractionLevel, 1.0);
      expect(medium.glassInteractionStrength, 0.35);
      expect(medium.glassSpecularOpacity, 1.0);
    });

    test('LedgerCodec round-trips glassIntensity, glassFinish, and per-component optics', () {
      final initial = emptyLedgerState().copyWith(
        preferences: const LedgerPreferences()
            .withGlassFinish(AppGlassFinish.regular)
            .withGlassIntensity(GlassIntensity.heavy)
            .withComponentOptics(
              GlassComponentTarget.islandBar,
              blur: 8.5,
              backgroundOpacity: 0.12,
            )
            .withComponentOptics(
              GlassComponentTarget.fab,
              finish: AppGlassFinish.clear,
              blur: 0.0,
            ),
      );
      final json = encodeLedgerState(initial);
      final decoded = decodeLedgerState(json);

      expect(decoded.preferences.glassIntensity, GlassIntensity.heavy);
      expect(decoded.preferences.glassFinish, AppGlassFinish.regular);
      expect(
        decoded.preferences.opticsFor(GlassComponentTarget.islandBar).blur,
        8.5,
      );
      expect(
        decoded.preferences
            .opticsFor(GlassComponentTarget.islandBar)
            .backgroundOpacity,
        0.12,
      );
      expect(
        decoded.preferences.opticsFor(GlassComponentTarget.fab).finish,
        AppGlassFinish.clear,
      );
      expect(decoded.preferences.opticsFor(GlassComponentTarget.fab).blur, 0.0);
    });

    test('LedgerCodec falls back to deduced intensity on legacy JSON without glassIntensity', () {
      final json = {
        'version': currentLedgerStateVersion,
        'accounts': <Object?>[],
        'categories': <Object?>[],
        'transactions': <Object?>[],
        'preferences': {'baseCurrency': 'USD', 'glassBlurLevel': 4.0},
      };
      final decoded = decodeLedgerState(jsonEncode(json));
      expect(decoded.preferences.glassIntensity, GlassIntensity.light);
    });

    test('no GlassThemeSettings or LiquidGlassSettings fades child content via visibility', () {
      List<String> extractConstructorBlocks(String source) {
        final blocks = <String>[];
        final opener = RegExp(
          r'\b(?:GlassThemeSettings|LiquidGlassSettings)\(',
        );
        for (final match in opener.allMatches(source)) {
          var depth = 0;
          var end = match.end - 1;
          for (var i = match.end - 1; i < source.length; i++) {
            final ch = source[i];
            if (ch == '(') depth++;
            if (ch == ')') {
              depth--;
              if (depth == 0) {
                end = i + 1;
                break;
              }
            }
          }
          blocks.add(source.substring(match.start, end));
        }
        return blocks;
      }

      // Self-test: nested parentheses must NOT hide visibility < 1.0.
      final synthetic = extractConstructorBlocks(
        'GlassThemeSettings(glassColor: Colors.white.withValues(alpha: 0.2), visibility: 0.4)',
      );
      expect(synthetic.single.contains('visibility: 0.4'), isTrue);

      final dir = Directory('lib/src');
      final violations = <String>[];
      for (final file in dir.listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        for (final block in extractConstructorBlocks(source)) {
          final visMatch = RegExp(r'\bvisibility:\s*([^,\n)]+)')
              .firstMatch(block);
          if (visMatch != null && visMatch.group(1)!.trim() != '1.0') {
            violations.add(
              '${file.path}: visibility set to "${visMatch.group(1)!.trim()}" '
              '(must be 1.0 so child text/icons never wash out)',
            );
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });

  group('Settings screen glass appearance UI', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('glass preview stays readable at ${scale}x text', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(prefs: prefs),
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const GlassEffectScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'initial preview');

        for (final text in [
          'Checking',
          'Savings',
          'Groceries',
          '\$1,460.00',
          '+\$7,370.00',
          '-\$96.50',
        ]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.text(text),
          );
          final painter = TextPainter(
            text: paragraph.text,
            textDirection: paragraph.textDirection,
            textScaler: paragraph.textScaler,
          )..layout(maxWidth: paragraph.size.width);
          expect(painter.computeLineMetrics(), hasLength(1), reason: text);
          painter.dispose();
          expect(paragraph.didExceedMaxLines, isFalse, reason: text);
        }

        if (scale == 2) {
          for (final (label, heading) in [
            ('FAB', 'Action Button (FAB) Finish'),
            ('Dropdowns', 'Dropdown & Menus Finish'),
            ('Toolbars', 'Toolbars & Buttons Finish'),
            ('Surfaces', 'Cards & Base Surfaces Finish'),
          ]) {
            final option = find.text(label).first;
            await tester.ensureVisible(option);
            await tester.pumpAndSettle();
            await tester.tap(option);
            await tester.pumpAndSettle();
            expect(find.text(heading), findsOneWidget);
            expect(tester.takeException(), isNull, reason: label);
          }
        }
      });
    }

    testWidgets(
      'Settings has no sliders and navigates through Theme to Glass effect and Lens & specular',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: authenticatedSampleOverrides(prefs: prefs),
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: const SettingsScreen(),
              theme: ThemeData(
                useMaterial3: true,
                splashFactory: NoSplash.splashFactory,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Top-level Settings page must NEVER contain sliders or inline lens controls.
        expect(find.byType(Slider), findsNothing);
        expect(find.text('Blur Radius'), findsNothing);
        expect(find.text('Background Opacity'), findsNothing);
        expect(find.text('Refraction Strength'), findsNothing);
        expect(find.text('Rim Sheen / Specular'), findsNothing);

        // Scroll until Appearance is visible
        await tester.scrollUntilVisible(
          find.text('Theme'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Clean Appearance category only exposes Theme and Dashboard widgets
        expect(find.text('Appearance'), findsOneWidget);
        expect(find.text('Theme'), findsOneWidget);
        expect(find.text('Dashboard widgets'), findsOneWidget);
        expect(find.text('Glass effect'), findsNothing);
        expect(find.text('Reset theme to default'), findsNothing);

        // Open Theme hub (also slider-free)
        await tester.tap(find.text('Theme'));
        await tester.pumpAndSettle();
        expect(find.byType(ThemeModeScreen), findsOneWidget);
        expect(find.byType(Slider), findsNothing);
        expect(find.text('Glass effect'), findsOneWidget);
        expect(find.text('Lens & specular'), findsOneWidget);

        // Open Glass effect from Theme hub
        await tester.ensureVisible(find.text('Glass effect'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glass effect'));
        await tester.pumpAndSettle();

        // Component selector items should be present
        expect(find.text('Island Bar'), findsWidgets);
        expect(find.text('FAB'), findsOneWidget);
        expect(find.text('Dropdowns'), findsOneWidget);
        expect(find.text('Toolbars'), findsOneWidget);
        expect(find.text('Surfaces'), findsOneWidget);

        // Finish options: Clear and Regular should be present, but Frosted must be REMOVED
        expect(find.text('Clear'), findsWidgets);
        expect(find.text('Regular'), findsWidgets);
        expect(find.text('Frosted'), findsNothing);

        // Blur & Opacity stay in Glass Effect; Refraction & Rim Sheen live on Lens & specular
        expect(find.text('Blur Radius'), findsOneWidget);
        expect(find.text('Background Opacity'), findsOneWidget);
        expect(find.text('Refraction Strength'), findsNothing);
        expect(find.text('Rim Sheen / Specular'), findsNothing);

        // Select 'Clear' finish first, then switch back to 'Regular'
        await tester.tap(find.text('Clear').first);
        await tester.pumpAndSettle();
        expect(
          container
              .read(ledgerProvider)
              .preferences
              .opticsFor(GlassComponentTarget.islandBar)
              .finish,
          AppGlassFinish.clear,
        );
        await tester.tap(find.text('Regular').first);
        await tester.pumpAndSettle();
        expect(
          container
              .read(ledgerProvider)
              .preferences
              .opticsFor(GlassComponentTarget.islandBar)
              .finish,
          AppGlassFinish.regular,
        );
        final badge = tester.widget<Text>(find.text('Recommended'));
        final badgeContainer = tester.widget<Container>(
          find
              .ancestor(
                of: find.text('Recommended'),
                matching: find.byType(Container),
              )
              .first,
        );
        final background = (badgeContainer.decoration! as BoxDecoration).color!;
        final foreground = badge.style!.color!;
        final lighter =
            foreground.computeLuminance() > background.computeLuminance()
            ? foreground
            : background;
        final darker = lighter == foreground ? background : foreground;
        expect(
          (lighter.computeLuminance() + 0.05) /
              (darker.computeLuminance() + 0.05),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          container
              .read(ledgerProvider)
              .preferences
              .opticsFor(GlassComponentTarget.islandBar)
              .blur,
          14.0,
        );

        // Switch to FAB component
        await tester.tap(find.text('FAB'));
        await tester.pumpAndSettle();

        // Finish options still present, header updated
        expect(find.text('Action Button (FAB) Finish'), findsOneWidget);
        expect(
          find.text('Action Button (FAB) Optics Customization'),
          findsOneWidget,
        );

        // Select Clear finish for FAB
        await tester.tap(find.text('Clear').first);
        await tester.pumpAndSettle();
        expect(
          container
              .read(ledgerProvider)
              .preferences
              .opticsFor(GlassComponentTarget.fab)
              .finish,
          AppGlassFinish.clear,
        );

        // Navigate back to Theme hub and open dedicated Lens & specular page
        Navigator.of(tester.element(find.byType(GlassEffectScreen))).pop();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Lens & specular'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lens & specular'));
        await tester.pumpAndSettle();

        expect(find.byType(ThemeLensScreen), findsOneWidget);
        expect(find.text('Refraction Strength'), findsOneWidget);
        expect(find.text('Rim Sheen / Specular'), findsOneWidget);
        expect(find.text('Blur Radius'), findsNothing);
        expect(find.text('Background Opacity'), findsNothing);
        expect(find.text('Apply to all surfaces'), findsOneWidget);

        // Allow auto-backup debounce timer to finish
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
  });
}
