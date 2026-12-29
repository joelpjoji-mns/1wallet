import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/services/native_widget_appearance.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

void main() {
  test('native palettes follow the actual Flutter theme and custom accent', () {
    final light = AppTheme.light(
      useSystemColor: false,
      customAccentColor: AppThemeAccents.sapphire,
    );
    final dark = AppTheme.amoled(
      useSystemColor: false,
      customAccentColor: AppThemeAccents.sapphire,
    );
    final appearance = buildNativeWidgetAppearance(light: light, dark: dark);
    for (final entry in {'light': light, 'dark': dark}.entries) {
      final palette = appearance[entry.key]! as Map<String, Object>;
      expect(palette['primary'], entry.value.colorScheme.primary.toARGB32());
      expect(palette['surface'], entry.value.colorScheme.surface.toARGB32());
      expect(
        palette['foreground'],
        entry.value.colorScheme.onSurface.toARGB32(),
      );
    }
    final icons = appearance['icons']! as Map<String, int>;
    expect(icons['safe'], Icons.speed_outlined.codePoint);
    expect(icons['tag_cloud'], Icons.label_outline_rounded.codePoint);
    expect(appearance['themeMode'], 'system');

    final lightMode = buildNativeWidgetAppearance(
      light: light,
      dark: dark,
      themeMode: ThemeMode.light,
    );
    expect(lightMode['themeMode'], 'light');

    final amoledMode = buildNativeWidgetAppearance(
      light: light,
      dark: dark,
      themeMode: ThemeMode.dark,
    );
    expect(amoledMode['themeMode'], 'amoled');

    final nonAmoledDark = dark.copyWith(
      colorScheme: dark.colorScheme.copyWith(surface: const Color(0xFF121418)),
    );
    final darkMode = buildNativeWidgetAppearance(
      light: light,
      dark: nonAmoledDark,
      themeMode: ThemeMode.dark,
    );
    expect(darkMode['themeMode'], 'dark');
  });
}
