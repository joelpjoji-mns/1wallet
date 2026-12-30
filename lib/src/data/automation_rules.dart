import 'package:flutter/foundation.dart' show immutable;

import '../ledger/ledger_selectors.dart' show transactionBaseMinor;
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

/// Whether a record must contain any or all of an [AutomationRule]'s
/// keywords.
enum AutomationKeywordMode {
  any('Any word'),
  all('All words');

  const AutomationKeywordMode(this.label);
  final String label;

  static AutomationKeywordMode fromName(Object? value) => values.firstWhere(
    (mode) => mode.name == value,
    orElse: () => AutomationKeywordMode.any,
  );
}

/// How a keyword is compared with the searched text.
enum AutomationMatchStyle {
  contains('Contains'),
  startsWith('Starts with'),
  exact('Is exactly');

  const AutomationMatchStyle(this.label);
  final String label;

  static AutomationMatchStyle fromName(Object? value) => values.firstWhere(
    (style) => style.name == value,
    orElse: () => AutomationMatchStyle.contains,
  );
}

/// Where a record came from, grouped the way users think about it.
enum AutomationSource {
  manual('Added by hand', {'manual', 'quick_add'}),
  sms('SMS', {'sms'}),
  notification('Notifications', {'notification'}),
  import('Statement imports', {
    'import',
    'csv',
    'wallet_csv',
    'pdf',
    'statement',
  }),
  planned('Planned payments', {'recurring', 'rule'}),
  receipt('Receipt scans', {'receipt', 'ocr'});

  const AutomationSource(this.label, this.rawSources);
  final String label;
  final Set<String> rawSources;

  static AutomationSource? fromName(Object? value) {
    for (final source in values) {
      if (source.name == value) return source;
    }
    return null;
  }

  /// The group for a stored `TransactionRecord.source`. Unknown values count
  /// as [manual].
  static AutomationSource of(String raw) {
    for (final source in values) {
      if (source.rawSources.contains(raw)) return source;
    }
    return manual;
  }
}

const kAutomationWeekdayLabels = [
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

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

/// Selection key for "records without a category" in [AutomationRule]
/// category conditions. Matches `categoryTreeUncategorizedKey`.
const String kAutomationUncategorized = '__uncategorized__';

/// A Workflows automation: "when a record matches these conditions, change
/// it like this". Enabled rules run on every new record; the user can also
/// run a rule over existing records.
///
/// Every condition that is set must hold. Within a list, "include" lists
/// match when any entry matches and "exclude" lists reject the record when
/// any entry matches. Category conditions also cover subcategories.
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
    this.excludeKeywords = const [],
    this.keywordMode = AutomationKeywordMode.any,
    this.matchStyle = AutomationMatchStyle.contains,
    this.caseSensitive = false,
    this.wholeWord = false,
    this.matchField = AutomationMatchField.any,
    this.typeFilter = AutomationTypeFilter.any,
    this.accountIds = const [],
    this.excludeAccountIds = const [],
    this.categoryIds = const [],
    this.excludeCategoryIds = const [],
    this.anyTags = const [],
    this.excludeTags = const [],
    this.minAmountMinor,
    this.maxAmountMinor,
    this.sources = const [],
    this.weekdays = const [],
    this.activeFrom,
    this.activeUntil,
    this.foreignCurrencyOnly = false,
    this.addTags = const [],
    this.removeTags = const [],
    this.categoryId,
    this.renameTo,
    this.excludeFromReports = false,
    this.markReimbursable = false,
    this.markTaxDeductible = false,
    this.appendNote,
    this.stopProcessing = false,
  });

  final String id;
  final String name;
  final bool enabled;

  /// Matches when any keyword is found. Empty means "every record", which is
  /// only allowed together with another condition such as [minAmountMinor].
  final List<String> keywords;

  /// Skips records containing any of these words.
  final List<String> excludeKeywords;

  /// Whether one keyword is enough or every keyword must be present.
  final AutomationKeywordMode keywordMode;
  final AutomationMatchStyle matchStyle;
  final bool caseSensitive;
  final bool wholeWord;
  final AutomationMatchField matchField;
  final AutomationTypeFilter typeFilter;

  /// Only records in (or transferring to/from) one of these accounts.
  final List<String> accountIds;

  /// Skips records in (or transferring to/from) any of these accounts.
  final List<String> excludeAccountIds;

  /// Only records in one of these categories or their subcategories. May
  /// contain [kAutomationUncategorized].
  final List<String> categoryIds;

  /// Skips records in any of these categories or their subcategories.
  final List<String> excludeCategoryIds;

  /// Only records that already carry at least one of these tags.
  final List<String> anyTags;

  /// Skips records carrying any of these tags.
  final List<String> excludeTags;

  /// Amount bounds on the absolute base-currency amount, in minor units.
  final int? minAmountMinor;
  final int? maxAmountMinor;

  /// Only records from these sources. Empty means any source.
  final List<AutomationSource> sources;

  /// Only records dated on these weekdays ([DateTime.monday] = 1 to 7).
  final List<int> weekdays;

  /// Only records dated within this inclusive range of calendar days.
  final DateTime? activeFrom;
  final DateTime? activeUntil;

  /// Only records whose amount is in a currency other than the base one.
  final bool foreignCurrencyOnly;

  final List<String> addTags;
  final List<String> removeTags;
  final String? categoryId;
  final String? renameTo;
  final bool excludeFromReports;
  final bool markReimbursable;
  final bool markTaxDeductible;

  /// Text added on a new line at the end of the notes, once.
  final String? appendNote;

  /// When this rule changes a record, later rules leave it alone.
  final bool stopProcessing;

  bool get hasCondition =>
      keywords.isNotEmpty ||
      excludeKeywords.isNotEmpty ||
      accountIds.isNotEmpty ||
      excludeAccountIds.isNotEmpty ||
      categoryIds.isNotEmpty ||
      excludeCategoryIds.isNotEmpty ||
      anyTags.isNotEmpty ||
      excludeTags.isNotEmpty ||
      (minAmountMinor ?? 0) > 0 ||
      (maxAmountMinor ?? 0) > 0 ||
      sources.isNotEmpty ||
      weekdays.isNotEmpty ||
      activeFrom != null ||
      activeUntil != null ||
      foreignCurrencyOnly;

  bool get hasAction =>
      addTags.isNotEmpty ||
      removeTags.isNotEmpty ||
      categoryId != null ||
      (renameTo?.trim().isNotEmpty ?? false) ||
      excludeFromReports ||
      markReimbursable ||
      markTaxDeductible ||
      (appendNote?.trim().isNotEmpty ?? false);

  bool get isValid => name.trim().isNotEmpty && hasCondition && hasAction;

  AutomationRule copyWith({
    String? id,
    String? name,
    bool? enabled,
    List<String>? keywords,
    List<String>? excludeKeywords,
    AutomationKeywordMode? keywordMode,
    AutomationMatchStyle? matchStyle,
    bool? caseSensitive,
    bool? wholeWord,
    AutomationMatchField? matchField,
    AutomationTypeFilter? typeFilter,
    List<String>? accountIds,
    List<String>? excludeAccountIds,
    List<String>? categoryIds,
    List<String>? excludeCategoryIds,
    List<String>? anyTags,
    List<String>? excludeTags,
    int? minAmountMinor,
    bool clearMinAmount = false,
    int? maxAmountMinor,
    bool clearMaxAmount = false,
    List<AutomationSource>? sources,
    List<int>? weekdays,
    DateTime? activeFrom,
    DateTime? activeUntil,
    bool clearDates = false,
    bool? foreignCurrencyOnly,
    List<String>? addTags,
    List<String>? removeTags,
    String? categoryId,
    bool clearCategory = false,
    String? renameTo,
    bool clearRename = false,
    bool? excludeFromReports,
    bool? markReimbursable,
    bool? markTaxDeductible,
    String? appendNote,
    bool clearAppendNote = false,
    bool? stopProcessing,
  }) {
    return AutomationRule(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      keywords: keywords ?? this.keywords,
      excludeKeywords: excludeKeywords ?? this.excludeKeywords,
      keywordMode: keywordMode ?? this.keywordMode,
      matchStyle: matchStyle ?? this.matchStyle,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      wholeWord: wholeWord ?? this.wholeWord,
      matchField: matchField ?? this.matchField,
      typeFilter: typeFilter ?? this.typeFilter,
      accountIds: accountIds ?? this.accountIds,
      excludeAccountIds: excludeAccountIds ?? this.excludeAccountIds,
      categoryIds: categoryIds ?? this.categoryIds,
      excludeCategoryIds: excludeCategoryIds ?? this.excludeCategoryIds,
      anyTags: anyTags ?? this.anyTags,
      excludeTags: excludeTags ?? this.excludeTags,
      minAmountMinor: clearMinAmount
          ? null
          : (minAmountMinor ?? this.minAmountMinor),
      maxAmountMinor: clearMaxAmount
          ? null
          : (maxAmountMinor ?? this.maxAmountMinor),
      sources: sources ?? this.sources,
      weekdays: weekdays ?? this.weekdays,
      activeFrom: clearDates ? null : (activeFrom ?? this.activeFrom),
      activeUntil: clearDates ? null : (activeUntil ?? this.activeUntil),
      foreignCurrencyOnly: foreignCurrencyOnly ?? this.foreignCurrencyOnly,
      addTags: addTags ?? this.addTags,
      removeTags: removeTags ?? this.removeTags,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      renameTo: clearRename ? null : (renameTo ?? this.renameTo),
      excludeFromReports: excludeFromReports ?? this.excludeFromReports,
      markReimbursable: markReimbursable ?? this.markReimbursable,
      markTaxDeductible: markTaxDeductible ?? this.markTaxDeductible,
      appendNote: clearAppendNote ? null : (appendNote ?? this.appendNote),
      stopProcessing: stopProcessing ?? this.stopProcessing,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'keywords': keywords,
    if (excludeKeywords.isNotEmpty) 'excludeKeywords': excludeKeywords,
    if (keywordMode != AutomationKeywordMode.any)
      'keywordMode': keywordMode.name,
    if (matchStyle != AutomationMatchStyle.contains)
      'matchStyle': matchStyle.name,
    'caseSensitive': caseSensitive,
    'wholeWord': wholeWord,
    'matchField': matchField.name,
    'typeFilter': typeFilter.name,
    if (accountIds.isNotEmpty) 'accountIds': accountIds,
    if (excludeAccountIds.isNotEmpty) 'excludeAccountIds': excludeAccountIds,
    if (categoryIds.isNotEmpty) 'categoryIds': categoryIds,
    if (excludeCategoryIds.isNotEmpty) 'excludeCategoryIds': excludeCategoryIds,
    if (anyTags.isNotEmpty) 'anyTags': anyTags,
    if (excludeTags.isNotEmpty) 'excludeTags': excludeTags,
    if (minAmountMinor != null) 'minAmountMinor': minAmountMinor,
    if (maxAmountMinor != null) 'maxAmountMinor': maxAmountMinor,
    if (sources.isNotEmpty) 'sources': [for (final s in sources) s.name],
    if (weekdays.isNotEmpty) 'weekdays': weekdays,
    if (activeFrom != null) 'activeFrom': _dateKey(activeFrom!),
    if (activeUntil != null) 'activeUntil': _dateKey(activeUntil!),
    if (foreignCurrencyOnly) 'foreignCurrencyOnly': true,
    'addTags': addTags,
    if (removeTags.isNotEmpty) 'removeTags': removeTags,
    if (categoryId != null) 'categoryId': categoryId,
    if (renameTo != null) 'renameTo': renameTo,
    'excludeFromReports': excludeFromReports,
    'markReimbursable': markReimbursable,
    'markTaxDeductible': markTaxDeductible,
    if (appendNote != null) 'appendNote': appendNote,
    if (stopProcessing) 'stopProcessing': true,
  };

  static AutomationRule? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    List<String> strings(Object? raw) => raw is List
        ? raw.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
        : const [];
    String? text(Object? raw) => raw is String && raw.isNotEmpty ? raw : null;
    int? amount(Object? raw) {
      if (raw is int) return raw;
      if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
        return raw.toInt();
      }
      return null;
    }

    DateTime? date(Object? raw) {
      final parsed = raw is String ? DateTime.tryParse(raw) : null;
      return parsed == null
          ? null
          : DateTime(parsed.year, parsed.month, parsed.day);
    }

    // Rules saved before multi-select stored a single `accountId`.
    final legacyAccount = text(value['accountId']);
    final accountIds = strings(value['accountIds']);
    return AutomationRule(
      id: id,
      name: value['name'] is String ? value['name'] as String : '',
      enabled: value['enabled'] != false,
      keywords: strings(value['keywords']),
      excludeKeywords: strings(value['excludeKeywords']),
      keywordMode: AutomationKeywordMode.fromName(value['keywordMode']),
      matchStyle: AutomationMatchStyle.fromName(value['matchStyle']),
      caseSensitive: value['caseSensitive'] == true,
      wholeWord: value['wholeWord'] == true,
      matchField: AutomationMatchField.fromName(value['matchField']),
      typeFilter: AutomationTypeFilter.fromName(value['typeFilter']),
      accountIds: accountIds.isEmpty && legacyAccount != null
          ? [legacyAccount]
          : accountIds,
      excludeAccountIds: strings(value['excludeAccountIds']),
      categoryIds: strings(value['categoryIds']),
      excludeCategoryIds: strings(value['excludeCategoryIds']),
      anyTags: strings(value['anyTags']),
      excludeTags: strings(value['excludeTags']),
      minAmountMinor: amount(value['minAmountMinor']),
      maxAmountMinor: amount(value['maxAmountMinor']),
      sources: [
        if (value['sources'] case final List raw)
          for (final name in raw) ?AutomationSource.fromName(name),
      ],
      weekdays: [
        if (value['weekdays'] case final List raw)
          for (final day in raw)
            if (day is num && day >= 1 && day <= 7) day.round(),
      ],
      activeFrom: date(value['activeFrom']),
      activeUntil: date(value['activeUntil']),
      foreignCurrencyOnly: value['foreignCurrencyOnly'] == true,
      addTags: strings(value['addTags']),
      removeTags: strings(value['removeTags']),
      categoryId: text(value['categoryId']),
      renameTo: text(value['renameTo']),
      excludeFromReports: value['excludeFromReports'] == true,
      markReimbursable: value['markReimbursable'] == true,
      markTaxDeductible: value['markTaxDeductible'] == true,
      appendNote: text(value['appendNote']),
      stopProcessing: value['stopProcessing'] == true,
    );
  }
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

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

bool automationRuleMatches(
  AutomationRule rule,
  TransactionRecord record, {
  List<Category> categories = const [],
  LedgerState? ledger,
}) {
  if (!rule.hasCondition || !isAutomationTarget(record)) return false;
  final typeOk = switch (rule.typeFilter) {
    AutomationTypeFilter.any => true,
    AutomationTypeFilter.expense => record.type == 'expense',
    AutomationTypeFilter.income => record.type == 'income',
    AutomationTypeFilter.transfer => record.type == 'transfer',
  };
  if (!typeOk) return false;
  bool touches(List<String> ids) =>
      ids.contains(record.accountId) ||
      (record.counterAccountId != null &&
          ids.contains(record.counterAccountId));
  if (rule.accountIds.isNotEmpty && !touches(rule.accountIds)) return false;
  if (touches(rule.excludeAccountIds)) return false;
  if (rule.categoryIds.isNotEmpty || rule.excludeCategoryIds.isNotEmpty) {
    final lineage = _categoryLineage(record.categoryId, categories);
    if (rule.categoryIds.isNotEmpty &&
        !rule.categoryIds.any(lineage.contains)) {
      return false;
    }
    if (rule.excludeCategoryIds.any(lineage.contains)) return false;
  }
  if (rule.anyTags.isNotEmpty || rule.excludeTags.isNotEmpty) {
    final tags = {for (final tag in record.tags) tag.toLowerCase()};
    if (rule.anyTags.isNotEmpty &&
        !rule.anyTags.any((tag) => tags.contains(tag.toLowerCase()))) {
      return false;
    }
    if (rule.excludeTags.any((tag) => tags.contains(tag.toLowerCase()))) {
      return false;
    }
  }
  if (rule.sources.isNotEmpty &&
      !rule.sources.contains(AutomationSource.of(record.source))) {
    return false;
  }
  final local = record.occurredAt.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  if (rule.weekdays.isNotEmpty && !rule.weekdays.contains(day.weekday)) {
    return false;
  }
  final from = rule.activeFrom;
  if (from != null && day.isBefore(DateTime(from.year, from.month, from.day))) {
    return false;
  }
  final until = rule.activeUntil;
  if (until != null &&
      day.isAfter(DateTime(until.year, until.month, until.day))) {
    return false;
  }
  // A record saved without an exchange rate keeps its own currency in
  // `baseAmount`, so compare with the wallet's base currency when known.
  final baseCurrency =
      (ledger?.preferences.baseCurrency ?? record.baseAmount.currency)
          .toUpperCase();
  if (rule.foreignCurrencyOnly &&
      record.amount.currency.toUpperCase() == baseCurrency) {
    return false;
  }
  final minAmount = rule.minAmountMinor ?? 0;
  final maxAmount = rule.maxAmountMinor ?? 0;
  if (minAmount > 0 || maxAmount > 0) {
    final baseMinor = ledger == null
        ? record.baseAmount.amountMinor
        : transactionBaseMinor(ledger, record);
    if (baseMinor == null) return false;
    final amount = baseMinor.abs();
    if (minAmount > 0 && amount < minAmount) return false;
    if (maxAmount > 0 && amount > maxAmount) return false;
  }
  if (rule.keywords.isEmpty && rule.excludeKeywords.isEmpty) return true;
  final haystack = [
    if (rule.matchField != AutomationMatchField.notes) record.name,
    if (rule.matchField != AutomationMatchField.name) record.notes,
  ].whereType<String>().join('\n');
  final fields = [
    if (rule.matchField != AutomationMatchField.notes) record.name,
    if (rule.matchField != AutomationMatchField.name) record.notes,
  ].whereType<String>().map((text) => text.trim()).toList();
  bool contains(String keyword) => _containsKeyword(
    haystack,
    keyword,
    caseSensitive: rule.caseSensitive,
    wholeWord: rule.wholeWord,
  );
  bool matches(String keyword) => switch (rule.matchStyle) {
    AutomationMatchStyle.contains => contains(keyword),
    AutomationMatchStyle.startsWith => fields.any(
      (field) => _startsWithKeyword(
        field,
        keyword,
        caseSensitive: rule.caseSensitive,
        wholeWord: rule.wholeWord,
      ),
    ),
    AutomationMatchStyle.exact => fields.any(
      (field) => rule.caseSensitive
          ? field == keyword.trim()
          : field.toLowerCase() == keyword.trim().toLowerCase(),
    ),
  };
  // Excluded words are always a plain "contains" check.
  if (rule.excludeKeywords.any(contains)) return false;
  if (rule.keywords.isEmpty) return true;
  if (haystack.isEmpty) return false;
  return rule.keywordMode == AutomationKeywordMode.all
      ? rule.keywords.every(matches)
      : rule.keywords.any(matches);
}

bool _startsWithKeyword(
  String field,
  String keyword, {
  required bool caseSensitive,
  required bool wholeWord,
}) {
  final needle = keyword.trim();
  if (needle.isEmpty) return false;
  final boundary = wholeWord ? '(?![\\p{L}\\p{N}])' : '';
  return RegExp(
    '^${RegExp.escape(needle)}$boundary',
    caseSensitive: caseSensitive,
    unicode: true,
  ).hasMatch(field);
}

/// The record's category and all its parents, or [kAutomationUncategorized]
/// when it has none or points at a category that no longer exists.
Set<String> _categoryLineage(String? categoryId, List<Category> categories) {
  final byId = {for (final category in categories) category.id: category};
  if (categoryId == null || !byId.containsKey(categoryId)) {
    return const {kAutomationUncategorized};
  }
  final lineage = <String>{};
  String? current = categoryId;
  while (current != null && lineage.add(current)) {
    current = byId[current]?.parentId;
  }
  return lineage;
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
/// when nothing changes. Tags are removed before new ones are added, so a
/// rule can swap one tag for another. Categories only apply to records of the category's
/// kind, and archived categories are ignored.
TransactionRecord applyAutomationActions(
  AutomationRule rule,
  TransactionRecord record,
  LedgerState state,
) {
  var next = record;
  if (rule.removeTags.isNotEmpty) {
    final remove = {for (final tag in rule.removeTags) tag.toLowerCase()};
    final kept = [
      for (final tag in next.tags)
        if (!remove.contains(tag.toLowerCase())) tag,
    ];
    if (kept.length != next.tags.length) next = next.copyWith(tags: kept);
  }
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
  final note = rule.appendNote?.trim();
  if (note != null && note.isNotEmpty) {
    final notes = next.notes?.trim() ?? '';
    if (!notes.toLowerCase().contains(note.toLowerCase())) {
      next = next.copyWith(notes: notes.isEmpty ? note : '$notes\n$note');
    }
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
    if (automationRuleMatches(
      rule,
      next,
      categories: state.categories,
      ledger: state,
    )) {
      final updated = applyAutomationActions(rule, next, state);
      final changed = !identical(updated, next);
      next = updated;
      if (changed && rule.stopProcessing) break;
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
      if (automationRuleMatches(
            rule,
            record,
            categories: state.categories,
            ledger: state,
          ) &&
          !identical(applyAutomationActions(rule, record, state), record))
        record,
  ];
}

/// Records [rule] matches, whether or not they would change.
int automationRuleMatchCount(AutomationRule rule, LedgerState state) => state
    .transactions
    .where(
      (r) => automationRuleMatches(
        rule,
        r,
        categories: state.categories,
        ledger: state,
      ),
    )
    .length;
