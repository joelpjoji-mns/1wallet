import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/goal_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../common/minor_units_input.dart';
import '../common/route_scaffold.dart';

String goalDateLabel(DateTime date, String locale) {
  try {
    return DateFormat.yMMMd(locale.replaceAll('_', '-')).format(date);
  } catch (_) {
    return DateFormat.yMMMd().format(date);
  }
}

/// One line describing the pace a goal needs, or null when nothing is due.
String? goalPaceText(LedgerState state, GoalProgress progress) {
  final goal = progress.goal;
  if (goal.isAchieved) {
    return 'Achieved ${goalDateLabel(goal.achievedAt!, state.preferences.locale)}';
  }
  if (progress.isComplete) return 'Target reached — mark it achieved';
  final perMonth = progress.requiredPerMonthMinor;
  final date = goal.targetDate;
  if (perMonth == null || date == null) return null;
  final amount = formatMinorUnits(state, perMonth, goal.currency);
  final label = goalDateLabel(date, state.preferences.locale);
  if (progress.isOverdue) {
    return 'Target date $label has passed · $amount to go';
  }
  return 'Save $amount/month until $label';
}

/// Savings goals with their progress.
class GoalsScreen extends ConsumerWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final items = goalProgressList(state);
    final active = items.where((item) => !item.goal.isAchieved).toList();
    final achieved = items.where((item) => item.goal.isAchieved).toList();
    final theme = Theme.of(context);
    return RouteScaffold(
      title: 'Goals',
      actions: [
        HeaderIconButton(
          key: const ValueKey('goal-new'),
          icon: Icons.add_rounded,
          tooltip: 'New goal',
          semanticLabel: 'New goal',
          onPressed: () => context.push('/goals/new'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (items.isEmpty)
            EmptyState(
              key: const ValueKey('goals-empty'),
              icon: Icons.savings_outlined,
              title: 'No goals yet',
              body:
                  'Save towards something: set a target, link a savings '
                  'account or add money as you put it aside.',
              actionLabel: 'Create goal',
              actionIcon: Icons.add_rounded,
              onAction: () => context.push('/goals/new'),
            )
          else ...[
            if (active.isNotEmpty) ...[
              AppGroupedSection(
                header: 'In progress',
                children: [
                  for (final (index, item) in active.indexed) ...[
                    if (index > 0) const GlassDivider(),
                    _GoalTile(state: state, progress: item),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            if (achieved.isNotEmpty)
              AppGroupedSection(
                header: 'Achieved',
                children: [
                  for (final (index, item) in achieved.indexed) ...[
                    if (index > 0) const GlassDivider(),
                    _GoalTile(state: state, progress: item),
                  ],
                ],
              ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Linked goals follow the account balance. Other goals add up '
              'the money you record against them.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GoalTile extends StatelessWidget {
  const _GoalTile({required this.state, required this.progress});

  final LedgerState state;
  final GoalProgress progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final goal = progress.goal;
    String money(int minor) => formatMinorUnits(state, minor, goal.currency);
    final pace = goalPaceText(state, progress);
    final source = progress.isLinkMissing
        ? 'Linked account was removed'
        : progress.account != null
        ? 'Linked to ${progress.account!.name}'
        : null;
    return AppGroupedTile(
      key: ValueKey('goal-tile-${goal.id}'),
      leading: IconBubble(
        icon: goal.isAchieved
            ? Icons.emoji_events_outlined
            : Icons.savings_outlined,
        color: goal.isAchieved ? MetricTone.positive.resolve(scheme) : null,
        compact: true,
      ),
      title: Text(goal.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppSpacing.xxs),
          GoalProgressBar(progress: progress),
          const SizedBox(height: AppSpacing.xxs),
          MaskedAmountText(
            '${money(progress.savedMinor)} of ${money(goal.targetMinor)} '
            '· ${progress.percent}%',
          ),
          if (!goal.isAchieved && progress.remainingMinor > 0)
            MaskedAmountText('${money(progress.remainingMinor)} to go'),
          if (pace != null)
            MaskedAmountText(
              pace,
              key: ValueKey('goal-pace-${goal.id}'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: progress.isOverdue
                    ? scheme.error
                    : goal.isAchieved || progress.isComplete
                    ? MetricTone.positive.resolve(scheme)
                    : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (source != null) Text(source),
          if (progress.missingRate)
            Text(
              'No exchange rate for the linked account yet',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
        ],
      ),
      showChevron: true,
      onTap: () => context.push('/goals/${goal.id}'),
    );
  }
}

class GoalProgressBar extends StatelessWidget {
  const GoalProgressBar({super.key, required this.progress});

  final GoalProgress progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final done = progress.goal.isAchieved || progress.isComplete;
    return GlassProgressIndicator.linear(
      value: progress.progress,
      color: done ? MetricTone.positive.resolve(scheme) : scheme.primary,
      backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
      semanticLabel: '${progress.percent}% of goal saved',
    );
  }
}
