import 'package:flutter/material.dart';

import '../../data/ledger_models.dart';
import '../../ledger/ledger_selectors.dart';

/// Starting points offered on the Workflows screen. Each one opens the editor
/// with the relevant fields pre-filled.
enum WorkflowTemplate {
  tag(
    'Auto-tag by keywords',
    'Add tags when a name or note contains any of your words.',
    Icons.sell_outlined,
  ),
  category(
    'Auto-categorize',
    'Put matching records in the same category every time.',
    Icons.category_outlined,
  ),
  rename(
    'Clean up payee names',
    'Give messy bank names like “UPI-SWIGGY*1234” one tidy name.',
    Icons.drive_file_rename_outline_rounded,
  ),
  large(
    'Flag large expenses',
    'Tag any expense above an amount so it is easy to review.',
    Icons.priority_high_rounded,
  ),
  tax(
    'Mark tax-deductible',
    'Flag donations, insurance or rent for tax time.',
    Icons.receipt_long_outlined,
  ),
  reimbursable(
    'Track reimbursements',
    'Mark work travel and client costs as reimbursable.',
    Icons.currency_exchange_rounded,
  ),
  hide(
    'Keep out of reports',
    'Exclude matching records, like card bill payments, from reports.',
    Icons.visibility_off_outlined,
  );

  const WorkflowTemplate(this.title, this.description, this.icon);

  final String title;
  final String description;
  final IconData icon;

  static WorkflowTemplate? fromName(String? value) {
    for (final template in values) {
      if (template.name == value) return template;
    }
    return null;
  }

  AutomationRule build(String id) => switch (this) {
    WorkflowTemplate.tag => AutomationRule(id: id, name: 'Auto-tag'),
    WorkflowTemplate.category => AutomationRule(
      id: id,
      name: 'Auto-categorize',
      typeFilter: AutomationTypeFilter.expense,
    ),
    WorkflowTemplate.rename => AutomationRule(
      id: id,
      name: 'Clean up payee',
      matchField: AutomationMatchField.name,
    ),
    WorkflowTemplate.large => AutomationRule(
      id: id,
      name: 'Large expenses',
      typeFilter: AutomationTypeFilter.expense,
      addTags: const ['large'],
    ),
    WorkflowTemplate.tax => AutomationRule(
      id: id,
      name: 'Tax-deductible',
      markTaxDeductible: true,
      addTags: const ['tax'],
    ),
    WorkflowTemplate.reimbursable => AutomationRule(
      id: id,
      name: 'Reimbursable',
      typeFilter: AutomationTypeFilter.expense,
      markReimbursable: true,
    ),
    WorkflowTemplate.hide => AutomationRule(
      id: id,
      name: 'Hide from reports',
      excludeFromReports: true,
    ),
  };
}

/// Icon for a rule, chosen from its most visible action.
IconData automationRuleIcon(AutomationRule rule) {
  if (rule.categoryId != null) return Icons.category_outlined;
  if (rule.renameTo?.trim().isNotEmpty ?? false) {
    return Icons.drive_file_rename_outline_rounded;
  }
  if (rule.markTaxDeductible) return Icons.receipt_long_outlined;
  if (rule.markReimbursable) return Icons.currency_exchange_rounded;
  if (rule.excludeFromReports && rule.addTags.isEmpty) {
    return Icons.visibility_off_outlined;
  }
  return Icons.sell_outlined;
}

/// The "when" half of a rule, in one line.
String describeAutomationCondition(AutomationRule rule, LedgerState state) {
  final parts = <String>[];
  if (rule.keywords.isNotEmpty) {
    final shown = rule.keywords.take(2).map((k) => '“$k”').join(', ');
    final more = rule.keywords.length > 2
        ? ' +${rule.keywords.length - 2}'
        : '';
    parts.add('contains $shown$more');
  }
  if (rule.typeFilter != AutomationTypeFilter.any) {
    parts.add(rule.typeFilter.label.toLowerCase());
  }
  final minAmount = rule.minAmountMinor ?? 0;
  if (minAmount > 0) {
    final money = Money(
      amountMinor: minAmount,
      currency: state.preferences.baseCurrency,
    );
    parts.add('≥ ${formatMoney(money, state.preferences.locale)}');
  }
  final account = accountById(state, rule.accountId);
  if (account != null) parts.add('in ${account.name}');
  if (parts.isEmpty) return 'No condition yet';
  final text = parts.join(' · ');
  return text[0].toUpperCase() + text.substring(1);
}

/// The "then" half of a rule, in one line.
String describeAutomationActions(AutomationRule rule, LedgerState state) {
  final category = categoryById(state, rule.categoryId);
  final rename = rule.renameTo?.trim() ?? '';
  final parts = <String>[
    if (rule.addTags.isNotEmpty) rule.addTags.map((t) => '#$t').join(' '),
    if (category != null) category.name,
    if (rename.isNotEmpty) 'rename to “$rename”',
    if (rule.markTaxDeductible) 'tax-deductible',
    if (rule.markReimbursable) 'reimbursable',
    if (rule.excludeFromReports) 'hidden from reports',
  ];
  return parts.isEmpty ? 'No action yet' : parts.join(' · ');
}
