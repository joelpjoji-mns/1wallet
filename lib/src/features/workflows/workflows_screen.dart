import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../widgets/app_kit.dart';
import '../common/route_scaffold.dart';
import 'workflow_templates.dart';

/// Lists the user's automations and the templates to start new ones from.
class WorkflowsScreen extends ConsumerWidget {
  const WorkflowsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final rules = state.preferences.automationRules;
    return RouteScaffold(
      title: 'Workflows',
      actions: [
        HeaderIconButton(
          key: const ValueKey('workflow-new'),
          icon: Icons.add_rounded,
          tooltip: 'New automation',
          semanticLabel: 'New automation',
          onPressed: () => context.push('/workflows/new'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WorkflowsHero(rules: rules),
          const SizedBox(height: AppSpacing.md),
          if (rules.isNotEmpty) ...[
            AppGroupedSection(
              header: 'Your automations',
              children: [
                for (var i = 0; i < rules.length; i++) ...[
                  if (i > 0) const GlassDivider(),
                  _RuleTile(state: state, rule: rules[i]),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            AppActionGroup(
              children: [
                AppActionButton(
                  key: const ValueKey('workflow-reorder'),
                  label: 'Reorder',
                  icon: Icons.swap_vert_rounded,
                  compact: true,
                  enabled: rules.length > 1,
                  onPressed: rules.length > 1
                      ? () => _showReorderSheet(context)
                      : null,
                ),
                AppActionButton(
                  key: const ValueKey('workflow-run-all'),
                  label: 'Run all now',
                  icon: Icons.play_arrow_rounded,
                  compact: true,
                  onPressed: () => _runAll(context, ref, state),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          for (final group in WorkflowTemplateGroup.values) ...[
            AppGroupedSection(
              header: group == WorkflowTemplateGroup.values.first
                  ? '${rules.isEmpty ? 'Start from a template' : 'Add another'} · ${group.label}'
                  : group.label,
              children: [
                for (final (i, template)
                    in WorkflowTemplate.values
                        .where((template) => template.group == group)
                        .indexed) ...[
                  if (i > 0) const GlassDivider(),
                  _TemplateTile(template: template),
                ],
              ],
            ),
            if (group != WorkflowTemplateGroup.values.last)
              const SizedBox(height: AppSpacing.md),
          ],
        ],
      ),
    );
  }

  Future<void> _runAll(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
  ) async {
    final rules = state.preferences.automationRules
        .where((rule) => rule.enabled && rule.hasAction)
        .toList();
    final pending = rules.isEmpty
        ? 0
        : state.transactions
              .where(
                (record) => !identical(
                  applyAutomationRules(rules, record, state),
                  record,
                ),
              )
              .length;
    if (pending == 0) {
      return;
    }
    final records = pending == 1 ? '1 record' : '$pending records';
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Update $records?',
      message:
          'Every automation that is on runs over your existing records, in '
          'order. You can still edit any record afterwards.',
      confirmLabel: 'Update',
      icon: Icons.play_arrow_rounded,
      confirmKey: const ValueKey('confirm-run-all-workflows'),
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(ledgerProvider.notifier).runAutomationsOnExisting();
  }

  void _showReorderSheet(BuildContext context) {
    showAppSheet<void>(context: context, builder: (_) => const _ReorderSheet());
  }
}

/// Drag automations into the order they run in.
class _ReorderSheet extends ConsumerStatefulWidget {
  const _ReorderSheet();

  @override
  ConsumerState<_ReorderSheet> createState() => _ReorderSheetState();
}

class _ReorderSheetState extends ConsumerState<_ReorderSheet> {
  late final List<AutomationRule> _rules = [
    ...ref.read(ledgerProvider).preferences.automationRules,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppSheetSurface(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xs,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Run order',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                'Automations run top to bottom. Drag to change the order.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Flexible(
                child: ReorderableListView(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  onReorderItem: (oldIndex, newIndex) {
                    setState(() {
                      final rule = _rules.removeAt(oldIndex);
                      _rules.insert(newIndex, rule);
                    });
                    ref.read(ledgerProvider.notifier).reorderAutomationRules([
                      for (final rule in _rules) rule.id,
                    ]);
                  },
                  children: [
                    for (final (index, rule) in _rules.indexed)
                      Padding(
                        key: ValueKey('workflow-order-${rule.id}'),
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xxs,
                        ),
                        child: ReorderableDragStartListener(
                          index: index,
                          child: AppPanel(
                            child: Row(
                              children: [
                                IconBubble(
                                  icon: automationRuleIcon(rule),
                                  compact: true,
                                  color: rule.enabled
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    '${index + 1}. ${rule.name}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                if (rule.stopProcessing) ...[
                                  const SizedBox(width: AppSpacing.xs),
                                  Icon(
                                    Icons.front_hand_outlined,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                    semanticLabel: 'Stops later rules',
                                  ),
                                ],
                                const SizedBox(width: AppSpacing.xs),
                                Icon(
                                  Icons.drag_handle_rounded,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkflowsHero extends StatelessWidget {
  const _WorkflowsHero({required this.rules});

  final List<AutomationRule> rules;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = rules.where((rule) => rule.enabled).length;
    final paused = rules.length - active;
    final headline = rules.isEmpty
        ? 'Put routine edits on autopilot'
        : active == 1
        ? '1 automation running'
        : '$active automations running';
    return AppPanel(
      key: const ValueKey('workflows-hero'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const IconBubble(icon: Icons.auto_awesome_outlined),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  'Rules run on every new record, whether you add it, import '
                  'a statement, scan a receipt or capture an SMS.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (paused > 0) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '$paused paused',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const _WorkflowMiniStep(number: '1', label: 'Match'),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const _WorkflowMiniStep(number: '2', label: 'Change'),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const _WorkflowMiniStep(number: '3', label: 'Automatic'),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  style: AppButtonStyles.compact(context),
                  onPressed: () => context.push('/guides/workflows'),
                  child: AppButtonLabel(
                    icon: Icons.play_circle_outline_rounded,
                    label: 'Watch walkthrough',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkflowMiniStep extends StatelessWidget {
  const _WorkflowMiniStep({required this.number, required this.label});

  final String number;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxxs,
      ),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        '$number. $label',
        style: theme.textTheme.labelSmall?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _RuleTile extends ConsumerWidget {
  const _RuleTile({required this.state, required this.rule});

  final LedgerState state;
  final AutomationRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    return AppGroupedTile(
      key: ValueKey('workflow-rule-${rule.id}'),
      leading: IconBubble(
        icon: automationRuleIcon(rule),
        color: rule.enabled ? scheme.primary : muted,
        compact: true,
      ),
      title: Text(rule.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            describeAutomationCondition(rule, state),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            '→ ${describeAutomationActions(rule, state)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      trailing: GlassSwitch(
        key: ValueKey('workflow-toggle-${rule.id}'),
        value: rule.enabled,
        onChanged: (value) => ref
            .read(ledgerProvider.notifier)
            .setAutomationRuleEnabled(rule.id, value),
        activeColor: scheme.primary,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        semanticLabel: rule.enabled
            ? 'Pause ${rule.name}'
            : 'Turn on ${rule.name}',
      ),
      onTap: () => context.push('/workflows/${rule.id}'),
    );
  }
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({required this.template});

  final WorkflowTemplate template;

  @override
  Widget build(BuildContext context) {
    return AppGroupedTile(
      key: ValueKey('workflow-template-${template.name}'),
      leading: IconBubble(icon: template.icon, compact: true),
      title: Text(template.title),
      subtitle: Text(template.description),
      showChevron: true,
      onTap: () => context.push('/workflows/new?template=${template.name}'),
    );
  }
}
