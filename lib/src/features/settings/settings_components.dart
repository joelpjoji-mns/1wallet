import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../auth/auth_user.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../data/ledger_models.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/user_identity_widgets.dart';

class SettingsProfileSection extends StatelessWidget {
  const SettingsProfileSection({
    required this.user,
    required this.onSignOut,
    this.offline = false,
    this.syncState,
    this.onUpgrade,
    this.onEditName,
    super.key,
  });

  final AuthUser? user;
  final VoidCallback onSignOut;

  /// Offline mode: shows the device-only badge and offers the Google upgrade
  /// instead of "Sign out" (which would strand the device-only wallet).
  final bool offline;
  final CloudSyncState? syncState;
  final VoidCallback? onUpgrade;
  final VoidCallback? onEditName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppPanel(
      glass: false,
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final stacked = constraints.maxWidth < 320 * textScale;
            final avatar = AuthUserAvatar(
              user: user,
              fallbackLabel: user?.initials ?? '1W',
            );
            final editButton = onEditName == null
                ? null
                : Semantics(
                    button: true,
                    label: 'Edit display name',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: onEditName,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  );
            final identity = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        user?.displayName ??
                            (offline ? 'Offline wallet' : '1wallet account'),
                        maxLines: stacked ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if (!stacked && editButton != null) ...[
                      const SizedBox(width: AppSpacing.xxs),
                      editButton,
                    ],
                  ],
                ),
                Text(
                  user?.email ?? 'Not signed in',
                  maxLines: stacked ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
            final isSyncWorking =
                syncState?.phase == CloudSyncPhase.checking ||
                syncState?.phase == CloudSyncPhase.restoring ||
                syncState?.phase == CloudSyncPhase.uploading;
            final isSyncFailed = syncState?.phase == CloudSyncPhase.error;
            final status = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  offline
                      ? Icons.phonelink_lock_outlined
                      : isSyncFailed
                      ? Icons.cloud_off_outlined
                      : isSyncWorking
                      ? Icons.cloud_sync_outlined
                      : user?.isGoogleProvider == true
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_outlined,
                  size: 14,
                  color: offline
                      ? theme.colorScheme.primary
                      : isSyncFailed
                      ? theme.colorScheme.error
                      : isSyncWorking
                      ? theme.colorScheme.primary
                      : user?.isGoogleProvider == true
                      ? theme.colorScheme.positive
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.xxs),
                Text(
                  offline
                      ? 'Offline'
                      : isSyncFailed
                      ? 'Sync failed'
                      : isSyncWorking
                      ? 'Syncing…'
                      : user?.isGoogleProvider == true
                      ? (syncState?.pendingUpload == true
                            ? 'Pending sync'
                            : 'Synced')
                      : 'Local',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: isSyncFailed ? theme.colorScheme.error : null,
                  ),
                ),
              ],
            );
            final action = FilledButton.tonal(
              onPressed: offline ? onUpgrade : onSignOut,
              style: AppButtonStyles.compact(context),
              child: Text(offline ? 'Sync with Google' : 'Sign out'),
            );
            final profile = Row(
              children: [
                avatar,
                const SizedBox(width: AppSpacing.md),
                Expanded(child: identity),
              ],
            );
            if (stacked) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [avatar, const Spacer(), ?editButton]),
                  const SizedBox(height: AppSpacing.xs),
                  identity,
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [status, action],
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: profile),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    status,
                    const SizedBox(height: AppSpacing.xxs),
                    action,
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class SettingsPreferencesSection extends StatelessWidget {
  const SettingsPreferencesSection({
    required this.preferences,
    required this.startDayController,
    required this.startDayValidationError,
    required this.onStartDayChanged,
    required this.onBaseCurrencyTap,
    required this.onLocaleTap,
    required this.onHideSkippedChanged,
    required this.localeLabel,
    super.key,
  });

  final LedgerPreferences preferences;
  final TextEditingController startDayController;
  final String? startDayValidationError;
  final ValueChanged<String> onStartDayChanged;
  final VoidCallback onBaseCurrencyTap;
  final VoidCallback onLocaleTap;
  final ValueChanged<bool> onHideSkippedChanged;
  final String localeLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppGroupedSection(
      header: 'General',
      children: [
        AppGroupedTile(
          leading: const Icon(Icons.currency_exchange_outlined),
          title: const Text('Base currency'),
          subtitle: Text(preferences.baseCurrency),
          showChevron: true,
          onTap: onBaseCurrencyTap,
        ),
        const GlassDivider(),
        AppGroupedTile(
          leading: const Icon(Icons.language_outlined),
          title: const Text('Locale'),
          subtitle: Text(localeLabel),
          showChevron: true,
          onTap: onLocaleTap,
        ),
        const GlassDivider(),
        AppGroupedTile(
          leading: const Icon(Icons.calendar_today_outlined),
          title: const Text('Month starts on day'),
          subtitle: startDayValidationError != null
              ? Semantics(
                  liveRegion: true,
                  child: Text(
                    startDayValidationError!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                )
              : null,
          trailing: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 52,
              maxWidth: MediaQuery.textScalerOf(context)
                  .scale(56)
                  .clamp(56.0, 96.0),
              minHeight: 40,
            ),
            child: Semantics(
              label: 'Month start day, 1 to 28',
              child: TextField(
                controller: startDayController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                ],
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: AppSpacing.xxs,
                    vertical: AppSpacing.xxs,
                  ),
                  border: OutlineInputBorder(),
                ),
                onChanged: onStartDayChanged,
              ),
            ),
          ),
        ),
        const GlassDivider(),
        AppGroupedTile.toggle(
          title: const Text('Hide skipped in history'),
          subtitle: const Text(
            'Hide skipped plan records from the main transaction history.',
          ),
          value: preferences.hideSkippedInHistory,
          onChanged: onHideSkippedChanged,
        ),
      ],
    );
  }
}
