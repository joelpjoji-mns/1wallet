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
            const SizedBox(height: AppSpacing.md),
          ],
          AppGroupedSection(
            header: rules.isEmpty ? 'Start from a template' : 'Add another',
            children: [
              for (var i = 0; i < WorkflowTemplate.values.length; i++) ...[
                if (i > 0) const GlassDivider(),
                _TemplateTile(template: WorkflowTemplate.values[i]),
              ],
            ],
          ),
        ],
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
              ],
            ),
          ),
        ],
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
