import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android/Samsung stability & reopen regression guards', () {
    test('AndroidManifest disables forced Impeller to avoid Samsung Vulkan OOM/reopen crashes', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(
        manifest,
        contains('android:name="io.flutter.embedding.android.EnableImpeller"'),
      );
      expect(
        RegExp(
          r'io\.flutter\.embedding\.android\.EnableImpeller"\s+android:value="false"',
        ).hasMatch(manifest),
        isTrue,
        reason: 'Forcing EnableImpeller=true causes Vulkan driver OOM and reopen crashes on Samsung devices.',
      );
    });

    test('main.dart installs global error handlers, bounds imageCache, and guards warmups', () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      expect(mainSource, contains('FlutterError.onError ='));
      expect(mainSource, contains('PlatformDispatcher.instance.onError ='));
      expect(mainSource, contains('PaintingBinding.instance.imageCache'));
      expect(mainSource, contains('_safeWarmup'));
      expect(mainSource, contains('g1455.GlassHost.precache'));
      expect(mainSource, contains('LiquidGlassWidgets.initialize'));
      expect(mainSource, contains('NotificationService.initialize'));
    });

    test('OneWalletApp does not rebuild GlassHost with a theme/brightness ValueKey', () {
      final source = File('lib/src/app/one_wallet_app.dart').readAsStringSync();
      expect(
        source,
        isNot(contains("ValueKey('glass_host_")),
        reason: 'Changing the GlassHost key on theme/brightness flips destroys AppLockGate, GoRouter, and the glass pipeline.',
      );
      expect(source, contains('clearLiveImages()'));
    });

    test('MainActivity keeps resolution on high refresh rate, avoids UI-thread sleep, and guards lifecycle', () {
      final source = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(
        source,
        contains('mode.physicalWidth == currentMode.physicalWidth'),
      );
      expect(
        source,
        contains('mode.physicalHeight == currentMode.physicalHeight'),
      );
      expect(source, contains('ioExecutor.execute'));
      expect(source, contains('ioExecutor.shutdownNow()'));
      expect(source, contains('activity.isDestroyed || activity.isFinishing'));
      expect(source, contains('!isDestroyed && !isFinishing'));
    });

    test('WalletWidgetProvider guards background errors and caps responsive RemoteViews sizes', () {
      final source = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/WalletWidgetProvider.kt',
      ).readAsStringSync();
      expect(source, contains('sizes.take(2)'));
      expect(source, isNot(contains('sizes.take(4)')));
      expect(source, isNot(contains('sizes.take(16)')));
      expect(source, contains('catch (error: Throwable)'));
      expect(source, contains('Build.VERSION_CODES.TIRAMISU'));
    });

    test(
      'NotificationReceiver caches and caps the large notification icon bitmap',
      () {
        final source = File(
          'android/app/src/main/kotlin/com/joelpjoji/one/wallet/NotificationReceiver.kt',
        ).readAsStringSync();
        expect(source, contains('cachedLargeIcon'));
        expect(source, contains('createScaledBitmap(decoded, 192, 192, true)'));
      },
    );

    test('Background battery exemption uses Play-safe settings intents without restricted manifest permission', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(
        manifest,
        isNot(contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS')),
        reason: 'Play Store rejects finance apps declaring REQUEST_IGNORE_BATTERY_OPTIMIZATIONS.',
      );
      final mainActivity = File(
        'android/app/src/main/kotlin/com/joelpjoji/one/wallet/MainActivity.kt',
      ).readAsStringSync();
      expect(mainActivity, contains('checkBatteryOptimizationExemption'));
      expect(mainActivity, contains('openBatteryOptimizationSettings'));
      expect(
        mainActivity,
        contains('ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS'),
      );
      expect(mainActivity, contains('ACTION_APPLICATION_DETAILS_SETTINGS'));

      final setupScreen = File(
        'lib/src/features/settings/permissions_setup_screen.dart',
      ).readAsStringSync();
      expect(setupScreen, contains('Background activity'));
      expect(setupScreen, contains('kBatteryOptimizationPromptShownKey'));

      final devicePermissions = File(
        'lib/src/features/settings/device_permissions_screen.dart',
      ).readAsStringSync();
      expect(devicePermissions, contains('Background activity'));
      expect(
        devicePermissions,
        contains('openAndroidBatteryOptimizationSettings'),
      );
      // Battery optimization must not depend on SMS inbox availability.
      expect(
        devicePermissions,
        contains(
          'final batteryExempt = _isAndroid\n'
          '          ? await getAndroidBatteryOptimizationExempt()\n'
          '          : false;',
        ),
      );

      final app = File('lib/src/app/one_wallet_app.dart').readAsStringSync();
      expect(app, contains('_maybePromptBatteryOptimizationOnce'));
      expect(
        app.indexOf('setBool(kBatteryOptimizationPromptShownKey, true)'),
        lessThan(app.indexOf('title: \'Allow background activity?\'')),
        reason: 'Mark battery prompt shown before opening dialog so declining never re-prompts.',
      );
      expect(app, contains('_pendingSmsRoute != null'));
      expect(app, contains('_pendingNotificationRoute != null'));
      expect(app, contains("currentPath != '/'"));
      expect(app, contains('ref.listen(playStoreUpdateProvider'));
      expect(app, contains('find 1Wallet in the list'));
    });

    test('Offline mode never watches cloudSyncControllerProvider or shows cloud recovery on launch', () {
      final startup = File('lib/src/startup/startup_state.dart')
          .readAsStringSync();
      final offlineBranchIndex = startup.indexOf('if (auth.isLocalOnly)');
      final cloudWatchIndex = startup.indexOf(
        'ref.watch(cloudSyncControllerProvider)',
      );
      expect(offlineBranchIndex, greaterThan(0));
      expect(cloudWatchIndex, greaterThan(offlineBranchIndex));

      final launch = File('lib/src/features/launch/launch_screen.dart')
          .readAsStringSync();
      expect(launch, contains('if (auth.isLocalOnly)'));
      expect(launch, contains("'Offline wallet needs attention'"));
      expect(launch, contains("'Reset local wallet?'"));
      expect(launch, contains('foreignOwned ? null :'));
      expect(launch, contains('claimForLocalOwner()'));

      final auth = File('lib/src/auth/auth_controller.dart').readAsStringSync();
      expect(auth, contains('firebaseUser.id == normalizedOwner'));

      final app = File('lib/src/app/one_wallet_app.dart').readAsStringSync();
      expect(
        app,
        contains('if (!ref.read(authControllerProvider).isLocalOnly)'),
      );
    });
  });
}
