import 'package:flutter/material.dart';

import '../../data/ledger_models.dart';
import '../../ledger/ledger_selectors.dart';

/// How templates are grouped on the Workflows screen.
enum WorkflowTemplateGroup {
  organize('Organize'),
  spot('Spot patterns'),
  money('Tax & reports');

  const WorkflowTemplateGroup(this.label);
  final String label;
}

/// Starting points offered on the Workflows screen. Each one opens the editor
/// with the relevant fields pre-filled.
enum WorkflowTemplate {
  tag(
    'Auto-tag by keywords',
    'Add tags when a name or note contains any of your words.',
    Icons.sell_outlined,
    WorkflowTemplateGroup.organize,
  ),
  untag(
    'Auto-remove tags',
    'Take tags off records, like “pending” once they are in a card account.',
    Icons.label_off_outlined,
    WorkflowTemplateGroup.organize,
  ),
  category(
    'Auto-categorize',
    'Put matching records in the same category every time.',
    Icons.category_outlined,
    WorkflowTemplateGroup.organize,
  ),
  rename(
    'Clean up payee names',
    'Give messy bank names like “UPI-SWIGGY*1234” one tidy name.',
    Icons.drive_file_rename_outline_rounded,
    WorkflowTemplateGroup.organize,
  ),
  note(
    'Add a note',
    'Write the same reminder on matching records, like “Claim from office”.',
    Icons.sticky_note_2_outlined,
    WorkflowTemplateGroup.organize,
  ),
  subscriptions(
    'Tag subscriptions',
    'Netflix, Spotify, YouTube and other streaming get #subscription.',
    Icons.subscriptions_outlined,
    WorkflowTemplateGroup.spot,
  ),
  large(
    'Flag large expenses',
    'Tag any expense above an amount so it is easy to review.',
    Icons.priority_high_rounded,
    WorkflowTemplateGroup.spot,
  ),
  weekend(
    'Weekend spending',
    'Tag expenses made on Saturday or Sunday.',
    Icons.weekend_outlined,
    WorkflowTemplateGroup.spot,
  ),
  trip(
    'Tag a trip',
    'Tag everything spent between two dates, like a holiday.',
    Icons.luggage_outlined,
    WorkflowTemplateGroup.spot,
  ),
  foreign(
    'Foreign currency',
    'Tag records paid in a currency other than your main one.',
    Icons.language_rounded,
    WorkflowTemplateGroup.spot,
  ),
  refunds(
    'Spot refunds',
    'Tag income that mentions a refund, cashback or reversal.',
    Icons.undo_rounded,
    WorkflowTemplateGroup.spot,
  ),
  captured(
    'Review captured records',
    'Tag records read from SMS or notifications to check them later.',
    Icons.mark_chat_unread_outlined,
    WorkflowTemplateGroup.spot,
  ),
  tax(
    'Mark tax-deductible',
    'Flag donations, insurance or rent for tax time.',
    Icons.receipt_long_outlined,
    WorkflowTemplateGroup.money,
  ),
  reimbursable(
    'Track reimbursements',
    'Mark work travel and client costs as reimbursable.',
    Icons.currency_exchange_rounded,
    WorkflowTemplateGroup.money,
  ),
  hide(
    'Keep out of reports',
    'Exclude matching records, like card bill payments, from reports.',
    Icons.visibility_off_outlined,
    WorkflowTemplateGroup.money,
  );

  const WorkflowTemplate(this.title, this.description, this.icon, this.group);

  final String title;
  final String description;
  final IconData icon;
  final WorkflowTemplateGroup group;

  static WorkflowTemplate? fromName(String? value) {
    for (final template in values) {
      if (template.name == value) return template;
    }
    return null;
  }

  AutomationRule build(String id) => switch (this) {
    WorkflowTemplate.tag => AutomationRule(id: id, name: 'Auto-tag'),
    WorkflowTemplate.untag => AutomationRule(id: id, name: 'Remove tags'),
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
    WorkflowTemplate.note => AutomationRule(id: id, name: 'Add a note'),
    WorkflowTemplate.subscriptions => AutomationRule(
      id: id,
      name: 'Subscriptions',
      typeFilter: AutomationTypeFilter.expense,
      keywords: const [
        'netflix',
        'spotify',
        'prime video',
        'youtube premium',
        'hotstar',
        'disney',
        'apple.com/bill',
        'icloud',
        'google one',
      ],
      addTags: const ['subscription'],
    ),
    WorkflowTemplate.weekend => AutomationRule(
      id: id,
      name: 'Weekend spending',
      typeFilter: AutomationTypeFilter.expense,
      weekdays: const [DateTime.saturday, DateTime.sunday],
      addTags: const ['weekend'],
    ),
    WorkflowTemplate.trip => AutomationRule(
      id: id,
      name: 'Trip',
      typeFilter: AutomationTypeFilter.expense,
      addTags: const ['trip'],
    ),
    WorkflowTemplate.foreign => AutomationRule(
      id: id,
      name: 'Foreign currency',
      foreignCurrencyOnly: true,
      addTags: const ['foreign'],
    ),
    WorkflowTemplate.refunds => AutomationRule(
      id: id,
      name: 'Refunds',
      typeFilter: AutomationTypeFilter.income,
      keywords: const ['refund', 'cashback', 'reversal', 'reversed'],
      addTags: const ['refund'],
    ),
    WorkflowTemplate.captured => AutomationRule(
      id: id,
      name: 'Captured records',
      sources: const [AutomationSource.sms, AutomationSource.notification],
      addTags: const ['to-review'],
    ),
  };
}

IconData automationSourceIcon(AutomationSource source) => switch (source) {
  AutomationSource.manual => Icons.edit_outlined,
  AutomationSource.sms => Icons.sms_outlined,
  AutomationSource.notification => Icons.notifications_none_rounded,
  AutomationSource.import => Icons.upload_file_outlined,
  AutomationSource.planned => Icons.event_repeat_rounded,
  AutomationSource.receipt => Icons.receipt_outlined,
};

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
  if (rule.addTags.isEmpty && rule.removeTags.isNotEmpty) {
    return Icons.label_off_outlined;
  }
  if (rule.addTags.isEmpty && (rule.appendNote?.trim().isNotEmpty ?? false)) {
    return Icons.sticky_note_2_outlined;
  }
  return Icons.sell_outlined;
}

/// The "when" half of a rule, in one line.
String describeAutomationCondition(AutomationRule rule, LedgerState state) {
  String quoted(List<String> words) {
    final shown = words.take(2).map((k) => '“$k”').join(', ');
    return words.length > 2 ? '$shown +${words.length - 2}' : shown;
  }

  String named(List<String> names) => names.length > 2
      ? '${names.first} +${names.length - 1}'
      : names.join(', ');

  String money(int minor) => formatMoney(
    Money(amountMinor: minor, currency: state.preferences.baseCurrency),
    state.preferences.locale,
  );

  List<String> accountNames(List<String> ids) => [
    for (final id in ids)
      if (accountById(state, id) case final account?) account.name,
  ];

  List<String> categoryNames(List<String> ids) => [
    for (final id in ids)
      if (id == kAutomationUncategorized)
        'Uncategorized'
      else if (categoryById(state, id) case final category?)
        category.name,
  ];

  final parts = <String>[];
  if (rule.keywords.isNotEmpty) {
    final verb = switch (rule.matchStyle) {
      AutomationMatchStyle.contains => 'contains',
      AutomationMatchStyle.startsWith => 'starts with',
      AutomationMatchStyle.exact => 'is',
    };
    final all =
        rule.keywordMode == AutomationKeywordMode.all &&
        rule.keywords.length > 1;
    parts.add('$verb ${all ? 'all of ' : ''}${quoted(rule.keywords)}');
  }
  if (rule.excludeKeywords.isNotEmpty) {
    parts.add('not ${quoted(rule.excludeKeywords)}');
  }
  if (rule.typeFilter != AutomationTypeFilter.any) {
    parts.add(rule.typeFilter.label.toLowerCase());
  }
  final minAmount = rule.minAmountMinor ?? 0;
  final maxAmount = rule.maxAmountMinor ?? 0;
  if (minAmount > 0) parts.add('≥ ${money(minAmount)}');
  if (maxAmount > 0) parts.add('≤ ${money(maxAmount)}');
  final accounts = accountNames(rule.accountIds);
  if (accounts.isNotEmpty) parts.add('in ${named(accounts)}');
  final skipAccounts = accountNames(rule.excludeAccountIds);
  if (skipAccounts.isNotEmpty) parts.add('not in ${named(skipAccounts)}');
  final categories = categoryNames(rule.categoryIds);
  if (categories.isNotEmpty) parts.add(named(categories));
  final skipCategories = categoryNames(rule.excludeCategoryIds);
  if (skipCategories.isNotEmpty) parts.add('not ${named(skipCategories)}');
  if (rule.anyTags.isNotEmpty) {
    parts.add('tagged ${rule.anyTags.map((t) => '#$t').join(' ')}');
  }
  if (rule.excludeTags.isNotEmpty) {
    parts.add('without ${rule.excludeTags.map((t) => '#$t').join(' ')}');
  }
  if (rule.sources.isNotEmpty) {
    parts.add(
      'from ${named([for (final s in rule.sources) s.label.toLowerCase()])}',
    );
  }
  if (rule.weekdays.isNotEmpty) {
    final days = rule.weekdays.toSet();
    parts.add(switch (days) {
      _ when days.length == 2 && days.containsAll(const [6, 7]) => 'weekends',
      _ when days.length == 5 && !days.contains(6) && !days.contains(7) =>
        'weekdays',
      _ => [
        for (final day in rule.weekdays) kAutomationWeekdayLabels[day - 1],
      ].join(', '),
    });
  }
  final from = rule.activeFrom;
  final until = rule.activeUntil;
  final locale = state.preferences.locale;
  if (from != null && until != null) {
    parts.add(
      '${formatLedgerDate(from, locale)} – ${formatLedgerDate(until, locale)}',
    );
  } else if (from != null) {
    parts.add('from ${formatLedgerDate(from, locale)}');
  } else if (until != null) {
    parts.add('until ${formatLedgerDate(until, locale)}');
  }
  if (rule.foreignCurrencyOnly) parts.add('foreign currency');
  if (parts.isEmpty) return 'No condition yet';
  final text = parts.join(' · ');
  return text[0].toUpperCase() + text.substring(1);
}

/// The "then" half of a rule, in one line.
String describeAutomationActions(AutomationRule rule, LedgerState state) {
  final category = categoryById(state, rule.categoryId);
  final rename = rule.renameTo?.trim() ?? '';
  final parts = <String>[
    if (rule.removeTags.isNotEmpty)
      'remove ${rule.removeTags.map((t) => '#$t').join(' ')}',
    if (rule.addTags.isNotEmpty) rule.addTags.map((t) => '#$t').join(' '),
    if (category != null) category.name,
    if (rename.isNotEmpty) 'rename to “$rename”',
    if (rule.markTaxDeductible) 'tax-deductible',
    if (rule.markReimbursable) 'reimbursable',
    if (rule.excludeFromReports) 'hidden from reports',
    if (rule.appendNote?.trim().isNotEmpty ?? false) 'add note',
    if (rule.stopProcessing) 'then stop',
  ];
  return parts.isEmpty ? 'No action yet' : parts.join(' · ');
}
