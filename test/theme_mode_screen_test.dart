import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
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
    'Theme hub offers glass presets and Reduce effects instead of sliders',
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
      expect(find.text('Accent & colors'), findsOneWidget);
      expect(find.text('Glass effects'), findsOneWidget);
      for (final preset in AppearancePreset.values) {
        expect(
          find.byKey(Key('appearance-preset-${preset.name}')),
          findsOneWidget,
        );
      }
      expect(find.text('Reduce effects'), findsOneWidget);
      expect(find.text('Reset appearance'), findsOneWidget);
      for (final removed in [
        'Surface contrast',
        'Outlines & borders',
        'Glass effect',
        'Lens & specular',
        'Reset glass & lens settings',
      ]) {
        expect(find.text(removed), findsNothing, reason: removed);
      }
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

  testWidgets('Reset appearance asks, then restores theme and glass defaults', (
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
    await controller.setReduceEffects(true);

    await tester.pumpWidget(
      await buildSubject(const ThemeModeScreen(), controller: controller),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ThemeModeScreen)),
    );
    await container
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(AppearancePreset.vivid.applyTo);
    await tester.pumpAndSettle();
    expect(container.read(appearancePresetProvider), AppearancePreset.vivid);

    final resetFinder = find.text('Reset appearance');
    await tester.ensureVisible(resetFinder);
    await tester.pumpAndSettle();

    // Cancelling the confirmation keeps every customised theme value.
    await tester.tap(resetFinder);
    await tester.pumpAndSettle();
    expect(find.text('Reset appearance?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.state.preference, AppThemePreference.light);
    expect(controller.state.useSystemColor, isFalse);
    expect(controller.state.customAccentColor, const Color(0xFF10B981));
    expect(controller.state.colorIntensity, 0.5);
    expect(container.read(appearancePresetProvider), AppearancePreset.vivid);

    // The trailing button also asks first.
    final trailingReset = find.descendant(
      of: find.byKey(const Key('theme-reset-defaults-tile')),
      matching: find.widgetWithText(TextButton, 'Reset'),
    );
    await tester.tap(trailingReset);
    await tester.pumpAndSettle();
    expect(find.text('Reset appearance?'), findsOneWidget);
    expect(controller.state.preference, AppThemePreference.light);

    await tester.tap(find.byKey(const Key('theme-reset-defaults-confirm')));
    await tester.pumpAndSettle();

    expect(controller.state.preference, AppThemePreference.amoled);
    expect(controller.state.useSystemColor, true);
    expect(controller.state.customAccentColor, isNull);
    expect(controller.state.colorIntensity, 1.0);
    expect(controller.state.reduceEffects, isFalse);
    expect(container.read(appearancePresetProvider), AppearancePreset.balanced);
  });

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
