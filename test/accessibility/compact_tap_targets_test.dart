import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

/// A11Y-1: `VisualDensity.compact` shrinks Material's padded tap target to
/// 40dp. The shared compact styles must keep compact visuals and a 48dp hit
/// area.
void main() {
  Future<void> pumpButtons(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: const ValueKey('text'),
                    style: AppButtonStyles.compact(context),
                    onPressed: () {},
                    child: const Text('Edit'),
                  ),
                  FilledButton.tonal(
                    key: const ValueKey('filled'),
                    style: AppButtonStyles.compact(context),
                    onPressed: () {},
                    child: const Text('Play'),
                  ),
                  OutlinedButton(
                    key: const ValueKey('outlined'),
                    style: AppButtonStyles.compact(context),
                    onPressed: () {},
                    child: const Text('Copy'),
                  ),
                  TextButton.icon(
                    key: const ValueKey('destructive'),
                    style: AppButtonStyles.destructiveText(context)
                        .merge(AppButtonStyles.compact(context)),
                    onPressed: () {},
                    icon: const Icon(Icons.clear_rounded, size: 16),
                    label: const Text('Clear'),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton.outlined(
                        key: const ValueKey('icon-outlined'),
                        style: AppButtonStyles.compactIcon,
                        tooltip: 'Previous step',
                        onPressed: () {},
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      IconButton.filledTonal(
                        key: const ValueKey('icon-tonal'),
                        style: AppButtonStyles.compactIcon,
                        tooltip: 'Close',
                        onPressed: () {},
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('compact button styles keep a 48dp tap target', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpButtons(tester);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      for (final key in [
        'text',
        'filled',
        'outlined',
        'destructive',
        'icon-outlined',
        'icon-tonal',
      ]) {
        final box = tester.getSize(find.byKey(ValueKey(key)));
        expect(box.height, greaterThanOrEqualTo(48), reason: key);
      }
    } finally {
      handle.dispose();
    }
  });

  testWidgets('compact button styles keep their compact visual height', (
    tester,
  ) async {
    await pumpButtons(tester);
    for (final key in [
      'text',
      'filled',
      'outlined',
      'destructive',
      'icon-outlined',
      'icon-tonal',
    ]) {
      final surface = find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Material),
      );
      expect(tester.getSize(surface.first).height, 32, reason: key);
    }
  });
}
