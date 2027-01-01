import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../auth/app_mode.dart';
import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../cloud_sync/cloud_sync_metadata.dart';
import '../../data/ledger_providers.dart';
import '../../data/ledger_models.dart';
import '../../data/uncategorized_repair.dart';
import '../../design/tokens.dart';
import '../../services/notification_service.dart';
import '../../theme/theme_controller.dart';
import '../../security/app_lock.dart';
import '../../utils/secure_key_store.dart';
import '../../widgets/app_kit.dart';
import '../common/full_screen_picker.dart';
import '../common/route_scaffold.dart';
import '../onboarding/onboarding_controller.dart';
import '../onboarding/discovery_controller.dart';
import '../onboarding/contextual_discovery_hint.dart';
import 'account_deletion_controller.dart';
import 'mcp_settings_screen.dart';
import 'offline_mode_section.dart';
import 'sign_out_flow.dart';
import 'permission_setup_controller.dart';
import 'settings_components.dart';
import 'tags_screen.dart';
import 'app_icon_catalog.dart';
import 'app_icon_screen.dart';
import 'theme_mode_screen.dart';
import '../updates/app_update_provider.dart';
import '../updates/play_store_update_service.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _startDayController = TextEditingController();
  var _startDayTouched = false;

  static const _localeOptions = [
    ('en_IN', 'English (India)', 'Dates and money formatted for India'),
    (
      'en_US',
      'English (United States)',
      'US date, number, and currency formatting',
    ),
    (
      'en_GB',
      'English (United Kingdom)',
      'UK date, number, and currency formatting',
    ),
  ];

  @override
  void initState() {
    super.initState();
    final state = ref.read(ledgerProvider);
    _startDayController.text = '${state.preferences.startDayOfMonth}';
  }

  @override
  void dispose() {
    _startDayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final auth = ref.watch(authControllerProvider);
    final syncState = auth.isLocalOnly
        ? null
        : ref.watch(cloudSyncControllerProvider);
    final themeState = ref.watch(themeControllerProvider);
    final appLock = ref.watch(appLockProvider);

    return RouteScaffold(
      discoveryFeature: 'personalization',
      title: 'Settings',
      child: GlassIsolationScope(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ContextualDiscoveryHint(
                    feature: 'settings',
                    title: 'Make 1Wallet yours',
                    message: 'Choose your base currency and adjust appearance, privacy, permissions and backups here.',
                  ),
                  // ── Profile ──
                  SettingsProfileSection(
                    user: auth.profileUser,
                    offline: auth.isLocalOnly,
                    syncState: syncState,
                    onSignOut: () => _signOut(ref),
                    onUpgrade: () => showOfflineUpgradeSheet(context),
                    onEditName: () => _editProfileName(
                      context,
                      ref,
                      auth.profileUser?.displayName ?? auth.localDisplayName,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  if (syncState != null) ...[
                    _SettingsCloudSyncSection(syncState: syncState),
                    const SizedBox(height: AppSpacing.md),
                  ],

                  if (auth.isLocalOnly) ...[
                    const OfflineModeCard(),
                    const SizedBox(height: AppSpacing.md),
                  ],

                  // ── Appearance ──
                  AppGroupedSection(
                    header: 'Appearance',
                    children: [
                      AppGroupedTile(
                        key: const Key('settings-theme-tile'),
                        leading: const Icon(Icons.palette_outlined),
                        title: const Text('Theme'),
                        subtitle: Text(() {
                          final mode = switch (themeState.preference) {
                            AppThemePreference.system => 'System',
                            AppThemePreference.light => 'Light',
                            AppThemePreference.amoled => 'Dark (AMOLED)',
                          };
                          final look = themeState.reduceEffects
                              ? 'Reduced effects'
                              : AppearancePreset.nearest(state.preferences)
                                    .label;
                          return '$mode · Colors & glass ($look)';
                        }()),
                        showChevron: true,
                        onTap: () {
                          if (GoRouter.maybeOf(context) != null) {
                            context.push('/settings/theme');
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ThemeModeScreen(),
                              ),
                            );
                          }
                        },
                      ),
                      if ((!kIsWeb &&
                              defaultTargetPlatform ==
                                  TargetPlatform.android) ||
                          ref.watch(showAppIconPreviewProvider)) ...[
                        const GlassDivider(),
                        AppGroupedTile(
                          key: const Key('settings-app-icon-tile'),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                            child: Image.asset(
                              findAppIconOption(
                                ref
                                    .read(sharedPreferencesProvider)
                                    .getString(kAppIconStorageKey),
                              ).assetPath,
                              width: 28,
                              height: 28,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.apps_rounded),
                            ),
                          ),
                          title: const Text('App icon'),
                          subtitle: Text(
                            '${findAppIconOption(ref.read(sharedPreferencesProvider).getString(kAppIconStorageKey)).label} · Choose from ${kAppIconOptions.length} icons',
                          ),
                          showChevron: true,
                          onTap: () async {
                            if (GoRouter.maybeOf(context) != null) {
                              await context.push('/settings/app-icon');
                            } else {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const AppIconScreen(),
                                ),
                              );
                            }
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                      const GlassDivider(),
                      AppGroupedTile(
                        leading: const Icon(Icons.dashboard_customize_outlined),
                        title: const Text('Dashboard widgets'),
                        subtitle: const Text(
                          'Choose and arrange home dashboard cards.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/widgets'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── General ──
                  SettingsPreferencesSection(
                    preferences: state.preferences,
                    startDayController: _startDayController,
                    startDayValidationError: _startDayValidationError,
                    onStartDayChanged: (value) {
                      _startDayTouched = true;
                      _autoSaveStartDay(value);
                    },
                    onBaseCurrencyTap: () => context.push('/currencies'),
                    onLocaleTap: () => _showLocalePicker(state),
                    onHideSkippedChanged: (value) {
                      ref
                          .read(ledgerProvider.notifier)
                          .updatePreferencesWith(
                            (livePreferences) => livePreferences.copyWith(
                              hideSkippedInHistory: value,
                            ),
                          );
                    },
                    localeLabel: _localeLabel(state.preferences.locale),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Wallet ──
                  AppGroupedSection(
                    header: 'Wallet',
                    children: [
                      AppGroupedTile(
                        leading: const Icon(Icons.category_outlined),
                        title: const Text('Categories'),
                        subtitle: const Text(
                          'Manage income and expense categories.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/categories'),
                      ),
                      const GlassDivider(),
                      AppGroupedTile(
                        key: const Key('settings-tags-tile'),
                        leading: const Icon(Icons.sell_outlined),
                        title: const Text('Tags'),
                        subtitle: const Text(
                          'Create, rename, and delete transaction tags.',
                        ),
                        showChevron: true,
                        onTap: () {
                          if (GoRouter.maybeOf(context) != null) {
                            context.push('/settings/tags');
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const TagsScreen(),
                              ),
                            );
                          }
                        },
                      ),
                      const GlassDivider(),
                      AppGroupedTile.toggle(
                        title: const Text('Show excluded accounts'),
                        subtitle: const Text(
                          'Include accounts excluded from totals in the account list.',
                        ),
                        value: state.preferences.showExcludedAccounts,
                        onChanged: (value) => ref
                            .read(ledgerProvider.notifier)
                            .updatePreferencesWith(
                              (livePreferences) => livePreferences.copyWith(
                                showExcludedAccounts: value,
                              ),
                            ),
                      ),
                      const GlassDivider(),
                      AppGroupedTile.toggle(
                        title: const Text('Show archived accounts'),
                        subtitle: const Text(
                          'Include archived accounts in the account list.',
                        ),
                        value: state.preferences.showArchivedAccounts,
                        onChanged: (value) => ref
                            .read(ledgerProvider.notifier)
                            .updatePreferencesWith(
                              (livePreferences) => livePreferences.copyWith(
                                showArchivedAccounts: value,
                              ),
                            ),
                      ),
                      const GlassDivider(),
                      Builder(
                        builder: (context) {
                          final nonZeroCount = _accountsWithOpeningBalance(
                            state,
                          ).length;
                          return AppGroupedTile(
                            key: const ValueKey('settings-balance-out-opening'),
                            leading: const Icon(Icons.balance_outlined),
                            title: const Text('Balance out opening balances'),
                            subtitle: Text(
                              nonZeroCount == 0
                                  ? 'All accounts already have 0 opening balance.'
                                  : 'Move $nonZeroCount opening ${nonZeroCount == 1 ? 'balance' : 'balances'} into Uncategorized balancing transactions.',
                            ),
                            showChevron: nonZeroCount > 0,
                            onTap: nonZeroCount > 0
                                ? () => _confirmZeroOutAllOpeningBalances(state)
                                : null,
                          );
                        },
                      ),
                      if (state.accounts.any((a) => a.isDeleted)) ...[
                        const GlassDivider(),
                        AppGroupedTile(
                          leading: const Icon(
                            Icons.restore_from_trash_outlined,
                          ),
                          title: const Text('Deleted accounts'),
                          subtitle: Text(switch (state.accounts
                              .where((a) => a.isDeleted)
                              .length) {
                            0 => 'Restore accounts and loans you deleted.',
                            1 => '1 deleted account can be restored.',
                            final n => '$n deleted accounts can be restored.',
                          }),
                          showChevron: true,
                          onTap: () =>
                              context.push('/settings/deleted-accounts'),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Privacy & security ──
                  Padding(
                    padding: const EdgeInsets.only(
                      left: AppSpacing.xs,
                      bottom: AppSpacing.xs,
                    ),
                    child: Text(
                      'Privacy & security',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  _PrivacyQuickCard(
                    enabled: state.preferences.privacyModeEnabled,
                    onChanged: (value) {
                      ref
                          .read(ledgerProvider.notifier)
                          .updatePreferencesWith(
                            (livePreferences) => livePreferences.copyWith(
                              privacyModeEnabled: value,
                            ),
                          );
                    },
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppGroupedSection(
                    children: [
                      AppGroupedTile.toggle(
                        title: const Text('Biometric lock'),
                        subtitle: Text(
                          appLock.message ?? 'Require biometrics or your device credential when opening the app.',
                        ),
                        value: appLock.enabled,
                        onChanged: appLock.busy
                            ? null
                            : (value) async {
                                if (value) {
                                  await ref
                                      .read(appLockProvider.notifier)
                                      .enable();
                                } else {
                                  await ref
                                      .read(appLockProvider.notifier)
                                      .disable();
                                }
                              },
                      ),
                      const GlassDivider(),
                      AppGroupedTile(
                        leading: const Icon(Icons.security_outlined),
                        title: const Text('Device permissions'),
                        subtitle: const Text(
                          'Manage camera, photos, and notification access.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/device-permissions'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Notifications ──
                  AppGroupedSection(
                    header: 'Notifications',
                    children: [
                      AppGroupedTile.toggle(
                        title: const Text('Notification inbox'),
                        subtitle: const Text('Active reminder alerts.'),
                        value: state.preferences.notificationInboxEnabled,
                        onChanged: (value) {
                          ref
                              .read(ledgerProvider.notifier)
                              .updatePreferencesWith(
                                (livePreferences) => livePreferences.copyWith(
                                  notificationInboxEnabled: value,
                                ),
                              );
                        },
                      ),
                      const GlassDivider(),
                      AppGroupedTile.toggle(
                        title: const Text('Device notifications'),
                        subtitle: const Text(
                          'Allow scheduled-payment reminders on this device.',
                        ),
                        value: state.preferences.deviceNotificationsEnabled,
                        onChanged: (value) {
                          ref
                              .read(ledgerProvider.notifier)
                              .updatePreferencesWith(
                                (livePreferences) => livePreferences.copyWith(
                                  deviceNotificationsEnabled: value,
                                ),
                              );
                        },
                      ),
                      const GlassDivider(),
                      AppGroupedTile.toggle(
                        leading: const Icon(Icons.event_repeat_outlined),
                        title: const Text('Scheduled records'),
                        subtitle: const Text(
                          'Upcoming and overdue payments, transfers, bills, and income.',
                        ),
                        value: state.preferences.channelScheduledEnabled,
                        onChanged: (value) {
                          ref
                              .read(ledgerProvider.notifier)
                              .updatePreferencesWith(
                                (current) => current.copyWith(
                                  channelScheduledEnabled: value,
                                ),
                              );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Backup & integrations ──
                  AppGroupedSection(
                    header: 'Backup & integrations',
                    children: [
                      AppGroupedTile(
                        leading: const Icon(Icons.backup_outlined),
                        title: const Text('Data backup'),
                        subtitle: const Text(
                          'Export encrypted backups or restore from a file.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/data-backup'),
                      ),
                      const GlassDivider(),
                      AppGroupedTile(
                        leading: const Icon(Icons.import_export_rounded),
                        title: const Text('Import & export'),
                        subtitle: const Text(
                          'Import CSV, OFX or QIF files and export CSV.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/settings/import-export'),
                      ),
                      const GlassDivider(),
                      AppGroupedTile(
                        key: const Key('settings-mcp-server-tile'),
                        leading: const Icon(Icons.smart_toy_outlined),
                        title: const Text('MCP server'),
                        subtitle: Text(
                          auth.isLocalOnly || auth.user == null
                              ? 'Sign in with Google to generate API tokens for AI clients.'
                              : 'Manage expiring read & write tokens for AI assistants.',
                        ),
                        showChevron: true,
                        onTap: () {
                          if (GoRouter.maybeOf(context) != null) {
                            context.push('/settings/mcp');
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const McpSettingsScreen(),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Updates ──
                  const _AppUpdatesSection(),
                  const SizedBox(height: AppSpacing.md),

                  // ── Help & support ──
                  AppGroupedSection(
                    header: 'Help & support',
                    children: [
                      AppGroupedTile(
                        leading: const Icon(Icons.menu_book_outlined),
                        title: const Text('Feature guides & workflows'),
                        subtitle: const Text(
                          'Walk through workflows or explore one feature.',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/guides'),
                      ),
                      const GlassDivider(),
                      AppGroupedTile(
                        leading: const Icon(Icons.chat_bubble_outline_rounded),
                        title: const Text('Send Feedback & Diagnostics'),
                        subtitle: const Text(
                          'Report an issue, request features, or send logs to admin',
                        ),
                        showChevron: true,
                        onTap: () => context.push('/settings/feedback'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // ── Danger zone ──
                  AppGroupedSection(
                    header: 'Danger zone',
                    destructive: true,
                    children: [
                      if (auth.isLocalOnly) ...[
                        AppGroupedTile(
                          key: const Key('offline-sign-out'),
                          leading: const Icon(Icons.logout_rounded),
                          title: const Text('Sign out'),
                          subtitle: const Text(
                            'Leave offline mode and return to sign-in. This erases the wallet on this device.',
                          ),
                          destructive: true,
                          showChevron: true,
                          onTap: () => confirmOfflineSignOut(context, ref),
                        ),
                        const GlassDivider(),
                        AppGroupedTile(
                          leading: const Icon(Icons.delete_sweep_rounded),
                          title: const Text('Clear all data'),
                          subtitle: const Text(
                            'Permanently erase this device\'s offline ledger, accounts, and transactions.',
                          ),
                          destructive: true,
                          showChevron: true,
                          onTap: _showClearOfflineDataDialog,
                        ),
                      ] else
                        AppGroupedTile(
                          leading: const Icon(Icons.delete_forever_rounded),
                          title: const Text('Delete account'),
                          subtitle: const Text(
                            'Delete this account\'s cloud data and its wallet on this device.',
                          ),
                          destructive: true,
                          showChevron: true,
                          onTap: _showDeleteAccountDialog,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Account> _accountsWithOpeningBalance(LedgerState state) {
    return state.accounts
        .where(
          (a) =>
              !a.isDeleted &&
              (a.type == 'cash'
                  ? a.effectiveOpeningBalances.any((b) => b.amountMinor != 0)
                  : a.openingBalance.amountMinor != 0),
        )
        .toList(growable: false);
  }

  Future<void> _confirmZeroOutAllOpeningBalances(LedgerState state) async {
    final targets = _accountsWithOpeningBalance(state);
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Balance out opening balances?'),
        content: Text(
          'This sets the opening balance of ${targets.length} '
          '${targets.length == 1 ? 'account' : 'accounts'} to 0 and adds a '
          'balancing transaction in Uncategorized (Miscellaneous) 1 day '
          'before each account\'s earliest transaction. Active balances stay unchanged.',
        ),
        actions: appDialogActions([
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-settings-balance-out-opening'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Balance out'),
          ),
        ]),
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(ledgerProvider.notifier).zeroOutAllOpeningBalances();
  }

  Future<void> _showDeleteAccountDialog() async {
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _DeleteAccountDialog(),
    );

    if (!mounted) return;
    if (deleted == true) {
      context.go('/login');
    }
  }

  bool _clearingOfflineData = false;

  Future<void> _showClearOfflineDataDialog() async {
    if (_clearingOfflineData) return;
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Clear all wallet data?',
      message:
          'This will permanently erase all local accounts, transactions, and categories from this device. '
          'This action cannot be undone. Export a backup first from Data backup if you want to keep your records.',
      confirmLabel: 'Clear all data',
      destructive: true,
    );

    if (!mounted || confirmed != true) return;
    _clearingOfflineData = true;
    final isLocalOnly = ref.read(authControllerProvider).isLocalOnly;
    final owner = ref.read(authControllerProvider).ownerId;
    final ledger = ref.read(ledgerProvider.notifier);
    final auth = ref.read(authControllerProvider.notifier);
    final onboarding = ref.read(onboardingControllerProvider.notifier);
    final permissions = ref.read(permissionSetupControllerProvider.notifier);
    final discovery = owner == null
        ? null
        : ref.read(discoveryControllerProvider(owner).notifier);
    try {
      await ledger.purgeAllLocalData();
      if (isLocalOnly) {
        await ledger.claimForLocalOwner();
      }
      await discovery?.clearLocal();
      final prefs = await SharedPreferences.getInstance();
      for (final key in [
        'balance_trend_period',
        kUncategorizedRepairDoneKey,
        'one_wallet.device.privacy_mode.v1',
        'one_wallet_flutter.onboarding.completed.$localOwnerId',
        'one_wallet_flutter.permissions_setup.completed.$localOwnerId',
        if (!isLocalOnly) 'last_active_user_id',
      ]) {
        if (!await prefs.remove(key)) {
          throw StateError('Could not clear preference "$key".');
        }
      }
      NotificationService.pendingNotificationRoute = null;
      await NotificationService.cancelAll();
      await CloudSyncMetadata.clear();
      await SecureKeyStore.clear(userId: localOwnerId);
      onboarding.clear();
      permissions.clear();
      await auth.setLocalDisplayName('');
      if (!mounted) return;
      context.go('/onboarding');
    } catch (error) {
      debugPrint('Clear offline data failed: ${error.runtimeType}');
      if (mounted) {
        await showAppConfirmDialog(
          context,
          title: 'Could not clear data',
          message: 'Your local wallet data could not be completely cleared. Please try again.',
          confirmLabel: 'OK',
          showCancel: false,
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      _clearingOfflineData = false;
    }
  }

  String? get _startDayValidationError {
    if (!_startDayTouched) return null;
    final parsed = int.tryParse(_startDayController.text.trim());
    if (parsed == null) return 'Enter a number';
    if (parsed < 1 || parsed > 28) return 'Must be 1 – 28';
    return null;
  }

  void _autoSaveStartDay(String value) {
    final parsed = int.tryParse(value.trim());
    if (parsed == null || parsed < 1 || parsed > 28) {
      setState(() {});
      return;
    }
    ref.read(ledgerProvider.notifier).setStartDayOfMonth(parsed);
    setState(() {});
  }

  Future<void> _showLocalePicker(LedgerState state) async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Locale',
      searchable: false,
      selectedValue: state.preferences.locale,
      options: [
        for (final locale in _localeOptions)
          PickerOption(
            value: locale.$1,
            title: locale.$2,
            subtitle: locale.$3,
            icon: Icons.language_outlined,
          ),
      ],
    );
    if (next == null) return;
    await ref.read(ledgerProvider.notifier).setLocale(next);
  }

  Future<void> _editProfileName(
    BuildContext context,
    WidgetRef ref,
    String? currentName,
  ) async {
    final saved = await showDialog<String>(
      context: context,
      builder: (_) => _EditProfileNameDialog(initialName: currentName ?? ''),
    );
    if (saved != null) {
      final trimmed = saved.trim();
      if (trimmed.isNotEmpty) {
        await ref
            .read(authControllerProvider.notifier)
            .updateDisplayName(trimmed);
      }
    }
  }

  bool _isSigningOut = false;

  Future<void> _signOut(WidgetRef ref) async {
    // Signing out clears the device wallet; offline mode has no other copy.
    if (_isSigningOut) return;
    if (ref.read(authControllerProvider).isLocalOnly) return;
    setState(() => _isSigningOut = true);
    try {
      final signedOut = await confirmGoogleSignOut(context, ref);
      if (!signedOut || !mounted) return;
      context.go('/login');
    } finally {
      if (mounted) {
        setState(() => _isSigningOut = false);
      }
    }
  }

  String _localeLabel(String locale) {
    return switch (locale) {
      'en_IN' => 'English (India)',
      'en_US' => 'English (United States)',
      'en_GB' => 'English (United Kingdom)',
      _ => locale,
    };
  }
}

class _PrivacyQuickCard extends StatelessWidget {
  const _PrivacyQuickCard({required this.enabled, required this.onChanged});

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    void toggle() => onChanged(!enabled);
    final description = enabled
        ? 'Balances and amounts are hidden across the app.'
        : 'Hide balances and amounts across the app.';
    final stackDescription =
        MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3;
    return Semantics(
      label: 'Privacy mode',
      toggled: enabled,
      onTap: toggle,
      child: FocusableActionDetector(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              toggle();
              return null;
            },
          ),
        },
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: toggle,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            child: MergeSemantics(
              child: ExcludeFocus(
                child: ExcludeSemantics(
                  child: AppGroupedSection(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppGroupedTile.toggle(
                            leading: Icon(
                              enabled
                                  ? Icons.visibility_off_rounded
                                  : Icons.visibility_outlined,
                            ),
                            title: const Text('Privacy mode'),
                            subtitle: stackDescription
                                ? null
                                : Text(description),
                            value: enabled,
                            onChanged: onChanged,
                          ),
                          if (stackDescription)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                AppSpacing.md,
                                0,
                                AppSpacing.md,
                                AppSpacing.sm,
                              ),
                              child: Text(
                                description,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeleteAccountDialog extends ConsumerStatefulWidget {
  const _DeleteAccountDialog();

  @override
  ConsumerState<_DeleteAccountDialog> createState() =>
      _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends ConsumerState<_DeleteAccountDialog> {
  final _confirmationController = TextEditingController();
  bool _canDelete = false;

  @override
  void initState() {
    super.initState();
    _confirmationController.addListener(() {
      final matches =
          _confirmationController.text.trim().toUpperCase() == 'DELETE';
      if (matches != _canDelete) {
        setState(() => _canDelete = matches);
      }
    });
  }

  @override
  void dispose() {
    _confirmationController.dispose();
    super.dispose();
  }

  Future<void> _onConfirmDelete() async {
    final success = await ref
        .read(accountDeletionControllerProvider.notifier)
        .deleteAccountAndAllData();
    if (success && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final deletionState = ref.watch(accountDeletionControllerProvider);
    final isBusy = deletionState.isBusy;

    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: theme.colorScheme.error),
      title: const Text('Delete account & data?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This action is irreversible. It deletes this account and verifies cleanup of its data:',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.sm),
            const Text('• Local ledger, accounts, and transactions'),
            const Text('• All cloud backups and synced data in Firebase'),
            const Text('• This account\'s device backups and encryption keys'),
            const Text('• Account login credentials and profile'),
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'Other accounts, device-wide settings, older unassigned diagnostic history, '
              'exported copies, and disconnected devices are not erased by this operation. '
              'Unassigned history can be cleared explicitly in Capture diagnostics.',
            ),
            const SizedBox(height: AppSpacing.md),
            if (!isBusy) ...[
              Text(
                'Type DELETE below to confirm:',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              TextField(
                controller: _confirmationController,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'DELETE'),
              ),
            ],
            if (isBusy) ...[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  const AppInlineSpinner(size: 20),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      deletionState.statusMessage,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ],
            if (deletionState.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Text(
                  deletionState.errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: isBusy
              ? null
              : () {
                  ref.read(accountDeletionControllerProvider.notifier).reset();
                  Navigator.of(context).pop(false);
                },
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: (_canDelete && !isBusy) ? _onConfirmDelete : null,
          style: AppButtonStyles.destructiveFilled(context),
          child: const Text('Delete everything'),
        ),
      ]),
    );
  }
}

class _AppUpdatesSection extends ConsumerWidget {
  const _AppUpdatesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final updateState = ref.watch(playStoreUpdateProvider);
    final packageInfo = ref.watch(packageInfoProvider).valueOrNull;

    final version = packageInfo?.version ?? '—';
    final buildNumber = packageInfo?.buildNumber ?? '—';

    Widget leadingIcon;
    String statusSubtitle;
    Widget? trailingWidget;
    VoidCallback? onUpdateTap;

    switch (updateState.status) {
      case PlayStoreUpdateStatus.checking:
        leadingIcon = const Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
        statusSubtitle = 'Checking Google Play for updates...';
        trailingWidget = null;
        onUpdateTap = null;
        break;
      case PlayStoreUpdateStatus.downloading:
        final fraction = updateState.progress?.fraction;
        leadingIcon = Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2, value: fraction),
          ),
        );
        statusSubtitle = fraction == null
            ? 'Downloading update from Google Play...'
            : 'Downloading update... ${(fraction * 100).floor()}%';
        trailingWidget = null;
        onUpdateTap = null;
        break;
      case PlayStoreUpdateStatus.installing:
        leadingIcon = const Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
        statusSubtitle = 'Installing update...';
        trailingWidget = null;
        onUpdateTap = null;
        break;
      case PlayStoreUpdateStatus.readyToInstall:
        leadingIcon = Icon(
          Icons.system_update_rounded,
          color: theme.colorScheme.primary,
        );
        statusSubtitle = 'Update downloaded and ready to install';
        trailingWidget = FilledButton.tonal(
          onPressed: () => ref
              .read(playStoreUpdateProvider.notifier)
              .completeFlexibleUpdate(),
          child: const Text('Restart'),
        );
        onUpdateTap = () =>
            ref.read(playStoreUpdateProvider.notifier).completeFlexibleUpdate();
        break;
      case PlayStoreUpdateStatus.updateAvailable:
        leadingIcon = Icon(
          Icons.new_releases_outlined,
          color: theme.colorScheme.primary,
        );
        statusSubtitle = 'New update available on Google Play';
        trailingWidget = FilledButton(
          onPressed: () =>
              ref.read(playStoreUpdateProvider.notifier).startUpdate(),
          child: const Text('Update'),
        );
        onUpdateTap = () =>
            ref.read(playStoreUpdateProvider.notifier).startUpdate();
        break;
      case PlayStoreUpdateStatus.upToDate:
        leadingIcon = Icon(
          Icons.check_circle_outline_rounded,
          color: theme.brightness == Brightness.dark
              ? AppColors.positiveDark
              : AppColors.positiveLight,
        );
        statusSubtitle = 'App is up to date';
        trailingWidget = TextButton(
          onPressed: () => ref
              .read(playStoreUpdateProvider.notifier)
              .checkForUpdate(showPrompt: true),
          child: const Text('Check'),
        );
        onUpdateTap = () => ref
            .read(playStoreUpdateProvider.notifier)
            .checkForUpdate(showPrompt: true);
        break;
      case PlayStoreUpdateStatus.failed:
        leadingIcon = Icon(
          Icons.sync_problem_rounded,
          color: theme.colorScheme.error,
        );
        statusSubtitle = 'Check failed. Tap to retry.';
        trailingWidget = TextButton(
          onPressed: () => ref
              .read(playStoreUpdateProvider.notifier)
              .checkForUpdate(showPrompt: true),
          child: const Text('Retry'),
        );
        onUpdateTap = () => ref
            .read(playStoreUpdateProvider.notifier)
            .checkForUpdate(showPrompt: true);
        break;
      case PlayStoreUpdateStatus.notSupported:
        leadingIcon = const Icon(Icons.info_outline_rounded);
        statusSubtitle = 'Google Play in-app updates available on Android';
        trailingWidget = null;
        onUpdateTap = null;
        break;
      case PlayStoreUpdateStatus.idle:
        leadingIcon = const Icon(Icons.system_update_alt_rounded);
        statusSubtitle = 'Check Google Play for updates';
        trailingWidget = TextButton(
          onPressed: () => ref
              .read(playStoreUpdateProvider.notifier)
              .checkForUpdate(showPrompt: true),
          child: const Text('Check'),
        );
        onUpdateTap = () => ref
            .read(playStoreUpdateProvider.notifier)
            .checkForUpdate(showPrompt: true);
        break;
    }

    return AppGroupedSection(
      header: 'App updates & version',
      children: [
        AppGroupedTile(
          leading: leadingIcon,
          title: Text('1Wallet v$version ($buildNumber)'),
          subtitle: Text(statusSubtitle),
          trailing: trailingWidget,
          onTap: onUpdateTap,
        ),
        const GlassDivider(),
        AppGroupedTile(
          leading: const Icon(Icons.auto_awesome_outlined),
          title: const Text("What's new"),
          subtitle: const Text('View release notes and recent improvements'),
          showChevron: true,
          onTap: () => _showWhatsNewSheet(context),
        ),
        const GlassDivider(),
        AppGroupedTile(
          leading: const Icon(Icons.shop_outlined),
          title: const Text('Google Play Store'),
          subtitle: const Text('View store listing, ratings, and reviews'),
          showChevron: true,
          onTap: () =>
              ref.read(playStoreUpdateProvider.notifier).openStoreListing(),
        ),
      ],
    );
  }
}

void _showWhatsNewSheet(BuildContext context) {
  showAppSheet<void>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final releases = kBuiltInReleaseHistory;

      return AppSheetSurface(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: theme.colorScheme.onPrimaryContainer,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "What's New in 1Wallet",
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Full release history & improvements',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            for (var i = 0; i < releases.length; i++) ...[
              _ReleaseCard(release: releases[i], isLatest: i == 0),
              if (i < releases.length - 1)
                const SizedBox(height: AppSpacing.md),
            ],
          ],
        ),
      );
    },
  );
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({required this.release, required this.isLatest});

  final AppUpdateRelease release;
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changelog = release.changelog;

    return AppPanel(
      glass: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'v${release.versionName}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              if (isLatest)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Text(
                    'Latest',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              const Spacer(),
              Text(
                'Build ${release.versionCode}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (changelog.newFeatures.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              '✨ New Features',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            for (final feature in changelog.newFeatures)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '• ',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Expanded(
                      child: Text(feature, style: theme.textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
          ],
          if (changelog.bugFixes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '🛠️ Improvements & Fixes',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.secondary,
              ),
            ),
            const SizedBox(height: AppSpacing.xxs),
            for (final fix in changelog.bugFixes)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '• ',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Expanded(
                      child: Text(fix, style: theme.textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
          ],
          if (changelog.notes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            for (final note in changelog.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                child: Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SettingsCloudSyncSection extends ConsumerWidget {
  const _SettingsCloudSyncSection({required this.syncState});

  final CloudSyncState syncState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isWorking =
        syncState.phase == CloudSyncPhase.checking ||
        syncState.phase == CloudSyncPhase.restoring ||
        syncState.phase == CloudSyncPhase.uploading;
    final isFailed =
        syncState.phase == CloudSyncPhase.error ||
        syncState.phase == CloudSyncPhase.disabled;
    final lastSynced = syncState.lastSyncedAt;
    final lastSyncedLabel = lastSynced == null
        ? 'Never synced'
        : DateFormat.yMMMd().add_jm().format(lastSynced);
    final statusTitle = isWorking
        ? 'Syncing…'
        : isFailed
        ? 'Sync failed'
        : syncState.pendingUpload
        ? 'Changes pending'
        : 'Synced';

    return AppGroupedSection(
      header: 'Cloud sync',
      children: [
        AppGroupedTile(
          leading: isWorking
              ? const AppInlineSpinner(size: 18)
              : Icon(
                  isFailed
                      ? Icons.cloud_off_outlined
                      : Icons.cloud_done_outlined,
                  color: isFailed
                      ? scheme.error
                      : syncState.pendingUpload
                      ? scheme.tertiary
                      : scheme.positive,
                ),
          title: Text(statusTitle),
          subtitle: Text(
            isFailed &&
                    (syncState.error != null ||
                        syncState.disabledReason != null)
                ? '${syncState.error ?? syncState.disabledReason!}\nLast synced: $lastSyncedLabel'
                : syncState.isReadOnly
                ? 'Read-only on Web · Last synced: $lastSyncedLabel'
                : 'Last synced: $lastSyncedLabel',
          ),
          // Large text: an icon-only button keeps room for the status title.
          trailing: MediaQuery.textScalerOf(context).scale(14) > 20
              ? IconButton.filledTonal(
                  onPressed: isWorking
                      ? null
                      : () => ref
                            .read(cloudSyncControllerProvider.notifier)
                            .fullSync(reason: 'manual_settings'),
                  tooltip: isWorking ? 'Syncing…' : 'Sync now',
                  icon: const Icon(Icons.sync_rounded),
                )
              : FilledButton.tonalIcon(
                  onPressed: isWorking
                      ? null
                      : () => ref
                            .read(cloudSyncControllerProvider.notifier)
                            .fullSync(reason: 'manual_settings'),
                  style: AppButtonStyles.compact(context),
                  icon: const Icon(Icons.sync_rounded, size: 16),
                  label: Text(isWorking ? 'Syncing…' : 'Sync now'),
                ),
        ),
        const GlassDivider(),
        AppGroupedTile(
          leading: const Icon(Icons.tune_rounded),
          title: Text(
            syncState.isReadOnly ? 'Sync & cloud verification' : 'Sync details',
          ),
          subtitle: Text(
            syncState.hasConflict
                ? 'Sync conflict — open to merge or retry'
                : syncState.isReadOnly
                ? 'Live verification and cloud restore status'
                : 'Interval, live verification, and backup status',
            style: syncState.hasConflict
                ? textTheme.bodySmall?.copyWith(color: scheme.error)
                : null,
          ),
          showChevron: true,
          onTap: () => context.push('/sync'),
        ),
      ],
    );
  }
}

class _EditProfileNameDialog extends StatefulWidget {
  const _EditProfileNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_EditProfileNameDialog> createState() => _EditProfileNameDialogState();
}

class _EditProfileNameDialogState extends State<_EditProfileNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Your name'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Name',
          hintText: 'Enter your name',
        ),
        onSubmitted: (val) => Navigator.of(context).pop(val),
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
