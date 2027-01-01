import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';
import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_mode_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_subpages.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

/// Device storage that records each theme write and can refuse them.
class _DeviceStore extends InMemorySharedPreferencesStore {
  _DeviceStore() : super.empty();

  final writes = <String>[];

  /// Writes still accepted before the device starts refusing them.
  int? acceptedWrites;

  /// Theme keys (without the `one_wallet_flutter.theme.` prefix) the device
  /// refuses to write.
  final refused = <String>{};

  Future<bool> _write(String key, Future<bool> Function() write) async {
    final left = acceptedWrites;
    if (left != null) {
      if (left == 0) return false;
      acceptedWrites = left - 1;
    }
    final name = key.split('.theme.').last;
    if (refused.contains(name)) return false;
    if (key.contains('.theme.')) writes.add(name);
    return write();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      _write(key, () => super.setValue(valueType, key, value));

  @override
  Future<bool> remove(String key) => _write(key, () => super.remove(key));
}

class _CountingRepository extends StaticLedgerRepository {
  _CountingRepository(super.seed);

  final saved = <LedgerState>[];

  @override
  Future<void> save(LedgerState state) {
    saved.add(state);
    return super.save(state);
  }
}

/// Every surface set to the same optics, as the old sliders could do.
LedgerPreferences _everySurface({
  required double blur,
  required double backgroundOpacity,
  required double refractionLevel,
  required double specularOpacity,
}) {
  return GlassComponentTarget.values.fold(
    const LedgerPreferences(),
    (prefs, target) => prefs.withComponentOptics(
      target,
      blur: blur,
      backgroundOpacity: backgroundOpacity,
      refractionLevel: refractionLevel,
      specularOpacity: specularOpacity,
    ),
  );
}

typedef _Theme = ({
  AppThemePreference preference,
  bool useSystemColor,
  int? accent,
  double colorIntensity,
  bool reduceEffects,
});

_Theme _theme(AppThemeState s) => (
  preference: s.preference,
  useSystemColor: s.useSystemColor,
  accent: s.customAccentColor?.toARGB32(),
  colorIntensity: s.colorIntensity,
  reduceEffects: s.reduceEffects,
);

void main() {
  late _DeviceStore store;

  /// Prefs as a newly started app process would read them from the device.
  Future<SharedPreferences> restart() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = store;
    return SharedPreferences.getInstance();
  }

  setUp(() => store = _DeviceStore());

  group('glass presets', () {
    test('glass values saved by older versions load as the nearest '
        'preset', () {
      final cases = <String, (LedgerPreferences, AppearancePreset)>{
        'untouched defaults': (
          const LedgerPreferences(),
          AppearancePreset.balanced,
        ),
        'frosted everywhere': (
          _everySurface(
            blur: 8,
            backgroundOpacity: 0.35,
            refractionLevel: 0.2,
            specularOpacity: 0.1,
          ),
          AppearancePreset.subtle,
        ),
        'clear and shiny everywhere': (
          _everySurface(
            blur: 22,
            backgroundOpacity: 0.05,
            refractionLevel: 1.9,
            specularOpacity: 0.9,
          ),
          AppearancePreset.vivid,
        ),
        'out of range values': (
          _everySurface(
            blur: 900,
            backgroundOpacity: -4,
            refractionLevel: 40,
            specularOpacity: 7,
          ),
          AppearancePreset.vivid,
        ),
        'only the general surface changed a little': (
          const LedgerPreferences().withGlassCustomOptics(blur: 12),
          AppearancePreset.balanced,
        ),
      };
      cases.forEach((name, value) {
        final (prefs, expected) = value;
        expect(AppearancePreset.nearest(prefs), expected, reason: name);
      });
    });

    test('a preset drives every synced glass field, so older versions and '
        'other devices show the same look', () {
      final custom =
          _everySurface(
            blur: 3,
            backgroundOpacity: 0.7,
            refractionLevel: 0.1,
            specularOpacity: 0.95,
          ).copyWith(
            glassProgressiveBlurStrength: 3,
            glassFinish: AppGlassFinish.clear,
          );
      for (final preset in AppearancePreset.values) {
        final applied = preset.applyTo(custom);
        final reopened = decodeLedgerState(
          encodeLedgerState(sampleLedgerState().copyWith(preferences: applied)),
        ).preferences;

        expect(AppearancePreset.nearest(reopened), preset);
        for (final target in GlassComponentTarget.values) {
          expect(
            reopened.opticsFor(target),
            preset.optics(target),
            reason: '${preset.name} ${target.name}',
          );
        }
        final general = preset.optics(GlassComponentTarget.general);
        expect(reopened.glassFinish, general.finish);
        expect(reopened.glassBlurLevel, general.blur);
        expect(reopened.glassBackgroundOpacity, general.backgroundOpacity);
        expect(reopened.glassRefractionLevel, general.refractionLevel);
        expect(reopened.glassSpecularOpacity, general.specularOpacity);
        expect(reopened.glassProgressiveBlurStrength, 0);
        expect(reopened.displayCurrency, custom.displayCurrency);
      }
    });

    testWidgets('choosing a preset on Theme restyles and saves every glass '
        'surface', (tester) async {
      final repository = _CountingRepository(sampleLedgerState());
      final container = await _open(
        tester,
        const ThemeModeScreen(),
        prefs: await restart(),
        repository: repository,
      );
      expect(find.byType(Slider), findsNothing);
      expect(
        container.read(appearancePresetProvider),
        AppearancePreset.balanced,
      );

      final vivid = find.byKey(const Key('appearance-preset-vivid'));
      await tester.ensureVisible(vivid);
      await _frames(tester);
      await tester.tap(vivid);
      await _frames(tester);
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      expect(container.read(appearancePresetProvider), AppearancePreset.vivid);
      expect(
        find.descendant(of: vivid, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget,
      );
      final look = container.read(appearanceLookProvider);
      for (final target in GlassComponentTarget.values) {
        expect(look.optics(target), AppearancePreset.vivid.optics(target));
      }
      final saved = decodeLedgerState(encodeLedgerState(repository.saved.last));
      expect(
        AppearancePreset.nearest(saved.preferences),
        AppearancePreset.vivid,
      );
      expect(
        saved.transactions.length,
        sampleLedgerState().transactions.length,
      );
      expect(store.writes, isEmpty, reason: 'presets are synced, not device');
    });
  });

  group('reduce effects', () {
    test('survives a restart and goes back when the device refuses the '
        'write', () async {
      final controller = ThemeController(await restart());
      expect(controller.state.reduceEffects, isFalse);

      await controller.setReduceEffects(true);
      expect(ThemeController(await restart()).state.reduceEffects, isTrue);

      store.acceptedWrites = 0;
      await expectLater(controller.setReduceEffects(false), throwsStateError);
      expect(controller.state.reduceEffects, isTrue);
      expect(ThemeController(await restart()).state.reduceEffects, isTrue);
    });

    testWidgets('the switch calms every glass surface on this device only', (
      tester,
    ) async {
      final repository = _CountingRepository(sampleLedgerState());
      final container = await _open(
        tester,
        const ThemeModeScreen(),
        prefs: await restart(),
        repository: repository,
      );
      final toggle = find.byKey(const Key('appearance-reduce-effects'));
      await tester.ensureVisible(toggle);
      await _frames(tester);
      repository.saved.clear();

      await tester.tap(toggle);
      await _frames(tester);

      expect(container.read(themeControllerProvider).reduceEffects, isTrue);
      expect(store.writes, ['reduce_effects.v1']);
      expect(repository.saved, isEmpty, reason: 'not synced to the wallet');
      final look = container.read(appearanceLookProvider);
      for (final target in GlassComponentTarget.values) {
        final optics = look.optics(target);
        expect(optics.refractionLevel, 0, reason: target.name);
        expect(optics.specularOpacity, 0, reason: target.name);
        expect(
          optics.backgroundOpacity,
          GlassOpticRanges.backgroundOpacity.max,
        );
      }
    });
  });

  group('theme writes that touch several settings', () {
    final cases = <String, (String, Future<void> Function(ThemeController))>{
      'reset to defaults': ('color_intensity.v1', (c) => c.resetToDefaults()),
      'reset colors': ('color_intensity.v1', (c) => c.resetColorsToDefaults()),
      'custom accent': (
        'use_system_color.v1',
        (c) => c.setCustomAccentColor(const Color(0xFF3366FF)),
      ),
    };
    cases.forEach((name, value) {
      final (refusedKey, write) = value;
      test('$name that fails half way is undone after a restart too', () async {
        final controller = ThemeController(await restart());
        await controller.setPreference(AppThemePreference.light);
        await controller.setCustomAccentColor(const Color(0xFF00AA55));
        await controller.setUseSystemColor(true);
        await controller.setColorIntensity(1.5);
        await controller.setReduceEffects(true);
        final chosen = _theme(controller.state);
        store.refused.add(refusedKey);

        await expectLater(write(controller), throwsStateError);

        expect(_theme(controller.state), chosen);
        expect(_theme(ThemeController(await restart()).state), chosen);
      });
    });
  });

  testWidgets('the running app uses the preset and Reduce effects, and glass '
      'never fades text or icons', (tester) async {
    await _phone(tester);
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(prefs: await restart()),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const OneWalletApp(),
      ),
    );
    await _frames(tester);

    void expectGlass(double blur, String reason) {
      final glass = tester.widget<GlassTheme>(find.byType(GlassTheme).first);
      for (final variant in [glass.data.light, glass.data.dark]) {
        // The glass package multiplies the opacity of its child by this.
        expect(variant.settings?.visibility, 1.0, reason: reason);
        expect(variant.settings?.blur, blur, reason: reason);
      }
    }

    for (final preset in AppearancePreset.values) {
      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith(preset.applyTo);
      await _frames(tester);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      for (final theme in [app.theme!, app.darkTheme!]) {
        final applied = theme.extension<AppThemeCustomization>()!;
        expect(applied.surfaceContrast, preset.surfaceContrast);
        expect(applied.outlineThickness, preset.outlineThickness);
        expect(applied.outlineOpacity, preset.outlineOpacity);
        expect(applied.islandOutlineThickness, preset.islandOutlineThickness);
        expect(applied.islandOutlineOpacity, preset.islandOutlineOpacity);
        expect(applied.fabOutlineThickness, preset.fabOutlineThickness);
        expect(applied.fabOutlineOpacity, preset.fabOutlineOpacity);
      }
      expectGlass(
        preset.optics(GlassComponentTarget.general).blur,
        preset.name,
      );
    }

    await container
        .read(themeControllerProvider.notifier)
        .setReduceEffects(true);
    await _frames(tester);
    const reduced = AppearanceLook(AppearancePreset.vivid, reduceEffects: true);
    expectGlass(reduced.glassBlur, 'reduce effects');
    final glass = tester.widget<GlassTheme>(find.byType(GlassTheme).first);
    expect(glass.data.interaction.stretch, 0);
  });

  testWidgets('"Vibrancy & Saturation" follows the finger and saves once', (
    tester,
  ) async {
    final container = await _open(
      tester,
      const ThemeColorsScreen(),
      prefs: await restart(),
    );
    double stored() => container.read(themeControllerProvider).colorIntensity;
    final before = stored();
    final slider = await _sliderOf(tester, 'Vibrancy & Saturation');

    final box = tester.getRect(slider);
    final finger = await tester.startGesture(box.center);
    for (final part in [0.05, 0.1, 0.2, 0.3]) {
      await finger.moveTo(box.center + Offset(box.width * part, 0));
      await tester.pump();
    }
    final shown = tester.widget<Slider>(slider).value;
    expect(shown, isNot(before), reason: 'the thumb did not move');
    expect(stored(), before, reason: 'the whole app rebuilt during a drag');
    expect(store.writes, isEmpty, reason: 'saved during a drag');

    await finger.up();
    await _frames(tester);

    expect(stored(), closeTo(shown, 1e-9));
    expect(store.writes, ['color_intensity.v1']);
  });

  testWidgets('a screen reader hears the slider name and the next value, '
      'and its steps are saved like a drag', (tester) async {
    final handle = tester.ensureSemantics();
    final container = await _open(
      tester,
      const ThemeColorsScreen(),
      prefs: await restart(),
    );
    double stored() => container.read(themeControllerProvider).colorIntensity;
    await _sliderOf(tester, 'Vibrancy & Saturation');

    final node = find.semantics
        .byPredicate(
          (node) =>
              node.getSemanticsData().hasAction(SemanticsAction.increase) &&
              !node.isMergedIntoParent,
        )
        .evaluate()
        .single;
    final spoken = node.getSemanticsData();
    expect(spoken.label, contains('Vibrancy & Saturation'));
    expect(spoken.value, '100%');
    expect(spoken.increasedValue, '110%');
    expect(spoken.decreasedValue, '90%');

    void perform(SemanticsAction action) =>
        tester.binding.performSemanticsAction(
          SemanticsActionEvent(
            type: action,
            viewId: tester.view.viewId,
            nodeId: node.id,
          ),
        );
    perform(SemanticsAction.increase);
    await _frames(tester);
    expect(stored(), closeTo(1.1, 1e-9));
    expect(store.writes, ['color_intensity.v1']);

    perform(SemanticsAction.focus);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _frames(tester);
    expect(stored(), greaterThan(1.1));
    expect(store.writes, hasLength(2));
    handle.dispose();
  });

  testWidgets('a theme change that cannot be saved is undone and explained', (
    tester,
  ) async {
    final container = await _open(
      tester,
      const ThemeColorsScreen(),
      prefs: await restart(),
    );
    final before = container.read(themeControllerProvider).colorIntensity;
    final slider = await _sliderOf(tester, 'Vibrancy & Saturation');
    store.acceptedWrites = 0;

    await tester.drag(slider, const Offset(120, 0));
    await _frames(tester);

    expect(find.text("Couldn't save theme setting"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await _frames(tester);
    expect(container.read(themeControllerProvider).colorIntensity, before);
    expect(tester.widget<Slider>(slider).value, before);
  });

  testWidgets('links to the removed glass and outline pages open Theme', (
    tester,
  ) async {
    await _phone(tester);
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(prefs: await restart()),
    );
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light(),
        ),
      ),
    );
    await _frames(tester);

    for (final old in const [
      '/settings/glass',
      '/settings/theme/surfaces',
      '/settings/theme/outlines',
      '/settings/theme/lens',
    ]) {
      router.go(old);
      await _frames(tester);
      expect(
        router.routerDelegate.currentConfiguration.uri.path,
        '/settings/theme',
        reason: old,
      );
      expect(find.byType(ThemeModeScreen), findsOneWidget, reason: old);
    }
  });
}

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Glass previews animate, so the screens never become idle.
Future<void> _frames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<Finder> _sliderOf(WidgetTester tester, String title) async {
  final slider = find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == title,
    ),
    matching: find.byType(Slider),
  );
  expect(slider, findsOneWidget, reason: 'slider labelled "$title"');
  await tester.ensureVisible(slider);
  await _frames(tester);
  return slider;
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  Widget screen, {
  required SharedPreferences prefs,
  LedgerRepository? repository,
}) async {
  await _phone(tester);
  final container = ProviderContainer(
    overrides: authenticatedSampleOverrides(
      prefs: prefs,
      repository: repository,
    ),
  );
  addTearDown(container.dispose);
  container.read(ledgerProvider);
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: AppTheme.light(), home: screen),
    ),
  );
  await _frames(tester);
  return container;
}
