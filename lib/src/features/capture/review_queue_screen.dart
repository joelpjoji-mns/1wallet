import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../ledger/ledger_selectors.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../capture/message_parser.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import '../../widgets/privacy_text.dart';
import '../notifications/notification_engine.dart';
import '../onboarding/contextual_discovery_hint.dart';
import '../onboarding/feature_discovery_guide.dart';
import 'capture_queue.dart';
import 'device_capture_rescan.dart';

class TransferCandidatePair {
  const TransferCandidatePair({
    required this.debitCandidate,
    required this.creditCandidate,
  });

  final CaptureCandidate debitCandidate;
  final CaptureCandidate creditCandidate;

  DateTime get createdAt =>
      debitCandidate.createdAt.isAfter(creditCandidate.createdAt)
      ? debitCandidate.createdAt
      : creditCandidate.createdAt;
}

class ReviewQueueScreen extends ConsumerStatefulWidget {
  const ReviewQueueScreen({super.key});

  @override
  ConsumerState<ReviewQueueScreen> createState() => _ReviewQueueScreenState();
}

class _ReviewQueueScreenState extends ConsumerState<ReviewQueueScreen>
    with WidgetsBindingObserver {
  bool _legacyPromptShown = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshSpooled();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // OneWalletApp already drains the spools once per resume; only the
      // legacy-capture prompt needs re-checking here.
      _refreshSpooled(drainSpools: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _pullToRefresh() async {
    await _refreshSpooled();
    if (!mounted) return;
    await rescanRecentDeviceCaptures(
      ref.read(ledgerProvider.notifier),
      ref.read(ledgerProvider).preferences,
    );
  }

  Future<void> _refreshSpooled({bool drainSpools = true}) async {
    if (!mounted) return;
    try {
      var assignedLegacy = false;
      if (!_legacyPromptShown && await CaptureQueue.client.unassigned() > 0) {
        if (!mounted) return;
        _legacyPromptShown = true;
        final owner = ref.read(ledgerProvider).userId;
        final confirmed = await showAppConfirmDialog(
          context,
          title: 'Assign legacy captures?',
          message:
              'Older queued messages have no recorded wallet owner. '
              'Import them into the currently signed-in wallet only if they belong to it.',
          cancelLabel: 'Keep unassigned',
          confirmLabel: 'Assign to this wallet',
        );
        if (!mounted) return;
        if (confirmed && ref.read(ledgerProvider).userId == owner) {
          await ref.read(ledgerProvider.notifier).assignLegacyCaptures();
          assignedLegacy = true;
        }
      }
      if (!mounted || !(drainSpools || assignedLegacy)) return;
      await ref.read(ledgerProvider.notifier).processSpooledSms();
      if (!mounted) return;
      await ref.read(ledgerProvider.notifier).processSpooledNotifications();
    } catch (error, stack) {
      debugPrint('Queued capture processing failed: $error');
      debugPrintStack(stackTrace: stack);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final candidates = state.captureCandidates
        .where((candidate) => candidate.status == 'pending')
        .toList();

    final allNotifications = buildNotificationInbox(state);
    final unreadCount = allNotifications
        .where((notification) => !notification.read)
        .length;

    final items = _groupReviewItems(
      pendingCandidates: candidates,
      notifications: allNotifications,
    );

    return GlassIsolationScope(
      defaultQuality: GlassQuality.standard,
      child: RouteScaffold(
        discoveryFeature: 'review-inbox',
        title: 'Review & Inbox',
        // The route sits under a drawer-enabled DrawerConfig but has always
        // offered a back action; keep that navigation.
        hasDrawer: false,
        actions: [
          if (unreadCount > 0)
            HeaderIconButton(
              icon: Icons.mark_email_read_outlined,
              semanticLabel: 'Mark all read',
              tooltip: 'Mark all read',
              onPressed: () => _markAllRead(ref, allNotifications),
            ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
            HeaderIconButton(
              icon: Icons.sms_outlined,
              semanticLabel: 'SMS auto-capture',
              tooltip: 'SMS auto-capture',
              onPressed: () => context.push('/import-sms'),
            ),
            DiscoveryGuideAnchor(
              id: 'capture-settings',
              child: HeaderIconButton(
                icon: Icons.notifications_active_outlined,
                semanticLabel: 'Notification capture',
                tooltip: 'Notification capture',
                onPressed: () => context.push('/notification-capture'),
              ),
            ),
            HeaderIconButton(
              icon: Icons.bug_report_outlined,
              semanticLabel: 'Capture diagnostics',
              tooltip: 'Capture diagnostics',
              onPressed: () => context.push('/auto-capture/debug'),
            ),
          ],
        ],
        scrollView: RefreshIndicator(
          onRefresh: _pullToRefresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                sliver: SliverToBoxAdapter(
                  child: ContextualDiscoveryHint(
                    feature: 'review-inbox',
                    title: 'Review your alerts',
                    message: 'Review suggested records and alerts here. SMS and notification capture need permissions and can be configured from the toolbar.',
                  ),
                ),
              ),
              const SliverToBoxAdapter(
                child: DiscoveryGuideAnchor(
                  id: 'inbox',
                  child: SizedBox(height: AppSpacing.xxs),
                ),
              ),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                        vertical: AppSpacing.xl,
                      ),
                      child: _buildEmptyState(context),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.xxl,
                  ),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: AppSpacing.md),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      if (item is TransferCandidatePair) {
                        return _buildTransferPairCard(
                          context,
                          ref,
                          state,
                          item,
                        );
                      } else if (item is CaptureCandidate) {
                        return _buildCandidateCard(context, ref, state, item);
                      } else if (item is AppNotification) {
                        return _buildNotificationCard(
                          context,
                          ref,
                          state,
                          item,
                        );
                      }
                      return const SizedBox();
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Empty state wrapped in a centred glass panel for visual polish (opaque
  /// on AMOLED).
  Widget _buildEmptyState(BuildContext context) {
    return const AppPanel(
      glass: true,
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.xxl,
        vertical: AppSpacing.xxl,
      ),
      child: EmptyState(
        icon: Icons.done_all_rounded,
        title: 'All caught up',
        body: 'New transactions and alerts will appear here.',
      ),
    );
  }

  Widget _buildCandidateCard(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    CaptureCandidate candidate,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isTransfer =
        candidate.transactionType == 'transfer' &&
        candidate.suggestedCounterAccountId != null;
    final isIncome = candidate.transactionType == 'income';
    final matchedPlan = isTransfer ? null : _findMatchingPlan(state, candidate);

    // Glass is reserved for navigation/control chrome (per the
    // liquid_glass_widgets guidance); scrolling list rows stay opaque.
    return AppPanel(
      onTap: () => context.push('/capture/${candidate.id}'),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header: icon + merchant/date + amount ──────────────────
          _ReviewCardHeader(
            leading: IconBubble(
              icon: isTransfer
                  ? Icons.swap_horiz_rounded
                  : (candidate.source == 'sms'
                        ? Icons.sms_rounded
                        : Icons.receipt_long_rounded),
              color: isTransfer
                  ? scheme.primary
                  : (isIncome ? scheme.positive : scheme.primary),
              compact: true,
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isTransfer
                      ? 'Transfer detected'
                      : _candidateDisplayName(
                          state,
                          candidate,
                          matchedPlan: matchedPlan,
                        ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxxs),
                Text(
                  DateFormat.MMMd(state.preferences.locale.replaceAll('_', '-'))
                      .add_jm()
                      .format(candidate.createdAt.toLocal()),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            trailing: candidate.parsedAmount == null
                ? null
                : PrivacyText(
                    (isIncome ? '+' : '') +
                        formatMoney(
                          candidate.parsedAmount!,
                          state.preferences.locale,
                        ),
                    maxLines: 1,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: isIncome ? scheme.positive : scheme.onSurface,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
          ),

          if (candidate.possibleDuplicateOfId != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _ReviewQueueChip(
                label: candidate.possibleDuplicateOfType == 'transaction'
                    ? 'Possible duplicate of a saved transaction'
                    : 'Possible duplicate of another capture',
                icon: const Icon(Icons.content_copy_rounded),
                iconColor: scheme.error,
              ),
            ),
          ],

          // ── Suggestion chips ────────────────────────────────────────
          if (isTransfer) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _ReviewQueueChip(
                  label:
                      'From: ${state.accounts.where((a) => a.id == candidate.suggestedAccountId).firstOrNull?.name ?? 'Account'}',
                  icon: const Icon(Icons.call_made_rounded),
                  iconColor: scheme.error,
                ),
                _ReviewQueueChip(
                  label:
                      'To: ${state.accounts.where((a) => a.id == candidate.suggestedCounterAccountId).firstOrNull?.name ?? 'Account'}',
                  icon: const Icon(Icons.call_received_rounded),
                  iconColor: scheme.positive,
                ),
              ],
            ),
          ] else if (candidate.suggestedAccountId != null ||
              matchedPlan != null ||
              candidate.suggestedCategoryId != null) ...[
            const SizedBox(height: AppSpacing.sm),
            LayoutBuilder(
              builder: (context, constraints) {
                final accountName =
                    state.accounts
                        .where((a) => a.id == candidate.suggestedAccountId)
                        .firstOrNull
                        ?.name ??
                    'Account';
                final accountChip = candidate.suggestedAccountId == null
                    ? null
                    : _ReviewQueueChip(
                        label: accountName,
                        icon: const Icon(Icons.account_balance_wallet_rounded),
                        iconColor: scheme.primary,
                        semanticLabel: 'Account: $accountName',
                      );
                final categoryChip = candidate.suggestedCategoryId == null
                    ? null
                    : _ReviewQueueChip(
                        label: _categoryChipText(state, candidate),
                        icon: const Icon(Icons.category_rounded),
                        iconColor: scheme.secondary,
                        semanticLabel:
                            'Category: ${_categoryChipText(state, candidate)}',
                      );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (accountChip != null || categoryChip != null)
                      Row(
                        key: const ValueKey('capture-candidate-chip-row'),
                        children: [
                          if (accountChip != null)
                            // Keep room for the category chip on the same line.
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: categoryChip == null
                                    ? constraints.maxWidth
                                    : constraints.maxWidth * 0.45,
                              ),
                              child: accountChip,
                            ),
                          if (accountChip != null && categoryChip != null)
                            const SizedBox(width: AppSpacing.xs),
                          if (categoryChip != null)
                            Flexible(child: categoryChip),
                        ],
                      ),
                    if (matchedPlan != null) ...[
                      if (accountChip != null || categoryChip != null)
                        const SizedBox(height: AppSpacing.xs),
                      _ReviewQueueChip(
                        label: matchedPlan.name?.isNotEmpty == true
                            ? 'Planned: ${matchedPlan.name}'
                            : 'Planned payment detected',
                        icon: const Icon(Icons.event_repeat_rounded),
                        iconColor: scheme.tertiary,
                        labelStyle: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: scheme.tertiary,
                        ),
                        semanticLabel:
                            'Planned payment detected: ${matchedPlan.name ?? ''}',
                      ),
                    ],
                  ],
                );
              },
            ),
          ],

          // ── Raw text preview ────────────────────────────────────────
          if (candidate.rawText != null && candidate.rawText!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: PrivacyText(
                candidate.rawText!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFamily: AppFonts.mono,
                  height: 1.4,
                ),
              ),
            ),
          ],

          // ── Actions ─────────────────────────────────────────────────
          if (candidate.status == 'pending') ...[
            const SizedBox(height: AppSpacing.sm),
            _ReviewCardActions(
              key: const ValueKey('capture-candidate-actions'),
              actions: [
                _ReviewAction(
                  label: 'Block',
                  icon: Icons.block_rounded,
                  onPressed: () => _showBlockDialog(context, ref, candidate),
                  style: AppButtonStyles.destructiveText(context),
                ),
                if (matchedPlan != null)
                  _ReviewAction(
                    label: 'Pay Plan',
                    icon: Icons.event_repeat_rounded,
                    onPressed: () async {
                      final router = GoRouter.of(context);
                      await router.push(
                        '/add?plannedId=${matchedPlan.id}&captureCandidateId=${candidate.id}',
                      );
                    },
                    style: AppButtonStyles.accentGlass(
                      context,
                      scheme.tertiary,
                    ),
                  ),
                _ReviewAction(
                  label: 'Dismiss',
                  icon: Icons.close_rounded,
                  onPressed: () => _updateCandidateStatus(
                    context,
                    ref,
                    candidate.id,
                    'rejected',
                  ),
                  style: AppButtonStyles.destructiveText(context),
                ),
                _ReviewAction(
                  label: 'Confirm',
                  icon: Icons.check_rounded,
                  onPressed: () => _updateCandidateStatus(
                    context,
                    ref,
                    candidate.id,
                    'approved',
                  ),
                  filled: true,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNotificationCard(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    AppNotification notification,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final account = notification.accountId != null
        ? accountById(state, notification.accountId!)
        : null;

    if (account != null) {
      final accountColor = account.color ?? scheme.primary;
      final dueStatus = creditCardDueStatus(state, account);
      final tone = notification.isOverdue || notification.isDueSoon
          ? scheme.error
          : scheme.primary;

      return Dismissible(
        key: ValueKey(notification.id),
        direction: DismissDirection.endToStart,
        onDismissed: (_) => _dismiss(ref, notification.id),
        background: Container(
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: Icon(Icons.archive_outlined, color: scheme.onErrorContainer),
        ),
        child: AppPanel(
          color: notification.read
              ? null
              : Color.alphaBlend(
                  tone.withValues(alpha: 0.12),
                  scheme.surfaceContainerLow,
                ),
          padding: const EdgeInsets.all(AppSpacing.md),
          onTap: () => _openNotification(context, ref, notification),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accountColor.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      accountIcon(account),
                      size: 18,
                      color: accountColor,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          [
                            if (account.institution?.isNotEmpty == true)
                              account.institution!,
                            if (notification.dueAt != null)
                              'Due ${_shortDate(state, notification.dueAt!)}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (notification.badgeLabel != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    _NotificationBadge(
                      label: notification.badgeLabel!,
                      color: tone,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      notification.body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (notification.amount != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    PrivacyText(
                      formatMoney(
                        convertMoneyForDisplay(state, notification.amount!),
                        state.preferences.locale,
                      ),
                      maxLines: 1,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: notification.isOverdue
                            ? scheme.error
                            : scheme.onSurface,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _ReviewCardActions(
                actions: [
                  _ReviewAction(
                    label: 'Dismiss',
                    icon: Icons.close_rounded,
                    onPressed: () => _dismiss(ref, notification.id),
                  ),
                  _ReviewAction(
                    label: 'Confirm Paid',
                    icon: Icons.check_rounded,
                    filled: true,
                    onPressed: () async {
                      final cycle =
                          notification.cycleKey ?? dueStatus?.cycleKey;
                      await ref
                          .read(ledgerProvider.notifier)
                          .markCardBillPaid(account.id, cycle);
                      await _dismiss(ref, notification.id);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final tone = notification.isOverdue ? scheme.error : scheme.primary;
    final icon = notification.isOverdue
        ? Icons.event_busy_rounded
        : Icons.event_repeat_rounded;
    final metaLabel = notification.dueAt != null
        ? 'Due ${_shortDate(state, notification.dueAt!)}'
        : _relativeDate(notification.createdAt);

    return Dismissible(
      key: ValueKey(notification.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _dismiss(ref, notification.id),
      background: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Icon(
          Icons.archive_outlined,
          color: theme.colorScheme.onErrorContainer,
        ),
      ),
      child: AppPanel(
        color: notification.read
            ? null
            : Color.alphaBlend(
                tone.withValues(alpha: 0.1),
                scheme.surfaceContainerLow,
              ),
        padding: EdgeInsets.zero,
        onTap: () => _openNotification(context, ref, notification),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      IconBubble(
                        icon: icon,
                        color: notification.read
                            ? scheme.onSurfaceVariant
                            : tone,
                        compact: true,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    notification.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontWeight: notification.read
                                              ? FontWeight.w600
                                              : FontWeight.w800,
                                          color: scheme.onSurface,
                                        ),
                                  ),
                                ),
                                if (!notification.read) ...[
                                  const SizedBox(width: AppSpacing.xs),
                                  Icon(
                                    Icons.fiber_manual_record_rounded,
                                    size: 10,
                                    color: tone,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: AppSpacing.xxxs),
                            Wrap(
                              spacing: AppSpacing.sm,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  notification.body,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: notification.isOverdue
                                        ? scheme.error
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.calendar_today_rounded,
                                      size: 12,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: AppSpacing.xxs),
                                    Flexible(
                                      child: Text(
                                        metaLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _ReviewCardActions(
                    actions: [
                      _ReviewAction(
                        label: 'Dismiss',
                        icon: Icons.close_rounded,
                        onPressed: () => _dismiss(ref, notification.id),
                      ),
                      if (notification.actionRoute != null)
                        _ReviewAction(
                          label: 'View',
                          icon: Icons.arrow_forward_rounded,
                          filled: true,
                          onPressed: () =>
                              _openNotification(context, ref, notification),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            // Unread accent spans the full card height without shifting
            // content, so read and unread cards stay aligned.
            if (!notification.read)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Container(width: 4, color: tone),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBlockDialog(
    BuildContext context,
    WidgetRef ref,
    CaptureCandidate candidate,
  ) async {
    final rawText = candidate.rawText ?? '';
    if (rawText.isEmpty) return;

    // Suggest some words by splitting the raw text
    final words = rawText
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 3)
        .take(10)
        .toList();

    final pattern = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (_) =>
          _BlockMessagePatternDialog(rawText: rawText, words: words),
    );
    if (pattern == null || pattern.isEmpty) return;
    final ledger = ref.read(ledgerProvider.notifier);
    final prefs = ref.read(ledgerProvider).preferences;
    final patterns = List<String>.from(prefs.smsBlockPatterns);
    if (!patterns.contains(pattern)) {
      patterns.add(pattern);
      await ledger.updatePreferencesWith(
        (livePreferences) =>
            livePreferences.copyWith(smsBlockPatterns: patterns),
      );
    }
    await ledger.updateCaptureCandidateStatus(candidate.id, 'rejected');
  }

  Future<void> _updateCandidateStatus(
    BuildContext context,
    WidgetRef ref,
    String id,
    String status,
  ) async {
    try {
      if (status == 'approved') {
        final router = GoRouter.of(context);
        await router.push('/add?captureCandidateId=$id');
        return;
      } else {
        await ref
            .read(ledgerProvider.notifier)
            .updateCaptureCandidateStatus(id, status);
      }
    } catch (e) {
      debugPrint('Update capture candidate status failed: ${e.runtimeType}');
      if (context.mounted) {
        await showAppConfirmDialog(
          context,
          title: 'Could not update item',
          message: 'Please try again.',
          confirmLabel: 'OK',
          showCancel: false,
        );
      }
    }
  }

  Future<void> _markRead(WidgetRef ref, String id, {bool read = true}) async {
    final prefs = ref.read(ledgerProvider).preferences;
    final nextRead = Set<String>.from(prefs.readNotificationIds);
    if (read) {
      nextRead.add(id);
    } else {
      nextRead.remove(id);
    }
    await ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) => livePreferences.copyWith(
            readNotificationIds: nextRead.toList()..sort(),
          ),
        );
  }

  Future<void> _dismiss(WidgetRef ref, String id) async {
    final prefs = ref.read(ledgerProvider).preferences;
    final nextDismissed = Set<String>.from(prefs.dismissedNotificationIds)
      ..add(id);
    final nextRead = Set<String>.from(prefs.readNotificationIds)..remove(id);
    await ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) => livePreferences.copyWith(
            dismissedNotificationIds: nextDismissed.toList()..sort(),
            readNotificationIds: nextRead.toList()..sort(),
          ),
        );
  }

  Future<void> _markAllRead(
    WidgetRef ref,
    Iterable<AppNotification> notifications,
  ) async {
    final prefs = ref.read(ledgerProvider).preferences;
    final nextRead = Set<String>.from(prefs.readNotificationIds)
      ..addAll(notifications.map((notification) => notification.id));
    await ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) => livePreferences.copyWith(
            readNotificationIds: nextRead.toList()..sort(),
          ),
        );
  }

  List<dynamic> _groupReviewItems({
    required List<CaptureCandidate> pendingCandidates,
    required List<AppNotification> notifications,
  }) {
    final pairedIds = <String>{};
    final pairs = <TransferCandidatePair>[];

    // 1. Explicitly paired candidates
    for (final c in pendingCandidates) {
      if (c.pairedCandidateId != null && !pairedIds.contains(c.id)) {
        final other = pendingCandidates.firstWhereOrNull(
          (o) => o.id == c.pairedCandidateId && !pairedIds.contains(o.id),
        );
        if (other != null) {
          final debit = c.transactionType == 'expense' ? c : other;
          final credit = c.transactionType == 'expense' ? other : c;
          pairs.add(
            TransferCandidatePair(
              debitCandidate: debit,
              creditCandidate: credit,
            ),
          );
          pairedIds.add(debit.id);
          pairedIds.add(credit.id);
        }
      }
    }

    // 2. Discover potential transfer pairs:
    // Same amountMinor & currency, opposite directions (one expense, one income),
    // different accounts, within 24 hours—paired by closest timestamp.
    for (final c in pendingCandidates) {
      if (pairedIds.contains(c.id) || c.parsedAmount == null) continue;
      if (c.transactionType != 'expense' && c.transactionType != 'income') {
        continue;
      }

      CaptureCandidate? bestOther;
      int? bestDiffMinutes;

      for (final other in pendingCandidates) {
        if (other.id == c.id ||
            pairedIds.contains(other.id) ||
            other.parsedAmount == null) {
          continue;
        }
        if (other.transactionType != 'expense' &&
            other.transactionType != 'income') {
          continue;
        }

        // Opposite flow direction: one debit and one income
        if (c.transactionType == other.transactionType) continue;

        // Same amount and currency
        if (c.parsedAmount!.amountMinor != other.parsedAmount!.amountMinor ||
            c.parsedAmount!.currency.toUpperCase() !=
                other.parsedAmount!.currency.toUpperCase()) {
          continue;
        }

        // Within 24 hours
        final diffMinutes = c.createdAt
            .difference(other.createdAt)
            .inMinutes
            .abs();
        if (diffMinutes > 24 * 60) {
          continue;
        }

        // Require at least one identified account, and different accounts if both known
        if (c.suggestedAccountId == null && other.suggestedAccountId == null) {
          continue;
        }
        if (c.suggestedAccountId != null &&
            other.suggestedAccountId != null &&
            c.suggestedAccountId == other.suggestedAccountId) {
          continue;
        }

        if (bestDiffMinutes == null || diffMinutes < bestDiffMinutes) {
          bestDiffMinutes = diffMinutes;
          bestOther = other;
        }
      }

      if (bestOther != null) {
        final debit = c.transactionType == 'expense' ? c : bestOther;
        final credit = c.transactionType == 'expense' ? bestOther : c;
        pairs.add(
          TransferCandidatePair(debitCandidate: debit, creditCandidate: credit),
        );
        pairedIds.add(debit.id);
        pairedIds.add(credit.id);
      }
    }

    final standalone = pendingCandidates
        .where((c) => !pairedIds.contains(c.id))
        .toList();

    final items = <dynamic>[...pairs, ...standalone, ...notifications];
    items.sort((a, b) {
      final aDate = a is TransferCandidatePair
          ? a.createdAt
          : (a is CaptureCandidate
                ? a.createdAt
                : (a as AppNotification).createdAt);
      final bDate = b is TransferCandidatePair
          ? b.createdAt
          : (b is CaptureCandidate
                ? b.createdAt
                : (b as AppNotification).createdAt);
      return bDate.compareTo(aDate);
    });
    return items;
  }

  TransactionRecord? _findMatchingPlan(
    LedgerState state,
    CaptureCandidate candidate,
  ) {
    if (candidate.parsedAmount == null) return null;
    final candAmt = candidate.parsedAmount!;
    final scheduled = scheduledTransactions(state);

    TransactionRecord? bestMatch;
    int bestScore = -1;

    for (final plan in scheduled) {
      if (plan.status != 'scheduled' && plan.status != 'paused') continue;

      final planAmt = plan.originalAmount ?? plan.amount;
      if (planAmt.amountMinor != candAmt.amountMinor ||
          planAmt.currency.toUpperCase() != candAmt.currency.toUpperCase()) {
        continue;
      }

      if (candidate.transactionType != null &&
          candidate.transactionType != 'transfer') {
        final isCandidateIncome = candidate.transactionType == 'income';
        final isPlanIncome = plan.type == 'income';
        if (isCandidateIncome != isPlanIncome) continue;
      }

      // Check within +/- 3 days (72 hours)
      final diffHours =
          (candidate.createdAt.difference(plan.occurredAt).inHours).abs();
      if (diffHours > 72) continue;

      int score = 10;
      if (candidate.suggestedAccountId != null &&
          candidate.suggestedAccountId == plan.accountId) {
        score += 20;
      }
      final cleanMerchant = resolveCleanMerchant(
        candidate.merchant,
        rawText: candidate.rawText,
      );
      if (plan.name != null && cleanMerchant != null) {
        final pName = plan.name!.trim().toLowerCase();
        final cName = cleanMerchant.toLowerCase();
        if (pName.isNotEmpty &&
            cName.isNotEmpty &&
            (pName.contains(cName) || cName.contains(pName))) {
          score += 15;
        }
      }
      if (diffHours <= 24) {
        score += 5;
      } else if (diffHours <= 48) {
        score += 2;
      }

      if (score > bestScore) {
        bestScore = score;
        bestMatch = plan;
      }
    }

    return bestMatch;
  }

  Widget _buildTransferPairCard(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    TransferCandidatePair pair,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final debit = pair.debitCandidate;
    final credit = pair.creditCandidate;

    final fromAccount = state.accounts.firstWhereOrNull(
      (a) => a.id == debit.suggestedAccountId,
    );
    final toAccount = state.accounts.firstWhereOrNull(
      (a) => a.id == credit.suggestedAccountId,
    );

    final amount = debit.parsedAmount ?? credit.parsedAmount;

    return AppPanel(
      onTap: () => _confirmTransferPair(context, ref, pair),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header: Transfer icon + title + amount ──────────────────
          _ReviewCardHeader(
            leading: IconBubble(
              icon: Icons.swap_horiz_rounded,
              color: scheme.primary,
              compact: true,
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Transfer detected',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxxs),
                Text(
                  DateFormat.MMMd(state.preferences.locale.replaceAll('_', '-'))
                      .add_jm()
                      .format(pair.createdAt.toLocal()),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            trailing: amount == null
                ? null
                : PrivacyText(
                    formatMoney(amount, state.preferences.locale),
                    maxLines: 1,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
          ),

          // ── Accounts route chips: From ➔ To ─────────────────────────
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ReviewQueueChip(
                label: 'From: ${fromAccount?.name ?? 'Account'}',
                icon: const Icon(Icons.call_made_rounded),
                iconColor: scheme.error,
              ),
              _ReviewQueueChip(
                label: 'To: ${toAccount?.name ?? 'Account'}',
                icon: const Icon(Icons.call_received_rounded),
                iconColor: scheme.positive,
              ),
            ],
          ),

          // ── Raw text preview (both debit & credit messages) ─────────
          if ((debit.rawText?.isNotEmpty == true) ||
              (credit.rawText?.isNotEmpty == true)) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (debit.rawText?.isNotEmpty == true)
                    PrivacyText(
                      'Debit: ${debit.rawText!}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFamily: AppFonts.mono,
                        height: 1.3,
                      ),
                    ),
                  if (debit.rawText?.isNotEmpty == true &&
                      credit.rawText?.isNotEmpty == true)
                    const SizedBox(height: AppSpacing.xxs),
                  if (credit.rawText?.isNotEmpty == true)
                    PrivacyText(
                      'Credit: ${credit.rawText!}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFamily: AppFonts.mono,
                        height: 1.3,
                      ),
                    ),
                ],
              ),
            ),
          ],

          // ── Actions ─────────────────────────────────────────────────
          const SizedBox(height: AppSpacing.sm),
          _ReviewCardActions(
            actions: [
              _ReviewAction(
                label: 'Dismiss',
                icon: Icons.close_rounded,
                onPressed: () => _dismissTransferPair(context, ref, pair),
                style: AppButtonStyles.destructiveText(context),
              ),
              _ReviewAction(
                label: 'Confirm',
                icon: Icons.check_rounded,
                onPressed: () => _confirmTransferPair(context, ref, pair),
                filled: true,
                semanticsLabel: 'Confirm transfer',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmTransferPair(
    BuildContext context,
    WidgetRef ref,
    TransferCandidatePair pair,
  ) async {
    try {
      await ref
          .read(ledgerProvider.notifier)
          .linkTransferCandidates(
            debitCandidateId: pair.debitCandidate.id,
            creditCandidateId: pair.creditCandidate.id,
          );
      if (!context.mounted) return;
      final router = GoRouter.of(context);
      await router.push('/add?captureCandidateId=${pair.debitCandidate.id}');
    } catch (e) {
      debugPrint('Link transfer candidates failed: $e');
    }
  }

  Future<void> _dismissTransferPair(
    BuildContext context,
    WidgetRef ref,
    TransferCandidatePair pair,
  ) async {
    try {
      await ref
          .read(ledgerProvider.notifier)
          .updateCaptureCandidateStatus(pair.debitCandidate.id, 'rejected');
      await ref
          .read(ledgerProvider.notifier)
          .updateCaptureCandidateStatus(pair.creditCandidate.id, 'rejected');
    } catch (e) {
      debugPrint('Dismiss transfer candidates failed: $e');
    }
  }

  void _openNotification(
    BuildContext context,
    WidgetRef ref,
    AppNotification notification,
  ) {
    _markRead(ref, notification.id);
    final actionRoute = notification.actionRoute;
    if (actionRoute == null || actionRoute.trim().isEmpty) return;
    context.push(actionRoute);
  }
}

String _relativeDate(DateTime date) {
  final now = DateTime.now();
  final localDate = date.toLocal();
  final diff = now.difference(localDate);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inDays < 1) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'yesterday';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${localDate.year.toString().padLeft(4, '0')}-${localDate.month.toString().padLeft(2, '0')}-${localDate.day.toString().padLeft(2, '0')}';
}

String _shortDate(LedgerState state, DateTime date) {
  return DateFormat.MMMEd(state.preferences.locale.replaceAll('_', '-'))
      .format(date.toLocal());
}

/// Icon, title block and an amount that shrinks to fit instead of being
/// truncated. The amount may use up to 55% of the row.
class _ReviewCardHeader extends StatelessWidget {
  const _ReviewCardHeader({
    required this.leading,
    required this.title,
    this.trailing,
  });

  final Widget leading;
  final Widget title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          leading,
          const SizedBox(width: AppSpacing.md),
          Expanded(child: title),
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.sm),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.55,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: trailing,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReviewAction {
  const _ReviewAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.style,
    this.filled = false,
    this.semanticsLabel,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final ButtonStyle? style;
  final bool filled;
  final String? semanticsLabel;
}

/// Card actions as the standard [AppButtonRow]: equal-width buttons with
/// one-line labels that share a row whenever every label fits.
class _ReviewCardActions extends StatelessWidget {
  const _ReviewCardActions({required this.actions, super.key});

  final List<_ReviewAction> actions;

  @override
  Widget build(BuildContext context) {
    return AppButtonRow(
      children: [for (final action in actions) _button(context, action)],
    );
  }

  Widget _button(BuildContext context, _ReviewAction action) {
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      ),
      textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelLarge),
    ).merge(action.style);
    final child = AppButtonLabel(
      label: action.label,
      icon: action.icon,
      semanticsLabel: action.semanticsLabel,
    );
    return action.filled
        ? FilledButton(onPressed: action.onPressed, style: style, child: child)
        : TextButton(onPressed: action.onPressed, style: style, child: child);
  }
}

class _NotificationBadge extends StatelessWidget {
  const _NotificationBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxxs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

String _candidateDisplayName(
  LedgerState state,
  CaptureCandidate candidate, {
  TransactionRecord? matchedPlan,
}) {
  // 1. Try clean merchant (existing or re-parsed from rawText)
  final cleanMerchant = resolveCleanMerchant(
    candidate.merchant,
    rawText: candidate.rawText,
  );
  if (cleanMerchant != null && cleanMerchant.isNotEmpty) {
    return cleanMerchant;
  }

  // 2. Try matched planned payment name
  if (matchedPlan?.name != null && matchedPlan!.name!.trim().isNotEmpty) {
    return matchedPlan.name!.trim();
  }

  // 3. Try suggested account name
  if (candidate.suggestedAccountId != null) {
    final acc = state.accounts
        .where((a) => a.id == candidate.suggestedAccountId)
        .firstOrNull;
    if (acc != null && acc.name.trim().isNotEmpty) {
      return acc.name.trim();
    }
  }

  // 4. Clean fallback for transaction type
  if (candidate.transactionType?.toLowerCase() == 'income') {
    return 'Income';
  }
  return 'Expense';
}

String _categoryChipText(LedgerState state, CaptureCandidate candidate) {
  final category = categoryById(state, candidate.suggestedCategoryId);
  final name = category?.name ?? 'Category';
  final reason = candidate.suggestedCategoryReason?.trim();
  if (reason == null || reason.isEmpty) return name;
  return '$name · $reason';
}

/// A responsive, non-overflowing chip designed for capture candidate and
/// notification cards across various screen widths and accessibility font scales.
class _ReviewQueueChip extends StatelessWidget {
  const _ReviewQueueChip({
    required this.label,
    required this.icon,
    required this.iconColor,
    this.labelStyle,
    this.semanticLabel,
  });

  final String label;
  final Widget icon;
  final Color iconColor;
  final TextStyle? labelStyle;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: semanticLabel ?? label,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xxs,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.35),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconTheme(
              data: IconThemeData(color: iconColor, size: 13),
              child: icon,
            ),
            const SizedBox(width: AppSpacing.xxs),
            Flexible(
              child: Text(
                label,
                style:
                    labelStyle ??
                    theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlockMessagePatternDialog extends StatefulWidget {
  const _BlockMessagePatternDialog({
    required this.rawText,
    required this.words,
  });

  final String rawText;
  final List<String> words;

  @override
  State<_BlockMessagePatternDialog> createState() =>
      _BlockMessagePatternDialogState();
}

class _BlockMessagePatternDialogState
    extends State<_BlockMessagePatternDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Block Message Pattern'),
      // Keeps the dialog's previous width cap on wide screens.
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Messages matching this regex pattern will be automatically ignored.',
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Original Message:',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xxs),
            Container(
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Text(
                widget.rawText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: AppFonts.mono,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (widget.words.isNotEmpty) ...[
              Text(
                'Tap to add word:',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.xxs),
              Wrap(
                spacing: AppSpacing.xxs,
                runSpacing: AppSpacing.xxs,
                children: widget.words.map((word) {
                  return ActionChip(
                    label: Text(word),
                    labelStyle: Theme.of(context).textTheme.labelMedium,
                    onPressed: () {
                      final escaped = RegExp.escape(word);
                      final text = _controller.text;
                      _controller.text = text.isEmpty
                          ? escaped
                          : '$text.*$escaped';
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            AppGlassTextField(
              controller: _controller,
              decoration: const InputDecoration(
                labelText: 'Regex Pattern',
                border: OutlineInputBorder(),
                hintText: 'e.g. promo.*sale',
              ),
            ),
          ],
        ),
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Block Pattern'),
        ),
      ]),
    );
  }
}
