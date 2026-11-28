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
import '../common/category_hierarchy_picker.dart';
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
  static const _anyAccount = '';

  final _name = TextEditingController();
  final _keywords = TextEditingController();
  final _tags = TextEditingController();
  final _rename = TextEditingController();
  final _minAmount = TextEditingController();

  late final String _id;
  AutomationRule? _existing;
  var _enabled = true;
  var _caseSensitive = false;
  var _wholeWord = false;
  var _matchField = AutomationMatchField.any;
  var _typeFilter = AutomationTypeFilter.any;
  String? _accountId;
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
    _tags.text = rule.addTags.join(', ');
    _rename.text = rule.renameTo ?? '';
    _minAmount.text = rule.minAmountMinor == null
        ? ''
        : _minorToText(rule.minAmountMinor!, digits);
    _enabled = rule.enabled;
    _caseSensitive = rule.caseSensitive;
    _wholeWord = rule.wholeWord;
    _matchField = rule.matchField;
    _typeFilter = rule.typeFilter;
    _accountId = rule.accountId;
    _categoryId = rule.categoryId;
    _excludeFromReports = rule.excludeFromReports;
    _markReimbursable = rule.markReimbursable;
    _markTaxDeductible = rule.markTaxDeductible;
    for (final controller in [_keywords, _tags, _rename, _minAmount]) {
      controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _keywords, _tags, _rename, _minAmount]) {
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

  int? _parsedMinAmount(LedgerState state) {
    final text = _minAmount.text.trim();
    if (text.isEmpty) return null;
    final value = parseDecimalMinorUnits(
      text,
      minorUnits(state.preferences.baseCurrency),
    );
    return value?.abs();
  }

  AutomationRule _draft(LedgerState state) {
    final minAmount = _parsedMinAmount(state);
    final rename = _rename.text.trim();
    return AutomationRule(
      id: _id,
      name: _name.text.trim(),
      enabled: _enabled,
      keywords: splitAutomationList(_keywords.text),
      caseSensitive: _caseSensitive,
      wholeWord: _wholeWord,
      matchField: _matchField,
      typeFilter: _typeFilter,
      accountId: _accountId,
      minAmountMinor: minAmount == null || minAmount == 0 ? null : minAmount,
      addTags: _tagList,
      categoryId: _categoryId,
      renameTo: rename.isEmpty ? null : rename,
      excludeFromReports: _excludeFromReports,
      markReimbursable: _markReimbursable,
      markTaxDeductible: _markTaxDeductible,
    );
  }

  String? _validate(LedgerState state, AutomationRule rule) {
    if (rule.name.isEmpty) return 'Give the automation a name.';
    if (_minAmount.text.trim().isNotEmpty && _parsedMinAmount(state) == null) {
      return 'Enter the minimum amount as a number.';
    }
    if (!rule.hasCondition) {
      return 'Add a keyword, an account or a minimum amount to match.';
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

  Future<void> _chooseCategory(LedgerState state) async {
    final picked = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: _categoryId,
      title: 'Set category',
    );
    if (picked != null && mounted) setState(() => _categoryId = picked);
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
    final accounts = sortAccounts(
      state.accounts.where((a) => !a.isDeleted && !a.isArchived),
    );
    final category = categoryById(state, _categoryId);
    return RouteScaffold(
      title: _isNew ? 'New automation' : existing!.name,
      actions: [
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
            subtitle: 'Matches if it contains any keyword',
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
                  label: 'Account',
                  child: GlassDropdownPill<String>(
                    key: const ValueKey('workflow-account'),
                    value: _accountId ?? _anyAccount,
                    icon: Icons.account_balance_wallet_outlined,
                    semanticLabel: 'Account',
                    options: [
                      const GlassDropdownOption(_anyAccount, 'Any account'),
                      for (final account in accounts)
                        GlassDropdownOption(
                          account.id,
                          account.name,
                          icon: accountIcon(account),
                        ),
                    ],
                    onChanged: (value) => setState(
                      () => _accountId = value == _anyAccount ? null : value,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  key: const ValueKey('workflow-min-amount'),
                  controller: _minAmount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Minimum amount',
                    helperText: 'Optional',
                    suffixText: state.preferences.baseCurrency,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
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

class _TokenWrap extends StatelessWidget {
  const _TokenWrap({required this.tokens, required this.icon});

  final List<String> tokens;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Wrap(
        spacing: AppSpacing.xxs,
        runSpacing: AppSpacing.xxs,
        children: [
          for (final token in tokens)
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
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
                    Icon(icon, size: 14, color: scheme.primary),
                    const SizedBox(width: AppSpacing.xxs),
                    Flexible(
                      child: Text(
                        token,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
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
      subtitle = 'Add a keyword to see what it would change';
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
