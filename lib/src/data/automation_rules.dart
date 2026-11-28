import 'package:flutter/foundation.dart';

import 'ledger_models.dart';

/// Where an [AutomationRule] looks for its keywords.
enum AutomationMatchField {
  any('Name or notes'),
  name('Name only'),
  notes('Notes only');

  const AutomationMatchField(this.label);
  final String label;

  static AutomationMatchField fromName(Object? value) => values.firstWhere(
    (field) => field.name == value,
    orElse: () => AutomationMatchField.any,
  );
}

/// Which record types an [AutomationRule] applies to.
enum AutomationTypeFilter {
  any('All records'),
  expense('Expenses'),
  income('Income'),
  transfer('Transfers');

  const AutomationTypeFilter(this.label);
  final String label;

  static AutomationTypeFilter fromName(Object? value) => values.firstWhere(
    (filter) => filter.name == value,
    orElse: () => AutomationTypeFilter.any,
  );
}

/// A Workflows automation: "when a record matches these conditions, change
/// it like this". Enabled rules run on every new record; the user can also
/// run a rule over existing records.
///
/// Stored in [LedgerPreferences.automationRules], so rules are part of the
/// wallet, its backups and cloud sync.
@immutable
class AutomationRule {
  const AutomationRule({
    required this.id,
    required this.name,
    this.enabled = true,
    this.keywords = const [],
    this.caseSensitive = false,
    this.wholeWord = false,
    this.matchField = AutomationMatchField.any,
    this.typeFilter = AutomationTypeFilter.any,
    this.accountId,
    this.minAmountMinor,
    this.addTags = const [],
    this.categoryId,
    this.renameTo,
    this.excludeFromReports = false,
    this.markReimbursable = false,
    this.markTaxDeductible = false,
  });

  final String id;
  final String name;
  final bool enabled;

  /// Matches when any keyword is found. Empty means "every record", which is
  /// only allowed together with another condition such as [minAmountMinor].
  final List<String> keywords;
  final bool caseSensitive;
  final bool wholeWord;
  final AutomationMatchField matchField;
  final AutomationTypeFilter typeFilter;

  /// Only records in (or transferring to/from) this account.
  final String? accountId;

  /// Only records whose absolute amount, in base currency minor units, is at
  /// least this much.
  final int? minAmountMinor;

  final List<String> addTags;
  final String? categoryId;
  final String? renameTo;
  final bool excludeFromReports;
  final bool markReimbursable;
  final bool markTaxDeductible;

  bool get hasCondition =>
      keywords.isNotEmpty || accountId != null || (minAmountMinor ?? 0) > 0;

  bool get hasAction =>
      addTags.isNotEmpty ||
      categoryId != null ||
      (renameTo?.trim().isNotEmpty ?? false) ||
      excludeFromReports ||
      markReimbursable ||
      markTaxDeductible;

  bool get isValid => name.trim().isNotEmpty && hasCondition && hasAction;

  AutomationRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    List<String>? keywords,
    bool? caseSensitive,
    bool? wholeWord,
    AutomationMatchField? matchField,
    AutomationTypeFilter? typeFilter,
    String? accountId,
    bool clearAccount = false,
    int? minAmountMinor,
    bool clearMinAmount = false,
    List<String>? addTags,
    String? categoryId,
    bool clearCategory = false,
    String? renameTo,
    bool clearRename = false,
    bool? excludeFromReports,
    bool? markReimbursable,
    bool? markTaxDeductible,
  }) {
    return AutomationRule(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      keywords: keywords ?? this.keywords,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      wholeWord: wholeWord ?? this.wholeWord,
      matchField: matchField ?? this.matchField,
      typeFilter: typeFilter ?? this.typeFilter,
      accountId: clearAccount ? null : (accountId ?? this.accountId),
      minAmountMinor: clearMinAmount
          ? null
          : (minAmountMinor ?? this.minAmountMinor),
      addTags: addTags ?? this.addTags,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      renameTo: clearRename ? null : (renameTo ?? this.renameTo),
      excludeFromReports: excludeFromReports ?? this.excludeFromReports,
      markReimbursable: markReimbursable ?? this.markReimbursable,
      markTaxDeductible: markTaxDeductible ?? this.markTaxDeductible,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'keywords': keywords,
    'caseSensitive': caseSensitive,
    'wholeWord': wholeWord,
    'matchField': matchField.name,
    'typeFilter': typeFilter.name,
    if (accountId != null) 'accountId': accountId,
    if (minAmountMinor != null) 'minAmountMinor': minAmountMinor,
    'addTags': addTags,
    if (categoryId != null) 'categoryId': categoryId,
    if (renameTo != null) 'renameTo': renameTo,
    'excludeFromReports': excludeFromReports,
    'markReimbursable': markReimbursable,
    'markTaxDeductible': markTaxDeductible,
  };

  static AutomationRule? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    List<String> strings(Object? raw) => raw is List
        ? raw.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
        : const [];
    String? text(Object? raw) => raw is String && raw.isNotEmpty ? raw : null;
    final minAmount = value['minAmountMinor'];
    return AutomationRule(
      id: id,
      name: value['name'] is String ? value['name'] as String : '',
      enabled: value['enabled'] != false,
      keywords: strings(value['keywords']),
      caseSensitive: value['caseSensitive'] == true,
      wholeWord: value['wholeWord'] == true,
      matchField: AutomationMatchField.fromName(value['matchField']),
      typeFilter: AutomationTypeFilter.fromName(value['typeFilter']),
      accountId: text(value['accountId']),
      minAmountMinor: minAmount is num ? minAmount.round() : null,
      addTags: strings(value['addTags']),
      categoryId: text(value['categoryId']),
      renameTo: text(value['renameTo']),
      excludeFromReports: value['excludeFromReports'] == true,
      markReimbursable: value['markReimbursable'] == true,
      markTaxDeductible: value['markTaxDeductible'] == true,
    );
  }
}

/// Splits comma-separated user input into trimmed, de-duplicated entries
/// (case-insensitive), keeping the first spelling.
List<String> splitAutomationList(String input) {
  final seen = <String>{};
  final result = <String>[];
  for (final part in input.split(',')) {
    final value = part.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.isEmpty || !seen.add(value.toLowerCase())) continue;
    result.add(value);
  }
  return result;
}

const _inactiveStatuses = {
  'scheduled',
  'paused',
  'skipped',
  'void',
  'rolled_back',
};

/// Plans and voided rows are templates or history, never automation targets.
bool isAutomationTarget(TransactionRecord transaction) =>
    !_inactiveStatuses.contains(transaction.status);

bool automationRuleMatches(AutomationRule rule, TransactionRecord record) {
  if (!rule.hasCondition || !isAutomationTarget(record)) return false;
  final typeOk = switch (rule.typeFilter) {
    AutomationTypeFilter.any => true,
    AutomationTypeFilter.expense => record.type == 'expense',
    AutomationTypeFilter.income => record.type == 'income',
    AutomationTypeFilter.transfer => record.type == 'transfer',
  };
  if (!typeOk) return false;
  final accountId = rule.accountId;
  if (accountId != null &&
      record.accountId != accountId &&
      record.counterAccountId != accountId) {
    return false;
  }
  final minAmount = rule.minAmountMinor ?? 0;
  if (minAmount > 0 && record.baseAmount.amountMinor.abs() < minAmount) {
    return false;
  }
  if (rule.keywords.isEmpty) return true;
  final haystack = [
    if (rule.matchField != AutomationMatchField.notes) record.name,
    if (rule.matchField != AutomationMatchField.name) record.notes,
  ].whereType<String>().join('\n');
  if (haystack.isEmpty) return false;
  return rule.keywords.any(
    (keyword) => _containsKeyword(
      haystack,
      keyword,
      caseSensitive: rule.caseSensitive,
      wholeWord: rule.wholeWord,
    ),
  );
}

bool _containsKeyword(
  String haystack,
  String keyword, {
  required bool caseSensitive,
  required bool wholeWord,
}) {
  final needle = keyword.trim();
  if (needle.isEmpty) return false;
  if (!wholeWord) {
    return caseSensitive
        ? haystack.contains(needle)
        : haystack.toLowerCase().contains(needle.toLowerCase());
  }
  return RegExp(
    '(?<![\\p{L}\\p{N}])${RegExp.escape(needle)}(?![\\p{L}\\p{N}])',
    caseSensitive: caseSensitive,
    unicode: true,
  ).hasMatch(haystack);
}

/// Applies the actions of [rule] to [record], returning the same instance
/// when nothing changes. Categories only apply to records of the category's
/// kind, and archived categories are ignored.
TransactionRecord applyAutomationActions(
  AutomationRule rule,
  TransactionRecord record,
  LedgerState state,
) {
  var next = record;
  if (rule.addTags.isNotEmpty) {
    final existing = {for (final tag in next.tags) tag.toLowerCase()};
    final added = [
      for (final tag in rule.addTags)
        if (existing.add(tag.toLowerCase())) tag,
    ];
    if (added.isNotEmpty) next = next.copyWith(tags: [...next.tags, ...added]);
  }
  final categoryId = rule.categoryId;
  if (categoryId != null && next.categoryId != categoryId) {
    final category = state.categories
        .where((c) => c.id == categoryId)
        .firstOrNull;
    if (category != null &&
        !category.isArchived &&
        category.kind == next.type) {
      next = next.copyWith(categoryId: categoryId);
    }
  }
  final rename = rule.renameTo?.trim();
  if (rename != null && rename.isNotEmpty && next.name != rename) {
    next = next.copyWith(name: rename);
  }
  if (rule.excludeFromReports && !next.isExcludedFromReports) {
    next = next.copyWith(isExcludedFromReports: true);
  }
  if (rule.markReimbursable && !next.isReimbursable) {
    next = next.copyWith(isReimbursable: true);
  }
  if (rule.markTaxDeductible && !next.isTaxDeductible) {
    next = next.copyWith(isTaxDeductible: true);
  }
  return next;
}

/// Runs every enabled rule, in order, over [record].
TransactionRecord applyAutomationRules(
  List<AutomationRule> rules,
  TransactionRecord record,
  LedgerState state,
) {
  var next = record;
  for (final rule in rules) {
    if (!rule.enabled || !rule.hasAction) continue;
    if (automationRuleMatches(rule, next)) {
      next = applyAutomationActions(rule, next, state);
    }
  }
  return next;
}

/// Records [rule] would change if it ran over the whole wallet now.
List<TransactionRecord> automationRulePreview(
  AutomationRule rule,
  LedgerState state,
) {
  if (!rule.hasAction) return const [];
  return [
    for (final record in state.transactions)
      if (automationRuleMatches(rule, record) &&
          !identical(applyAutomationActions(rule, record, state), record))
        record,
  ];
}

/// Records [rule] matches, whether or not they would change.
int automationRuleMatchCount(AutomationRule rule, LedgerState state) =>
    state.transactions.where((r) => automationRuleMatches(rule, r)).length;
