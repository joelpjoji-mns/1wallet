import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final fontLoader = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      fontLoader.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await fontLoader.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'root rebuilds ThemeData only when the theme inputs actually change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(prefs: prefs),
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const OneWalletApp(),
        ),
      );
      await tester.pumpAndSettle();

      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      double? glassBlur() => tester
          .widget<GlassTheme>(find.byType(GlassTheme).first)
          .data
          .light
          .settings
          ?.blur;
      final initialLight = app().theme;
      final initialDark = app().darkTheme;
      expect(initialLight, isNotNull);

      // Re-emitting identical theme values must not rebuild both themes.
      final themeController = container.read(themeControllerProvider.notifier);
      await themeController.setPreference(
        container.read(themeControllerProvider).preference,
      );
      await themeController.setColorIntensity(
        container.read(themeControllerProvider).colorIntensity,
      );
      await tester.pump();
      expect(identical(app().theme, initialLight), isTrue);
      expect(identical(app().darkTheme, initialDark), isTrue);

      // Reduce effects updates the glass theme but reuses ThemeData.
      final blurBefore = glassBlur();
      await themeController.setReduceEffects(true);
      await tester.pump();
      expect(glassBlur(), isNot(blurBefore));
      expect(identical(app().theme, initialLight), isTrue);
      expect(identical(app().darkTheme, initialDark), isTrue);

      // A glass-only write that keeps the same preset reuses ThemeData too.
      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith((live) => live.copyWith(glassBlurLevel: 14.5));
      await tester.pump();
      expect(identical(app().theme, initialLight), isTrue);
      expect(identical(app().darkTheme, initialDark), isTrue);

      // A preset with different surface contrast rebuilds the themes.
      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith(AppearancePreset.vivid.applyTo);
      await tester.pump();
      expect(identical(app().theme, initialLight), isFalse);
      final vividLight = app().theme;
      final vividDark = app().darkTheme;

      // A real theme change still rebuilds both themes.
      await themeController.setColorIntensity(1.4);
      await tester.pump();
      expect(identical(app().theme, vividLight), isFalse);
      expect(identical(app().darkTheme, vividDark), isFalse);

      await tester.pump(const Duration(milliseconds: 600));
    },
  );
}
