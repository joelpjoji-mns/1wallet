import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/date_range_popup.dart';
import '../../widgets/privacy_text.dart';
import '../common/category_hierarchy_picker.dart';
import '../common/category_tree_picker.dart';
import '../common/full_screen_picker.dart';
import '../common/route_scaffold.dart';
import 'workflow_templates.dart';

/// Creates or edits one automation. [ruleId] is null for a new rule, which
/// may start from [template].
class WorkflowEditorScreen extends ConsumerStatefulWidget {
  const WorkflowEditorScreen({super.key, this.ruleId, this.template});

  final String? ruleId;
  final WorkflowTemplate? template;

  @override
  ConsumerState<WorkflowEditorScreen> createState() =>
      _WorkflowEditorScreenState();
}

class _WorkflowEditorScreenState extends ConsumerState<WorkflowEditorScreen> {
  final _name = TextEditingController();
  final _keywords = TextEditingController();
  final _excludeKeywords = TextEditingController();
  final _tags = TextEditingController();
  final _rename = TextEditingController();
  final _minAmount = TextEditingController();
  final _maxAmount = TextEditingController();
  final _note = TextEditingController();

  late final String _id;
  AutomationRule? _existing;
  var _enabled = true;
  var _caseSensitive = false;
  var _wholeWord = false;
  var _matchField = AutomationMatchField.any;
  var _typeFilter = AutomationTypeFilter.any;
  var _keywordMode = AutomationKeywordMode.any;
  var _matchStyle = AutomationMatchStyle.contains;
  var _sources = <AutomationSource>[];
  var _weekdays = <int>[];
  DateTime? _activeFrom;
  DateTime? _activeUntil;
  var _foreignCurrencyOnly = false;
  var _stopProcessing = false;
  var _accountIds = <String>[];
  var _excludeAccountIds = <String>[];
  var _categoryIds = <String>[];
  var _excludeCategoryIds = <String>[];
  var _anyTags = <String>[];
  var _excludeTags = <String>[];
  var _removeTags = <String>[];
  String? _categoryId;
  var _excludeFromReports = false;
  var _markReimbursable = false;
  var _markTaxDeductible = false;
  var _applyToExisting = true;
  var _saving = false;

  bool get _isNew => _existing == null;

  @override
  void initState() {
    super.initState();
    final state = ref.read(ledgerProvider);
    _existing = state.preferences.automationRules
        .where((rule) => rule.id == widget.ruleId)
        .firstOrNull;
    _id = _existing?.id ?? const Uuid().v4();
    final rule =
        _existing ??
        widget.template?.build(_id) ??
        AutomationRule(id: _id, name: '');
    final digits = minorUnits(state.preferences.baseCurrency);
    _name.text = rule.name;
    _keywords.text = rule.keywords.join(', ');
    _excludeKeywords.text = rule.excludeKeywords.join(', ');
    _tags.text = rule.addTags.join(', ');
    _rename.text = rule.renameTo ?? '';
    _note.text = rule.appendNote ?? '';
    _minAmount.text = rule.minAmountMinor == null
        ? ''
        : _minorToText(rule.minAmountMinor!, digits);
    _maxAmount.text = rule.maxAmountMinor == null
        ? ''
        : _minorToText(rule.maxAmountMinor!, digits);
    _enabled = rule.enabled;
    _caseSensitive = rule.caseSensitive;
    _wholeWord = rule.wholeWord;
    _matchField = rule.matchField;
    _typeFilter = rule.typeFilter;
    _keywordMode = rule.keywordMode;
    _matchStyle = rule.matchStyle;
    _sources = [...rule.sources];
    _weekdays = [...rule.weekdays];
    _activeFrom = rule.activeFrom;
    _activeUntil = rule.activeUntil;
    _foreignCurrencyOnly = rule.foreignCurrencyOnly;
    _stopProcessing = rule.stopProcessing;
    _accountIds = [...rule.accountIds];
    _excludeAccountIds = [...rule.excludeAccountIds];
    _categoryIds = [...rule.categoryIds];
    _excludeCategoryIds = [...rule.excludeCategoryIds];
    _anyTags = [...rule.anyTags];
    _excludeTags = [...rule.excludeTags];
    _removeTags = [...rule.removeTags];
    _categoryId = rule.categoryId;
    _excludeFromReports = rule.excludeFromReports;
    _markReimbursable = rule.markReimbursable;
    _markTaxDeductible = rule.markTaxDeductible;
    for (final controller in [
      _keywords,
      _excludeKeywords,
      _tags,
      _rename,
      _note,
      _minAmount,
      _maxAmount,
    ]) {
      controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _keywords,
      _excludeKeywords,
      _tags,
      _rename,
      _note,
      _minAmount,
      _maxAmount,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  static String _minorToText(int value, int digits) {
    if (digits <= 0) return '$value';
    var factor = 1;
    for (var i = 0; i < digits; i++) {
      factor *= 10;
    }
    final fraction = (value % factor).toString().padLeft(digits, '0');
    return fraction == '0' * digits
        ? '${value ~/ factor}'
        : '${value ~/ factor}.$fraction';
  }

  List<String> get _tagList => [
    for (final tag in splitAutomationList(_tags.text))
      if (tag.replaceFirst(RegExp(r'^#+'), '').trim() case final clean
          when clean.isNotEmpty)
        clean,
  ];

  int? _parsedAmount(LedgerState state, TextEditingController controller) {
    final text = controller.text.trim();
    if (text.isEmpty) return null;
    final value = parseDecimalMinorUnits(
      text,
      minorUnits(state.preferences.baseCurrency),
    );
    return value?.abs();
  }

  AutomationRule _draft(LedgerState state) {
    final minAmount = _parsedAmount(state, _minAmount);
    final maxAmount = _parsedAmount(state, _maxAmount);
    final rename = _rename.text.trim();
    final note = _note.text.trim();
    return AutomationRule(
      id: _id,
      name: _name.text.trim(),
      enabled: _enabled,
      keywords: splitAutomationList(_keywords.text),
      excludeKeywords: splitAutomationList(_excludeKeywords.text),
      keywordMode: _keywordMode,
      matchStyle: _matchStyle,
      caseSensitive: _caseSensitive,
      wholeWord: _wholeWord,
      matchField: _matchField,
      typeFilter: _typeFilter,
      accountIds: _accountIds,
      excludeAccountIds: _excludeAccountIds,
      categoryIds: _categoryIds,
      excludeCategoryIds: _excludeCategoryIds,
      anyTags: _anyTags,
      excludeTags: _excludeTags,
      minAmountMinor: minAmount == null || minAmount == 0 ? null : minAmount,
      maxAmountMinor: maxAmount == null || maxAmount == 0 ? null : maxAmount,
      sources: _sources,
      weekdays: _weekdays,
      activeFrom: _activeFrom,
      activeUntil: _activeUntil,
      foreignCurrencyOnly: _foreignCurrencyOnly,
      addTags: _tagList,
      removeTags: _removeTags,
      categoryId: _categoryId,
      renameTo: rename.isEmpty ? null : rename,
      excludeFromReports: _excludeFromReports,
      markReimbursable: _markReimbursable,
      markTaxDeductible: _markTaxDeductible,
      appendNote: note.isEmpty ? null : note,
      stopProcessing: _stopProcessing,
    );
  }

  String? _validate(LedgerState state, AutomationRule rule) {
    if (rule.name.isEmpty) return 'Give the automation a name.';
    if (_minAmount.text.trim().isNotEmpty &&
        _parsedAmount(state, _minAmount) == null) {
      return 'Enter the minimum amount as a number.';
    }
    if (_maxAmount.text.trim().isNotEmpty &&
        _parsedAmount(state, _maxAmount) == null) {
      return 'Enter the maximum amount as a number.';
    }
    final min = rule.minAmountMinor ?? 0;
    final max = rule.maxAmountMinor ?? 0;
    if (min > 0 && max > 0 && min > max) {
      return 'The minimum amount is above the maximum.';
    }
    if (!rule.hasCondition) {
      return 'Add a keyword or another condition to match.';
    }
    if (!rule.hasAction) return 'Choose at least one thing to do.';
    return null;
  }

  Future<void> _save(LedgerState state) async {
    final rule = _draft(state);
    final error = _validate(state, rule);
    if (error != null) {
      showAppSnackBar(context, error);
      return;
    }
    setState(() => _saving = true);
    try {
      final changed = await ref
          .read(ledgerProvider.notifier)
          .saveAutomationRule(
            rule,
            applyToExisting: _isNew && _applyToExisting,
          );
      if (!mounted) return;
      showAppSnackBar(
        context,
        changed > 0
            ? 'Saved “${rule.name}” and updated ${_records(changed)}.'
            : 'Saved “${rule.name}”.',
      );
      context.pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _runOnExisting(LedgerState state) async {
    final rule = _draft(state);
    final error = _validate(state, rule);
    if (error != null) {
      showAppSnackBar(context, error);
      return;
    }
    final changed = await ref
        .read(ledgerProvider.notifier)
        .saveAutomationRule(
          rule.copyWith(enabled: true),
          applyToExisting: true,
        );
    if (!mounted) return;
    setState(() => _enabled = true);
    showAppSnackBar(
      context,
      changed > 0
          ? 'Updated ${_records(changed)}.'
          : 'Every matching record is already up to date.',
    );
  }

  Future<void> _delete(AutomationRule rule) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete “${rule.name}”?',
      message:
          'New records will no longer be changed by it. Records it already '
          'changed keep their tags, categories and names.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline_rounded,
      confirmKey: const ValueKey('confirm-delete-workflow'),
    );
    if (!confirmed || !mounted) return;
    await ref.read(ledgerProvider.notifier).deleteAutomationRule(rule.id);
    if (!mounted) return;
    showAppSnackBar(context, 'Deleted “${rule.name}”.');
    context.pop();
  }

  Future<void> _duplicate(AutomationRule rule) async {
    final copy = await ref
        .read(ledgerProvider.notifier)
        .duplicateAutomationRule(rule.id, const Uuid().v4());
    if (copy == null || !mounted) return;
    showAppSnackBar(context, 'Made a paused copy of “${rule.name}”.');
    context.pushReplacement('/workflows/${copy.id}');
  }

  Future<void> _chooseCategory(LedgerState state) async {
    final picked = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: _categoryId,
      title: 'Set category',
    );
    if (picked != null && mounted) setState(() => _categoryId = picked);
  }

  Future<void> _pickAccounts(LedgerState state, {required bool exclude}) async {
    final current = exclude ? _excludeAccountIds : _accountIds;
    final balances = accountBalanceMap(state);
    final accounts = sortAccounts(
      state.accounts.where(
        (a) => (!a.isDeleted && !a.isArchived) || current.contains(a.id),
      ),
    );
    final picked = await showMultiSelectFullScreenPicker<String>(
      context: context,
      title: exclude ? 'Skip accounts' : 'Only these accounts',
      subtitle: exclude
          ? 'Records in or to these accounts are left alone'
          : 'Records in or to any of these accounts match',
      searchHint: 'Search accounts',
      selectedValues: current.toSet(),
      options: [
        for (final account in accounts)
          PickerOption(
            value: account.id,
            title: account.name,
            subtitle:
                '${accountTypeLabel(account.type)} · ${maskMoneyIfPrivate(state, formatMoney(accountBalanceFromMap(balances, account), state.preferences.locale))}',
            icon: accountIcon(account),
            iconColor: accountDisplayColor(account),
            searchText:
                '${account.institution ?? ''} ${account.groupName ?? ''}',
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final ordered = [
      for (final account in accounts)
        if (picked.contains(account.id)) account.id,
    ];
    setState(() {
      if (exclude) {
        _excludeAccountIds = ordered;
        _accountIds.removeWhere(ordered.contains);
      } else {
        _accountIds = ordered;
        _excludeAccountIds.removeWhere(ordered.contains);
      }
    });
  }

  Future<void> _pickCategories(
    LedgerState state, {
    required bool exclude,
  }) async {
    final current = exclude ? _excludeCategoryIds : _categoryIds;
    final picked = await showCategoryTreeMultiSelectPicker(
      context: context,
      state: state,
      initialSelectedCategoryIds: {
        for (final id in current)
          if (id != kAutomationUncategorized) id,
      },
      initialIncludeUncategorized: current.contains(kAutomationUncategorized),
      title: exclude ? 'Skip categories' : 'Only these categories',
    );
    if (picked == null || !mounted) return;
    final ordered = picked.toList()..sort();
    setState(() {
      if (exclude) {
        _excludeCategoryIds = ordered;
        _categoryIds.removeWhere(ordered.contains);
      } else {
        _categoryIds = ordered;
        _excludeCategoryIds.removeWhere(ordered.contains);
      }
    });
  }

  Future<List<String>?> _pickTags(
    LedgerState state, {
    required String title,
    required String subtitle,
    required List<String> current,
  }) async {
    final byKey = <String, String>{};
    for (final tag in [
      ...current,
      ...state.transactions.expand((t) => t.tags),
    ]) {
      final clean = tag.trim();
      if (clean.isNotEmpty) byKey.putIfAbsent(clean.toLowerCase(), () => clean);
    }
    if (byKey.isEmpty) {
      showAppSnackBar(context, 'No tags yet. Tag a record first.');
      return null;
    }
    final tags = byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final picked = await showMultiSelectFullScreenPicker<String>(
      context: context,
      title: title,
      subtitle: subtitle,
      searchHint: 'Search tags',
      selectedValues: {
        for (final tag in current) byKey[tag.toLowerCase()] ?? tag,
      },
      options: [
        for (final tag in tags)
          PickerOption(value: tag, title: '#$tag', icon: Icons.sell_outlined),
      ],
    );
    if (picked == null || !mounted) return null;
    return [
      for (final tag in tags)
        if (picked.contains(tag)) tag,
    ];
  }

  Future<void> _pickConditionTags(
    LedgerState state, {
    required bool exclude,
  }) async {
    final picked = await _pickTags(
      state,
      title: exclude ? 'Skip tags' : 'Has any of these tags',
      subtitle: exclude
          ? 'Records carrying any of these tags are left alone'
          : 'Records carrying at least one of these tags match',
      current: exclude ? _excludeTags : _anyTags,
    );
    if (picked == null) return;
    final keys = {for (final tag in picked) tag.toLowerCase()};
    setState(() {
      if (exclude) {
        _excludeTags = picked;
        _anyTags.removeWhere((tag) => keys.contains(tag.toLowerCase()));
      } else {
        _anyTags = picked;
        _excludeTags.removeWhere((tag) => keys.contains(tag.toLowerCase()));
      }
    });
  }

  Future<void> _pickRemoveTags(LedgerState state) async {
    final picked = await _pickTags(
      state,
      title: 'Remove tags',
      subtitle: 'Matching records lose these tags',
      current: _removeTags,
    );
    if (picked != null) setState(() => _removeTags = picked);
  }

  Future<void> _pickSources() async {
    final picked = await showMultiSelectFullScreenPicker<AutomationSource>(
      context: context,
      title: 'Where it came from',
      subtitle: 'Only records from any of these sources match',
      searchHint: 'Search sources',
      selectedValues: _sources.toSet(),
      options: [
        for (final source in AutomationSource.values)
          PickerOption(
            value: source,
            title: source.label,
            icon: automationSourceIcon(source),
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(
      () => _sources = [
        for (final source in AutomationSource.values)
          if (picked.contains(source)) source,
      ],
    );
  }

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final from = _activeFrom;
    final until = _activeUntil;
    final picked = await showAppDateRangePicker(
      context: context,
      initialDateRange: from == null && until == null
          ? null
          : DateTimeRange(start: from ?? until!, end: until ?? from!),
      firstDate: DateTime(now.year - 20),
      lastDate: DateTime(now.year + 10),
      helpText: 'Only records dated',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _activeFrom = picked.start;
      _activeUntil = picked.end;
    });
  }

  String _dateSummary(LedgerState state) {
    final from = _activeFrom;
    final until = _activeUntil;
    if (from == null && until == null) return 'Any date';
    final locale = state.preferences.locale;
    if (from != null && until != null) {
      return from == until
          ? formatLedgerDate(from, locale)
          : '${formatLedgerDate(from, locale)} – ${formatLedgerDate(until, locale)}';
    }
    return from != null
        ? 'From ${formatLedgerDate(from, locale)}'
        : 'Until ${formatLedgerDate(until!, locale)}';
  }

  static String _summary(List<String> names, String empty) {
    if (names.isEmpty) return empty;
    if (names.length <= 2) return names.join(', ');
    return '${names.take(2).join(', ')} +${names.length - 2}';
  }

  static String _records(int count) =>
      count == 1 ? '1 record' : '$count records';

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final existing = _existing;
    if (widget.ruleId != null && existing == null) {
      return const RouteScaffold(
        title: 'Automation',
        child: EmptyState(
          icon: Icons.auto_awesome_outlined,
          title: 'Automation not found',
          body: 'It may have been deleted on another device.',
        ),
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final draft = _draft(state);
    final preview = draft.hasCondition
        ? automationRulePreview(draft, state)
        : const <TransactionRecord>[];
    final category = categoryById(state, _categoryId);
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
    String tagNames(List<String> tags) =>
        _summary([for (final tag in tags) '#$tag'], '');
    return RouteScaffold(
      title: _isNew ? 'New automation' : existing!.name,
      actions: [
        if (existing != null)
          HeaderIconButton(
            key: const ValueKey('workflow-duplicate'),
            icon: Icons.copy_all_rounded,
            tooltip: 'Duplicate automation',
            semanticLabel: 'Duplicate automation',
            onPressed: _saving ? null : () => _duplicate(existing),
          ),
        if (existing != null)
          HeaderIconButton(
            key: const ValueKey('workflow-delete'),
            icon: Icons.delete_outline_rounded,
            tooltip: 'Delete automation',
            semanticLabel: 'Delete automation',
            destructive: true,
            onPressed: _saving ? null : () => _delete(existing),
          ),
        HeaderSaveAction(isSaving: _saving, onPressed: () => _save(state)),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: const ValueKey('workflow-name'),
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Automation name'),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'When a record',
            subtitle: _keywordMode == AutomationKeywordMode.all
                ? 'Matches if it contains every keyword'
                : 'Matches if it contains any keyword',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('workflow-keywords'),
                  controller: _keywords,
                  decoration: const InputDecoration(
                    labelText: 'Keywords',
                    hintText: 'uber, ola, rapido',
                    helperText: 'Separate with commas',
                  ),
                ),
                _TokenWrap(tokens: draft.keywords, icon: Icons.search_rounded),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  key: const ValueKey('workflow-exclude-keywords'),
                  controller: _excludeKeywords,
                  decoration: const InputDecoration(
                    labelText: 'But not containing',
                    hintText: 'refund, reversal',
                    helperText: 'Optional · separate with commas',
                  ),
                ),
                _TokenWrap(
                  tokens: draft.excludeKeywords,
                  icon: Icons.block_rounded,
                  negative: true,
                ),
                const SizedBox(height: AppSpacing.sm),
                _FieldRow(
                  label: 'Look in',
                  child: GlassDropdownPill<AutomationMatchField>(
                    key: const ValueKey('workflow-match-field'),
                    value: _matchField,
                    icon: Icons.manage_search_rounded,
                    semanticLabel: 'Look in',
                    options: [
                      for (final field in AutomationMatchField.values)
                        GlassDropdownOption(field, field.label),
                    ],
                    onChanged: (value) => setState(() => _matchField = value),
                  ),
                ),
                _FieldRow(
                  label: 'Type',
                  child: GlassDropdownPill<AutomationTypeFilter>(
                    key: const ValueKey('workflow-type'),
                    value: _typeFilter,
                    icon: Icons.swap_vert_rounded,
                    semanticLabel: 'Record type',
                    options: [
                      for (final type in AutomationTypeFilter.values)
                        GlassDropdownOption(type, type.label),
                    ],
                    onChanged: (value) => setState(() => _typeFilter = value),
                  ),
                ),
                _FieldRow(
                  label: 'Needs',
                  child: GlassDropdownPill<AutomationKeywordMode>(
                    key: const ValueKey('workflow-keyword-mode'),
                    value: _keywordMode,
                    icon: Icons.join_inner_rounded,
                    semanticLabel: 'Keywords needed',
                    options: [
                      for (final mode in AutomationKeywordMode.values)
                        GlassDropdownOption(mode, mode.label),
                    ],
                    onChanged: (value) => setState(() => _keywordMode = value),
                  ),
                ),
                _FieldRow(
                  label: 'Match',
                  child: GlassDropdownPill<AutomationMatchStyle>(
                    key: const ValueKey('workflow-match-style'),
                    value: _matchStyle,
                    icon: Icons.text_snippet_outlined,
                    semanticLabel: 'How keywords match',
                    options: [
                      for (final style in AutomationMatchStyle.values)
                        GlassDropdownOption(style, style.label),
                    ],
                    onChanged: (value) => setState(() => _matchStyle = value),
                  ),
                ),
                AppSwitchListTile(
                  key: const ValueKey('workflow-case-sensitive'),
                  icon: Icons.text_fields_rounded,
                  title: const Text('Match case'),
                  subtitle: const Text('“Uber” will not match “UBER”'),
                  value: _caseSensitive,
                  onChanged: (value) => setState(() => _caseSensitive = value),
                ),
                AppSwitchListTile(
                  key: const ValueKey('workflow-whole-word'),
                  icon: Icons.space_bar_rounded,
                  title: const Text('Whole words only'),
                  subtitle: const Text('“gas” will not match “Vegas”'),
                  value: _wholeWord,
                  onChanged: (value) => setState(() => _wholeWord = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Only if',
            subtitle: 'Pick several of each. Subcategories are included.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ScopeRow(
                  key: const ValueKey('workflow-accounts'),
                  icon: Icons.account_balance_wallet_outlined,
                  title: 'Accounts',
                  value: _summary(accountNames(_accountIds), 'Any account'),
                  active: _accountIds.isNotEmpty,
                  onTap: () => _pickAccounts(state, exclude: false),
                  onClear: () => setState(() => _accountIds = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-exclude-accounts'),
                  icon: Icons.block_rounded,
                  title: 'Skip accounts',
                  value: _summary(accountNames(_excludeAccountIds), 'None'),
                  active: _excludeAccountIds.isNotEmpty,
                  negative: true,
                  onTap: () => _pickAccounts(state, exclude: true),
                  onClear: () => setState(() => _excludeAccountIds = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-categories'),
                  icon: Icons.category_outlined,
                  title: 'Categories',
                  value: _summary(categoryNames(_categoryIds), 'Any category'),
                  active: _categoryIds.isNotEmpty,
                  onTap: () => _pickCategories(state, exclude: false),
                  onClear: () => setState(() => _categoryIds = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-exclude-categories'),
                  icon: Icons.block_rounded,
                  title: 'Skip categories',
                  value: _summary(categoryNames(_excludeCategoryIds), 'None'),
                  active: _excludeCategoryIds.isNotEmpty,
                  negative: true,
                  onTap: () => _pickCategories(state, exclude: true),
                  onClear: () => setState(() => _excludeCategoryIds = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-any-tags'),
                  icon: Icons.sell_outlined,
                  title: 'Has any tag',
                  value: _anyTags.isEmpty ? 'Any tags' : tagNames(_anyTags),
                  active: _anyTags.isNotEmpty,
                  onTap: () => _pickConditionTags(state, exclude: false),
                  onClear: () => setState(() => _anyTags = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-exclude-tags'),
                  icon: Icons.block_rounded,
                  title: 'Skip tags',
                  value: _excludeTags.isEmpty ? 'None' : tagNames(_excludeTags),
                  active: _excludeTags.isNotEmpty,
                  negative: true,
                  onTap: () => _pickConditionTags(state, exclude: true),
                  onClear: () => setState(() => _excludeTags = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-sources'),
                  icon: Icons.input_rounded,
                  title: 'Came from',
                  value: _summary([
                    for (final source in _sources) source.label,
                  ], 'Anywhere'),
                  active: _sources.isNotEmpty,
                  onTap: _pickSources,
                  onClear: () => setState(() => _sources = []),
                ),
                _ScopeRow(
                  key: const ValueKey('workflow-dates'),
                  icon: Icons.date_range_outlined,
                  title: 'Dated',
                  value: _dateSummary(state),
                  active: _activeFrom != null || _activeUntil != null,
                  onTap: _pickDates,
                  onClear: () => setState(() {
                    _activeFrom = null;
                    _activeUntil = null;
                  }),
                ),
                const SizedBox(height: AppSpacing.xs),
                _WeekdayPicker(
                  selected: _weekdays,
                  onChanged: (days) => setState(() => _weekdays = days),
                ),
                AppSwitchListTile(
                  key: const ValueKey('workflow-foreign'),
                  icon: Icons.language_rounded,
                  title: const Text('Foreign currency only'),
                  subtitle: Text(
                    'Paid in anything but ${state.preferences.baseCurrency}',
                  ),
                  value: _foreignCurrencyOnly,
                  onChanged: (value) =>
                      setState(() => _foreignCurrencyOnly = value),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('workflow-min-amount'),
                        controller: _minAmount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Min',
                          helperText: 'Optional',
                          suffixText: state.preferences.baseCurrency,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('workflow-max-amount'),
                        controller: _maxAmount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Max',
                          helperText: 'Optional',
                          suffixText: state.preferences.baseCurrency,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Then',
            subtitle: 'Pick one or more changes',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('workflow-tags'),
                  controller: _tags,
                  decoration: const InputDecoration(
                    labelText: 'Add tags',
                    hintText: 'travel, work',
                    helperText: 'Separate with commas',
                  ),
                ),
                _TokenWrap(tokens: _tagList, icon: Icons.sell_outlined),
                const SizedBox(height: AppSpacing.sm),
                _ScopeRow(
                  key: const ValueKey('workflow-remove-tags'),
                  icon: Icons.label_off_outlined,
                  title: 'Remove tags',
                  value: _removeTags.isEmpty ? 'None' : tagNames(_removeTags),
                  active: _removeTags.isNotEmpty,
                  negative: true,
                  onTap: () => _pickRemoveTags(state),
                  onClear: () => setState(() => _removeTags = []),
                ),
                const SizedBox(height: AppSpacing.sm),
                PremiumRow(
                  key: const ValueKey('workflow-category'),
                  icon: category == null
                      ? Icons.category_outlined
                      : categoryIcon(category),
                  iconColor: category?.color,
                  title: category == null ? 'Set category' : category.name,
                  subtitle: category == null
                      ? 'Leave the category as it is'
                      : categoryPath(state, category),
                  trailing: category == null
                      ? null
                      : HeaderIconButton(
                          icon: Icons.close_rounded,
                          tooltip: 'Clear category',
                          semanticLabel: 'Clear category',
                          onPressed: () => setState(() => _categoryId = null),
                        ),
                  onTap: () => _chooseCategory(state),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  key: const ValueKey('workflow-rename'),
                  controller: _rename,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Rename to (optional)',
                    hintText: 'Swiggy',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  key: const ValueKey('workflow-note'),
                  controller: _note,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Add a note (optional)',
                    hintText: 'Claim from office',
                    helperText: 'Added once, after any existing note',
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                AppSwitchListTile(
                  key: const ValueKey('workflow-tax'),
                  icon: Icons.receipt_long_outlined,
                  title: const Text('Mark tax-deductible'),
                  value: _markTaxDeductible,
                  onChanged: (value) =>
                      setState(() => _markTaxDeductible = value),
                ),
                AppSwitchListTile(
                  key: const ValueKey('workflow-reimbursable'),
                  icon: Icons.currency_exchange_rounded,
                  title: const Text('Mark reimbursable'),
                  value: _markReimbursable,
                  onChanged: (value) =>
                      setState(() => _markReimbursable = value),
                ),
                AppSwitchListTile(
                  key: const ValueKey('workflow-exclude'),
                  icon: Icons.visibility_off_outlined,
                  title: const Text('Keep out of reports'),
                  value: _excludeFromReports,
                  onChanged: (value) =>
                      setState(() => _excludeFromReports = value),
                ),
              ],
            ),
          ),
          if (category != null && _typeFilter == AutomationTypeFilter.any) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'The category is only set on ${category.kind == 'income' ? 'income' : 'expenses'}, '
              'since categories belong to one type.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _PreviewCard(state: state, rule: draft, preview: preview),
          const SizedBox(height: AppSpacing.md),
          AppGroupedSection(
            children: [
              AppGroupedTile.toggle(
                key: const ValueKey('workflow-enabled'),
                leading: const Icon(Icons.bolt_outlined),
                title: const Text('Run on new records'),
                subtitle: const Text('Pause to keep the rule without using it'),
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
              AppGroupedTile.toggle(
                key: const ValueKey('workflow-stop'),
                leading: const Icon(Icons.front_hand_outlined),
                title: const Text('Stop other automations'),
                subtitle: const Text(
                  'Rules below this one skip records it changes',
                ),
                value: _stopProcessing,
                onChanged: (value) => setState(() => _stopProcessing = value),
              ),
              if (_isNew)
                AppGroupedTile.toggle(
                  key: const ValueKey('workflow-apply-existing'),
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('Also update existing records'),
                  subtitle: Text(
                    preview.isEmpty
                        ? 'Nothing to change right now'
                        : 'Applies to ${_records(preview.length)} on save',
                  ),
                  value: _applyToExisting && _enabled,
                  onChanged: _enabled
                      ? (value) => setState(() => _applyToExisting = value)
                      : null,
                ),
            ],
          ),
          if (!_isNew) ...[
            const SizedBox(height: AppSpacing.md),
            AppActionButton(
              key: const ValueKey('workflow-run-existing'),
              label: preview.isEmpty
                  ? 'Run on existing records'
                  : 'Update ${_records(preview.length)} now',
              icon: Icons.play_arrow_rounded,
              onPressed: preview.isEmpty ? null : () => _runOnExisting(state),
              enabled: preview.isNotEmpty,
            ),
          ],
        ],
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          child,
        ],
      ),
    );
  }
}

/// Seven day toggles. Nothing selected means "any day".
class _WeekdayPicker extends StatelessWidget {
  const _WeekdayPicker({required this.selected, required this.onChanged});

  final List<int> selected;
  final ValueChanged<List<int>> onChanged;

  static const _fullNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            selected.isEmpty ? 'On any day' : 'Only on these days',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: selected.isEmpty
                  ? scheme.onSurfaceVariant
                  : scheme.primary,
              fontWeight: selected.isEmpty ? null : FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              for (var day = 1; day <= 7; day++) ...[
                if (day > 1) const SizedBox(width: AppSpacing.xxs),
                Expanded(child: _dayToggle(context, day)),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _dayToggle(BuildContext context, int day) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = selected.contains(day);
    return Semantics(
      button: true,
      toggled: on,
      label: _fullNames[day - 1],
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('workflow-weekday-$day'),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        onTap: () {
          final next = on
              ? selected.where((d) => d != day).toList()
              : ([...selected, day]..sort());
          onChanged(next);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Text(
            kAutomationWeekdayLabels[day - 1].substring(0, 2),
            maxLines: 1,
            style: theme.textTheme.labelMedium?.copyWith(
              color: on ? scheme.onPrimary : scheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _ScopeRow extends StatelessWidget {
  const _ScopeRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.active,
    required this.onTap,
    required this.onClear,
    this.negative = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String value;
  final bool active;
  final bool negative;
  final VoidCallback onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tone = negative ? scheme.error : scheme.primary;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.xs,
            horizontal: AppSpacing.xs,
          ),
          child: Row(
            children: [
              IconBubble(
                icon: icon,
                compact: true,
                color: active ? tone : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxxs),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: active ? tone : scheme.onSurfaceVariant,
                        fontWeight: active ? FontWeight.w700 : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              if (active)
                HeaderIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Clear $title',
                  semanticLabel: 'Clear $title',
                  onPressed: onClear,
                )
              else
                Icon(
                  Icons.chevron_right_rounded,
                  color: scheme.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TokenWrap extends StatelessWidget {
  const _TokenWrap({
    required this.tokens,
    required this.icon,
    this.negative = false,
  });

  final List<String> tokens;
  final IconData icon;
  final bool negative;

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tone = negative ? scheme.error : scheme.primary;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Wrap(
        spacing: AppSpacing.xxs,
        runSpacing: AppSpacing.xxs,
        children: [
          for (final token in tokens)
            DecoratedBox(
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: tone),
                    const SizedBox(width: AppSpacing.xxs),
                    Flexible(
                      child: Text(
                        token,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tone,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.state,
    required this.rule,
    required this.preview,
  });

  final LedgerState state;
  final AutomationRule rule;
  final List<TransactionRecord> preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final String subtitle;
    if (!rule.hasCondition) {
      subtitle = 'Add a condition to see what it would change';
    } else if (!rule.hasAction) {
      subtitle = 'Choose an action to see what it would change';
    } else if (preview.isEmpty) {
      subtitle = 'No existing records would change';
    } else {
      subtitle = preview.length == 1
          ? '1 existing record would change'
          : '${preview.length} existing records would change';
    }
    final sorted = [...preview]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return SectionCard(
      key: const ValueKey('workflow-preview'),
      title: 'Preview',
      subtitle: subtitle,
      child: sorted.isEmpty
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final record in sorted.take(3))
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Row(
                      children: [
                        Icon(
                          transactionIcon(record),
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            record.name ?? transactionTypeLabel(record.type),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          formatLedgerDate(
                            record.occurredAt,
                            state.preferences.locale,
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (sorted.length > 3)
                  Text(
                    '+ ${sorted.length - 3} more',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
    );
  }
}
