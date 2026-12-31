import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/glass_effect_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_mode_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_subpages.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'test_harness.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<Widget> buildSubject(
    Widget screen, {
    ThemeController? controller,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    return ProviderScope(
      overrides: [
        ...authenticatedSampleOverrides(prefs: prefs),
        if (controller != null)
          themeControllerProvider.overrideWith((ref) => controller),
      ],
      child: MaterialApp(home: screen),
    );
  }

  testWidgets(
    'Theme hub is slider-free and links each config to its own page',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prefs = await SharedPreferences.getInstance();
      final controller = ThemeController(prefs);

      await tester.pumpWidget(
        await buildSubject(const ThemeModeScreen(), controller: controller),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Slider), findsNothing);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Live Preview'), findsOneWidget);
      expect(find.text('Theme mode'), findsOneWidget);
      expect(find.text('System'), findsWidgets);
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Dark (AMOLED)'), findsOneWidget);
      expect(find.text('Customize'), findsOneWidget);
      expect(find.text('Accent & colors'), findsOneWidget);
      expect(find.text('Surface contrast'), findsOneWidget);
      expect(find.text('Outlines & borders'), findsOneWidget);
      expect(find.text('Glass effect'), findsOneWidget);
      expect(find.text('Lens & specular'), findsOneWidget);
      expect(find.text('Reset theme settings'), findsOneWidget);
      expect(find.text('Reset glass & lens settings'), findsOneWidget);
    },
  );

  testWidgets('preview balance stays on one line at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(await buildSubject(const ThemeModeScreen()));
    await tester.pumpAndSettle();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.text('\$12,450.00'),
    );
    final painter = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textScaler: paragraph.textScaler,
    )..layout(maxWidth: paragraph.size.width);
    expect(painter.computeLineMetrics(), hasLength(1));
    painter.dispose();
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('tapping Light mode updates theme controller', (
    WidgetTester tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);

    await tester.pumpWidget(
      await buildSubject(const ThemeModeScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();

    expect(controller.state.preference, AppThemePreference.light);
  });

  testWidgets('Accent & colors page updates swatch, intensity, and resets', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);

    await tester.pumpWidget(
      await buildSubject(const ThemeColorsScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    expect(find.text('Match system wallpaper'), findsOneWidget);
    expect(find.text('Vibrancy & Saturation'), findsOneWidget);

    final sapphireOption = AppThemeAccents.options.firstWhere(
      (o) => o.name == 'Sapphire',
    );
    await tester.tap(find.byTooltip('Sapphire'));
    await tester.pumpAndSettle();
    expect(controller.state.customAccentColor, sapphireOption.color);
    expect(controller.state.useSystemColor, false);

    await tester.tap(find.text('Vibrant (150%)'));
    await tester.pumpAndSettle();
    expect(controller.state.colorIntensity, 1.5);
    expect(find.text('150%'), findsWidgets);

    await tester.tap(find.text('Reset colors to default'));
    await tester.pumpAndSettle();
    expect(controller.state.useSystemColor, true);
    expect(controller.state.customAccentColor, isNull);
    expect(controller.state.colorIntensity, 1.0);
  });

  testWidgets('Surface contrast page updates elevation presets and resets', (
    WidgetTester tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);

    await tester.pumpWidget(
      await buildSubject(
        const ThemeSurfaceContrastScreen(),
        controller: controller,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Card & Surface Elevation'), findsOneWidget);
    await tester.tap(find.text('Pure black (0%)'));
    await tester.pumpAndSettle();
    expect(controller.state.surfaceContrast, 0.0);

    await tester.tap(find.text('Reset surface contrast'));
    await tester.pumpAndSettle();
    expect(controller.state.surfaceContrast, 1.0);
  });

  testWidgets('Outlines & borders page shows all outline sections and resets', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);
    await controller.setOutlineThickness(1.2);
    await controller.setIslandOutlineThickness(0.8);
    await controller.setFabOutlineThickness(1.0);

    await tester.pumpWidget(
      await buildSubject(const ThemeOutlinesScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    expect(find.text('Card & surface outlines'), findsOneWidget);
    expect(find.text('Island bar outline'), findsOneWidget);
    expect(find.text('Floating button (FAB) outline'), findsOneWidget);

    await tester.tap(find.text('Reset outlines to default'));
    await tester.pumpAndSettle();
    expect(controller.state.outlineThickness, 0.4);
    expect(controller.state.outlineOpacity, 0.15);
    expect(controller.state.islandOutlineThickness, 0.0);
    expect(controller.state.fabOutlineThickness, 0.0);
  });

  testWidgets('tapping reset theme settings resets to defaults', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);
    await controller.setPreference(AppThemePreference.light);
    await controller.setCustomAccentColor(const Color(0xFF10B981));
    await controller.setColorIntensity(0.5);

    await tester.pumpWidget(
      await buildSubject(const ThemeModeScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    final resetFinder = find.text('Reset theme settings');
    await tester.ensureVisible(resetFinder);
    await tester.pumpAndSettle();

    // Cancelling the confirmation keeps every customised theme value.
    await tester.tap(resetFinder);
    await tester.pumpAndSettle();
    expect(find.text('Reset theme settings?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.state.preference, AppThemePreference.light);
    expect(controller.state.useSystemColor, isFalse);
    expect(controller.state.customAccentColor, const Color(0xFF10B981));
    expect(controller.state.colorIntensity, 0.5);

    // The trailing button also asks first.
    final trailingReset = find.descendant(
      of: find.byKey(const Key('theme-reset-defaults-tile')),
      matching: find.widgetWithText(TextButton, 'Reset'),
    );
    await tester.tap(trailingReset);
    await tester.pumpAndSettle();
    expect(find.text('Reset theme settings?'), findsOneWidget);
    expect(controller.state.preference, AppThemePreference.light);

    await tester.tap(find.byKey(const Key('theme-reset-defaults-confirm')));
    await tester.pumpAndSettle();

    expect(controller.state.preference, AppThemePreference.amoled);
    expect(controller.state.useSystemColor, true);
    expect(controller.state.customAccentColor, isNull);
    expect(controller.state.colorIntensity, 1.0);
    expect(controller.state.surfaceContrast, 1.0);
    expect(controller.state.outlineThickness, 0.4);
    expect(controller.state.outlineOpacity, 0.15);
    expect(controller.state.islandOutlineThickness, 0.0);
    expect(controller.state.islandOutlineOpacity, 0.0);
    expect(controller.state.fabOutlineThickness, 0.0);
    expect(controller.state.fabOutlineOpacity, 0.0);
  });

  testWidgets('reset glass & lens settings asks before resetting optics', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(await buildSubject(const ThemeModeScreen()));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ThemeModeScreen)),
    );
    final defaultBlur = GlassComponentOptics.defaultFor(
      GlassComponentTarget.general,
    ).blur;
    final customBlur = defaultBlur == 33.0 ? 31.0 : 33.0;
    await container
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (live) => live.withGlassCustomOptics(blur: customBlur),
        );
    await tester.pumpAndSettle();
    double generalBlur() => container
        .read(ledgerProvider)
        .preferences
        .opticsFor(GlassComponentTarget.general)
        .blur;
    expect(generalBlur(), customBlur);

    final resetFinder = find.text('Reset glass & lens settings');
    await tester.ensureVisible(resetFinder);
    await tester.pumpAndSettle();
    await tester.tap(resetFinder);
    await tester.pumpAndSettle();
    expect(find.text('Reset glass & lens settings?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(generalBlur(), customBlur);

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('theme-reset-glass-tile')),
        matching: find.widgetWithText(TextButton, 'Reset'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('theme-reset-glass-confirm')));
    await tester.pumpAndSettle();
    expect(generalBlur(), defaultBlur);
  });

  for (final (name, screen, dialogTitle, confirmKey) in [
    (
      'Glass effect',
      const GlassEffectScreen(),
      'Reset all components?',
      'glass-reset-all-confirm',
    ),
    (
      'Lens & specular',
      const ThemeLensScreen(),
      'Reset all lens settings?',
      'lens-reset-all-confirm',
    ),
  ]) {
    testWidgets('$name "Reset all" asks before resetting every component', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(await buildSubject(screen));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byWidget(screen)),
      );
      final defaults = GlassComponentOptics.defaultFor(
        GlassComponentTarget.toolbars,
      );
      final customRefraction = defaults.refractionLevel == 2.0 ? 1.5 : 2.0;
      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith(
            (live) => live.withComponentOptics(
              GlassComponentTarget.toolbars,
              refractionLevel: customRefraction,
            ),
          );
      await tester.pumpAndSettle();
      double toolbarsRefraction() => container
          .read(ledgerProvider)
          .preferences
          .opticsFor(GlassComponentTarget.toolbars)
          .refractionLevel;

      final resetAll = find.widgetWithText(TextButton, 'Reset all');
      await tester.ensureVisible(resetAll);
      await tester.pumpAndSettle();
      await tester.tap(resetAll);
      await tester.pumpAndSettle();
      expect(find.text(dialogTitle), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(toolbarsRefraction(), customRefraction);

      await tester.tap(resetAll);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(confirmKey)));
      await tester.pumpAndSettle();
      expect(toolbarsRefraction(), defaults.refractionLevel);
    });
  }

  test(
    'ThemeController supports custom outline and contrast parameters',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final controller = ThemeController(prefs);

      await controller.setSurfaceContrast(1.2);
      await controller.setOutlineThickness(1.0);
      await controller.setOutlineOpacity(0.35);
      await controller.setIslandOutlineThickness(0.8);
      await controller.setIslandOutlineOpacity(0.40);
      await controller.setFabOutlineThickness(0.9);
      await controller.setFabOutlineOpacity(0.45);

      expect(controller.state.surfaceContrast, 1.2);
      expect(controller.state.outlineThickness, 1.0);
      expect(controller.state.outlineOpacity, 0.35);
      expect(controller.state.islandOutlineThickness, 0.8);
      expect(controller.state.islandOutlineOpacity, 0.40);
      expect(controller.state.fabOutlineThickness, 0.9);
      expect(controller.state.fabOutlineOpacity, 0.45);

      await controller.resetToDefaults();
      expect(controller.state.surfaceContrast, 1.0);
      expect(controller.state.outlineThickness, 0.4);
      expect(controller.state.outlineOpacity, 0.15);
      expect(controller.state.islandOutlineThickness, 0.0);
      expect(controller.state.islandOutlineOpacity, 0.0);
      expect(controller.state.fabOutlineThickness, 0.0);
      expect(controller.state.fabOutlineOpacity, 0.0);
    },
  );

  testWidgets('a theme setting that fails to save is reported, not thrown', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = _FailingThemeController(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      await buildSubject(const ThemeColorsScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Sapphire'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text("Couldn't save theme setting"), findsOneWidget);
  });

  testWidgets('Match system wallpaper is disabled without dynamic colours', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = ThemeController(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      await buildSubject(const ThemeColorsScreen(), controller: controller),
    );
    await tester.pumpAndSettle();

    // Tests have no dynamic_color platform, like iOS, web and Android < 12.
    expect(
      find.text('Not available on this device. Pick an accent below.'),
      findsOneWidget,
    );
    final useSystemBefore = controller.state.useSystemColor;
    await tester.tap(find.text('Match system wallpaper'));
    await tester.pumpAndSettle();
    expect(controller.state.useSystemColor, useSystemBefore);
  });

  test('theme setters in lib/ are awaited or routed through runThemeWrite', () {
    final call = RegExp(
      r'themeControllerProvider\.notifier\)\s*\.(?:set|reset)\w+\(',
    );
    final guarded = RegExp(
      r'(?:await\s+|runThemeWrite\(\s*context,\s*\(\)\s*=>\s*)ref\s*\.read\($',
    );
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in call.allMatches(source)) {
        final before = source.substring(
          (match.start - 400).clamp(0, match.start),
          match.start,
        );
        if (!guarded.hasMatch(before)) {
          offenders.add('${file.path}:${match.start}');
        }
      }
    }
    expect(offenders, isEmpty);
  });
}

class _FailingThemeController extends ThemeController {
  _FailingThemeController(super.prefs);

  @override
  Future<void> setCustomAccentColor(Color color) async {
    throw Exception('simulated preferences write failure');
  }
}
