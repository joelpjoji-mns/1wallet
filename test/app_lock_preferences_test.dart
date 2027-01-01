import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/data/ledger_codec.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/security/app_lock.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _FakeAuthenticator implements AppAuthenticator {
  bool supported = true;
  final List<bool> answers = [];
  int calls = 0;

  @override
  Future<bool> isDeviceSupported() async => supported;

  @override
  Future<bool> authenticate() async {
    calls++;
    return answers.isEmpty ? true : answers.removeAt(0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await ensureInterFontLoadedForTests();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('locked screen keeps Unlock reachable at large landscape text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'one_wallet.device.app_lock.enabled.v1': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final auth = _FakeAuthenticator()..answers.add(false);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appLockProvider.overrideWith((ref) => AppLockController(prefs, auth)),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              padding: const EdgeInsets.only(top: 24, bottom: 24),
            ),
            child: child!,
          ),
          home: const AppLockGate(child: Text('Private wallet contents')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Private wallet contents'), findsNothing);
    expect(tester.takeException(), isNull);
    final unlock = find.ancestor(
      of: find.text('Unlock'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    await tester.ensureVisible(unlock);
    await tester.pump();
    expect(tester.getBottomLeft(unlock).dy, lessThanOrEqualTo(296));
    expect(unlock.hitTestable(), findsOneWidget);
  });

  for (final (width, scale, amoled) in [
    (320.0, 2.0, true),
    (360.0, 2.0, false),
    (390.0, 1.0, true),
    (390.0, 1.0, false),
  ]) {
    final themeName = amoled ? 'amoled' : 'light';
    testWidgets('lock hides wallet semantics at $width/$scale/$themeName', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'one_wallet.device.app_lock.enabled.v1': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final auth = _FakeAuthenticator()..answers.addAll([false, true]);
      const privateLabel = 'Synthetic balance: 37 dollars';
      var balanceTaps = 0;
      final gate = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLockProvider.overrideWith(
              (ref) => AppLockController(prefs, auth),
            ),
          ],
          child: MaterialApp(
            theme: (amoled ? AppTheme.amoled() : AppTheme.light()).copyWith(
              platform: TargetPlatform.android,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: RepaintBoundary(
              key: gate,
              child: AppLockGate(
                child: Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => balanceTaps++,
                      child: const Text(privateLabel),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final unlock = find.widgetWithText(FilledButton, 'Unlock');
      expect(unlock.hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel('Unlock'), findsOneWidget);
      expect(find.bySemanticsLabel(privateLabel), findsNothing);
      if (width == 320 || (width == 390 && !amoled)) {
        await expectLater(
          find.byKey(gate),
          matchesGoldenFile(
            'goldens/locked_wallet_${width.toInt()}_$themeName.png',
          ),
        );
      }

      await tester.tap(unlock);
      await tester.pumpAndSettle();
      expect(auth.calls, 2);
      expect(find.bySemanticsLabel(privateLabel), findsOneWidget);
      await tester.tap(find.text(privateLabel));
      expect(balanceTaps, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.bySemanticsLabel(privateLabel), findsNothing);
      expect(find.text(privateLabel).hitTestable(), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(privateLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'account visibility preferences default and sync through wallet codec',
    () {
      const defaults = LedgerPreferences();
      expect(defaults.showExcludedAccounts, isTrue);
      expect(defaults.showArchivedAccounts, isFalse);

      final ledger = sampleLedgerState().copyWith(
        preferences: defaults.copyWith(
          showExcludedAccounts: false,
          showArchivedAccounts: true,
        ),
      );
      final restored = decodeLedgerState(encodeLedgerState(ledger));
      expect(restored.preferences.showExcludedAccounts, isFalse);
      expect(restored.preferences.showArchivedAccounts, isTrue);
    },
  );

  test(
    'app lock requires confirmation before enabling and persists locally',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final auth = _FakeAuthenticator()..answers.add(false);
      final lock = AppLockController(prefs, auth);

      await lock.enable();
      expect(lock.state.enabled, isFalse);
      expect(lock.state.locked, isFalse);
      expect(prefs.getBool('one_wallet.device.app_lock.enabled.v1'), isNull);

      auth.answers.add(true);
      await lock.enable();
      expect(lock.state.enabled, isTrue);
      expect(lock.state.locked, isFalse);
      expect(prefs.getBool('one_wallet.device.app_lock.enabled.v1'), isTrue);
    },
  );

  test('unsupported device keeps app lock off with an explanation', () async {
    final prefs = await SharedPreferences.getInstance();
    final auth = _FakeAuthenticator()..supported = false;
    final lock = AppLockController(prefs, auth);

    await lock.enable();
    expect(lock.state.enabled, isFalse);
    expect(lock.state.message, contains('does not support'));
    expect(auth.calls, 0);
  });

  test(
    'cold launch stays locked after cancellation and retry unlocks',
    () async {
      SharedPreferences.setMockInitialValues({
        'one_wallet.device.app_lock.enabled.v1': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final auth = _FakeAuthenticator()..answers.addAll([false, true]);
      final lock = AppLockController(prefs, auth);

      expect(lock.state.locked, isTrue);
      await lock.unlockAtLaunch();
      expect(lock.state.locked, isTrue);
      expect(lock.state.message, contains('cancelled'));

      await lock.retryUnlock();
      expect(lock.state.locked, isFalse);
      expect(auth.calls, 2);

      await lock.unlockAtLaunch();
      expect(auth.calls, 2);
    },
  );

  test('app lock disable requires authentication when unlocked and refuses while locked', () async {
    SharedPreferences.setMockInitialValues({
      'one_wallet.device.app_lock.enabled.v1': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final auth = _FakeAuthenticator();
    final lock = AppLockController(prefs, auth);

    // While locked, disable must refuse without even clearing preference.
    await lock.disable();
    expect(lock.state.enabled, isTrue);
    expect(lock.state.locked, isTrue);
    expect(prefs.getBool('one_wallet.device.app_lock.enabled.v1'), isTrue);
    expect(auth.calls, 0);

    // Unlock, then cancel disabling — lock must remain enabled.
    auth.answers.addAll([true, false]);
    await lock.unlockAtLaunch();
    expect(lock.state.locked, isFalse);

    await lock.disable();
    expect(lock.state.enabled, isTrue);
    expect(prefs.getBool('one_wallet.device.app_lock.enabled.v1'), isTrue);
    expect(auth.calls, 2);

    // Confirm disabling — now lock clears cleanly.
    auth.answers.add(true);
    await lock.disable();
    expect(lock.state.enabled, isFalse);
    expect(prefs.getBool('one_wallet.device.app_lock.enabled.v1'), isFalse);
    expect(auth.calls, 3);
  });
}
