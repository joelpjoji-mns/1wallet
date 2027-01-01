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
import 'package:one_wallet_flutter/src/features/settings/glass_effect_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/theme_subpages.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'fixtures/sample_ledger.dart';
import 'known_issue.dart';
import 'test_harness.dart';

/// Device storage that records each theme write and can refuse them.
class _DeviceStore extends InMemorySharedPreferencesStore {
  _DeviceStore() : super.empty();

  final writes = <String>[];

  /// Writes still accepted before the device starts refusing them.
  int? acceptedWrites;

  Future<bool> _write(String key, Future<bool> Function() write) async {
    final left = acceptedWrites;
    if (left != null) {
      if (left == 0) return false;
      acceptedWrites = left - 1;
    }
    if (key.contains('.theme.')) writes.add(key.split('.theme.').last);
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

typedef _Setting = ({
  String name,
  double Function(AppThemeState) read,
  Future<void> Function(ThemeController, double) write,
  double min,
  double max,
  double Function(AppThemeCustomization)? applied,
});

final _settings = <_Setting>[
  (
    name: 'color_intensity.v1',
    read: (s) => s.colorIntensity,
    write: (c, v) => c.setColorIntensity(v),
    min: 0.2,
    max: 1.8,
    applied: null,
  ),
  (
    name: 'surface_contrast.v1',
    read: (s) => s.surfaceContrast,
    write: (c, v) => c.setSurfaceContrast(v),
    min: 0,
    max: 1.8,
    applied: (t) => t.surfaceContrast,
  ),
  (
    name: 'outline_thickness.v1',
    read: (s) => s.outlineThickness,
    write: (c, v) => c.setOutlineThickness(v),
    min: 0,
    max: 2.5,
    applied: (t) => t.outlineThickness,
  ),
  (
    name: 'outline_opacity.v1',
    read: (s) => s.outlineOpacity,
    write: (c, v) => c.setOutlineOpacity(v),
    min: 0,
    max: 1,
    applied: (t) => t.outlineOpacity,
  ),
  (
    name: 'island_outline_thickness.v1',
    read: (s) => s.islandOutlineThickness,
    write: (c, v) => c.setIslandOutlineThickness(v),
    min: 0,
    max: 2.5,
    applied: (t) => t.islandOutlineThickness,
  ),
  (
    name: 'island_outline_opacity.v1',
    read: (s) => s.islandOutlineOpacity,
    write: (c, v) => c.setIslandOutlineOpacity(v),
    min: 0,
    max: 1,
    applied: (t) => t.islandOutlineOpacity,
  ),
  (
    name: 'fab_outline_thickness.v1',
    read: (s) => s.fabOutlineThickness,
    write: (c, v) => c.setFabOutlineThickness(v),
    min: 0,
    max: 2.5,
    applied: (t) => t.fabOutlineThickness,
  ),
  (
    name: 'fab_outline_opacity.v1',
    read: (s) => s.fabOutlineOpacity,
    write: (c, v) => c.setFabOutlineOpacity(v),
    min: 0,
    max: 1,
    applied: (t) => t.fabOutlineOpacity,
  ),
];

Map<String, double> _values(AppThemeState state) => {
  for (final setting in _settings) setting.name: setting.read(state),
};

void main() {
  late _DeviceStore store;

  /// Prefs as a newly started app process would read them from the device.
  Future<SharedPreferences> restart() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesStorePlatform.instance = store;
    return SharedPreferences.getInstance();
  }

  setUp(() => store = _DeviceStore());

  group('each appearance setting', () {
    for (final setting in _settings) {
      test('${setting.name} survives a restart and changes nothing '
          'else', () async {
        final controller = ThemeController(await restart());
        final before = _values(controller.state);
        final chosen = (setting.min + setting.max) / 2 + 0.05;

        await setting.write(controller, chosen);

        final reopened = ThemeController(await restart());
        expect(_values(reopened.state), {...before, setting.name: chosen});
      });

      test('${setting.name} stays inside its slider range', () async {
        final controller = ThemeController(await restart());
        await setting.write(controller, setting.max + 50);
        expect(setting.read(controller.state), setting.max);
        await setting.write(controller, setting.min - 50);
        expect(setting.read(controller.state), setting.min);
        expect(
          setting.read(ThemeController(await restart()).state),
          setting.min,
        );
      });

      test('${setting.name} goes back when the device refuses the '
          'write', () async {
        final controller = ThemeController(await restart());
        await setting.write(controller, setting.max);
        store.acceptedWrites = 0;

        await expectLater(
          setting.write(controller, setting.min),
          throwsStateError,
        );

        expect(setting.read(controller.state), setting.max);
        expect(
          setting.read(ThemeController(await restart()).state),
          setting.max,
        );
      });
    }

    test('a reset that fails half way is undone after a restart too', () async {
      final controller = ThemeController(await restart());
      for (final setting in _settings) {
        await setting.write(controller, setting.max);
      }
      final chosen = _values(controller.state);
      store.acceptedWrites = 2;

      await expectLater(controller.resetOutlinesToDefaults(), throwsStateError);

      expect(_values(controller.state), chosen);
      final reopened = _values(ThemeController(await restart()).state);
      await knownIssue(
        'The dialog says the reset was undone, but the values written before '
        'the failure stay on the device and appear after a restart.',
        () => expect(reopened, chosen),
      );
    });
  });

  testWidgets('the running app uses every appearance setting, and glass '
      'settings never fade text or icons', (tester) async {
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

    final controller = container.read(themeControllerProvider.notifier);
    for (final setting in _settings.where((s) => s.applied != null)) {
      await setting.write(controller, setting.max);
    }
    await _frames(tester);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    for (final theme in [app.theme!, app.darkTheme!]) {
      final applied = theme.extension<AppThemeCustomization>()!;
      for (final setting in _settings.where((s) => s.applied != null)) {
        expect(setting.applied!(applied), setting.max, reason: setting.name);
      }
    }

    for (final optics in [0.0, 1.0]) {
      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith(
            (live) => live.withGlassCustomOptics(
              blur: optics * GlassOpticRanges.blur.max,
              backgroundOpacity:
                  optics * GlassOpticRanges.backgroundOpacity.max,
              refractionLevel: optics * GlassOpticRanges.refractionLevel.max,
              specularOpacity: optics,
            ),
          );
      await _frames(tester);
      final glass = tester.widget<GlassTheme>(find.byType(GlassTheme).first);
      for (final variant in [glass.data.light, glass.data.dark]) {
        // The glass package multiplies the opacity of its child by this.
        expect(variant.settings?.visibility, 1.0, reason: 'optics at $optics');
        expect(
          variant.settings?.blur,
          optics * GlassOpticRanges.blur.max,
          reason: 'optics at $optics',
        );
      }
    }
  });

  final sliders = [
    (const ThemeColorsScreen(), 'Vibrancy & Saturation', _settings[0]),
    (
      const ThemeSurfaceContrastScreen(),
      'Card & Surface Elevation',
      _settings[1],
    ),
    (const ThemeOutlinesScreen(), 'Card outline thickness', _settings[2]),
    (
      const ThemeOutlinesScreen(),
      'Card outline opacity & transparency',
      _settings[3],
    ),
    (const ThemeOutlinesScreen(), 'Island bar outline thickness', _settings[4]),
    (const ThemeOutlinesScreen(), 'Island bar outline opacity', _settings[5]),
    (const ThemeOutlinesScreen(), 'FAB outline thickness', _settings[6]),
    (const ThemeOutlinesScreen(), 'FAB outline opacity', _settings[7]),
  ];
  for (final (screen, title, setting) in sliders) {
    testWidgets('"$title" follows the finger and saves once', (tester) async {
      final container = await _open(tester, screen, prefs: await restart());
      double stored() => setting.read(container.read(themeControllerProvider));
      final before = stored();
      final slider = await _sliderOf(tester, title);
      final others = _values(container.read(themeControllerProvider))
        ..remove(setting.name);

      final box = tester.getRect(slider);
      final goRight = before < (setting.min + setting.max) / 2;
      final finger = await tester.startGesture(box.center);
      for (final part in [0.05, 0.1, 0.2, 0.3]) {
        await finger.moveTo(
          box.center + Offset(box.width * (goRight ? part : -part), 0),
        );
        await tester.pump();
      }
      final shown = tester.widget<Slider>(slider).value;
      expect(shown, isNot(before), reason: 'the thumb did not move');
      expect(stored(), before, reason: 'the whole app rebuilt during a drag');
      expect(store.writes, isEmpty, reason: 'saved during a drag');

      await finger.up();
      await _frames(tester);

      expect(stored(), closeTo(shown, 1e-9));
      expect(store.writes, [setting.name]);
      expect(
        _values(container.read(themeControllerProvider))..remove(setting.name),
        others,
      );
    });
  }

  testWidgets('a screen reader or keyboard step is saved like a drag', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final container = await _open(
      tester,
      const ThemeOutlinesScreen(),
      prefs: await restart(),
    );
    double stored() => container.read(themeControllerProvider).outlineThickness;
    final before = stored();

    final node = find.semantics
        .byAction(SemanticsAction.increase)
        .evaluate()
        .first;
    final spoken = node.getSemanticsData();
    expect(spoken.value, '0.4 px');
    await knownIssue(
      'The slider itself has no name for a screen reader: its label is '
      'merged into the text of the whole page.',
      () => expect(spoken.label, contains('Card outline thickness')),
    );
    await knownIssue(
      'The slider announces the current value as the next value, because '
      'semanticFormatterCallback ignores its argument.',
      () => expect(spoken.increasedValue, isNot(spoken.value)),
    );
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
    final afterReader = stored();
    expect(afterReader, greaterThan(before));
    expect(store.writes, ['outline_thickness.v1']);

    perform(SemanticsAction.focus);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _frames(tester);
    expect(stored(), greaterThan(afterReader));
    expect(store.writes, hasLength(2));
    handle.dispose();
  });

  testWidgets('a theme change that cannot be saved is undone and explained', (
    tester,
  ) async {
    final container = await _open(
      tester,
      const ThemeOutlinesScreen(),
      prefs: await restart(),
    );
    final before = container.read(themeControllerProvider).outlineOpacity;
    final slider = await _sliderOf(
      tester,
      'Card outline opacity & transparency',
    );
    store.acceptedWrites = 0;

    await tester.drag(slider, const Offset(120, 0));
    await _frames(tester);

    expect(find.text("Couldn't save theme setting"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await _frames(tester);
    expect(container.read(themeControllerProvider).outlineOpacity, before);
    expect(tester.widget<Slider>(slider).value, before);
  });

  final opticsSliders = [
    (
      const GlassEffectScreen(),
      'Blur Radius',
      (GlassComponentOptics o) => o.blur,
    ),
    (
      const GlassEffectScreen(),
      'Background Opacity',
      (GlassComponentOptics o) => o.backgroundOpacity,
    ),
    (
      const ThemeLensScreen(),
      'Refraction Strength',
      (GlassComponentOptics o) => o.refractionLevel,
    ),
    (
      const ThemeLensScreen(),
      'Rim Sheen / Specular',
      (GlassComponentOptics o) => o.specularOpacity,
    ),
  ];
  for (final (screen, title, read) in opticsSliders) {
    testWidgets('"$title" changes only the chosen surface', (tester) async {
      final repository = _CountingRepository(sampleLedgerState());
      final container = await _open(
        tester,
        screen,
        prefs: await restart(),
        repository: repository,
      );
      LedgerPreferences live() => container.read(ledgerProvider).preferences;
      final before = live();

      final surface = find.text(GlassComponentTarget.toolbars.shortLabel);
      await tester.ensureVisible(surface);
      await _frames(tester);
      await tester.tap(surface);
      await _frames(tester);
      final slider = await _sliderOf(tester, title);
      expect(
        tester.widget<Slider>(slider).value,
        read(before.opticsFor(GlassComponentTarget.toolbars)),
        reason: 'the slider shows another surface',
      );
      repository.saved.clear();

      final box = tester.getRect(slider);
      final goRight =
          tester.widget<Slider>(slider).value <
          tester.widget<Slider>(slider).max / 2;
      final finger = await tester.startGesture(box.center);
      for (final part in [0.1, 0.2, 0.3]) {
        await finger.moveTo(
          box.center + Offset(box.width * (goRight ? part : -part), 0),
        );
        await tester.pump();
      }
      final shown = tester.widget<Slider>(slider).value;
      expect(identical(live(), before), isTrue, reason: 'saved during a drag');
      await finger.up();
      await _frames(tester);
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      expect(
        read(live().opticsFor(GlassComponentTarget.toolbars)),
        closeTo(shown, 1e-9),
      );
      for (final target in GlassComponentTarget.values) {
        if (target == GlassComponentTarget.toolbars) continue;
        expect(
          live().opticsFor(target),
          before.opticsFor(target),
          reason: target.name,
        );
      }
      final reopened = decodeLedgerState(
        encodeLedgerState(repository.saved.last),
      );
      expect(
        read(reopened.preferences.opticsFor(GlassComponentTarget.toolbars)),
        closeTo(shown, 1e-9),
      );
      expect(
        reopened.transactions.length,
        sampleLedgerState().transactions.length,
      );
    });
  }

  testWidgets('resetting every glass surface asks first', (tester) async {
    final custom = GlassComponentTarget.values.fold(
      const LedgerPreferences(),
      (prefs, target) => prefs.withComponentOptics(
        target,
        finish: AppGlassFinish.clear,
        blur: 3,
        backgroundOpacity: 0.11,
        refractionLevel: 1.7,
        specularOpacity: 0.91,
      ),
    );
    final container = await _open(
      tester,
      const GlassEffectScreen(),
      prefs: await restart(),
      repository: _CountingRepository(
        sampleLedgerState().copyWith(preferences: custom),
      ),
    );
    LedgerPreferences live() => container.read(ledgerProvider).preferences;

    Future<void> askToReset() async {
      final button = find.widgetWithText(TextButton, 'Reset all');
      await tester.ensureVisible(button);
      await _frames(tester);
      await tester.tap(button);
      await _frames(tester);
    }

    await askToReset();
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    for (final target in GlassComponentTarget.values) {
      expect(live().opticsFor(target), custom.opticsFor(target));
    }

    await askToReset();
    await tester.tap(find.byKey(const Key('glass-reset-all-confirm')));
    await _frames(tester);
    for (final target in GlassComponentTarget.values) {
      expect(
        live().opticsFor(target),
        GlassComponentOptics.defaultFor(target),
        reason: target.name,
      );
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
