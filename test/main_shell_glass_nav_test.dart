import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/app/one_wallet_app.dart';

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

  testWidgets('Liquid Glass island indicator follows page swipes', (
    tester,
  ) async {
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

    final tabBar = find.byType(GlassTabBar);
    expect(tabBar, findsOneWidget);
    expect(tester.widget<GlassTabBar>(tabBar).selectedIndex, 0);
    final glass = tester.widget<GlassTabBar>(tabBar);
    expect(glass.settings, isNotNull);
    expect(glass.settings?.whitenStrength, 0);

    await tester.drag(find.byType(PageView), const Offset(-320, 0));
    await tester.pumpAndSettle();

    expect(tester.widget<GlassTabBar>(tabBar).selectedIndex, 1);
  });

  testWidgets(
    'System back press on non-home tab does not reset selected tab to home',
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

      final tabBar = find.byType(GlassTabBar);
      expect(tester.widget<GlassTabBar>(tabBar).selectedIndex, 0);

      // Switch to tab 1 (History)
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<GlassTabBar>(tabBar).selectedIndex, 1);

      // Simulate system back button
      final handled = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Must not reset to home tab (tab 0)
      expect(tester.widget<GlassTabBar>(tabBar).selectedIndex, 1);
      expect(handled, isFalse);
    },
  );

  testWidgets('navigation drawer labels Automations instead of Workflows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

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

    final scaffoldState = tester.state<ScaffoldState>(
      find.byType(Scaffold).first,
    );
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();

    final automationsFinder = find.text('Automations');
    await tester.scrollUntilVisible(
      automationsFinder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(automationsFinder, findsOneWidget);
    expect(find.text('Workflows'), findsNothing);
  });
}
