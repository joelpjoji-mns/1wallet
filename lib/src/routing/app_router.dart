import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../auth/app_mode.dart';
import '../data/ledger_providers.dart';
import '../design/tokens.dart';

import '../features/launch/launch_screen.dart';
import '../features/login/login_screen.dart';
import '../features/main/main_shell.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/routes/route_screens.dart';
import '../features/sync/sync_screen.dart';
import '../features/capture/notification_capture_screen.dart';
import '../features/capture/notification_apps_screen.dart';
import '../startup/startup_state.dart';
import '../auth/auth_controller.dart';
import '../widgets/app_glass_page.dart';
import '../features/accounts/deleted_accounts_screen.dart';
import '../features/budgets/budget_editor_screen.dart';
import '../features/budgets/budgets_screen.dart';
import '../features/goals/goal_editor_screen.dart';
import '../features/goals/goals_screen.dart';
import '../features/workflows/workflow_editor_screen.dart';
import '../features/workflows/workflow_templates.dart';
import '../features/workflows/workflows_screen.dart';
import '../features/settings/account_deletion_screen.dart';
import '../features/settings/app_icon_catalog.dart'
    show showAppIconPreviewProvider;
import '../features/settings/app_icon_screen.dart';
import '../features/settings/feedback_screen.dart';
import '../features/settings/glass_effect_screen.dart';
import '../features/settings/mcp_settings_screen.dart';
import '../features/settings/theme_mode_screen.dart';
import '../features/settings/theme_subpages.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

int _tabIndex(String? value, int count) {
  if (value == null) return 0;
  final index = int.tryParse(value);
  if (index != null && index >= 0 && index < count) return index;
  debugPrint('Invalid tab index in route; opening the first tab.');
  return 0;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier();
  ref.listen<StartupState>(startupStateProvider, (_, _) {
    refreshNotifier.notify();
  });
  final initialStartup = ref.read(startupStateProvider);
  // Read once: Screen Studio copies these routes into a router that outlives
  // this provider's container.
  final showAppIconPreview = ref.read(showAppIconPreviewProvider);
  final initialLocation =
      (initialStartup.isPending || initialStartup.isRecoverableError)
      ? '/launch'
      : switch (initialStartup.destination) {
          StartupDestination.login => '/login',
          StartupDestination.permissions => '/permissions-setup',
          StartupDestination.onboarding => '/onboarding',
          StartupDestination.home => '/',
          StartupDestination.launch => '/launch',
          StartupDestination.deletion => '/account-deletion',
        };
  final router = GoRouter(
    initialLocation: initialLocation,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final startup = ref.read(startupStateProvider);
      final location = state.matchedLocation;
      final isLaunch = location == '/launch';
      final isLogin = location == '/login' || location == '/signup';
      final isPermissions = location == '/permissions-setup';
      final isOnboarding = location == '/onboarding';

      if (startup.isPending || startup.isRecoverableError) {
        final auth = ref.read(authControllerProvider);
        if (startup.isRecoverableError && location == '/data-backup') {
          if (auth.isAuthenticated) return null;
          if (auth.isLocalOnly) {
            final ledgerOwner = ref.read(ledgerProvider).userId;
            final foreignOwned =
                ledgerOwner.isNotEmpty && ledgerOwner != localOwnerId;
            if (!foreignOwned) return null;
          }
        }
        return isLaunch ? null : '/launch';
      }

      return switch (startup.destination) {
        StartupDestination.deletion =>
          location == '/account-deletion' ? null : '/account-deletion',
        StartupDestination.login => isLogin ? null : '/login',
        StartupDestination.permissions =>
          isPermissions ? null : '/permissions-setup',
        StartupDestination.onboarding => isOnboarding ? null : '/onboarding',
        StartupDestination.home =>
          isLogin || isLaunch || isPermissions || isOnboarding ? '/' : null,
        StartupDestination.launch => isLaunch ? null : '/launch',
      };
    },
    errorBuilder: (context, state) => AppGlassPage(
      child: RouteScaffold(
        title: 'Page Not Found',
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 64,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Page not found',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'The requested path "${state.uri.path}" could not be found.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.lg),
                FilledButton.icon(
                  onPressed: () => context.go('/'),
                  icon: const Icon(Icons.home_rounded),
                  label: const Text(
                    'Go home',
                    semanticsLabel: 'Return to Home',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    routes: [
      GoRoute(path: '/home', redirect: (context, state) => '/'),
      GoRoute(path: '/dashboard', redirect: (context, state) => '/'),
      GoRoute(path: '/transactions', redirect: (context, state) => '/?tab=1'),
      GoRoute(path: '/wallets', redirect: (context, state) => '/accounts'),
      GoRoute(
        path: '/account-deletion',
        builder: (context, state) => const AccountDeletionScreen(),
      ),
      GoRoute(
        path: '/launch',
        builder: (context, state) => const AppGlassPage(child: LaunchScreen()),
      ),
      GoRoute(
        path: '/login',
        builder: (context, state) => const AppGlassPage(child: LoginScreen()),
      ),
      GoRoute(path: '/signup', redirect: (context, state) => '/login'),
      GoRoute(
        path: '/onboarding',
        builder: (context, state) =>
            const AppGlassPage(child: OnboardingScreen()),
      ),
      GoRoute(
        path: '/',
        builder: (context, state) {
          final tabParameter = state.uri.queryParameters['tab'];
          final initialTab = _tabIndex(tabParameter, 4);
          return AppGlassPage(
            child: MainShell(
              initialTab: initialTab,
              routeTabParameter: tabParameter,
            ),
          );
        },
      ),
      GoRoute(
        path: '/transactions/new',
        redirect: (context, state) {
          final query = state.uri.query.isNotEmpty ? '?${state.uri.query}' : '';
          return '/add$query';
        },
      ),
      GoRoute(
        path: '/transactions/scan',
        redirect: (context, state) => '/add?scan=1',
      ),
      GoRoute(path: '/calendar', redirect: (context, state) => '/?tab=2'),
      GoRoute(
        path: '/add',
        builder: (context, state) {
          final initialTab = _tabIndex(state.uri.queryParameters['tab'], 2);
          final type = state.uri.queryParameters['type'];
          final autoScan = state.uri.queryParameters['scan'] == '1';
          return AppGlassPage(
            child: AddRecordScreen(
              key: ValueKey((
                state.uri.queryParameters['transactionId'],
                state.uri.queryParameters['accountId'],
                state.uri.queryParameters['counterAccountId'],
                state.uri.queryParameters['plannedId'],
                state.uri.queryParameters['captureCandidateId'],
                type,
                autoScan,
              )),
              transactionId: state.uri.queryParameters['transactionId'],
              initialAccountId: state.uri.queryParameters['accountId'],
              initialCounterAccountId:
                  state.uri.queryParameters['counterAccountId'],
              plannedId: state.uri.queryParameters['plannedId'],
              captureCandidateId:
                  state.uri.queryParameters['captureCandidateId'],
              initialTab: initialTab,
              initialType: type,
              initialAmountMinor: int.tryParse(
                state.uri.queryParameters['amountMinor'] ?? '',
              ),
              initialNotes: state.uri.queryParameters['notes'],
              autoScan: autoScan,
            ),
          );
        },
      ),
      GoRoute(
        path: '/transaction/:id',
        builder: (context, state) => AppGlassPage(
          child: TransactionDetailScreen(
            transactionId: state.pathParameters['id'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: '/account/new',
        builder: (context, state) => AppGlassPage(
          child: AccountEditorScreen(
            initialType: state.uri.queryParameters['type'],
          ),
        ),
      ),
      GoRoute(path: '/account/all', redirect: (context, state) => '/accounts'),
      GoRoute(
        path: '/account/:id',
        builder: (context, state) => AppGlassPage(
          child: AccountEditorScreen(accountId: state.pathParameters['id']),
        ),
        routes: [
          GoRoute(
            path: 'secure',
            redirect: (context, state) {
              if (kIsWeb) {
                return '/account/${state.pathParameters['id']}';
              }
              return null;
            },
            builder: (context, state) => AppGlassPage(
              child: SecureAccountDetailsScreen(
                accountId: state.pathParameters['id']!,
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/widgets',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: WidgetsManagerScreen()),
        ),
      ),
      GoRoute(
        path: '/review',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: ReviewQueueScreen()),
        ),
      ),
      GoRoute(
        path: '/capture/review-queue',
        redirect: (context, state) => '/review',
      ),
      GoRoute(
        path: '/capture/:id',
        builder: (context, state) => AppGlassPage(
          child: CaptureDetailScreen(
            candidateId: state.pathParameters['id'] ?? '',
          ),
        ),
      ),
      GoRoute(path: '/notifications', redirect: (context, state) => '/review'),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: SettingsScreen()),
        ),
      ),
      GoRoute(
        path: '/settings/app-icon',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ||
                showAppIconPreview
            ? null
            : '/settings',
        builder: (context, state) => const AppGlassPage(child: AppIconScreen()),
      ),
      GoRoute(
        path: '/settings/glass',
        builder: (context, state) =>
            const AppGlassPage(child: GlassEffectScreen()),
      ),
      GoRoute(
        path: '/settings/theme',
        builder: (context, state) =>
            const AppGlassPage(child: ThemeModeScreen()),
      ),
      GoRoute(
        path: '/settings/theme/colors',
        builder: (context, state) =>
            const AppGlassPage(child: ThemeColorsScreen()),
      ),
      GoRoute(
        path: '/settings/theme/surfaces',
        builder: (context, state) =>
            const AppGlassPage(child: ThemeSurfaceContrastScreen()),
      ),
      GoRoute(
        path: '/settings/theme/outlines',
        builder: (context, state) =>
            const AppGlassPage(child: ThemeOutlinesScreen()),
      ),
      GoRoute(
        path: '/settings/theme/lens',
        builder: (context, state) =>
            const AppGlassPage(child: ThemeLensScreen()),
      ),
      GoRoute(
        path: '/settings/feedback',
        builder: (context, state) =>
            const AppGlassPage(child: FeedbackScreen()),
      ),
      GoRoute(
        path: '/settings/deleted-accounts',
        builder: (context, state) =>
            const AppGlassPage(child: DeletedAccountsScreen()),
      ),
      GoRoute(
        path: '/settings/mcp',
        builder: (context, state) =>
            const AppGlassPage(child: McpSettingsScreen()),
      ),
      GoRoute(
        path: '/settings/tags',
        builder: (context, state) => const AppGlassPage(child: TagsScreen()),
      ),
      GoRoute(
        path: '/workflows',
        builder: (context, state) =>
            const AppGlassPage(child: WorkflowsScreen()),
      ),
      GoRoute(
        path: '/workflows/new',
        builder: (context, state) => AppGlassPage(
          child: WorkflowEditorScreen(
            template: WorkflowTemplate.fromName(
              state.uri.queryParameters['template'],
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/workflows/:id',
        builder: (context, state) => AppGlassPage(
          child: WorkflowEditorScreen(
            key: ValueKey(state.pathParameters['id']),
            ruleId: state.pathParameters['id'],
          ),
        ),
      ),
      GoRoute(
        path: '/budgets',
        builder: (context, state) => AppGlassPage(
          child: BudgetsScreen(
            initialMonth: parseBudgetMonthKey(
              state.uri.queryParameters['month'],
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/budgets/new',
        builder: (context, state) => AppGlassPage(
          child: BudgetEditorScreen(
            initialCategoryId: state.uri.queryParameters['category'],
          ),
        ),
      ),
      GoRoute(
        path: '/budgets/:id',
        builder: (context, state) => AppGlassPage(
          child: BudgetEditorScreen(
            key: ValueKey(state.pathParameters['id']),
            budgetId: state.pathParameters['id'],
          ),
        ),
      ),
      GoRoute(
        path: '/goals',
        builder: (context, state) => const AppGlassPage(child: GoalsScreen()),
      ),
      GoRoute(
        path: '/goals/new',
        builder: (context, state) =>
            const AppGlassPage(child: GoalEditorScreen()),
      ),
      GoRoute(
        path: '/goals/:id',
        builder: (context, state) => AppGlassPage(
          child: GoalEditorScreen(
            key: ValueKey(state.pathParameters['id']),
            goalId: state.pathParameters['id'],
          ),
        ),
      ),
      GoRoute(
        path: '/recurring',
        builder: (context, state) =>
            const AppGlassPage(child: RecurringScreen()),
      ),
      GoRoute(path: '/planner', redirect: (context, state) => '/recurring'),
      GoRoute(
        path: '/recurring/new',
        builder: (context, state) =>
            const AppGlassPage(child: RecurringScreen(mode: 'new')),
      ),
      GoRoute(
        path: '/recurring/past',
        builder: (context, state) =>
            const AppGlassPage(child: RecurringScreen(mode: 'past')),
      ),
      GoRoute(
        path: '/recurring/:id/edit',
        builder: (context, state) => AppGlassPage(
          child: RecurringScreen(
            mode: 'edit',
            recordId: state.pathParameters['id'],
          ),
        ),
      ),
      GoRoute(
        path: '/recurring/:id',
        builder: (context, state) => AppGlassPage(
          child: RecurringScreen(recordId: state.pathParameters['id']),
        ),
      ),
      GoRoute(
        path: '/cards',
        builder: (context, state) => const AppGlassPage(child: CardsScreen()),
      ),
      GoRoute(
        path: '/loans',
        builder: (context, state) => const AppGlassPage(child: LoansScreen()),
        routes: [
          GoRoute(
            path: 'new',
            builder: (context, state) =>
                const AppGlassPage(child: LoansScreen(mode: 'new')),
          ),
          GoRoute(
            path: 'past',
            builder: (context, state) =>
                const AppGlassPage(child: LoansScreen(mode: 'past')),
          ),
          GoRoute(
            path: 'forecast',
            builder: (context, state) => const AppGlassPage(
              child: DrawerConfig(
                hasDrawer: true,
                child: LoansScreen(mode: 'forecast'),
              ),
            ),
          ),
          GoRoute(
            path: ':id',
            builder: (context, state) => AppGlassPage(
              child: LoansScreen(
                mode: 'detail',
                accountId: state.pathParameters['id'],
              ),
            ),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (context, state) => AppGlassPage(
                  child: LoansScreen(
                    mode: 'edit',
                    accountId: state.pathParameters['id'],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/accounts',
        builder: (context, state) =>
            const AppGlassPage(child: AccountsScreen()),
      ),

      GoRoute(
        path: '/categories',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: CategoriesScreen()),
        ),
      ),
      GoRoute(
        path: '/currencies',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: CurrenciesScreen()),
        ),
      ),
      GoRoute(
        path: '/sync',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: SyncScreen()),
        ),
      ),
      GoRoute(
        path: '/imports/:id',
        builder: (context, state) => AppGlassPage(
          child: ImportBatchDetailScreen(
            batchId: state.pathParameters['id'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: '/capture-diagnostics',
        redirect: (context, state) => '/auto-capture/debug',
      ),
      GoRoute(
        path: '/guides',
        builder: (context, state) =>
            const AppGlassPage(child: FeatureGuidesScreen()),
      ),
      GoRoute(
        path: '/guides/:guideId',
        builder: (context, state) => AppGlassPage(
          child: FeatureGuideDetailScreen(
            guideId: state.pathParameters['guideId'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: '/import-sms',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? null
            : '/settings',
        builder: (context, state) =>
            const AppGlassPage(child: SmsCaptureScreen()),
      ),
      GoRoute(
        path: '/notification-capture',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? null
            : '/settings',
        builder: (context, state) =>
            const AppGlassPage(child: NotificationCaptureScreen()),
      ),
      GoRoute(
        path: '/notification-capture/apps',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? null
            : '/settings',
        builder: (context, state) =>
            const AppGlassPage(child: NotificationAppsScreen()),
      ),
      GoRoute(
        path: '/data-backup',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: DataBackupScreen()),
        ),
      ),
      GoRoute(
        path: '/auto-capture',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? null
            : '/settings',
        builder: (context, state) => const AppGlassPage(
          child: DrawerConfig(hasDrawer: true, child: AutoCaptureHubScreen()),
        ),
      ),
      GoRoute(
        path: '/auto-capture/debug',
        redirect: (context, state) =>
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? null
            : '/settings',
        builder: (context, state) =>
            const AppGlassPage(child: CaptureDiagnosticsScreen()),
      ),
      GoRoute(
        path: '/device-permissions',
        builder: (context, state) =>
            const AppGlassPage(child: DevicePermissionsScreen()),
      ),
      GoRoute(
        path: '/permissions-setup',
        builder: (context, state) =>
            const AppGlassPage(child: PermissionsSetupScreen()),
      ),
    ],
  );
  ref.onDispose(() {
    refreshNotifier.dispose();
    router.dispose();
  });
  return router;
});
