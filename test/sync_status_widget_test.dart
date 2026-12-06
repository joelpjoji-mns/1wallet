import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:one_wallet_flutter/src/auth/auth_controller.dart';
import 'package:one_wallet_flutter/src/auth/auth_user.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_controller.dart';
import 'package:one_wallet_flutter/src/cloud_sync/cloud_sync_metadata.dart';
import 'package:one_wallet_flutter/src/data/ledger_defaults.dart';
import 'package:one_wallet_flutter/src/data/ledger_models.dart';
import 'package:one_wallet_flutter/src/data/ledger_providers.dart';
import 'package:one_wallet_flutter/src/features/home/home_screen.dart';
import 'package:one_wallet_flutter/src/features/home/home_widgets_new.dart';
import 'package:one_wallet_flutter/src/features/main/main_shell.dart';
import 'package:one_wallet_flutter/src/features/settings/settings_components.dart';
import 'package:one_wallet_flutter/src/features/settings/settings_screen.dart';
import 'package:one_wallet_flutter/src/features/sync/sync_screen.dart';
import 'package:one_wallet_flutter/src/features/transactions/transactions_screen.dart';
import 'package:one_wallet_flutter/src/ledger/ledger_selectors.dart';
import 'package:one_wallet_flutter/src/theme/app_theme.dart';
import 'package:one_wallet_flutter/src/theme/theme_controller.dart';
import 'package:one_wallet_flutter/src/widgets/bottom_island_nav.dart';

import 'fixtures/sample_ledger.dart';
import 'test_harness.dart';

class _RecordingAuthController extends StateNotifier<AuthState>
    implements AuthController {
  _RecordingAuthController(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingCloudSyncController extends StateNotifier<CloudSyncState>
    implements CloudSyncController {
  _RecordingCloudSyncController(super.state);

  final List<String> fullSyncReasons = <String>[];

  @override
  Future<void> fullSync({String reason = 'manual'}) async {
    fullSyncReasons.add(reason);
  }

  @override
  Future<void> checkAndTriggerSync({
    bool fromResume = false,
    bool fromScreen = false,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticThemeController extends StateNotifier<AppThemeState>
    implements ThemeController {
  _StaticThemeController() : super(const AppThemeState(isLoaded: true));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapWithProviders({
  required SharedPreferences prefs,
  required CloudSyncState syncState,
  required _RecordingCloudSyncController syncController,
  required Widget child,
  AuthState authState = const AuthState(
    phase: AuthPhase.signedIn,
    googleSignInAvailable: true,
    user: AuthUser(
      id: 'sample-uid',
      email: 'sample-user@example.test',
      displayName: 'Sample User',
      provider: 'google.com',
    ),
  ),
}) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      ...authenticatedSampleOverrides(prefs: prefs),
      themeControllerProvider.overrideWith((_) => _StaticThemeController()),
      authControllerProvider.overrideWith(
        (_) => _RecordingAuthController(authState),
      ),
      cloudSyncControllerProvider.overrideWith((_) => syncController),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: AdaptiveLiquidGlassLayer(
        settings: const LiquidGlassSettings(),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(() async {
    await LiquidGlassWidgets.initialize();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'HomeScreen and BalanceHomeWidget hide sync and stale banners above/on Balance',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      final prefs = await SharedPreferences.getInstance();
      const syncState = CloudSyncState(
        phase: CloudSyncPhase.error,
        error:
            'You appear to be offline. Local changes are saved on this device.',
        pendingUpload: true,
        metadata: CloudSyncMetadata(
          deviceId: 'android-dev-1',
          lastCloudRevision: 7,
          lastPushedAt: '2026-12-06T09:00:00.000Z',
        ),
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: syncState,
          syncController: _RecordingCloudSyncController(syncState),
          child: HomeScreen(onMenuPressed: () {}, onTabSelected: (_) {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Sync failed'), findsNothing);
      expect(find.text('Changes pending'), findsNothing);
      expect(find.text('Synced'), findsNothing);
      expect(find.text('Stale · Sync failed'), findsNothing);
      expect(find.text('Stale · Sync conflict'), findsNothing);
    },
  );

  testWidgets(
    'SettingsScreen and SettingsProfileSection show honest status and Sync now button',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      const syncState = CloudSyncState(
        phase: CloudSyncPhase.idle,
        metadata: CloudSyncMetadata(
          deviceId: 'android-dev-1',
          lastCloudRevision: 10,
          lastPushedAt: '2026-12-06T10:15:00.000Z',
        ),
      );
      final syncController = _RecordingCloudSyncController(syncState);

      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: syncState,
          syncController: syncController,
          child: const SettingsScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Synced'), findsAtLeastNWidgets(1));
      expect(find.text('Sync now'), findsOneWidget);

      await tester.tap(find.text('Sync now'));
      await tester.pump();
      expect(syncController.fullSyncReasons, ['manual_settings']);

      // Verify SettingsProfileSection reflects Sync failed honestly too.
      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: syncState,
          syncController: syncController,
          child: SettingsProfileSection(
            user: const AuthUser(
              id: 'sample-uid',
              email: 'sample-user@example.test',
              displayName: 'Sample User',
              provider: 'google.com',
            ),
            syncState: const CloudSyncState(
              phase: CloudSyncPhase.error,
              error: 'Permission denied',
            ),
            onSignOut: () {},
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Sync failed'), findsOneWidget);
    },
  );

  testWidgets('SyncScreen displays Syncing… state when upload is active', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final syncController = _RecordingCloudSyncController(
      const CloudSyncState(
        phase: CloudSyncPhase.uploading,
        progressMessage: 'Uploading snapshot chunks',
      ),
    );

    await tester.pumpWidget(
      _wrapWithProviders(
        prefs: prefs,
        syncState: syncController.state,
        syncController: syncController,
        child: const SyncScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Syncing…'), findsAtLeastNWidgets(1));
  });

  testWidgets(
    'BottomIslandNavBar tolerates transient multi-position PageController during breakpoint switches',
    (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AdaptiveLiquidGlassLayer(
            settings: const LiquidGlassSettings(),
            child: Scaffold(
              body: Stack(
                children: [
                  PageView(
                    controller: controller,
                    children: const [SizedBox(), SizedBox()],
                  ),
                  PageView(
                    controller: controller,
                    children: const [SizedBox(), SizedBox()],
                  ),
                ],
              ),
              bottomNavigationBar: BottomIslandNavBar(
                items: const [
                  IslandTabItem(
                    title: 'Home',
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home_rounded,
                  ),
                  IslandTabItem(
                    title: 'Accounts',
                    icon: Icons.wallet_outlined,
                    activeIcon: Icons.wallet_rounded,
                    pageIndex: 1,
                  ),
                ],
                selectedIndex: 0,
                pageController: controller,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(controller.positions.length, 2);
      expect(find.text('Home'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'Read-only Web mode renders honest pull-only labels across Home, Settings, and SyncScreen',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      final prefs = await SharedPreferences.getInstance();
      const readOnlySyncState = CloudSyncState(
        phase: CloudSyncPhase.idle,
        isReadOnly: true,
        metadata: CloudSyncMetadata(
          deviceId: 'web-viewer-1',
          lastCloudRevision: 12,
          lastPulledAt: '2026-12-06T12:00:00.000Z',
        ),
      );
      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: readOnlySyncState,
          syncController: _RecordingCloudSyncController(readOnlySyncState),
          child: HomeScreen(onMenuPressed: () {}, onTabSelected: (_) {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Synced'), findsNothing);
      expect(find.textContaining('Read-only on Web'), findsNothing);

      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: readOnlySyncState,
          syncController: _RecordingCloudSyncController(readOnlySyncState),
          child: const SettingsScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Read-only on Web'), findsOneWidget);
      expect(find.text('Sync & cloud verification'), findsOneWidget);

      await tester.pumpWidget(
        _wrapWithProviders(
          prefs: prefs,
          syncState: readOnlySyncState,
          syncController: _RecordingCloudSyncController(readOnlySyncState),
          child: const SyncScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.textContaining(
          'Read-only on Web: changes made in your Android app',
        ),
        findsOneWidget,
      );
      expect(find.text('Last restore'), findsOneWidget);
      expect(find.text('Last upload'), findsNothing);
      expect(find.text('Auto Upload Interval'), findsNothing);
      expect(find.text('Sync now'), findsOneWidget);
    },
  );

  test(
    'LedgerController blocks authenticated Web mutations while still allowing cloud restore',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final repo = StaticLedgerRepository(sampleLedgerState());
      final previousOverride = LedgerProvidersConfig.readOnlyWebOverride;
      LedgerProvidersConfig.readOnlyWebOverride = true;
      addTearDown(
        () => LedgerProvidersConfig.readOnlyWebOverride = previousOverride,
      );

      final controller = LedgerController(
        repo,
        initialState: sampleLedgerState().copyWith(userId: 'sample-uid'),
        initialUser: const LedgerUserIdentity(
          userId: 'sample-uid',
          email: 'sample@example.test',
        ),
      );
      addTearDown(controller.dispose);

      await expectLater(
        () => controller.updatePreferences(
          const LedgerPreferences(baseCurrency: 'GBP'),
        ),
        throwsA(isA<StateError>()),
      );
      expect(prefs.getBool('has_unsynced_changes'), isNull);

      final restoredState = emptyLedgerState(
        userId: 'sample-uid',
      ).copyWith(preferences: const LedgerPreferences(baseCurrency: 'GBP'));
      await controller.restoreLedgerState(
        restoredState,
        expectedUserId: 'sample-uid',
      );
      expect(controller.state.preferences.baseCurrency, 'GBP');
    },
  );

  testWidgets(
    'MainShell keeps BottomIslandNavBar visible on desktop Web viewports',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      final previousOverride =
          CloudSyncController.readOnlyModeOverrideForTesting;
      CloudSyncController.readOnlyModeOverrideForTesting = true;
      addTearDown(
        () => CloudSyncController.readOnlyModeOverrideForTesting =
            previousOverride,
      );
      final prefs = await SharedPreferences.getInstance();
      const readOnlySyncState = CloudSyncState(
        phase: CloudSyncPhase.idle,
        isReadOnly: true,
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const AdaptiveLiquidGlassLayer(
              settings: LiquidGlassSettings(),
              child: MainShell(),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ...authenticatedSampleOverrides(prefs: prefs),
            themeControllerProvider.overrideWith(
              (_) => _StaticThemeController(),
            ),
            authControllerProvider.overrideWith(
              (_) => _RecordingAuthController(
                const AuthState(
                  phase: AuthPhase.signedIn,
                  googleSignInAvailable: true,
                  user: AuthUser(
                    id: 'sample-uid',
                    email: 'sample-user@example.test',
                    displayName: 'Sample User',
                    provider: 'google.com',
                  ),
                ),
              ),
            ),
            cloudSyncControllerProvider.overrideWith(
              (_) => _RecordingCloudSyncController(readOnlySyncState),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(BottomIslandNavBar), findsOneWidget);
      expect(find.byTooltip('Add record'), findsNothing);
    },
  );

  testWidgets(
    'TransactionsScreen monthly Balance ignores void transactions and matches totalBalance',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      final prefs = await SharedPreferences.getInstance();
      final base = sampleLedgerState();
      final testState = base.copyWith(
        preferences: base.preferences.copyWith(displayCurrency: 'INR'),
        accounts: [
          const Account(
            id: 'acc-main',
            name: 'Main Bank',
            type: 'bank',
            currency: 'INR',
            openingBalance: Money(amountMinor: 100000, currency: 'INR'),
          ),
        ],
        transactions: [
          TransactionRecord(
            id: 'tx-cleared',
            type: 'expense',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-main',
            amount: const Money(amountMinor: 25000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 25000, currency: 'INR'),
            occurredAt: DateTime(2026, 5, 10),
            name: 'Groceries',
          ),
          TransactionRecord(
            id: 'tx-void',
            type: 'expense',
            status: 'void',
            source: 'manual',
            accountId: 'acc-main',
            amount: const Money(amountMinor: 40000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 40000, currency: 'INR'),
            occurredAt: DateTime(2026, 5, 12),
            name: 'Voided Order',
          ),
        ],
      );
      final expectedBalance = formatMoney(
        totalBalance(testState),
        testState.preferences.locale,
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ...authenticatedSampleOverrides(prefs: prefs, ledger: testState),
            themeControllerProvider.overrideWith(
              (_) => _StaticThemeController(),
            ),
            authControllerProvider.overrideWith(
              (_) => _RecordingAuthController(
                const AuthState(
                  phase: AuthPhase.signedIn,
                  googleSignInAvailable: true,
                  user: AuthUser(
                    id: 'sample-uid',
                    email: 'sample-user@example.test',
                    displayName: 'Sample User',
                    provider: 'google.com',
                  ),
                ),
              ),
            ),
            cloudSyncControllerProvider.overrideWith(
              (_) => _RecordingCloudSyncController(
                const CloudSyncState(phase: CloudSyncPhase.idle),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: AdaptiveLiquidGlassLayer(
              settings: const LiquidGlassSettings(),
              child: Scaffold(body: TransactionsScreen(onMenuPressed: () {})),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Balance $expectedBalance'), findsOneWidget);
    },
  );

  testWidgets(
    'SavingsRateHomeWidget ignores void, finished, excluded transactions, and accounts with includeInReports false',
    (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final inCurrentMonth = DateTime(now.year, now.month, 2, 10);
      final base = sampleLedgerState();
      final testState = base.copyWith(
        preferences: base.preferences.copyWith(
          displayCurrency: 'INR',
          homeWidgetFilters: const {'savingsRate': 'this_month'},
        ),
        accounts: [
          const Account(
            id: 'acc-included',
            name: 'Included Bank',
            type: 'bank',
            currency: 'INR',
            openingBalance: Money(amountMinor: 0, currency: 'INR'),
            includeInReports: true,
          ),
          const Account(
            id: 'acc-excluded',
            name: 'Excluded Account',
            type: 'bank',
            currency: 'INR',
            openingBalance: Money(amountMinor: 0, currency: 'INR'),
            includeInReports: false,
          ),
        ],
        transactions: [
          TransactionRecord(
            id: 'tx-inc',
            type: 'income',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-included',
            amount: const Money(amountMinor: 100000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 100000, currency: 'INR'),
            occurredAt: inCurrentMonth,
          ),
          TransactionRecord(
            id: 'tx-exp',
            type: 'expense',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-included',
            amount: const Money(amountMinor: 25000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 25000, currency: 'INR'),
            occurredAt: inCurrentMonth,
          ),
          TransactionRecord(
            id: 'tx-void',
            type: 'expense',
            status: 'void',
            source: 'manual',
            accountId: 'acc-included',
            amount: const Money(amountMinor: 50000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 50000, currency: 'INR'),
            occurredAt: inCurrentMonth,
          ),
          TransactionRecord(
            id: 'tx-finished',
            type: 'expense',
            status: 'finished',
            source: 'manual',
            accountId: 'acc-included',
            amount: const Money(amountMinor: 50000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 50000, currency: 'INR'),
            occurredAt: inCurrentMonth,
          ),
          TransactionRecord(
            id: 'tx-excluded-flag',
            type: 'expense',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-included',
            amount: const Money(amountMinor: 50000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 50000, currency: 'INR'),
            occurredAt: inCurrentMonth,
            isExcludedFromReports: true,
          ),
          TransactionRecord(
            id: 'tx-excluded-account',
            type: 'expense',
            status: 'cleared',
            source: 'manual',
            accountId: 'acc-excluded',
            amount: const Money(amountMinor: 50000, currency: 'INR'),
            baseAmount: const Money(amountMinor: 50000, currency: 'INR'),
            occurredAt: inCurrentMonth,
          ),
        ],
      );

      final expectedFlow = flowForPeriod(
        testState,
        'this_month',
        targetCurrency: 'INR',
      );
      expect(expectedFlow.income.amountMinor, 100000);
      expect(expectedFlow.expense.amountMinor, 25000);
      final expectedNetSaved = formatMoney(
        const Money(amountMinor: 75000, currency: 'INR'),
        testState.preferences.locale,
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ...authenticatedSampleOverrides(prefs: prefs, ledger: testState),
            themeControllerProvider.overrideWith(
              (_) => _StaticThemeController(),
            ),
            authControllerProvider.overrideWith(
              (_) => _RecordingAuthController(
                const AuthState(
                  phase: AuthPhase.signedIn,
                  googleSignInAvailable: true,
                  user: AuthUser(
                    id: 'sample-uid',
                    email: 'sample-user@example.test',
                    displayName: 'Sample User',
                    provider: 'google.com',
                  ),
                ),
              ),
            ),
            cloudSyncControllerProvider.overrideWith(
              (_) => _RecordingCloudSyncController(
                const CloudSyncState(phase: CloudSyncPhase.idle),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: AdaptiveLiquidGlassLayer(
              settings: const LiquidGlassSettings(),
              child: Scaffold(
                body: SavingsRateHomeWidget(
                  state: testState,
                  onTabSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('75% of income saved · this_month'), findsOneWidget);
      expect(find.text(expectedNetSaved), findsOneWidget);
    },
  );

  test(
    'LedgerController only marks has_unsynced_changes for ledger/synced changes, not local UI preferences',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final base = sampleLedgerState();
      final container = ProviderContainer(
        overrides: authenticatedSampleOverrides(prefs: prefs, ledger: base),
      );
      addTearDown(container.dispose);

      await container.read(ledgerProvider.notifier).restoreLedgerState(base);
      await prefs.remove('has_unsynced_changes');

      await container
          .read(ledgerProvider.notifier)
          .updatePreferencesWith(
            (p) => p.copyWith(
              privacyModeEnabled: !p.privacyModeEnabled,
              showArchivedAccounts: !p.showArchivedAccounts,
            ),
          );
      await container
          .read(ledgerProvider.notifier)
          .setHomeWidgetPreferences(
            filters: const {'savingsRate': 'this_month'},
          );

      expect(prefs.getBool('has_unsynced_changes') ?? false, isFalse);

      await container.read(ledgerProvider.notifier).setDisplayCurrency('USD');
      expect(prefs.getBool('has_unsynced_changes'), isTrue);
    },
  );
}
