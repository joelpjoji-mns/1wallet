import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

void main() {
  test(
    'surfaceContrast changes surfaceContainerLow in both Light and AMOLED',
    () {
      final lightLow = AppTheme.light(
        useSystemColor: false,
        surfaceContrast: 0.2,
      );
      final lightHigh = AppTheme.light(
        useSystemColor: false,
        surfaceContrast: 1.6,
      );
      expect(
        lightLow.colorScheme.surfaceContainerLow,
        isNot(equals(lightHigh.colorScheme.surfaceContainerLow)),
      );

      final amoledLow = AppTheme.amoled(
        useSystemColor: false,
        surfaceContrast: 0.2,
      );
      final amoledHigh = AppTheme.amoled(
        useSystemColor: false,
        surfaceContrast: 1.6,
      );
      expect(
        amoledLow.colorScheme.surfaceContainerLow,
        isNot(equals(amoledHigh.colorScheme.surfaceContainerLow)),
      );
    },
  );

  testWidgets(
    'outlineThickness 0 disables card borders in both Light and AMOLED',
    (tester) async {
      for (final theme in [
        AppTheme.light(
          useSystemColor: false,
          outlineThickness: 0.0,
          outlineOpacity: 1.0,
        ),
        AppTheme.amoled(
          useSystemColor: false,
          outlineThickness: 0.0,
          outlineOpacity: 1.0,
        ),
      ]) {
        late BoxDecoration panelDecoration;
        late ShapeBorder panelShape;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) {
                panelDecoration = AppSurfaces.panel(context);
                panelShape = AppSurfaces.panelShape(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(panelDecoration.border, isNull);
        expect((panelShape as RoundedRectangleBorder).side, BorderSide.none);
      }
    },
  );

  test(
    'resolveGlassFinish respects specularOpacity in both Light and Dark',
    () {
      const withRim = GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 10,
        backgroundOpacity: 0.2,
        refractionLevel: 1.0,
        specularOpacity: 0.8,
      );
      const noRim = GlassComponentOptics(
        finish: AppGlassFinish.regular,
        blur: 10,
        backgroundOpacity: 0.2,
        refractionLevel: 1.0,
        specularOpacity: 0.0,
      );

      final darkWithRim = resolveGlassFinish(withRim, isDark: true);
      final darkNoRim = resolveGlassFinish(noRim, isDark: true);
      final lightWithRim = resolveGlassFinish(withRim, isDark: false);
      final lightNoRim = resolveGlassFinish(noRim, isDark: false);

      expect(darkWithRim.rim, isNotNull);
      expect(darkWithRim.rim.a, greaterThan(0));
      expect(darkNoRim.rim, Colors.transparent);
      expect(lightWithRim.rim, isNotNull);
      expect(lightWithRim.rim.a, greaterThan(0));
      expect(lightWithRim.rim.r, greaterThan(0.5));
      expect(lightWithRim.rim.g, greaterThan(0.5));
      expect(lightWithRim.rim.b, greaterThan(0.5));
      expect(lightNoRim.rim, Colors.transparent);
      expect(darkWithRim.tint.computeLuminance(), lessThan(0.1));
      expect(lightWithRim.tint.computeLuminance(), greaterThan(0.9));
    },
  );

  test('GlassHost and BottomIslandNavBar keys exclude numeric slider fields to prevent drag lag', () {
    final appSource = File('lib/src/app/one_wallet_app.dart')
        .readAsStringSync();
    expect(appSource, contains('g1455.GlassHost('));
    final glassHostKey = RegExp(
      r"GlassHost\(\s*key:\s*(?:const )?ValueKey\(([^)]+)\)",
    ).firstMatch(appSource)?.group(1);
    // If a key exists the pattern must capture it, or the loop below is skipped.
    expect(
      RegExp(r'GlassHost\(\s*key:').hasMatch(appSource),
      glassHostKey != null,
    );
    if (glassHostKey != null) {
      for (final forbidden in [
        'surfaceContrast',
        'outlineThickness',
        'outlineOpacity',
        'islandOutlineThickness',
        'fabOutlineThickness',
        'colorIntensity',
        'blurSigmaLogical',
        'tint.a',
        'rim.a',
        'optics.strength',
      ]) {
        expect(
          glassHostKey,
          isNot(contains(forbidden)),
          reason:
              'GlassHost ValueKey must not remount the app on $forbidden drag',
        );
      }
    }

    final shellSource = File('lib/src/features/main/main_shell.dart')
        .readAsStringSync();
    expect(shellSource, contains('BottomIslandNavBar('));
    final islandKey = RegExp(
      r"BottomIslandNavBar\(\s*key:\s*(?:const )?ValueKey\(([\s\S]*?)\),",
    ).firstMatch(shellSource)?.group(1);
    expect(
      RegExp(r'BottomIslandNavBar\(\s*key:').hasMatch(shellSource),
      islandKey != null,
    );
    if (islandKey != null) {
      for (final forbidden in [
        'islandOutlineThickness',
        'islandOutlineOpacity',
        'blurSigmaLogical',
        'tint.a',
        'rim.a',
        'optics.strength',
      ]) {
        expect(
          islandKey,
          isNot(contains(forbidden)),
          reason:
              'BottomIslandNavBar ValueKey must not remount on $forbidden drag',
        );
      }
    }
  });
}
