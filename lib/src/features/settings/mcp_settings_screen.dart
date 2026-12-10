import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../auth/auth_controller.dart';
import '../../cloud_sync/cloud_sync_controller.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'mcp_api.dart';
import 'offline_mode_section.dart';

enum _TokenFilter { all, active, inactive }

class McpSettingsScreen extends ConsumerStatefulWidget {
  const McpSettingsScreen({super.key});

  @override
  ConsumerState<McpSettingsScreen> createState() => _McpSettingsScreenState();
}

class _McpSettingsScreenState extends ConsumerState<McpSettingsScreen> {
  _TokenFilter _filter = _TokenFilter.all;
  bool _revealSecret = false;
  String? _copiedBadge;
  Timer? _copiedTimer;
  Timer? _expiryTicker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = ref.read(authControllerProvider);
      final previewConnected = ref.read(mcpPreviewConnectedProvider);
      if (previewConnected || (!auth.isLocalOnly && auth.user != null)) {
        ref.read(mcpTokensControllerProvider.notifier).refresh();
      }
    });
    // Re-evaluate live expiry badges every 30 seconds while open.
    _expiryTicker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _expiryTicker?.cancel();
    super.dispose();
  }

  Future<void> _copyText(String text, String badgeId) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copiedBadge = badgeId);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedBadge = null);
    });
  }

  String _buildClientJsonSnippet({
    required String serverUrl,
    required String tokenPlaceholder,
  }) {
    final config = {
      'mcpServers': {
        '1wallet': {
          'type': 'http',
          'url': serverUrl,
          'headers': {'Authorization': 'Bearer $tokenPlaceholder'},
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(config);
  }

  Future<void> _openCreateTokenSheet() async {
    final created = await showAppSheet<CreatedMcpToken>(
      context: context,
      builder: (_) => const _CreateMcpTokenSheet(),
    );
    if (created != null && mounted) {
      setState(() => _revealSecret = false);
    }
  }

  Future<void> _openSetupGuideSheet(String serverUrl) async {
    final revealed = ref.read(mcpTokensControllerProvider).revealedToken;
    final tokenPlaceholder = revealed?.rawToken ?? '1w_mcp_YOUR_TOKEN';
    await showAppSheet<void>(
      context: context,
      builder: (_) => _McpSetupGuideSheet(
        serverUrl: serverUrl,
        configJson: _buildClientJsonSnippet(
          serverUrl: serverUrl,
          tokenPlaceholder: tokenPlaceholder,
        ),
        hasLiveToken: revealed != null,
      ),
    );
  }

  Future<void> _confirmRevoke(McpTokenRecord token) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Revoke "${token.name}"?',
      message:
          'Any AI client using ${token.tokenPrefix} will immediately lose access. You can still delete the revoked entry later.',
      confirmLabel: 'Revoke token',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(mcpTokensControllerProvider.notifier).revokeToken(token.id);
  }

  Future<void> _confirmDelete(McpTokenRecord token) async {
    final isActive = token.liveStatus() == McpTokenStatus.active;
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete "${token.name}"?',
      message: isActive
          ? 'This immediately invalidates ${token.tokenPrefix} and removes its history.'
          : 'Remove this ${token.liveStatus().label.toLowerCase()} token record from your list?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(mcpTokensControllerProvider.notifier).deleteToken(token.id);
  }

  Future<void> _confirmCleanup(int count) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Clear $count inactive token${count == 1 ? '' : 's'}?',
      message:
          'Expired and revoked token records will be permanently removed from your list.',
      confirmLabel: 'Clear inactive',
    );
    if (!confirmed || !mounted) return;
    await ref.read(mcpTokensControllerProvider.notifier).cleanupInactive();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final previewConnected = ref.watch(mcpPreviewConnectedProvider);
    final syncState = ref.watch(cloudSyncControllerProvider);
    final mcpState = ref.watch(mcpTokensControllerProvider);
    final api = ref.watch(mcpTokensApiProvider);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final isSignedIn =
        previewConnected || (!auth.isLocalOnly && auth.user != null);
    final configError = api.configErrorMessage;
    final serverUrl = api.mcpServerUrl ?? '';

    if (!isSignedIn) {
      return RouteScaffold(
        title: 'MCP server',
        child: EmptyState(
          icon: Icons.smart_toy_outlined,
          title: 'Sign in for MCP server access',
          body:
              'Connect a Google account and sync your wallet to generate per-user API tokens for Claude, Cursor, or custom AI assistants.',
          actionLabel: 'Sign in',
          actionIcon: Icons.cloud_upload_outlined,
          onAction: () => showOfflineUpgradeSheet(context),
        ),
      );
    }

    if (configError != null) {
      return RouteScaffold(
        title: 'MCP server',
        child: EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'MCP backend unavailable',
          body: configError,
          actionLabel: 'Back to settings',
          onAction: () => context.pop(),
        ),
      );
    }

    final now = DateTime.now();
    final activeCount = mcpState.activeCount(now);
    final inactiveCount = mcpState.inactiveCount(now);
    final filteredTokens = mcpState.tokens.where((token) {
      final live = token.liveStatus(now);
      return switch (_filter) {
        _TokenFilter.all => true,
        _TokenFilter.active => live == McpTokenStatus.active,
        _TokenFilter.inactive => live != McpTokenStatus.active,
      };
    }).toList();

    final needsCloudSyncHint =
        !previewConnected &&
        (syncState.lastSyncedAt == null || syncState.pendingUpload);

    return RouteScaffold(
      title: 'MCP server',
      actions: [
        HeaderIconButton(
          icon: Icons.refresh_rounded,
          semanticLabel: 'Refresh tokens',
          tooltip: 'Refresh tokens',
          onPressed: mcpState.loading
              ? null
              : () => ref.read(mcpTokensControllerProvider.notifier).refresh(),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (needsCloudSyncHint) ...[
            SectionCard(
              title: 'Cloud sync recommended',
              subtitle: syncState.lastSyncedAt == null
                  ? 'Upload your wallet once so your MCP server has data to read.'
                  : 'You have unsynced local changes.',
              actionLabel: 'Sync now',
              onAction: () => ref
                  .read(cloudSyncControllerProvider.notifier)
                  .fullSync(reason: 'mcp_settings'),
              child: Text(
                'AI clients read from and write to your Cloud Sync snapshot. Sync your wallet first so balances, plans, and loans match this device.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          if (mcpState.revealedToken != null) ...[
            _RevealedTokenCard(
              created: mcpState.revealedToken!,
              serverUrl: serverUrl,
              revealSecret: _revealSecret,
              copiedBadge: _copiedBadge,
              onToggleSecret: () =>
                  setState(() => _revealSecret = !_revealSecret),
              onCopyToken: () =>
                  _copyText(mcpState.revealedToken!.rawToken, 'revealed_token'),
              onCopyConfig: () => _copyText(
                _buildClientJsonSnippet(
                  serverUrl: serverUrl,
                  tokenPlaceholder: mcpState.revealedToken!.rawToken,
                ),
                'revealed_config',
              ),
              onDismiss: () => ref
                  .read(mcpTokensControllerProvider.notifier)
                  .dismissRevealedToken(),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          SectionCard(
            title: 'Server endpoint',
            subtitle:
                'Streamable HTTP MCP & JSON REST API for this wallet account',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: SelectableText(
                      serverUrl,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: AppFonts.mono,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                AppButtonRow(
                  children: [
                    FilledButton.tonal(
                      onPressed: serverUrl.isEmpty
                          ? null
                          : () => _copyText(serverUrl, 'server_url'),
                      style: AppButtonStyles.compact(context),
                      child: AppButtonLabel(
                        icon: _copiedBadge == 'server_url'
                            ? Icons.check_rounded
                            : Icons.content_copy_rounded,
                        label: _copiedBadge == 'server_url'
                            ? 'Copied URL'
                            : 'Copy URL',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => _openSetupGuideSheet(serverUrl),
                      style: AppButtonStyles.compact(context),
                      child: AppButtonLabel(
                        icon: Icons.integration_instructions_outlined,
                        label: 'Setup guide',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          SectionCard(
            title: 'API tokens',
            subtitle:
                '$activeCount of ${mcpState.maxActiveTokens} active · Per-user hashed bearer tokens',
            actionLabel: mcpState.submitting ? null : 'New token',
            onAction: mcpState.submitting ? null : _openCreateTokenSheet,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mcpState.error != null) ...[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: scheme.error.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                size: 18,
                                color: scheme.error,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: Text(
                                  mcpState.error!,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          AppButtonRow(
                            children: [
                              TextButton(
                                onPressed: () => ref
                                    .read(mcpTokensControllerProvider.notifier)
                                    .clearError(),
                                style: AppButtonStyles.compact(context),
                                child: AppButtonLabel(label: 'Dismiss'),
                              ),
                              FilledButton.tonal(
                                onPressed: () => ref
                                    .read(mcpTokensControllerProvider.notifier)
                                    .refresh(),
                                style: AppButtonStyles.compact(context),
                                child: AppButtonLabel(
                                  icon: Icons.refresh_rounded,
                                  label: 'Retry',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],

                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _FilterPill(
                      label: 'All (${mcpState.tokens.length})',
                      selected: _filter == _TokenFilter.all,
                      onTap: () => setState(() => _filter = _TokenFilter.all),
                    ),
                    _FilterPill(
                      label: 'Active ($activeCount)',
                      selected: _filter == _TokenFilter.active,
                      onTap: () =>
                          setState(() => _filter = _TokenFilter.active),
                    ),
                    _FilterPill(
                      label: 'Inactive ($inactiveCount)',
                      selected: _filter == _TokenFilter.inactive,
                      onTap: () =>
                          setState(() => _filter = _TokenFilter.inactive),
                    ),
                    if (inactiveCount > 0)
                      TextButton(
                        onPressed: mcpState.submitting
                            ? null
                            : () => _confirmCleanup(inactiveCount),
                        style: AppButtonStyles.compact(context),
                        child: AppButtonLabel(
                          icon: Icons.cleaning_services_outlined,
                          label: 'Clear inactive',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                if (mcpState.loading && !mcpState.loaded)
                  const AppLoadingState(message: 'Loading MCP tokens...')
                else if (filteredTokens.isEmpty)
                  EmptyState(
                    icon: Icons.vpn_key_outlined,
                    title: mcpState.tokens.isEmpty
                        ? 'No MCP tokens yet'
                        : 'No matching tokens',
                    body: mcpState.tokens.isEmpty
                        ? 'Generate a scoped token with an expiry window to let an AI assistant query your accounts, balances, plans, and loans.'
                        : 'Switch the filter above to inspect active or expired tokens.',
                    actionLabel: mcpState.tokens.isEmpty
                        ? 'Generate token'
                        : null,
                    actionIcon: Icons.add_rounded,
                    onAction: mcpState.tokens.isEmpty
                        ? _openCreateTokenSheet
                        : null,
                  )
                else
                  for (var i = 0; i < filteredTokens.length; i++) ...[
                    _TokenCardTile(
                      token: filteredTokens[i],
                      now: now,
                      busy: mcpState.submitting,
                      onRevoke: () => _confirmRevoke(filteredTokens[i]),
                      onDelete: () => _confirmDelete(filteredTokens[i]),
                    ),
                    if (i < filteredTokens.length - 1)
                      const SizedBox(height: AppSpacing.sm),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RevealedTokenCard extends StatelessWidget {
  const _RevealedTokenCard({
    required this.created,
    required this.serverUrl,
    required this.revealSecret,
    required this.copiedBadge,
    required this.onToggleSecret,
    required this.onCopyToken,
    required this.onCopyConfig,
    required this.onDismiss,
  });

  final CreatedMcpToken created;
  final String serverUrl;
  final bool revealSecret;
  final String? copiedBadge;
  final VoidCallback onToggleSecret;
  final VoidCallback onCopyToken;
  final VoidCallback onCopyConfig;
  final VoidCallback onDismiss;

  String _masked(String raw) {
    if (raw.length <= 18) return raw;
    return '${raw.substring(0, 14)}••••••••••••${raw.substring(raw.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SectionCard(
      title: 'Token ready · Copy once',
      subtitle: '${created.record.name} · ${created.record.scope.label}',
      actionLabel: 'Dismiss',
      onAction: onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Save this bearer token now. For security, only its SHA-256 hash is kept on the server and it cannot be shown again after you dismiss this card.',
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: scheme.positive.withValues(alpha: 0.45),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      revealSecret
                          ? created.rawToken
                          : _masked(created.rawToken),
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: AppFonts.mono,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onToggleSecret,
                    tooltip: revealSecret ? 'Hide token' : 'Reveal token',
                    icon: Icon(
                      revealSecret
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppButtonRow(
            children: [
              FilledButton(
                onPressed: onCopyToken,
                style: AppButtonStyles.compact(context),
                child: AppButtonLabel(
                  icon: copiedBadge == 'revealed_token'
                      ? Icons.check_rounded
                      : Icons.key_rounded,
                  label: copiedBadge == 'revealed_token'
                      ? 'Copied token'
                      : 'Copy token',
                ),
              ),
              FilledButton.tonal(
                onPressed: serverUrl.isEmpty ? null : onCopyConfig,
                style: AppButtonStyles.compact(context),
                child: AppButtonLabel(
                  icon: copiedBadge == 'revealed_config'
                      ? Icons.check_rounded
                      : Icons.data_object_rounded,
                  label: copiedBadge == 'revealed_config'
                      ? 'Copied JSON'
                      : 'Copy MCP JSON',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TokenCardTile extends StatelessWidget {
  const _TokenCardTile({
    required this.token,
    required this.now,
    required this.busy,
    required this.onRevoke,
    required this.onDelete,
  });

  final McpTokenRecord token;
  final DateTime now;
  final bool busy;
  final VoidCallback onRevoke;
  final VoidCallback onDelete;

  String _expiryLabel() {
    final expiresAt = token.expiresAt;
    final live = token.liveStatus(now);
    if (live == McpTokenStatus.revoked && token.revokedAt != null) {
      return 'Revoked ${DateFormat.yMMMd().format(token.revokedAt!)}';
    }
    if (expiresAt == null) return 'No expiry';
    final diff = expiresAt.difference(now);
    if (live == McpTokenStatus.expired || diff.isNegative) {
      return 'Expired ${DateFormat.yMMMd().add_jm().format(expiresAt)}';
    }
    if (diff.inMinutes < 60) {
      final mins = diff.inMinutes < 1 ? 1 : diff.inMinutes;
      return 'Expires in ${mins}m';
    }
    if (diff.inHours < 24) {
      return 'Expires in ${diff.inHours}h';
    }
    if (diff.inDays <= 14) {
      return 'Expires in ${diff.inDays}d';
    }
    return 'Expires ${DateFormat.yMMMd().format(expiresAt)}';
  }

  String _usageLabel() {
    if (token.usageCount == 0 || token.lastUsedAt == null) {
      return 'Never used';
    }
    return 'Used ${token.usageCount}× · Last ${DateFormat.MMMd().add_jm().format(token.lastUsedAt!)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final live = token.liveStatus(now);
    final expiringSoon = token.isExpiringSoon(now);

    final statusColor = switch (live) {
      McpTokenStatus.active => expiringSoon ? scheme.tertiary : scheme.positive,
      McpTokenStatus.expired => scheme.error,
      McpTokenStatus.revoked => scheme.onSurfaceVariant,
    };
    final statusLabel = switch (live) {
      McpTokenStatus.active => expiringSoon ? 'Expiring soon' : 'Active',
      McpTokenStatus.expired => 'Expired',
      McpTokenStatus.revoked => 'Revoked',
    };
    final scopeColor = token.scope == McpTokenScope.write
        ? scheme.tertiary
        : scheme.primary;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              token.name,
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: AppSpacing.xxxs),
            Text(
              token.tokenPrefix,
              style: textTheme.bodySmall?.copyWith(
                fontFamily: AppFonts.mono,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xxs,
              runSpacing: AppSpacing.xxs,
              children: [
                _TagChip(label: token.scope.label, color: scopeColor),
                _TagChip(label: statusLabel, color: statusColor),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${_expiryLabel()} · ${_usageLabel()}',
              style: textTheme.bodySmall?.copyWith(
                color: live == McpTokenStatus.expired
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AppButtonRow(
              children: [
                if (live == McpTokenStatus.active)
                  OutlinedButton(
                    onPressed: busy ? null : onRevoke,
                    style: AppButtonStyles.compact(context),
                    child: AppButtonLabel(
                      icon: Icons.block_rounded,
                      label: 'Revoke',
                    ),
                  ),
                TextButton(
                  onPressed: busy ? null : onDelete,
                  style: AppButtonStyles.destructiveText(context),
                  child: AppButtonLabel(
                    icon: Icons.delete_outline_rounded,
                    label: 'Delete',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxxs,
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected
        ? scheme.primary.withValues(alpha: 0.16)
        : scheme.surfaceContainerLow;
    final fg = selected ? scheme.primary : scheme.onSurfaceVariant;
    final border = selected
        ? scheme.primary.withValues(alpha: 0.5)
        : scheme.outlineVariant.withValues(alpha: 0.45);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(color: border),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xxs + 2,
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CreateMcpTokenSheet extends ConsumerStatefulWidget {
  const _CreateMcpTokenSheet();

  @override
  ConsumerState<_CreateMcpTokenSheet> createState() =>
      _CreateMcpTokenSheetState();
}

class _CreateMcpTokenSheetState extends ConsumerState<_CreateMcpTokenSheet> {
  final _nameController = TextEditingController();
  McpTokenScope _scope = McpTokenScope.read;
  McpExpiryPreset _expiryPreset = McpExpiryPreset.thirtyDays;
  DateTime _customExpiry = DateTime.now().add(const Duration(days: 7));
  String? _validationError;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickCustomDateTime() async {
    final now = DateTime.now();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _customExpiry.isAfter(now)
          ? _customExpiry
          : now.add(const Duration(days: 1)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_customExpiry),
    );
    if (!mounted) return;
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime?.hour ?? 23,
      pickedTime?.minute ?? 59,
    );
    setState(() {
      _customExpiry = combined;
      _validationError = null;
    });
  }

  Future<void> _submit() async {
    final name = _nameController.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty || name.length > 60) {
      setState(() => _validationError = 'Enter a token name (1 to 60 chars).');
      return;
    }

    int? expiresInMinutes;
    int? expiresInDays;
    DateTime? expiresAt;
    switch (_expiryPreset) {
      case McpExpiryPreset.oneHour:
        expiresInMinutes = 60;
      case McpExpiryPreset.oneDay:
        expiresInDays = 1;
      case McpExpiryPreset.sevenDays:
        expiresInDays = 7;
      case McpExpiryPreset.thirtyDays:
        expiresInDays = 30;
      case McpExpiryPreset.ninetyDays:
        expiresInDays = 90;
      case McpExpiryPreset.oneYear:
        expiresInDays = 365;
      case McpExpiryPreset.never:
        break;
      case McpExpiryPreset.custom:
        final now = DateTime.now();
        if (!_customExpiry.isAfter(now.add(const Duration(minutes: 1)))) {
          setState(
            () => _validationError =
                'Custom expiry must be at least 1 minute in the future.',
          );
          return;
        }
        if (_customExpiry.isAfter(now.add(const Duration(days: 365)))) {
          setState(
            () => _validationError =
                'Custom expiry cannot exceed 365 days from today.',
          );
          return;
        }
        expiresAt = _customExpiry;
    }

    setState(() => _validationError = null);
    final created = await ref
        .read(mcpTokensControllerProvider.notifier)
        .createToken(
          name: name,
          scope: _scope,
          expiresInMinutes: expiresInMinutes,
          expiresInDays: expiresInDays,
          expiresAt: expiresAt,
        );
    if (!mounted) return;
    if (created != null) {
      Navigator.of(context).pop(created);
    } else {
      setState(
        () => _validationError =
            ref.read(mcpTokensControllerProvider).error ??
            'Failed to create token.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final busy = ref.watch(mcpTokensControllerProvider).submitting;

    return AppSheetSurface(
      glass: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
          AppSpacing.md + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Generate MCP token',
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                'Create a dedicated token per assistant so you can control permissions and revoke access individually.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              AppGlassTextField(
                controller: _nameController,
                maxLength: 60,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Client or label',
                  hintText: 'e.g. Claude Desktop, Cursor',
                ),
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  }
                },
              ),
              const SizedBox(height: AppSpacing.sm),

              Text(
                'Access scope',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final option in McpTokenScope.values) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: _scope == option
                        ? scheme.primary.withValues(alpha: 0.12)
                        : scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(
                      color: _scope == option
                          ? scheme.primary.withValues(alpha: 0.55)
                          : scheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    onTap: () => setState(() => _scope = option),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            _scope == option
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 20,
                            color: _scope == option
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  option.label,
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xxxs),
                                Text(
                                  option.description,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (option != McpTokenScope.values.last)
                  const SizedBox(height: AppSpacing.xs),
              ],
              const SizedBox(height: AppSpacing.md),

              Text(
                'Expiration',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final preset in McpExpiryPreset.values)
                    _FilterPill(
                      label: preset.label,
                      selected: _expiryPreset == preset,
                      onTap: () => setState(() {
                        _expiryPreset = preset;
                        _validationError = null;
                      }),
                    ),
                ],
              ),
              if (_expiryPreset == McpExpiryPreset.never) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'This token will remain active until you manually revoke or delete it.',
                  style: textTheme.bodySmall?.copyWith(color: scheme.tertiary),
                ),
              ],
              if (_expiryPreset == McpExpiryPreset.custom) ...[
                const SizedBox(height: AppSpacing.xs),
                OutlinedButton(
                  onPressed: _pickCustomDateTime,
                  style: AppButtonStyles.compact(context),
                  child: AppButtonLabel(
                    icon: Icons.event_outlined,
                    label:
                        'Expires ${DateFormat.yMMMd().add_jm().format(_customExpiry)}',
                  ),
                ),
              ],

              if (_validationError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _validationError!,
                  style: textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ],

              const SizedBox(height: AppSpacing.md),
              FilledButton(
                onPressed: busy ? null : _submit,
                style: AppButtonStyles.cta,
                child: AppButtonLabel(
                  icon: busy ? null : Icons.vpn_key_rounded,
                  label: busy ? 'Generating...' : 'Generate token',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _McpSetupGuideSheet extends StatefulWidget {
  const _McpSetupGuideSheet({
    required this.serverUrl,
    required this.configJson,
    required this.hasLiveToken,
  });

  final String serverUrl;
  final String configJson;
  final bool hasLiveToken;

  @override
  State<_McpSetupGuideSheet> createState() => _McpSetupGuideSheetState();
}

class _McpSetupGuideSheetState extends State<_McpSetupGuideSheet> {
  bool _copied = false;

  Future<void> _copySnippet() async {
    await Clipboard.setData(ClipboardData(text: widget.configJson));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppSheetSurface(
      glass: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Connect an AI assistant',
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                'Use Streamable HTTP MCP (JSON-RPC 2.0) or the companion REST API with Authorization: Bearer <token>.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                widget.hasLiveToken
                    ? 'MCP Client Config (includes newly generated token)'
                    : 'MCP Client Config Template',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: SelectableText(
                    widget.configJson,
                    style: textTheme.bodySmall?.copyWith(
                      fontFamily: AppFonts.mono,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              FilledButton.tonal(
                onPressed: _copySnippet,
                style: AppButtonStyles.compact(context),
                child: AppButtonLabel(
                  icon: _copied
                      ? Icons.check_rounded
                      : Icons.content_copy_rounded,
                  label: _copied ? 'Copied JSON snippet' : 'Copy JSON snippet',
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Available capabilities',
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Read tools: get_wallet_summary, list_accounts, get_account_balance, list_transactions, list_planned_payments, list_loans, list_categories, list_exchange_rates.\n\nWrite tools (Read & write tokens only): create_transaction, update_transaction, delete_transaction, create_planned_payment, record_loan_repayment, create_account, update_account.\n\nREST endpoints: GET ${widget.serverUrl}/v1/summary, /v1/accounts, /v1/transactions, /v1/plans, /v1/loans, /v1/categories.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
