import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../cloud_sync/cloud_sync_write_guard.dart';
import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import '../settings/offline_mode_section.dart';
import '../transactions/transaction_row.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(authControllerProvider).isLocalOnly) return;
      ref
          .read(cloudSyncControllerProvider.notifier)
          .checkAndTriggerSync(fromScreen: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offline = ref.watch(
      authControllerProvider.select((auth) => auth.isLocalOnly),
    );
    if (offline) {
      return AppScreen(
        title: 'Data & Sync',
        child: Column(
          children: [
            const OfflineModeCard(),
            const SizedBox(height: AppSpacing.md),
            SectionCard(
              title: 'Cloud Sync',
              subtitle:
                  'Google sign-in, cloud restore, and automatic wallet upload.',
              compact: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      child: Icon(
                        Icons.cloud_off_rounded,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Not syncing',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxxs),
                          Text(
                            offlineModeSyncDisabledReason,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }
    final sync = ref.watch(cloudSyncControllerProvider);
    final enabled = sync.phase != CloudSyncPhase.disabled;
    final state = ref.watch(ledgerProvider);
    final pending = state.captureCandidates
        .where((candidate) => candidate.status == 'pending')
        .length;

    final isWorking =
        sync.phase == CloudSyncPhase.checking ||
        sync.phase == CloudSyncPhase.restoring ||
        sync.phase == CloudSyncPhase.uploading;
    final hasConflict =
        sync.phase == CloudSyncPhase.error &&
        (sync.error?.toLowerCase().contains('conflict') == true ||
            sync.error?.toLowerCase().contains('wallet changed') == true ||
            sync.error?.toLowerCase().contains('changed on another device') ==
                true);

    return AppScreen(
      title: 'Data & Sync',
      child: Column(
        children: [
          if (isWorking) ...[
            const GlassProgressIndicator.linear(),
            const SizedBox(height: AppSpacing.md),
          ],

          if (offline) ...[
            const OfflineModeCard(),
            const SizedBox(height: AppSpacing.md),
          ],

          // --- CLOUD SYNC SECTION ---
          SectionCard(
            title: 'Cloud Sync',
            subtitle:
                'Google sign-in, cloud restore, and automatic wallet upload.',
            compact: true,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: enabled
                              ? theme.colorScheme.primaryContainer
                              : theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                        ),
                        alignment: Alignment.center,
                        child: isWorking
                            ? AppInlineSpinner(
                                size: 22,
                                color: theme.colorScheme.onPrimaryContainer,
                              )
                            : Icon(
                                enabled
                                    ? Icons.cloud_done_outlined
                                    : Icons.cloud_off_outlined,
                                size: 22,
                                color: enabled
                                    ? theme.colorScheme.onPrimaryContainer
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                enabled ? _phaseLabel(sync) : 'Not syncing',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xxxs),
                              Text(
                                enabled
                                    ? (sync.isReadOnly
                                          ? 'Read-only on Web: changes made in your Android app sync automatically here.'
                                          : 'Cloud sync is connected for this Google account.')
                                    : sync.disabledReason ??
                                          'Sign in to enable sync.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                InfoRow(
                  icon: Icons.schedule_outlined,
                  label: 'Last synced',
                  value: sync.lastSyncedAt != null
                      ? DateFormat.yMMMd().add_jm().format(sync.lastSyncedAt!)
                      : 'Never',
                ),
                if (!sync.isReadOnly)
                  InfoRow(
                    icon: Icons.cloud_upload_outlined,
                    label: 'Last upload',
                    value: _dateValue(sync.metadata?.lastPushedAt),
                  ),
                InfoRow(
                  icon: Icons.cloud_download_outlined,
                  label: 'Last restore',
                  value: _dateValue(sync.metadata?.lastPulledAt),
                ),
                if (!sync.isReadOnly)
                  InfoRow(
                    icon: Icons.hourglass_empty_outlined,
                    label: 'Pending upload',
                    value: sync.pendingUpload ? 'Yes' : 'No',
                    tone: sync.pendingUpload
                        ? MetricTone.warning
                        : MetricTone.positive,
                  ),
                if (sync.error != null)
                  InfoRow(
                    icon: Icons.error_outline_rounded,
                    label: 'Sync error',
                    value: sync.error!,
                    tone: MetricTone.warning,
                  ),
                if (sync.errorDetails != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(
                      left: AppSpacing.md,
                      right: AppSpacing.sm,
                      bottom: AppSpacing.sm,
                    ),
                    title: Text(
                      'Technical details',
                      style: theme.textTheme.labelLarge,
                    ),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SelectableText(
                          sync.errorDetails!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (hasConflict) ...[
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: AppSurfaces.panel(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.merge_rounded,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'Changes waiting to merge',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          '1Wallet always merges changes from this device, web, and MCP so nothing is overwritten. Tap below to retry merging now.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        AppActionButton(
                          prominent: true,
                          onPressed: isWorking
                              ? null
                              : () => ref
                                    .read(cloudSyncControllerProvider.notifier)
                                    .mergeWithCloud(),
                          icon: Icons.merge_rounded,
                          label: 'Merge & sync now',
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (enabled) ...[
            if (!sync.isReadOnly) ...[
              const SizedBox(height: AppSpacing.md),
              SectionCard(
                title: 'Auto Upload Interval',
                compact: true,
                child: Column(
                  children: [
                    const SizedBox(height: AppSpacing.xs),
                    DropdownButtonFormField<int?>(
                      initialValue:
                          const [
                            null,
                            4,
                            6,
                            12,
                            24,
                          ].contains(sync.metadata?.syncIntervalHours)
                          ? sync.metadata?.syncIntervalHours
                          : null,
                      decoration: InputDecoration(
                        labelText: 'Interval',
                        labelStyle: theme.textTheme.bodyMedium,
                        border: const OutlineInputBorder(),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.xs,
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(
                          child: Text('Automatic (On change - Default)'),
                        ),
                        DropdownMenuItem(
                          value: 4,
                          child: Text('Every 4 hours'),
                        ),
                        DropdownMenuItem(
                          value: 6,
                          child: Text('Every 6 hours'),
                        ),
                        DropdownMenuItem(
                          value: 12,
                          child: Text('Every 12 hours'),
                        ),
                        DropdownMenuItem(value: 24, child: Text('Daily')),
                      ],
                      onChanged: (value) {
                        ref
                            .read(cloudSyncControllerProvider.notifier)
                            .updateSyncInterval(value);
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: FilledButton.icon(
                onPressed: isWorking
                    ? null
                    : () {
                        ref
                            .read(cloudSyncControllerProvider.notifier)
                            .fullSync(reason: 'manual');
                      },
                icon: const Icon(Icons.sync_rounded),
                label: Text(isWorking ? 'Syncing...' : 'Sync now'),
              ),
            ),
            const Gap(AppSpacing.md),
            SectionCard(
              title: 'Live Cloud Verification',
              subtitle: 'Directly query Google Cloud Firestore to verify what is stored on Firebase servers.',
              compact: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sync.cloudVerificationStatus != null) ...[
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                      decoration: BoxDecoration(
                        color:
                            sync.cloudVerificationStatus!.contains(
                                  '100% In Sync',
                                ) ||
                                sync.cloudVerificationStatus!.contains(
                                  'Verified',
                                )
                            ? theme.colorScheme.positive.withValues(alpha: 0.12)
                            : theme.colorScheme.errorContainer.withValues(
                                alpha: 0.3,
                              ),
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            sync.cloudVerificationStatus!.contains(
                                      '100% In Sync',
                                    ) ||
                                    sync.cloudVerificationStatus!.contains(
                                      'Verified',
                                    )
                                ? Icons.verified_rounded
                                : Icons.info_outline_rounded,
                            size: 18,
                            color:
                                sync.cloudVerificationStatus!.contains(
                                      '100% In Sync',
                                    ) ||
                                    sync.cloudVerificationStatus!.contains(
                                      'Verified',
                                    )
                                ? theme.colorScheme.positive
                                : theme.colorScheme.error,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              sync.cloudVerificationStatus!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (sync.verifiedCloudRevision != null) ...[
                    InfoRow(
                      icon: Icons.tag_rounded,
                      label: 'Cloud Revision',
                      value: 'Revision #${sync.verifiedCloudRevision}',
                    ),
                    if (sync.verifiedCloudUpdatedAt != null)
                      InfoRow(
                        icon: Icons.cloud_done_outlined,
                        label: 'Firebase Server Time',
                        value: DateFormat.yMMMd().add_jms().format(
                          sync.verifiedCloudUpdatedAt!.toLocal(),
                        ),
                      ),
                    if (sync.verifiedCloudTransactionCount != null)
                      InfoRow(
                        icon: Icons.receipt_long_outlined,
                        label: 'Transactions on Cloud',
                        value: '${sync.verifiedCloudTransactionCount} records',
                      ),
                    if (sync.verifiedCloudAccountCount != null)
                      InfoRow(
                        icon: Icons.account_balance_wallet_outlined,
                        label: 'Accounts on Cloud',
                        value: '${sync.verifiedCloudAccountCount} accounts',
                      ),
                    if (sync.verifiedCloudChunkCount != null)
                      InfoRow(
                        icon: Icons.folder_zip_outlined,
                        label: 'Cloud Chunks',
                        value: '${sync.verifiedCloudChunkCount} chunk(s)',
                      ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  FilledButton.tonalIcon(
                    onPressed: sync.isVerifyingCloud
                        ? null
                        : () => ref
                              .read(cloudSyncControllerProvider.notifier)
                              .verifyCloudBackup(),
                    icon: sync.isVerifyingCloud
                        ? const AppInlineSpinner(size: 16)
                        : const Icon(Icons.verified_user_outlined),
                    label: Text(
                      sync.isVerifyingCloud
                          ? 'Checking Google Cloud…'
                          : 'Verify Cloud Copy in Firebase',
                    ),
                  ),
                ],
              ),
            ),
          ],

          const Gap(AppSpacing.lg),

          // --- IMPORT / BACKUP SECTION ---
          SectionCard(
            title: 'Data & Imports',
            subtitle:
                'Queue SMS drafts, review captures, and import/export CSVs.',
            child: AppMetricRow(
              children: [
                MetricTile(
                  label: 'Pending review',
                  value: '$pending',
                  icon: Icons.fact_check_outlined,
                  compact: true,
                  tone: pending > 0 ? MetricTone.warning : MetricTone.standard,
                ),
                MetricTile(
                  label: 'Imports',
                  value: '${state.importBatches.length}',
                  icon: Icons.file_upload_outlined,
                  compact: true,
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),

          PremiumRow(
            icon: Icons.fact_check_outlined,
            title: 'Review queue',
            subtitle: 'Confirm, edit, or dismiss imported capture candidates',
            meta: pending == 0 ? null : '$pending',
            onTap: () => context.push('/review'),
          ),
          const SizedBox(height: AppSpacing.sm),
          PremiumRow(
            icon: Icons.backup_outlined,
            title: 'Local File Backup',
            subtitle: 'Export or restore a checksum-protected ledger archive',
            onTap: () => context.push('/data-backup'),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Recent imports',
            child: state.importBatches.isEmpty
                ? const EmptyState(
                    icon: Icons.history_toggle_off_outlined,
                    title: 'No import history yet',
                    body: 'SMS and CSV import batches will appear here.',
                  )
                : Column(
                    children: [
                      for (final batch in state.importBatches.take(5)) ...[
                        PremiumRow(
                          icon: Icons.file_upload_outlined,
                          title: transactionTypeLabel(batch.source),
                          subtitle:
                              '${DateFormat.MMMd().add_jm().format(batch.createdAt.toLocal())} · ${transactionTypeLabel(batch.status)}',
                          meta:
                              '${batch.importedCount}/${batch.rowCount}${batch.duplicateCount > 0 ? ' · ${batch.duplicateCount} dupes' : ''}',
                          onTap: () => context.push('/imports/${batch.id}'),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  String _phaseLabel(CloudSyncState sync) {
    switch (sync.phase) {
      case CloudSyncPhase.checking:
      case CloudSyncPhase.restoring:
      case CloudSyncPhase.uploading:
        return 'Syncing…';
      case CloudSyncPhase.error:
        return 'Sync failed';
      default:
        return sync.pendingUpload ? 'Changes waiting to upload' : 'Synced';
    }
  }

  String _dateValue(String? value) {
    if (value == null) return 'Never';
    final date = DateTime.tryParse(value);
    if (date == null) return value;
    return date.toLocal().toString().split('.')[0];
  }
}

class ImportBatchDetailScreen extends ConsumerWidget {
  const ImportBatchDetailScreen({required this.batchId, super.key});

  final String batchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final batch = state.importBatches.firstWhereOrNull(
      (batch) => batch.id == batchId,
    );
    if (batch == null) {
      return RouteScaffold(
        title: 'Import detail',
        child: EmptyState(
          icon: Icons.file_upload_outlined,
          title: 'Import not found',
          body: 'This import batch is not available in the local ledger.',
          actionLabel: 'Imports',
          actionIcon: Icons.arrow_back_rounded,
          onAction: () => context.pop(),
        ),
      );
    }
    final transactions = state.transactions
        .where((transaction) => transaction.importBatchId == batch.id)
        .toList();
    return RouteScaffold(
      title: 'Import detail',
      child: Column(
        children: [
          SectionCard(
            title: transactionTypeLabel(batch.source),
            subtitle: DateFormat.yMMMMEEEEd().add_jm().format(
              batch.createdAt.toLocal(),
            ),
            child: Column(
              children: [
                InfoRow(
                  label: 'Status',
                  value: transactionTypeLabel(batch.status),
                  icon: Icons.verified_outlined,
                  tone: batch.status == 'rolled_back'
                      ? MetricTone.warning
                      : MetricTone.standard,
                ),
                InfoRow(
                  label: 'Imported rows',
                  value: '${batch.importedCount}/${batch.rowCount}',
                  icon: Icons.playlist_add_check_outlined,
                ),
                InfoRow(
                  label: 'Duplicates skipped',
                  value: '${batch.duplicateCount}',
                  icon: Icons.content_copy_outlined,
                  tone: batch.duplicateCount > 0
                      ? MetricTone.warning
                      : MetricTone.standard,
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Imported transactions',
            child: transactions.isEmpty
                ? EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: batch.status == 'rolled_back'
                        ? 'Import rolled back'
                        : 'No linked transactions',
                    body: batch.status == 'rolled_back'
                        ? 'Transactions from this import were removed.'
                        : 'Older imports may not have transaction links.',
                  )
                : Column(
                    children: [
                      for (final transaction in transactions.take(8)) ...[
                        TransactionRow(
                          state: state,
                          transaction: transaction,
                          onTap: () =>
                              context.push('/transaction/${transaction.id}'),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                    ],
                  ),
          ),
          const Gap(AppSpacing.lg),
          FilledButton.tonalIcon(
            onPressed: batch.status == 'rolled_back' || transactions.isEmpty
                ? null
                : () => _confirmRollback(context, ref, batch),
            icon: const Icon(Icons.undo_rounded),
            label: const Text('Rollback import'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRollback(
    BuildContext context,
    WidgetRef ref,
    ImportBatch batch,
  ) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Rollback import?',
      message: 'This removes transactions created by this import batch from the local ledger.',
      confirmLabel: 'Rollback',
      destructive: true,
    );
    if (!confirmed) return;
    await ref.read(ledgerProvider.notifier).rollbackImportBatch(batch.id);
  }
}
