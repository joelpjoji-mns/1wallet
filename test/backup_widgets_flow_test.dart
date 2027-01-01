import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/app_mode.dart';
import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/backup_export_reminder.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'test_harness.dart';

// ignore_for_file: dead_code
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final font = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await font.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('backup actions remain single-line at large text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: authenticatedSampleOverrides(),
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const DataBackupScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Back up now', 'Export to file', 'Export JSON']) {
      final text = find.text(label);
      await tester.ensureVisible(text);
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: text,
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      );
      expect(
        paragraph.size.height,
        lessThanOrEqualTo(paragraph.preferredLineHeight + 1),
        reason: label,
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline export reminder actions stay single-line at 320px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appModeProvider.overrideWithValue(AppMode.offline),
          ...authenticatedSampleOverrides(),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const DataBackupScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in [
      PortableExportReminderCard.exportKey,
      PortableExportReminderCard.dismissKey,
    ]) {
      final button = find.byKey(key);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: button, matching: find.byType(RichText)),
      );
      expect(
        paragraph.size.height,
        lessThanOrEqualTo(paragraph.preferredLineHeight + 1),
        reason: '$key',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Widgets screen persists home widget order changes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    final container = ProviderContainer(
      overrides: authenticatedSampleOverrides(),
    );
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            routerConfig: router,
            theme: AppTheme.light(),
            darkTheme: AppTheme.amoled(),
          ),
        ),
      );
      router.go('/');
      await tester.pumpAndSettle();
      container.read(homeWidgetReorderModeProvider.notifier).state = true;
      await tester.pumpAndSettle();

      final moveDown = find.bySemanticsLabel('Move down Balance Hero');
      expect(moveDown, findsOneWidget);
      await tester.tap(moveDown);
      await tester.pumpAndSettle();
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      expect(
        container.read(ledgerProvider).preferences.homeWidgetOrder.take(2),
        ['accountGrid', 'balanceHero'],
      );

      container.read(homeWidgetReorderModeProvider.notifier).state = false;
      await tester.pumpAndSettle();
      router.go('/widgets');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset order'));
      await tester.pumpAndSettle();
      await container.read(ledgerProvider.notifier).flushPendingWrites();

      expect(
        container.read(ledgerProvider).preferences.homeWidgetOrder.take(2),
        ['balanceHero', 'accountGrid'],
      );
    } finally {
      handle.dispose();
    }
  });
}
