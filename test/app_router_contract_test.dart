import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/settings/data_backup_screen.dart';
import 'package:one_wallet_flutter/src/routing/app_router.dart';
import 'package:one_wallet_flutter/src/startup/startup_state.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';

import 'fixtures/sample_ledger.dart';
import 'offline_mode_fakes.dart';
import 'test_harness.dart';

final _startup = StateProvider<StartupState>(
  (ref) => throw UnimplementedError(),
);

/// Places a shortcut, widget, notification or typed link could point at.
const _walletLinks = [
  '/',
  '/?tab=1',
  '/accounts',
  '/transaction/tx-salary',
  '/account/acc-card/secure',
  '/add?transactionId=tx-salary',
  '/settings/mcp',
  '/import-sms',
  '/no-such-page',
];

void main() {
  late GoRouter router;

  Future<ProviderContainer> start(
    WidgetTester tester, {
    StartupState startup = const StartupState.ready(
      destination: StartupDestination.home,
    ),
    AuthUser? user = const AuthUser(
      id: 'qa-user',
      email: 'qa@example.com',
      displayName: 'QA',
    ),
    LedgerState? ledger,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        _startup.overrideWith((ref) => startup),
        startupStateProvider.overrideWith((ref) => ref.watch(_startup)),
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(currentUser: user),
        ),
        ledgerRepositoryProvider.overrideWithValue(
          StaticLedgerRepository(ledger ?? sampleLedgerState()),
        ),
        sharedPreferencesProvider.overrideWithValue(harnessPrefs),
      ],
    );
    addTearDown(container.dispose);
    router = container.read(appRouterProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light(),
        ),
      ),
    );
    await _settle(tester);
    return container;
  }

  Future<String> open(WidgetTester tester, String location) async {
    router.go(location);
    await _settle(tester);
    return router.routerDelegate.currentConfiguration.uri.toString();
  }

  const gates = {
    StartupDestination.deletion: '/account-deletion',
    StartupDestination.login: '/login',
    StartupDestination.permissions: '/permissions-setup',
    StartupDestination.onboarding: '/onboarding',
    StartupDestination.launch: '/launch',
  };
  for (final MapEntry(key: destination, value: gate) in gates.entries) {
    testWidgets('while ${destination.name} is required every link stays on '
        '$gate', (tester) async {
      await start(
        tester,
        startup: StartupState.ready(destination: destination),
        user: null,
      );
      for (final link in [..._walletLinks, '/data-backup']) {
        expect(await open(tester, link), gate, reason: 'opened $link');
        expect(
          find.textContaining('Salary'),
          findsNothing,
          reason: 'wallet data shown after opening $link',
        );
      }
    });
  }

  testWidgets('links wait on the launch screen until startup has finished', (
    tester,
  ) async {
    final container = await start(
      tester,
      startup: const StartupState.pending(
        stage: StartupStage.wallet,
        message: 'Opening',
      ),
    );
    for (final link in [..._walletLinks, '/data-backup']) {
      expect(await open(tester, link), '/launch', reason: 'opened $link');
    }

    container.read(_startup.notifier).state = const StartupState.ready(
      destination: StartupDestination.login,
    );
    await _settle(tester);
    expect('${router.routerDelegate.currentConfiguration.uri}', '/login');

    container.read(_startup.notifier).state = const StartupState.ready(
      destination: StartupDestination.home,
    );
    await _settle(tester);
    expect('${router.routerDelegate.currentConfiguration.uri}', '/');
  });

  testWidgets('an open page closes when the session ends', (tester) async {
    final container = await start(tester);
    expect(
      await open(tester, '/transaction/tx-salary'),
      '/transaction/tx-salary',
    );
    expect(find.textContaining('Salary'), findsWidgets);

    container.read(_startup.notifier).state = const StartupState.ready(
      destination: StartupDestination.login,
    );
    await _settle(tester);

    expect('${router.routerDelegate.currentConfiguration.uri}', '/login');
    expect(find.textContaining('Salary'), findsNothing);
  });

  group('after a startup error', () {
    const failed = StartupState.recoverableError(
      title: 'Could not open the wallet',
      message: 'Try again.',
    );

    testWidgets('a signed-in user can reach backup and nothing else', (
      tester,
    ) async {
      await start(tester, startup: failed);
      expect(await open(tester, '/data-backup'), '/data-backup');
      expect(find.byType(DataBackupScreen), findsOneWidget);
      for (final link in _walletLinks) {
        expect(await open(tester, link), '/launch', reason: 'opened $link');
      }
    });

    testWidgets('a signed-out device cannot reach backup', (tester) async {
      await start(tester, startup: failed, user: null);
      expect(await open(tester, '/data-backup'), '/launch');
    });

    for (final (owner, expected) in [
      ('local-user', '/data-backup'),
      ('someone-else', '/launch'),
    ]) {
      testWidgets('offline mode with a wallet owned by $owner opens '
          '$expected', (tester) async {
        await harnessPrefs.setString('one_wallet.app_mode.v1', 'offline');
        final container = await start(
          tester,
          startup: failed,
          user: null,
          ledger: sampleLedgerState().copyWith(userId: owner),
        );
        expect(container.read(authControllerProvider).isLocalOnly, isTrue);
        await tester.pump(const Duration(seconds: 1));
        expect(await open(tester, '/data-backup'), expected);
      });
    }
  });

  testWidgets('old and external link names still open the right page', (
    tester,
  ) async {
    await start(tester);
    const aliases = {
      '/home': '/',
      '/dashboard': '/',
      '/login': '/',
      '/signup': '/',
      '/onboarding': '/',
      '/permissions-setup': '/',
      '/launch': '/',
      '/transactions': '/?tab=1',
      '/calendar': '/?tab=2',
      '/wallets': '/accounts',
      '/account/all': '/accounts',
      '/capture/review-queue': '/review',
      '/notifications': '/review',
      '/transactions/scan': '/add?scan=1',
      '/transactions/new': '/add',
      '/transactions/new?type=income&accountId=acc-bank':
          '/add?type=income&accountId=acc-bank',
    };
    for (final MapEntry(key: alias, value: target) in aliases.entries) {
      expect(await open(tester, alias), target, reason: 'opened $alias');
      expect(tester.takeException(), isNull, reason: 'opened $alias');
    }
  });

  testWidgets('an unknown page says so and leads home', (tester) async {
    await start(tester);
    await open(tester, '/reports');
    expect(find.text('Page not found'), findsOneWidget);

    await open(tester, '/no-such-page?next=/settings');
    expect(find.text('Page not found'), findsOneWidget);
    expect(find.textContaining('"/no-such-page"'), findsOneWidget);

    await tester.tap(find.text('Go home'));
    await _settle(tester);
    expect('${router.routerDelegate.currentConfiguration.uri}', '/');
    expect(find.text('Page not found'), findsNothing);
  });

  testWidgets('links to things that no longer exist open a page, not an '
      'error', (tester) async {
    await start(tester);
    for (final link in [
      '/transaction/gone',
      '/account/gone',
      '/account/gone/secure',
      '/capture/gone',
      '/workflows/gone',
      '/recurring/gone',
      '/loans/gone',
      '/budgets/gone',
      '/goals/gone',
      '/budgets?month=nonsense',
      '/budgets/new?category=gone',
      '/add?transactionId=gone&accountId=gone&counterAccountId=gone',
      '/add?amountMinor=abc&tab=99&type=nonsense',
      '/add?amountMinor=-9223372036854775808',
      '/workflows/new?template=nonsense',
    ]) {
      await open(tester, link);
      expect(tester.takeException(), isNull, reason: 'opened $link');
      expect(find.text('Page not found'), findsNothing, reason: 'opened $link');
      expect(find.byType(ErrorWidget), findsNothing, reason: 'opened $link');
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('launcher icon settings on ${platform.name}', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await start(tester);
        expect(
          await open(tester, '/settings/app-icon'),
          platform == TargetPlatform.android
              ? '/settings/app-icon'
              : '/settings',
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}

/// Glass shaders keep scheduling frames, so the app never becomes idle.
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
