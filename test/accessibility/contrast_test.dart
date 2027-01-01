import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import '../test_harness.dart';

/// WCAG 2.1 contrast ratio between two opaque colours.
double _ratio(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Text and background colours the app draws on top of each other.
final _pairs = <String, (Color, Color) Function(ColorScheme)>{
  'text on a page': (s) => (s.onSurface, s.surface),
  'text on a card': (s) => (s.onSurface, s.surfaceContainerLow),
  'text on a raised card': (s) => (s.onSurface, s.surfaceContainerHigh),
  'secondary text on a page': (s) => (s.onSurfaceVariant, s.surface),
  'secondary text on a card': (s) =>
      (s.onSurfaceVariant, s.surfaceContainerLow),
  'links and actions on a page': (s) => (s.primary, s.surface),
  'errors on a page': (s) => (s.error, s.surface),
  'label on a filled button': (s) => (s.onPrimary, s.primary),
  'label on a tinted chip': (s) => (s.onPrimaryContainer, s.primaryContainer),
};

/// Text below 4.5:1 today, as `theme | route | label`. Found by this test and
/// reported, not yet fixed. Remove an entry when the screen is fixed.
const _knownLowContrast = <String>{
  // Accent text on an accent-tinted button, 4.46:1 and 4.02:1.
  'light | /settings | Sync now',
  'light | /data-backup | Export to file',
  'light | /review | View',
  // White text on the selected record type, 3.98:1.
  'amoled | /add | Expense',
};

/// Pages whose text sits on opaque cards. The three main tabs are left out:
/// their text is drawn over live glass and charts, where the sampled
/// background depends on the date and on what has scrolled underneath.
const _routes = [
  '/settings',
  '/accounts',
  '/add',
  '/transaction/tx-salary',
  '/settings/currencies',
  '/data-backup',
  '/review',
  '/guides',
  '/loans',
  '/recurring',
];

void main() {
  setUpAll(() async {
    await ensureInterFontLoadedForTests();
    await initializeDateFormatting('en_IN');
  });

  for (final amoled in [false, true]) {
    final name = amoled ? 'amoled' : 'light';
    ThemeData theme({
      Color? accent,
      double intensity = 1,
      double contrast = 1,
    }) => (amoled ? AppTheme.amoled : AppTheme.light)(
      customAccentColor: accent,
      useSystemColor: accent == null,
      colorIntensity: intensity,
      surfaceContrast: contrast,
    );

    test('every accent, intensity and elevation stays readable in $name', () {
      final failures = <String>[];
      for (final option in AppThemeAccents.options) {
        for (final intensity in [0.2, 1.0, 1.8]) {
          for (final contrast in [0.0, 1.0, 1.8]) {
            final scheme = theme(
              accent: option.color,
              intensity: intensity,
              contrast: contrast,
            ).colorScheme;
            for (final MapEntry(key: pair, value: colors) in _pairs.entries) {
              final (text, background) = colors(scheme);
              final ratio = _ratio(text, background);
              if (ratio >= 4.5) continue;
              failures.add(
                '$pair: ${ratio.toStringAsFixed(2)} with ${option.name}, '
                'intensity $intensity, elevation $contrast',
              );
            }
          }
        }
      }
      expect(failures, isEmpty, reason: failures.join('\n'));
    });

    testWidgets('main pages have readable text in $name', (tester) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(),
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(theme: theme(), routerConfig: router),
        ),
      );

      final failures = <String>{};
      for (final route in _routes) {
        router.go(route);
        for (var frame = 0; frame < 10; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final result = await textContrastGuideline.evaluate(tester);
        if (result.passed) continue;
        final problems = RegExp(
          r'label: "([^"]*)"[\s\S]*?Expected contrast ratio of at least '
          r'([\d.]+) but found ([\d.]+)',
        ).allMatches(result.reason!);
        expect(problems, isNotEmpty, reason: 'unreadable: ${result.reason}');
        for (final match in problems) {
          final entry = '$name | $route | ${match[1]}';
          if (_knownLowContrast.contains(entry)) continue;
          failures.add('$entry: ${match[3]} instead of ${match[2]}');
        }
      }
      handle.dispose();
      expect(failures, isEmpty, reason: failures.join('\n'));
    });
  }
}
