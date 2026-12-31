import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../common/route_scaffold.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';

class CardsScreen extends ConsumerWidget {
  const CardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(
      ledgerProvider.select((state) => state.accounts),
    );
    final cards = accounts
        .where(
          (account) =>
              !account.isArchived &&
              (account.type == 'credit_card' || account.type == 'card'),
        )
        .toList();
    return _AccountCollectionScreen(
      title: 'Cards',
      subtitle: 'Custom card definitions, color, icon and outstanding balance.',
      accounts: cards,
      emptyTitle: 'No cards yet',
      newAccountType: 'credit_card',
    );
  }
}

class _AccountCollectionScreen extends ConsumerWidget {
  const _AccountCollectionScreen({
    required this.title,
    required this.subtitle,
    required this.accounts,
    required this.emptyTitle,
    required this.newAccountType,
  });

  final String title;
  final String subtitle;
  final List<Account> accounts;
  final String emptyTitle;
  final String newAccountType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    return RouteScaffold(
      title: title,
      actions: [
        HeaderIconButton(
          icon: Icons.add_rounded,
          semanticLabel: 'Add card',
          onPressed: () => context.push('/account/new?type=$newAccountType'),
        ),
      ],
      child: Column(
        children: [
          SectionCard(
            title: title,
            subtitle: subtitle,
            child: MetricTile(
              label: 'Count',
              value: '${accounts.length}',
              icon: Icons.credit_card_outlined,
              compact: true,
            ),
          ),
          const Gap(AppSpacing.lg),
          if (accounts.isEmpty)
            EmptyState(
              icon: Icons.credit_card_off_outlined,
              title: emptyTitle,
              body: 'Add one from Accounts to enable this screen.',
            )
          else
            for (final account in accounts) ...[
              _CardAccountTile(state: state, account: account),
              const SizedBox(height: AppSpacing.sm),
            ],
        ],
      ),
    );
  }
}

class _CardAccountTile extends ConsumerWidget {
  const _CardAccountTile({required this.state, required this.account});

  final LedgerState state;
  final Account account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final dueStatus = creditCardDueStatus(state, account);
    final rawBalance = accountBalance(state, account);
    final displayBalance = convertMoneyForDisplay(state, rawBalance);
    final panel = AppSurfaces.panel(context);
    final accent = account.color ?? scheme.primary;
    final iconBackground = accent.withAlphaFactor(0.18);
    final effectiveBackground = Color.alphaBlend(iconBackground, panel.color!);
    final foregroundLuminance = Color.alphaBlend(
      accent,
      effectiveBackground,
    ).computeLuminance();
    final backgroundLuminance = effectiveBackground.computeLuminance();
    final contrast = foregroundLuminance > backgroundLuminance
        ? (foregroundLuminance + 0.05) / (backgroundLuminance + 0.05)
        : (backgroundLuminance + 0.05) / (foregroundLuminance + 0.05);
    final iconColor = contrast >= 3 ? accent : scheme.onSurface;

    Color badgeColor = scheme.surfaceContainerHighest;
    Color badgeTextColor = scheme.onSurfaceVariant;
    String badgeLabel = '';
    IconData badgeIcon = Icons.event_outlined;

    if (dueStatus != null) {
      if (dueStatus.isPaid) {
        badgeColor = scheme.positive.withValues(alpha: 0.2);
        badgeTextColor = scheme.positive;
        badgeLabel = 'Bill paid';
        badgeIcon = Icons.check_circle_outline_rounded;
      } else if (dueStatus.isOverdue) {
        badgeColor = scheme.error.withValues(alpha: 0.2);
        badgeTextColor = scheme.error;
        badgeLabel = dueStatus.daysUntilDue == -1
            ? 'Overdue yesterday'
            : 'Overdue (${-dueStatus.daysUntilDue}d ago)';
        badgeIcon = Icons.warning_amber_rounded;
      } else if (dueStatus.isDueSoon) {
        badgeColor = scheme.error.withValues(alpha: 0.2);
        badgeTextColor = scheme.error;
        badgeLabel = dueStatus.daysUntilDue == 0
            ? 'Due today'
            : (dueStatus.daysUntilDue == 1
                  ? 'Due tomorrow'
                  : 'Due in ${dueStatus.daysUntilDue} days');
        badgeIcon = Icons.alarm_rounded;
      } else if (dueStatus.isStatementGenerated) {
        badgeColor = scheme.primary.withValues(alpha: 0.18);
        badgeTextColor = scheme.primary;
        badgeLabel = 'Bill ready · Due in ${dueStatus.daysUntilDue}d';
        badgeIcon = Icons.receipt_long_rounded;
      } else {
        badgeColor = scheme.surfaceContainerHighest;
        badgeTextColor = scheme.onSurfaceVariant;
        badgeLabel = 'Due ${DateFormat('d MMM').format(dueStatus.dueDate)}';
        badgeIcon = Icons.event_outlined;
      }
    }

    final lastStmtAmountMinorStr =
        account.encryptedDetails?['lastStatementAmountMinor'];
    final lastStmtAmountMinor = lastStmtAmountMinorStr != null
        ? int.tryParse(lastStmtAmountMinorStr)
        : null;
    final lastStmtCurrency =
        account.encryptedDetails?['lastStatementCurrency'] ?? account.currency;

    final subtitleParts = [
      account.institution,
      if (account.displayLast4 != null) '•••• ${account.displayLast4}',
      account.currency,
      if (dueStatus?.statementDate != null)
        'Bill: ${DateFormat('d MMM').format(dueStatus!.statementDate!)}',
      if (lastStmtAmountMinor != null && dueStatus != null && !dueStatus.isPaid)
        'Due: ${maskMoneyIfPrivate(state, formatMoney(Money(amountMinor: lastStmtAmountMinor, currency: lastStmtCurrency), state.preferences.locale))}',
    ].whereType<String>().join(' · ');

    final billNeedsAttention =
        dueStatus != null && (dueStatus.isDueSoon || dueStatus.isOverdue);
    // At large text the balance moves under the name so the name isn't
    // squeezed down to a single ellipsised letter.
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    final balance = PrivacyText(
      formatMoney(displayBalance, state.preferences.locale),
      style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
    );

    return DecoratedBox(
      decoration: billNeedsAttention
          ? panel.copyWith(
              border: Border.all(
                color: scheme.error.withAlphaFactor(0.5),
                width: 1.5,
              ),
            )
          : panel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: () => context.push('/account/${account.id}'),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.xs),
                      decoration: BoxDecoration(
                        color: iconBackground,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        accountIcon(account),
                        size: 20,
                        color: iconColor,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            account.name,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (subtitleParts.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.xxxs),
                            MaskedAmountText(
                              subtitleParts,
                              style: textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          if (largeText) ...[
                            const SizedBox(height: AppSpacing.xxxs),
                            balance,
                          ],
                        ],
                      ),
                    ),
                    if (!largeText) ...[
                      const SizedBox(width: AppSpacing.xs),
                      balance,
                    ],
                  ],
                ),
                if (dueStatus != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs,
                              vertical: AppSpacing.xxs,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor,
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  badgeIcon,
                                  size: 14,
                                  color: badgeTextColor,
                                ),
                                const SizedBox(width: AppSpacing.xxs),
                                Flexible(
                                  child: Text(
                                    badgeLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: badgeTextColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      if (!dueStatus.isPaid)
                        TextButton.icon(
                          onPressed: () {
                            ref
                                .read(ledgerProvider.notifier)
                                .markCardBillPaid(
                                  account.id,
                                  dueStatus.cycleKey,
                                );
                          },
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('Confirm Paid', softWrap: false),
                          style: AppButtonStyles.compact(context),
                        )
                      else
                        TextButton(
                          onPressed: () {
                            ref
                                .read(ledgerProvider.notifier)
                                .markCardBillPaid(account.id, null);
                          },
                          style: AppButtonStyles.compact(context).merge(
                            TextButton.styleFrom(
                              foregroundColor: scheme.onSurfaceVariant,
                            ),
                          ),
                          child: const Text('Unmark Paid', softWrap: false),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
