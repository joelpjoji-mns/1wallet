import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/goal_selectors.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/currency_picker.dart';
import '../../widgets/privacy_text.dart';
import '../common/full_screen_picker.dart';
import '../common/minor_units_input.dart';
import '../common/route_scaffold.dart';
import 'goals_screen.dart';

/// Creates or edits a savings goal. [goalId] is null for a new goal.
class GoalEditorScreen extends ConsumerStatefulWidget {
  const GoalEditorScreen({super.key, this.goalId});

  final String? goalId;

  @override
  ConsumerState<GoalEditorScreen> createState() => _GoalEditorScreenState();
}

class _GoalEditorScreenState extends ConsumerState<GoalEditorScreen> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  final _notes = TextEditingController();
  final _startingAmount = TextEditingController();
  final _contributionAmount = TextEditingController();
  final _contributionNote = TextEditingController();
  late String _currency;
  DateTime? _targetDate;
  String? _linkedAccountId;
  DateTime _contributionDate = DateTime.now();
  var _saving = false;
  String? _error;
  String? _contributionError;

  bool get _isNew => widget.goalId == null;

  Goal? _goal(LedgerState state) =>
      state.goals.where((goal) => goal.id == widget.goalId).firstOrNull;

  @override
  void initState() {
    super.initState();
    final state = ref.read(ledgerProvider);
    final goal = _goal(state);
    _currency = (goal?.currency ?? state.preferences.baseCurrency)
        .toUpperCase();
    if (goal != null) {
      _name.text = goal.name;
      _target.text = minorUnitsInputText(goal.targetMinor, goal.currency);
      _notes.text = goal.notes ?? '';
      _targetDate = goal.targetDate;
      _linkedAccountId = goal.linkedAccountId;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _notes.dispose();
    _startingAmount.dispose();
    _contributionAmount.dispose();
    _contributionNote.dispose();
    super.dispose();
  }

  String _dateLabel(LedgerState state, DateTime date) =>
      goalDateLabel(date, state.preferences.locale);

  Future<void> _chooseCurrency(LedgerState state) async {
    final picked = await showCurrencyPicker(
      context: context,
      state: state,
      selectedValue: _currency,
    );
    if (picked != null && mounted) setState(() => _currency = picked);
  }

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final initial = _targetDate ?? DateTime(now.year + 1, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _targetDate = picked);
  }

  Future<void> _chooseSource(LedgerState state) async {
    const manual = '';
    final accounts = goalLinkableAccounts(state);
    final current = accountById(state, _linkedAccountId);
    final picked = await showFullScreenPicker<String>(
      context: context,
      title: 'Track progress with',
      selectedValue: _linkedAccountId ?? manual,
      options: [
        const PickerOption(
          value: manual,
          title: 'Money I add myself',
          subtitle: 'Record each amount you put aside',
          icon: Icons.savings_outlined,
        ),
        for (final account in [
          ...accounts,
          if (current != null && !accounts.contains(current)) current,
        ])
          PickerOption(
            value: account.id,
            title: account.name,
            subtitle: 'Progress follows this balance · ${account.currency}',
            icon: accountIcon(account),
            iconColor: account.color,
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      _linkedAccountId = picked.isEmpty ? null : picked;
      final account = accountById(state, _linkedAccountId);
      if (_isNew && account != null && _target.text.trim().isEmpty) {
        _currency = account.currency.toUpperCase();
      }
      _error = null;
    });
  }

  Future<void> _save() async {
    final target = parseMinorUnitsInput(_target.text, _currency);
    final starting = parseMinorUnitsInput(_startingAmount.text, _currency);
    final error = _name.text.trim().isEmpty
        ? 'Enter a goal name.'
        : target == null || target <= 0
        ? 'Enter a target amount above zero.'
        : starting == null || starting < 0
        ? 'Enter the amount already saved as a number, or leave it empty.'
        : null;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final controller = ref.read(ledgerProvider.notifier);
    try {
      await controller.upsertGoal(
        id: widget.goalId,
        name: _name.text,
        targetMinor: target!,
        currency: _currency,
        targetDate: _targetDate,
        linkedAccountId: _linkedAccountId,
        notes: _notes.text,
        initialContributionMinor: _isNew && _linkedAccountId == null
            ? starting!
            : 0,
      );
      if (!mounted) return;
      context.pop();
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _error = '${error.message}');
    } catch (error, stack) {
      debugPrintStack(
        label: 'Goal save failed: ${error.runtimeType}',
        stackTrace: stack,
      );
      if (mounted) {
        setState(() => _error = 'Could not save this goal. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addContribution(Goal goal, {required bool withdraw}) async {
    final amount = parseMinorUnitsInput(
      _contributionAmount.text,
      goal.currency,
    );
    if (amount == null || amount <= 0) {
      setState(() => _contributionError = 'Enter an amount above zero.');
      return;
    }
    try {
      await ref
          .read(ledgerProvider.notifier)
          .addGoalContribution(
            goal.id,
            amountMinor: withdraw ? -amount : amount,
            date: _contributionDate,
            note: _contributionNote.text,
          );
      if (!mounted) return;
      setState(() {
        _contributionAmount.clear();
        _contributionNote.clear();
        _contributionDate = DateTime.now();
        _contributionError = null;
      });
    } on StateError catch (error) {
      if (mounted) setState(() => _contributionError = error.message);
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _contributionError = '${error.message}');
    }
  }

  Future<void> _chooseContributionDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _contributionDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) setState(() => _contributionDate = picked);
  }

  Future<void> _delete(Goal goal) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Delete this goal?',
      message:
          '"${goal.name}" and the amounts recorded for it are removed. '
          'Accounts and records are not changed.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline_rounded,
      confirmKey: const ValueKey('confirm-delete-goal'),
    );
    if (!confirmed || !mounted) return;
    await ref.read(ledgerProvider.notifier).deleteGoal(goal.id);
    if (!mounted) return;
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final goal = _goal(state);
    if (!_isNew && goal == null) {
      return const RouteScaffold(
        title: 'Goal',
        child: EmptyState(
          icon: Icons.savings_outlined,
          title: 'Goal not found',
          body: 'It may have been deleted on another device.',
        ),
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final linked = accountById(state, _linkedAccountId);
    return RouteScaffold(
      title: goal?.name ?? 'New goal',
      actions: [
        if (goal != null)
          HeaderIconButton(
            key: const ValueKey('goal-delete'),
            icon: Icons.delete_outline_rounded,
            tooltip: 'Delete goal',
            semanticLabel: 'Delete goal',
            destructive: true,
            onPressed: _saving ? null : () => _delete(goal),
          ),
        HeaderSaveAction(isSaving: _saving, onPressed: _save),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (goal != null) ...[
            _GoalProgressCard(state: state, goal: goal),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                key: const ValueKey('goal-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          TextFormField(
            key: const ValueKey('goal-name'),
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Goal name',
              hintText: 'Emergency fund, holiday, new laptop…',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const ValueKey('goal-target'),
            controller: _target,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Target amount',
              suffixText: _currency,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          PremiumRow(
            key: const ValueKey('goal-currency'),
            icon: Icons.currency_exchange_rounded,
            title: 'Currency',
            subtitle: linked != null && linked.currency != _currency
                ? 'The ${linked.currency} balance is converted'
                : null,
            meta: _currency,
            onTap: () => _chooseCurrency(state),
          ),
          PremiumRow(
            key: const ValueKey('goal-date'),
            icon: Icons.event_outlined,
            title: 'Target date',
            meta: _targetDate == null
                ? 'Optional'
                : _dateLabel(state, _targetDate!),
            onTap: _chooseDate,
          ),
          if (_targetDate != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('goal-date-clear'),
                style: AppButtonStyles.compact(context),
                onPressed: () => setState(() => _targetDate = null),
                child: AppButtonLabel(
                  icon: Icons.event_busy_outlined,
                  label: 'No target date',
                ),
              ),
            ),
          PremiumRow(
            key: const ValueKey('goal-source'),
            icon: linked == null ? Icons.savings_outlined : accountIcon(linked),
            iconColor: linked?.color,
            title: 'Track progress with',
            subtitle: linked?.name ?? 'Money I add myself',
            onTap: () => _chooseSource(state),
          ),
          if (_isNew && _linkedAccountId == null) ...[
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              key: const ValueKey('goal-starting-amount'),
              controller: _startingAmount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Already saved',
                helperText: 'Optional',
                suffixText: _currency,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const ValueKey('goal-notes'),
            controller: _notes,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
          if (goal != null && goal.linkedAccountId == null) ...[
            const SizedBox(height: AppSpacing.lg),
            _contributionsSection(state, goal),
          ],
          if (goal != null) ...[
            const SizedBox(height: AppSpacing.md),
            AppSwitchListTile(
              key: const ValueKey('goal-achieved'),
              icon: Icons.emoji_events_outlined,
              title: const Text('Achieved'),
              subtitle: Text(
                goal.isAchieved
                    ? 'Marked ${_dateLabel(state, goal.achievedAt!)}'
                    : 'Move it to your achieved goals',
              ),
              value: goal.isAchieved,
              onChanged: (value) => ref
                  .read(ledgerProvider.notifier)
                  .setGoalAchieved(goal.id, value),
            ),
          ],
        ],
      ),
    );
  }

  Widget _contributionsSection(LedgerState state, Goal goal) {
    final theme = Theme.of(context);
    final items = [...goal.contributions]
      ..sort((a, b) => b.date.compareTo(a.date));
    String money(int minor) => formatMinorUnits(state, minor, goal.currency);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Add money',
          subtitle: 'Saved straight away',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('goal-contribution-amount'),
                controller: _contributionAmount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() => _contributionError = null),
                decoration: InputDecoration(
                  labelText: 'Amount',
                  suffixText: goal.currency,
                  errorText: _contributionError,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                key: const ValueKey('goal-contribution-note'),
                controller: _contributionNote,
                decoration: const InputDecoration(labelText: 'Note'),
              ),
              PremiumRow(
                key: const ValueKey('goal-contribution-date'),
                icon: Icons.event_outlined,
                title: 'Date',
                meta: _dateLabel(state, _contributionDate),
                compact: true,
                onTap: _chooseContributionDate,
              ),
              const SizedBox(height: AppSpacing.sm),
              AppActionGroup(
                children: [
                  AppActionButton(
                    key: const ValueKey('goal-contribution-add'),
                    label: 'Add',
                    icon: Icons.add_rounded,
                    prominent: true,
                    onPressed: () => _addContribution(goal, withdraw: false),
                  ),
                  AppActionButton(
                    key: const ValueKey('goal-contribution-withdraw'),
                    label: 'Take out',
                    icon: Icons.remove_rounded,
                    onPressed: () => _addContribution(goal, withdraw: true),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (items.isEmpty)
          Text(
            'Nothing recorded yet.',
            key: const ValueKey('goal-contributions-empty'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          AppGroupedSection(
            header: 'History',
            children: [
              for (final (index, item) in items.indexed) ...[
                if (index > 0) const GlassDivider(),
                AppGroupedTile(
                  key: ValueKey('goal-contribution-${item.id}'),
                  leading: Icon(
                    item.amountMinor < 0
                        ? Icons.remove_circle_outline_rounded
                        : Icons.add_circle_outline_rounded,
                  ),
                  title: MaskedAmountText(
                    item.amountMinor < 0
                        ? 'Took out ${money(-item.amountMinor)}'
                        : 'Added ${money(item.amountMinor)}',
                  ),
                  subtitle: Text(
                    [
                      _dateLabel(state, item.date),
                      if (item.note != null) item.note!,
                    ].join(' · '),
                  ),
                  trailing: HeaderIconButton(
                    key: ValueKey('goal-contribution-remove-${item.id}'),
                    icon: Icons.close_rounded,
                    tooltip: 'Remove',
                    semanticLabel: 'Remove this amount',
                    onPressed: () => ref
                        .read(ledgerProvider.notifier)
                        .removeGoalContribution(goal.id, item.id),
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

class _GoalProgressCard extends StatelessWidget {
  const _GoalProgressCard({required this.state, required this.goal});

  final LedgerState state;
  final Goal goal;

  @override
  Widget build(BuildContext context) {
    final progress = goalProgress(state, goal);
    final pace = goalPaceText(state, progress);
    String money(int minor) => formatMinorUnits(state, minor, goal.currency);
    return SectionCard(
      key: const ValueKey('goal-progress-card'),
      title: 'Progress',
      subtitle: '${progress.percent}% saved',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GoalProgressBar(progress: progress),
          const SizedBox(height: AppSpacing.sm),
          AppMetricRow(
            children: [
              MetricTile(
                label: 'Saved',
                value: money(progress.savedMinor),
                icon: Icons.savings_outlined,
                tone: MetricTone.positive,
                compact: true,
              ),
              MetricTile(
                label: 'To go',
                value: money(progress.remainingMinor),
                icon: Icons.flag_outlined,
                compact: true,
              ),
            ],
          ),
          if (pace != null) ...[
            const SizedBox(height: AppSpacing.xs),
            MaskedAmountText(pace, key: const ValueKey('goal-pace')),
          ],
          if (progress.isLinkMissing)
            Text(
              'The linked account was removed. Choose another account or '
              'record amounts yourself.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }
}
