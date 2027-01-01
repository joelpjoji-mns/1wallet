import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/widgets/app_kit.dart';

import 'test_harness.dart';

/// Pictures of the shared building blocks that almost every screen is made of.
///
/// Update them only after looking at the old and new image side by side:
/// `flutter test --update-goldens test/shared_components_golden_test.dart`.
void main() {
  setUpAll(() async {
    await ensureInterFontLoadedForTests();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  Widget settingsRows() => AppGroupedSection(
    header: 'Wallet',
    children: [
      AppGroupedTile(
        leading: const Icon(Icons.account_balance_outlined),
        title: const Text('Accounts'),
        subtitle: const Text('Cash, bank and savings'),
        showChevron: true,
        onTap: () {},
      ),
      AppGroupedTile(
        leading: const Icon(Icons.delete_outline_rounded),
        title: const Text('Delete wallet'),
        destructive: true,
        showChevron: true,
        onTap: () {},
      ),
    ],
  );

  Widget emptyState() => EmptyState(
    icon: Icons.receipt_long_outlined,
    title: 'No records yet',
    body: 'Add your first record to see it here.',
    actionLabel: 'Add record',
    onAction: () {},
  );

  Widget confirmDialog() => const AppConfirmDialog(
    title: 'Delete account?',
    message: 'The account and its 12 records move to the trash.',
    confirmLabel: 'Delete',
    destructive: true,
  );

  for (final (name, build, width, height, scale, amoled) in [
    ('settings_rows_360_light', settingsRows, 360.0, 260.0, 1.0, false),
    ('settings_rows_320_large_amoled', settingsRows, 320.0, 460.0, 2.0, true),
    ('empty_state_360_amoled', emptyState, 360.0, 400.0, 1.0, true),
    ('confirm_dialog_320_light', confirmDialog, 320.0, 320.0, 1.0, false),
  ]) {
    testWidgets('$name looks as approved', (tester) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: (amoled ? AppTheme.amoled() : AppTheme.light()).copyWith(
            platform: TargetPlatform.android,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(child: build()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
