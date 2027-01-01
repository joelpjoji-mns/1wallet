import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/budget_selectors.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../common/category_hierarchy_picker.dart';
import '../common/minor_units_input.dart';
import '../common/route_scaffold.dart';
import 'budgets_screen.dart';

/// Creates or edits one monthly budget. [budgetId] is null for a new budget,
/// which may start on [initialCategoryId].
class BudgetEditorScreen extends ConsumerStatefulWidget {
  const BudgetEditorScreen({super.key, this.budgetId, this.initialCategoryId});

  final String? budgetId;
  final String? initialCategoryId;

  @override
  ConsumerState<BudgetEditorScreen> createState() => _BudgetEditorScreenState();
}

class _BudgetEditorScreenState extends ConsumerState<BudgetEditorScreen> {
  final _limit = TextEditingController();
  Budget? _existing;
  String? _categoryId;
  var _overall = false;
  var _rollover = false;
  var _saving = false;
  String? _error;

  bool get _isNew => widget.budgetId == null;

  @override
  void initState() {
    super.initState();
    final state = ref.read(ledgerProvider);
    final existing = state.budgets
        .where((budget) => budget.id == widget.budgetId)
        .firstOrNull;
    _existing = existing;
    if (existing != null) {
      _categoryId = existing.categoryId;
      _overall = existing.isOverall;
      _rollover = existing.rollover;
      _limit.text = minorUnitsInputText(existing.limitMinor, existing.currency);
    } else if (categoryById(state, widget.initialCategoryId) != null) {
      _categoryId = widget.initialCategoryId;
    }
    _limit.addListener(_refresh);
  }

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  void _refresh() => setState(() => _error = null);

  String _currency(LedgerState state) =>
      _existing?.currency ?? state.preferences.baseCurrency.toUpperCase();

  Future<void> _chooseCategory(LedgerState state) async {
    final picked = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: _categoryId,
      title: 'Budget category',
    );
    if (picked != null && mounted) {
      setState(() {
        _categoryId = picked;
        _error = null;
      });
    }
  }

  String? _validate(LedgerState state, int? limit) {
    if (!_overall) {
      final category = categoryById(state, _categoryId);
      if (category == null) return 'Choose a category for this budget.';
      if (category.kind == 'income') {
        return 'Budgets track spending. Choose an expense category.';
      }
    }
    if (limit == null) return 'Enter the monthly limit as a number.';
    if (limit <= 0) return 'Enter a monthly limit above zero.';
    return null;
  }

  Future<void> _save() async {
    final state = ref.read(ledgerProvider);
    final limit = parseMinorUnitsInput(_limit.text, _currency(state));
    final error = _validate(state, limit);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(ledgerProvider.notifier)
          .upsertBudget(
            id: _existing?.id,
            categoryId: _overall ? null : _categoryId,
            limitMinor: limit!,
            rollover: _rollover,
          );
      if (!mounted) return;
      context.pop();
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _error = '${error.message}');
    } catch (error, stack) {
      debugPrintStack(
        label: 'Budget save failed: ${error.runtimeType}',
        stackTrace: stack,
      );
      if (mounted) {
        setState(() => _error = 'Could not save this budget. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete(LedgerState state, Budget budget) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete this budget?',
      message:
          'The ${budgetLabel(state, budget)} limit is removed. Your records '
          'are not changed.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline_rounded,
      confirmKey: const ValueKey('confirm-delete-budget'),
    );
    if (!confirmed || !mounted) return;
    await ref.read(ledgerProvider.notifier).deleteBudget(budget.id);
    if (!mounted) return;
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final existing = _existing;
    if (!_isNew && existing == null) {
      return const RouteScaffold(
        title: 'Budget',
        child: EmptyState(
          icon: Icons.pie_chart_outline_rounded,
          title: 'Budget not found',
          body: 'It may have been deleted on another device.',
        ),
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final currency = _currency(state);
    final category = categoryById(state, _categoryId);
    final hasOverall = state.budgets.any(
      (budget) => budget.isOverall && budget.id != existing?.id,
    );
    final limit = parseMinorUnitsInput(_limit.text, currency);
    final now = DateTime.now();
    final draft = (!_overall && category == null)
        ? null
        : Budget(
            id: existing?.id ?? '__draft__',
            categoryId: _overall ? null : category!.id,
            limitMinor: limit ?? 0,
            currency: currency,
            rollover: _rollover,
            createdAt: existing?.createdAt ?? now,
          );
    return RouteScaffold(
      title: _isNew ? 'New budget' : budgetLabel(state, existing!),
      actions: [
        if (existing != null)
          HeaderIconButton(
            key: const ValueKey('budget-delete'),
            icon: Icons.delete_outline_rounded,
            tooltip: 'Delete budget',
            semanticLabel: 'Delete budget',
            destructive: true,
            onPressed: _saving ? null : () => _delete(state, existing),
          ),
        HeaderSaveAction(isSaving: _saving, onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                key: const ValueKey('budget-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          AppGroupedSection(
            header: 'Applies to',
            children: [
              AppGroupedTile.toggle(
                key: const ValueKey('budget-overall'),
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('All spending'),
                subtitle: Text(
                  hasOverall && !_overall
                      ? 'You already have an overall budget'
                      : 'One limit for every expense',
                ),
                value: _overall,
                onChanged: hasOverall && !_overall
                    ? null
                    : (value) => setState(() {
                        _overall = value;
                        _error = null;
                      }),
              ),
            ],
          ),
          if (!_overall) ...[
            const SizedBox(height: AppSpacing.sm),
            PremiumRow(
              key: const ValueKey('budget-category'),
              icon: category == null
                  ? Icons.category_outlined
                  : categoryIcon(category),
              iconColor: category?.color,
              title: category?.name ?? 'Choose category',
              subtitle: category == null
                  ? 'Subcategories count towards it too'
                  : categoryPath(state, category),
              onTap: () => _chooseCategory(state),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const ValueKey('budget-limit'),
            controller: _limit,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Monthly limit',
              suffixText: currency,
              helperText: 'Spending in other currencies is converted',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSwitchListTile(
            key: const ValueKey('budget-rollover'),
            icon: Icons.redo_rounded,
            title: const Text('Roll over'),
            subtitle: const Text(
              'Unspent money adds to next month; overspending takes from it',
            ),
            value: _rollover,
            onChanged: (value) => setState(() => _rollover = value),
          ),
          if (draft != null) ...[
            const SizedBox(height: AppSpacing.md),
            _BudgetPreview(state: state, budget: draft, now: now),
          ],
        ],
      ),
    );
  }
}

class _BudgetPreview extends StatelessWidget {
  const _BudgetPreview({
    required this.state,
    required this.budget,
    required this.now,
  });

  final LedgerState state;
  final Budget budget;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final status = budgetMonthStatus(state, budget, now);
    var lastThree = 0;
    for (var back = 1; back <= 3; back++) {
      lastThree += budgetSpentMinor(
        state,
        budget,
        DateTime(now.year, now.month - back),
      );
    }
    String money(int minor) => formatMinorUnits(state, minor, budget.currency);
    return SectionCard(
      title: budgetMonthLabel(now, state.preferences.locale),
      subtitle: 'How this limit looks right now',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (budget.limitMinor > 0) ...[
            BudgetProgressBar(status: status),
            const SizedBox(height: AppSpacing.sm),
          ],
          AppMetricRow(
            children: [
              MetricTile(
                key: const ValueKey('budget-preview-spent'),
                label: 'Spent',
                value: money(status.spentMinor),
                icon: Icons.shopping_bag_outlined,
                compact: true,
              ),
              MetricTile(
                label: 'Monthly average',
                value: money(lastThree ~/ 3),
                icon: Icons.insights_rounded,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'The average covers the last three full months.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
