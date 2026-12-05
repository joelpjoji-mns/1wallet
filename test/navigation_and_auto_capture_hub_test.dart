import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/features/capture/auto_capture_hub_screen.dart';
import 'package:one_wallet_flutter/src/features/main/main_shell.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'test_harness.dart';

const _nativeCaptureChannel = MethodChannel('com.joelpjoji.one.wallet/sms');

Future<void> _pumpSettleFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('en_IN');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_nativeCaptureChannel, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_nativeCaptureChannel, null);
  });

  testWidgets(
    'AppMainDrawer hides Categories, Widgets, and Import statements while keeping Auto Capture',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(prefs: prefs),
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              drawer: AppMainDrawer(selectedIndex: 0, onTabSelected: (_) {}),
              body: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await _pumpSettleFrames(tester);

      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await _pumpSettleFrames(tester);

      expect(find.text('Categories'), findsNothing);
      expect(find.text('Widgets'), findsNothing);
      expect(find.text('Import statements'), findsNothing);

      expect(find.text('Auto Capture'), findsOneWidget);
      expect(find.text('Automations'), findsOneWidget);
      expect(find.text('Currencies'), findsOneWidget);
      expect(find.text('Sync'), findsOneWidget);
      expect(find.text('Data backup'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsScreen exposes Categories, Dashboard widgets, and Import statements',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(prefs: prefs),
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await _pumpSettleFrames(tester);
      router.go('/settings');
      await _pumpSettleFrames(tester);

      Future<void> verifyRouteTap(String label, String expectedPath) async {
        final item = find.text(label);
        await tester.scrollUntilVisible(
          item,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await _pumpSettleFrames(tester);
        expect(item, findsOneWidget);
        await tester.tap(item);
        await _pumpSettleFrames(tester);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          expectedPath,
        );
        router.pop();
        await _pumpSettleFrames(tester);
      }

      await verifyRouteTap('Categories', '/categories');
      await verifyRouteTap('Dashboard widgets', '/widgets');
      await verifyRouteTap('Import statements', '/import-statement');
    },
  );

  testWidgets(
    'Auto Capture hub links cleanly to SMS capture and Notification capture pages',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(prefs: prefs),
      );
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await _pumpSettleFrames(tester);
      router.go('/auto-capture');
      await _pumpSettleFrames(tester);

      expect(find.byType(AutoCaptureHubScreen), findsOneWidget);
      expect(find.text('SMS Auto-Capture'), findsOneWidget);
      expect(find.text('Notification Auto-Capture'), findsOneWidget);

      final smsButton = find.byKey(AutoCaptureHubScreen.openSmsKey);
      await tester.ensureVisible(smsButton);
      await _pumpSettleFrames(tester);
      await tester.tap(smsButton);
      await _pumpSettleFrames(tester);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        '/import-sms',
      );
      expect(find.text('SMS auto-capture'), findsOneWidget);

      router.pop();
      await _pumpSettleFrames(tester);

      final notifButton = find.byKey(AutoCaptureHubScreen.openNotificationsKey);
      await tester.ensureVisible(notifButton);
      await _pumpSettleFrames(tester);
      await tester.tap(notifButton);
      await _pumpSettleFrames(tester);
      expect(
        router.routerDelegate.currentConfiguration.last.matchedLocation,
        '/notification-capture',
      );
      expect(find.text('Notification Capture'), findsOneWidget);
    },
  );
}
