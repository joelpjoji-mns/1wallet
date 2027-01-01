import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';

import '../common/route_scaffold.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../utils/recurrence_utils.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/currency_picker.dart';
import '../../utils/date_range_utils.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/privacy_text.dart';
import '../common/category_hierarchy_picker.dart';
import '../common/full_screen_picker.dart';
import '../onboarding/contextual_discovery_hint.dart';
import '../onboarding/feature_discovery_guide.dart';
import '../transactions/transaction_row.dart';
import '../transactions/transactions_components.dart';

class RecurringScreen extends ConsumerWidget {
  const RecurringScreen({super.key, this.mode = 'overview', this.recordId});

  final String mode;
  final String? recordId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final scheduled = _orderedRecurringTransactions(
      scheduledTransactions(state),
    );
    final recurringHistory = _recurringHistoryTransactions(state);
    final selected = recordId == null
        ? null
        : state.transactions.firstWhereOrNull(
            (transaction) => transaction.id == recordId,
          );
    if (mode == 'new' || mode == 'edit') {
      return RecurringForm(recordId: recordId);
    }
    final listed = mode == 'past' ? recurringHistory : scheduled;

    final targetCurrency = state.preferences.displayCurrency;

    int plannedIncomeMinor = 0;
    int plannedExpenseMinor = 0;

    for (final t in listed) {
      if (t.status == 'paused') continue;
      if (t.recurrenceFrequency == 'once') continue;

      final moneyToConvert = t.originalAmount ?? t.amount;
      final converted = tryConvertMoney(state, moneyToConvert, targetCurrency);
      if (converted == null) continue;
      final amount = converted.amountMinor.abs();

      double monthlyMultiplier = 1.0;
      if (t.recurrenceFrequency == 'yearly') {
        monthlyMultiplier = 1 / 12;
      } else if (t.recurrenceFrequency == 'weekly') {
        monthlyMultiplier = 52 / 12;
      } else if (t.recurrenceFrequency == 'daily') {
        monthlyMultiplier = 365 / 12;
      }

      final interval = t.recurrenceInterval > 0 ? t.recurrenceInterval : 1;
      monthlyMultiplier = monthlyMultiplier / interval;

      // Handle multiple days per period
      if (t.recurrenceFrequency == 'weekly' &&
          t.recurrenceDaysOfWeek != null &&
          t.recurrenceDaysOfWeek!.isNotEmpty) {
        monthlyMultiplier *= t.recurrenceDaysOfWeek!.length;
      } else if (t.recurrenceFrequency == 'monthly' &&
          t.recurrenceDaysOfMonth != null &&
          t.recurrenceDaysOfMonth!.isNotEmpty) {
        monthlyMultiplier *= t.recurrenceDaysOfMonth!.length;
      }

      final normalizedAmount = (amount * monthlyMultiplier).round();

      if (incomeTypes.contains(t.type)) {
        plannedIncomeMinor += normalizedAmount;
      } else if (t.type != 'transfer') {
        plannedExpenseMinor += normalizedAmount;
      }
    }

    final netMinor = plannedIncomeMinor - plannedExpenseMinor;

    final displayIncome = Money(
      amountMinor: plannedIncomeMinor,
      currency: targetCurrency,
    );
    final displayExpense = Money(
      amountMinor: plannedExpenseMinor,
      currency: targetCurrency,
    );
    final displayNet = Money(amountMinor: netMinor, currency: targetCurrency);

    final incomeText = maskMoneyIfPrivate(
      state,
      formatMoney(displayIncome, state.preferences.locale),
    );
    final expenseText = maskMoneyIfPrivate(
      state,
      formatMoney(displayExpense, state.preferences.locale),
    );
    final netText = maskMoneyIfPrivate(
      state,
      formatMoney(displayNet, state.preferences.locale),
    );

    return RouteScaffold(
      discoveryFeature: 'planned-payments',
      title: switch (mode) {
        'new' => 'New recurring',
        'past' => 'Past recurring',
        'edit' => 'Edit recurring',
        _ when recordId != null => 'Planned detail',
        _ => 'Planned payments',
      },
      actions: [
        if (recordId != null &&
            mode != 'edit' &&
            mode != 'new' &&
            selected != null) ...[
          HeaderIconButton(
            icon: Icons.edit_rounded,
            semanticLabel: 'Edit recurring',
            onPressed: () => context.push('/recurring/${selected.id}/edit'),
          ),
          HeaderIconButton(
            icon: Icons.delete_outline_rounded,
            destructive: true,
            tooltip: 'Delete plan',
            semanticLabel: 'Delete plan',
            onPressed: () async {
              final confirm = await showAppConfirmDialog(
                context,
                title: 'Delete plan?',
                message: 'This will permanently delete this scheduled payment. Historical payments posted from this plan will not be deleted.',
                confirmLabel: 'Delete',
                destructive: true,
              );
              if (confirm) {
                await ref
                    .read(ledgerProvider.notifier)
                    .deleteTransaction(selected.id);
                if (context.mounted) {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/recurring');
                  }
                }
              }
            },
          ),
        ] else if (mode != 'edit' && mode != 'new' && mode != 'past')
          HeaderIconButton(
            icon: Icons.add_rounded,
            semanticLabel: 'New recurring',
            onPressed: () => context.push('/recurring/new'),
          ),
      ],
      child: Column(
        children: [
          if (recordId == null && mode == 'overview')
            const ContextualDiscoveryHint(
              feature: 'planned-payments',
              title: 'Plan recurring payments',
              message: 'Review upcoming activity and create recurring plans. Saving a plan adds scheduled records to your wallet.',
            ),
          if (recordId == null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: AppPanel(
                glass: true,
                padding: EdgeInsets.zero,
                radius: AppRadii.md,
                child: Material(
                  color: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: AppSpacing.xs,
                          runSpacing: AppSpacing.xs,
                          children: [
                            Text(
                              mode == 'past'
                                  ? 'Historical summary'
                                  : 'Planned summary',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                                vertical: AppSpacing.xxs,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primaryContainer,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                              ),
                              child: Text(
                                '${listed.length} item${listed.length == 1 ? '' : 's'}',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onPrimaryContainer,
                                    ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        MiniFlowRail(
                          income: incomeText,
                          expense: expenseText,
                          net: netText,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Gap(AppSpacing.lg),
          ],
          if (mode == 'new' || mode == 'edit')
            RecurringForm(recordId: recordId)
          else if (recordId != null)
            selected == null
                ? EmptyState(
                    icon: Icons.event_busy_outlined,
                    title: 'Planned record not found',
                    body: 'This scheduled record is not available in the local ledger.',
                    actionLabel: 'Back to plans',
                    onAction: () => context.push('/recurring'),
                  )
                : RecurringDetailView(transaction: selected)
          else if (listed.isEmpty)
            EmptyState(
              icon: mode == 'past'
                  ? Icons.history_rounded
                  : Icons.event_repeat_outlined,
              title: mode == 'past'
                  ? 'No posted recurring history yet'
                  : 'No planned payments yet',
              body: mode == 'past'
                  ? 'Posted recurring records will appear here once a scheduled item is completed.'
                  : 'Create a scheduled record to keep bills, transfers, and repayments on track.',
              actionLabel: mode == 'past' ? 'Back to plans' : 'Add plan',
              onAction: () => context.push(
                mode == 'past' ? '/recurring' : '/recurring/new',
              ),
            )
          else
            for (final transaction in listed) ...[
              if (mode == 'past')
                TransactionRow(
                  state: state,
                  transaction: transaction,
                  onTap: () => context.push('/transaction/${transaction.id}'),
                )
              else
                _RecurringCompactCard(
                  state: state,
                  transaction: transaction,
                  onTap: () => context.push('/recurring/${transaction.id}'),
                  historyMode: false,
                ),
              const SizedBox(height: AppSpacing.xs),
            ],
        ],
      ),
    );
  }
}

List<TransactionRecord> _recurringHistoryTransactions(LedgerState state) {
  // Respect the user's "hide skipped in history" preference instead of
  // unconditionally dropping void (skipped) occurrences, matching the
  // behavior already used by transactions_screen.dart and home_widgets.dart.
  final hideSkipped = state.preferences.hideSkippedInHistory;
  final items = state.transactions
      .where(
        (transaction) =>
            _isRecurringHistorySource(transaction.source) &&
            !(hideSkipped && transaction.status == 'void') &&
            _isHistoricalRecurringTransaction(transaction),
      )
      .toList();
  items.sort(_compareRecurringHistory);
  return items;
}

bool _isRecurringHistorySource(String source) {
  return source == 'recurring' || source == 'rule';
}

bool _isHistoricalRecurringTransaction(TransactionRecord transaction) {
  if (transaction.status != 'scheduled') return true;
  final today = _startOfToday();
  final occurredDay = DateTime(
    transaction.occurredAt.year,
    transaction.occurredAt.month,
    transaction.occurredAt.day,
  );
  return occurredDay.isBefore(today);
}

DateTime _startOfToday() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

List<TransactionRecord> _orderedRecurringTransactions(
  List<TransactionRecord> transactions,
) {
  final items = [...transactions];
  items.sort((left, right) {
    if (left.status == 'paused' && right.status != 'paused') return 1;
    if (left.status != 'paused' && right.status == 'paused') return -1;
    final dateCompare = left.occurredAt.compareTo(right.occurredAt);
    if (dateCompare != 0) return dateCompare;
    final amountCompare = right.amount.amountMinor.abs().compareTo(
      left.amount.amountMinor.abs(),
    );
    if (amountCompare != 0) return amountCompare;
    return left.id.compareTo(right.id);
  });
  return items;
}

int _compareRecurringHistory(TransactionRecord left, TransactionRecord right) {
  final dateCompare = right.occurredAt.compareTo(left.occurredAt);
  if (dateCompare != 0) return dateCompare;
  final amountCompare = right.amount.amountMinor.abs().compareTo(
    left.amount.amountMinor.abs(),
  );
  if (amountCompare != 0) return amountCompare;
  return right.id.compareTo(left.id);
}

class _RecurringCompactCard extends StatelessWidget {
  const _RecurringCompactCard({
    required this.state,
    required this.transaction,
    required this.onTap,
    required this.historyMode,
  });

  final LedgerState state;
  final TransactionRecord transaction;
  final VoidCallback onTap;
  final bool historyMode;

  @override
  Widget build(BuildContext context) {
    final account = accountById(state, transaction.accountId);
    final counter = accountById(state, transaction.counterAccountId);
    final category = categoryById(state, transaction.categoryId);
    final scheme = Theme.of(context).colorScheme;
    final defaultPrimaryTitle = _recurringPrimaryTitle(state, transaction);
    final hasName = transaction.name?.trim().isNotEmpty == true;
    final primaryTitle = hasName
        ? transaction.name!.trim()
        : defaultPrimaryTitle;
    final categorySubtitle = category == null
        ? defaultPrimaryTitle
        : categoryPath(state, category);
    final notesLine = _recurringCardNotes(transaction);
    final status = _recurringStatus(
      context,
      transaction.occurredAt,
      locale: state.preferences.locale,
      historyMode: historyMode,
      isVoid: transaction.status == 'void',
      isPaused: transaction.status == 'paused',
    );
    final amountText = _recurringAmountLabel(state, transaction);

    // Urgency calculation: scheduled items due within 3 calendar days
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(
      transaction.occurredAt.year,
      transaction.occurredAt.month,
      transaction.occurredAt.day,
    );
    final daysUntilDue = calendarDaysBetween(today, dueDay);
    final isUrgent =
        !historyMode && transaction.status == 'scheduled' && daysUntilDue < 3;
    final isOverdue = isUrgent && daysUntilDue < 0;
    final isDueToday = isUrgent && daysUntilDue == 0;
    final urgentBorderColor = isDueToday || isOverdue
        ? scheme.error
        : scheme.error.withAlphaFactor(0.7);
    final amountStyle = _recurringAmountStyle(context, transaction);
    return AppPanel(
      glass: true,
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Stack(
        children: [
          if (isUrgent)
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 4,
              key: ValueKey('recurring-urgency-${transaction.id}'),
              child: ColoredBox(color: urgentBorderColor),
            ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              isUrgent ? 4 + AppSpacing.sm : AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _RecurringCardHeader(
                  key: ValueKey('recurring-header-${transaction.id}'),
                  leading: _RoundRecurringIcon(
                    icon: category != null
                        ? categoryIcon(category)
                        : transactionIcon(transaction),
                    color: categoryColor(category, context),
                  ),
                  title: primaryTitle,
                  amount: PrivacyText(
                    amountText,
                    maxLines: 1,
                    style: amountStyle,
                  ),
                  status: status,
                  details: [
                    Tooltip(
                      message: categorySubtitle,
                      child: Text(
                        categorySubtitle,
                        key: const ValueKey('recurring-header-category'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                // Schedule and notes span the card width so the account
                // stays on the schedule line whenever it fits.
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: _RoundRecurringIcon.size + AppSpacing.sm,
                    top: AppSpacing.xxxs,
                  ),
                  child: _RecurringScheduleLine(
                    key: const ValueKey('recurring-card-schedule'),
                    transaction: transaction,
                    account: account,
                  ),
                ),
                if (notesLine != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: _RoundRecurringIcon.size + AppSpacing.sm,
                      top: AppSpacing.xxs,
                    ),
                    child: Text(
                      notesLine,
                      key: const ValueKey('recurring-card-notes'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                if (!historyMode &&
                    (account?.loanDetails != null ||
                        counter?.loanDetails != null))
                  Builder(
                    builder: (context) {
                      final loanAccount = account?.loanDetails != null
                          ? account
                          : counter;
                      final total = loanAccount?.loanDetails?.repaymentCount;
                      if (total == null || total <= 0) {
                        return const SizedBox();
                      }
                      final postedCount = state.transactions
                          .where(
                            (t) =>
                                (t.status == 'posted' ||
                                    t.status == 'cleared') &&
                                (t.accountId == loanAccount!.id ||
                                    t.counterAccountId == loanAccount.id) &&
                                (t.type == 'loan_repayment' ||
                                    t.type == 'transfer'),
                          )
                          .length;
                      final progress = (postedCount / total).clamp(0.0, 1.0);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: AppSpacing.md),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Payment $postedCount of $total',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Flexible(
                                child: Text(
                                  '${total - postedCount} left',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.end,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          AppProgressBar(value: progress),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecurringCardHeader extends StatelessWidget {
  const _RecurringCardHeader({
    required this.leading,
    required this.title,
    required this.details,
    required this.amount,
    required this.status,
    super.key,
  });

  final Widget leading;
  final String title;
  final List<Widget> details;
  final Widget amount;
  final ({String label, IconData icon, Color color}) status;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        leading,
        const SizedBox(width: AppSpacing.sm),
        // The title shares its line only with the amount, and the details
        // share theirs only with the status, so neither is truncated while
        // the other line still has free space.
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final sideMaxWidth = constraints.maxWidth * 0.6;
              final statusRow = Row(
                key: const ValueKey('recurring-header-status'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(status.icon, color: status.color, size: 14),
                  const SizedBox(width: AppSpacing.xxs),
                  // One line keeps every status (including "Skipped <date>")
                  // the same height; a long label shrinks instead of wrapping.
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerEnd,
                      child: Text(
                        status.label,
                        maxLines: 1,
                        softWrap: false,
                        style: textTheme.bodySmall?.copyWith(
                          color: status.color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          key: const ValueKey('recurring-header-title'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: sideMaxWidth),
                        child: FittedBox(
                          key: const ValueKey('recurring-header-amount'),
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: amount,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxxs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (details.isEmpty)
                        const Spacer()
                      else ...[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: details,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: details.isEmpty
                              ? constraints.maxWidth
                              : sideMaxWidth,
                        ),
                        child: statusRow,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RoundRecurringIcon extends StatelessWidget {
  const _RoundRecurringIcon({required this.icon, required this.color});

  static const size = 40.0;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final foreground = AppContrast.onSolid(color);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(icon, color: foreground, size: 20),
    );
  }
}

class RecurringForm extends ConsumerStatefulWidget {
  const RecurringForm({super.key, this.recordId});

  final String? recordId;

  @override
  ConsumerState<RecurringForm> createState() => _RecurringFormState();
}

class _RecurringFormState extends ConsumerState<RecurringForm> {
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();
  final _limitController = TextEditingController();
  String? _loadedRecordId;
  var _type = 'expense';
  String? _currency;
  var _frequency = 'monthly';
  int _interval = 1;
  String _recurrenceEnds = 'never';
  DateTime? _recurrenceEndDate;
  int? _recurrenceLimit;
  final Set<int> _daysOfWeek = {};
  final Set<int> _daysOfMonth = {};
  String? _accountId;
  String? _counterAccountId;
  String? _categoryId;
  DateTime _nextDate = DateTime.now().add(const Duration(days: 1));
  String? _postMode;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    _limitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final record = widget.recordId == null
        ? null
        : state.transactions.firstWhereOrNull(
            (transaction) => transaction.id == widget.recordId,
          );
    _syncRecurringDraft(state, record);
    final account = accountById(state, _accountId);
    final counterAccount = accountById(state, _counterAccountId);
    final category = categoryById(state, _categoryId);
    return RouteScaffold(
      discoveryFeature: 'planned-payments',
      title: record == null ? 'New recurring' : 'Edit recurring',
      actions: [
        DiscoveryGuideAnchor(
          id: 'save',
          child: HeaderSaveAction(
            onPressed: () => _saveRecurring(state, record),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: record == null ? 'Recurring rule' : 'Edit recurring rule',
            subtitle:
                'Creates a scheduled ledger record for the next occurrence.',
            child: Column(
              children: [
                PremiumRow(
                  icon: transactionIcon(
                    TransactionRecord(
                      id: 'draft',
                      type: _type,
                      status: 'scheduled',
                      source: 'recurring',
                      accountId: _accountId ?? '',
                      amount: Money(
                        amountMinor: 0,
                        currency: _currency ?? state.preferences.baseCurrency,
                      ),
                      baseAmount: Money(
                        amountMinor: 0,
                        currency: _currency ?? state.preferences.baseCurrency,
                      ),
                      occurredAt: _nextDate,
                    ),
                  ),
                  title: 'Type',
                  subtitle: transactionTypeLabel(_type),
                  onTap: _showRecurringTypePicker,
                ),
                const SizedBox(height: AppSpacing.sm),
                DiscoveryGuideAnchor(
                  id: 'plan-fields',
                  child: TextFormField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Plan name',
                      helperText: 'Optional',
                      prefixIcon: Icon(Icons.title_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final amount = TextFormField(
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        ThousandsSeparatorInputFormatter(
                          state.preferences.locale,
                        ),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'Amount',
                        prefixIcon: Icon(Icons.payments_outlined),
                      ),
                    );
                    final currency = OutlinedButton(
                      onPressed: () => _showCurrencyPicker(state),
                      style: AppButtonStyles.cta,
                      child: Text(_currency ?? state.preferences.baseCurrency),
                    );
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    if (constraints.maxWidth < 280 * textScale) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          amount,
                          const SizedBox(height: AppSpacing.sm),
                          currency,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: amount),
                        const SizedBox(width: AppSpacing.sm),
                        SizedBox(width: 100, child: currency),
                      ],
                    );
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
                PremiumRow(
                  icon: account == null
                      ? Icons.wallet_outlined
                      : accountIcon(account),
                  title: _type == 'transfer' ? 'From account' : 'Account',
                  subtitle: account?.name ?? 'Choose account',
                  iconColor: account?.color,
                  onTap: () =>
                      _showRecurringAccountPicker(state, counter: false),
                ),
                const SizedBox(height: AppSpacing.sm),
                if (_needsCounterAccount)
                  PremiumRow(
                    icon: counterAccount == null
                        ? Icons.swap_horiz_rounded
                        : accountIcon(counterAccount),
                    title: _type == 'transfer'
                        ? 'To account'
                        : 'Linked account',
                    subtitle: counterAccount?.name ?? 'Choose destination',
                    iconColor: counterAccount?.color,
                    onTap: () =>
                        _showRecurringAccountPicker(state, counter: true),
                  )
                else
                  PremiumRow(
                    icon: categoryIcon(category),
                    title: 'Category',
                    subtitle: category == null
                        ? 'Choose category'
                        : categoryPath(state, category),
                    iconColor: categoryColor(category, context),
                    onTap: () => _showRecurringCategoryPicker(state),
                  ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Schedule',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _postMode == 'auto' ? 'auto' : 'manual',
                  decoration: const InputDecoration(
                    labelText: 'Automation',
                    prefixIcon: Icon(Icons.smart_toy_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'manual',
                      child: Text('Manual review'),
                    ),
                    DropdownMenuItem(value: 'auto', child: Text('Auto-post')),
                  ],
                  onChanged: (value) => setState(
                    () => _postMode = value == 'auto' ? 'auto' : 'manual',
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue:
                      const [
                        'once',
                        'daily',
                        'weekly',
                        'monthly',
                        'yearly',
                      ].contains(_frequency)
                      ? _frequency
                      : 'monthly',
                  decoration: const InputDecoration(
                    labelText: 'Frequency',
                    prefixIcon: Icon(Icons.repeat_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'once',
                      child: Text('Once (Does not repeat)'),
                    ),
                    DropdownMenuItem(value: 'daily', child: Text('Daily')),
                    DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                    DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
                    DropdownMenuItem(value: 'yearly', child: Text('Yearly')),
                  ],
                  onChanged: (value) =>
                      setState(() => _frequency = value ?? 'monthly'),
                ),
                if (_frequency != 'once') ...[
                  const SizedBox(height: AppSpacing.sm),
                  TextFormField(
                    initialValue: _interval.toString(),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText:
                          'Every X ${_frequency == 'daily' ? 'day' : _frequency.replaceAll('ly', '')}s',
                      prefixIcon: const Icon(Icons.timer_outlined),
                    ),
                    onChanged: (value) => _interval = int.tryParse(value) ?? 1,
                  ),
                ],
                if (_frequency == 'weekly') ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'On these days:',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.xs,
                    children: [
                      for (var i = 1; i <= 7; i++)
                        GlassToggle.button(
                          label: ['', 'M', 'T', 'W', 'T', 'F', 'S', 'S'][i],
                          labelStyle: Theme.of(context).textTheme.labelMedium,
                          value: _daysOfWeek.contains(i),
                          activeColor: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          activeForegroundColor: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                          onChanged: (_) {
                            setState(() {
                              if (!_daysOfWeek.contains(i)) {
                                _daysOfWeek.add(i);
                              } else {
                                _daysOfWeek.remove(i);
                              }
                              _updateNextDateToMatchRecurrence();
                            });
                          },
                        ),
                    ],
                  ),
                ],
                if (_frequency == 'monthly') ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'On these days of the month:',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xxs,
                    children: [
                      for (var i = 1; i <= 31; i++)
                        GlassToggle.button(
                          label: '$i',
                          labelStyle: Theme.of(context).textTheme.labelMedium,
                          value: _daysOfMonth.contains(i),
                          activeColor: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          activeForegroundColor: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                          onChanged: (_) {
                            setState(() {
                              if (!_daysOfMonth.contains(i)) {
                                _daysOfMonth.add(i);
                              } else {
                                _daysOfMonth.remove(i);
                              }
                              _updateNextDateToMatchRecurrence();
                            });
                          },
                        ),
                      GlassToggle.button(
                        label: 'Last day',
                        labelStyle: Theme.of(context).textTheme.labelMedium,
                        value: _daysOfMonth.contains(32),
                        activeColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        activeForegroundColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                        onChanged: (_) {
                          setState(() {
                            if (!_daysOfMonth.contains(32)) {
                              _daysOfMonth.add(32);
                            } else {
                              _daysOfMonth.remove(32);
                            }
                            _updateNextDateToMatchRecurrence();
                          });
                        },
                      ),
                    ],
                  ),
                ],
                if (_frequency != 'once') ...[
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        const [
                          'never',
                          'date',
                          'occurrences',
                        ].contains(_recurrenceEnds)
                        ? _recurrenceEnds
                        : 'never',
                    decoration: const InputDecoration(
                      labelText: 'Ends',
                      prefixIcon: Icon(Icons.event_busy_outlined),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'never', child: Text('Never')),
                      DropdownMenuItem(value: 'date', child: Text('On Date')),
                      DropdownMenuItem(
                        value: 'occurrences',
                        child: Text('After Occurrences'),
                      ),
                    ],
                    onChanged: (value) =>
                        setState(() => _recurrenceEnds = value ?? 'never'),
                  ),
                  if (_recurrenceEnds == 'date') ...[
                    const SizedBox(height: AppSpacing.sm),
                    PremiumRow(
                      icon: Icons.event_outlined,
                      title: 'End date',
                      subtitle: _recurrenceEndDate == null
                          ? 'Choose date'
                          : formatLedgerDate(
                              _recurrenceEndDate!,
                              state.preferences.locale,
                            ),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate:
                              _recurrenceEndDate ??
                              _nextDate.add(const Duration(days: 30)),
                          firstDate: _nextDate,
                          lastDate: DateTime(2100),
                        );
                        if (picked != null) {
                          setState(() => _recurrenceEndDate = picked);
                        }
                      },
                    ),
                  ],
                  if (_recurrenceEnds == 'occurrences') ...[
                    const SizedBox(height: AppSpacing.sm),
                    TextFormField(
                      controller: _limitController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Number of occurrences',
                        prefixIcon: Icon(Icons.numbers_outlined),
                      ),
                      onChanged: (value) =>
                          _recurrenceLimit = int.tryParse(value),
                    ),
                  ],
                ],
                const SizedBox(height: AppSpacing.sm),
                PremiumRow(
                  icon: Icons.calendar_month_outlined,
                  title: _frequency == 'once' ? 'Date' : 'Next date',
                  subtitle: formatLedgerDate(
                    _nextDate,
                    state.preferences.locale,
                  ),
                  onTap: _pickRecurringDate,
                ),
                const SizedBox(height: AppSpacing.sm),
                AppGlassTextField(
                  controller: _notesController,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Notes',
                    prefixIcon: Icon(Icons.notes_outlined),
                  ),
                ),
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
        ],
      ),
    );
  }

  bool get _needsCounterAccount =>
      _type == 'transfer' ||
      _type == 'card_payment' ||
      _type == 'loan_repayment';

  void _syncRecurringDraft(LedgerState state, TransactionRecord? record) {
    final key = record?.id ?? '__new__';
    if (_loadedRecordId == key) return;
    _loadedRecordId = key;
    _type = record?.type ?? 'expense';

    final draftMoney = record?.originalAmount ?? record?.amount;
    _currency = draftMoney?.currency ?? state.preferences.baseCurrency;
    _amountController.text = draftMoney == null
        ? ''
        : _formatAmountInput(draftMoney.amountMinor.abs(), _currency!);

    _nameController.text = record?.name ?? '';
    _accountId =
        record?.accountId ??
        state.accounts
            .firstWhereOrNull((a) => !a.isDeleted && !a.isArchived)
            ?.id;
    _counterAccountId = record?.counterAccountId;
    _categoryId = record?.categoryId ?? _firstCategoryId(state);
    _nextDate =
        record?.occurredAt ?? DateTime.now().add(const Duration(days: 1));
    _notesController.text = record?.notes ?? '';
    _postMode = record?.postMode;
    _frequency = record?.recurrenceFrequency ?? 'monthly';
    _interval = record?.recurrenceInterval ?? 1;
    _recurrenceLimit = record?.recurrenceLimit;
    _recurrenceEndDate = record?.recurrenceEndDate;
    if (_recurrenceLimit != null) {
      if (_recurrenceLimit == 1 && _frequency == 'once') {
        _recurrenceEnds = 'never';
      } else {
        _recurrenceEnds = 'occurrences';
        _limitController.text = _recurrenceLimit.toString();
      }
    } else if (_recurrenceEndDate != null) {
      _recurrenceEnds = 'date';
    } else {
      _recurrenceEnds = 'never';
    }
    _daysOfWeek.clear();
    if (record?.recurrenceDaysOfWeek != null) {
      _daysOfWeek.addAll(record!.recurrenceDaysOfWeek!);
    }
    _daysOfMonth.clear();
    if (record?.recurrenceDaysOfMonth != null) {
      _daysOfMonth.addAll(record!.recurrenceDaysOfMonth!);
    }
  }

  void _updateNextDateToMatchRecurrence() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // Subtract one day so that if today is a valid day, it gets picked immediately.
    final currentCursor = today.subtract(const Duration(days: 1));

    _nextDate = advanceRecurrenceCursor(
      current: currentCursor,
      frequency: _frequency,
      interval: _interval,
      daysOfWeek: _daysOfWeek.toList(),
      daysOfMonth: _daysOfMonth.toList(),
    );
  }

  Future<void> _showCurrencyPicker(LedgerState state) async {
    final next = await showCurrencyPicker(
      context: context,
      state: state,
      selectedValue: _currency ?? state.preferences.baseCurrency,
    );
    if (next == null) return;
    setState(() => _currency = next);
  }

  Future<void> _showRecurringTypePicker() async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Recurring type',
      searchable: false,
      selectedValue: _type,
      options: const [
        PickerOption(
          value: 'expense',
          title: 'Expense',
          icon: Icons.arrow_upward_rounded,
        ),
        PickerOption(
          value: 'income',
          title: 'Income',
          icon: Icons.arrow_downward_rounded,
        ),
        PickerOption(
          value: 'transfer',
          title: 'Transfer',
          icon: Icons.swap_horiz_rounded,
        ),
        PickerOption(
          value: 'card_payment',
          title: 'Card payment',
          icon: Icons.credit_card_outlined,
        ),
        PickerOption(
          value: 'loan_repayment',
          title: 'Loan repayment',
          icon: Icons.account_balance_outlined,
        ),
      ],
    );
    if (next == null) return;
    setState(() {
      _type = next;
      if (!_needsCounterAccount) _counterAccountId = null;
    });
  }

  Future<void> _showRecurringAccountPicker(
    LedgerState state, {
    required bool counter,
  }) async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: counter ? 'Choose linked account' : 'Choose account',
      searchHint: 'Search accounts',
      selectedValue: counter ? _counterAccountId : _accountId,
      options: [
        for (final account in sortAccounts(
          state.accounts.where(
            (account) =>
                !account.isDeleted &&
                !account.isArchived &&
                (!counter || account.id != _accountId),
          ),
        ))
          PickerOption(
            value: account.id,
            title: account.name,
            subtitle:
                '${accountTypeLabel(account.type)} · ${maskMoneyIfPrivate(state, formatMoney(accountBalance(state, account), state.preferences.locale))}',
            icon: accountIcon(account),
            iconColor: accountDisplayColor(account),
          ),
      ],
    );
    if (next == null) return;
    setState(() {
      if (counter) {
        _counterAccountId = next;
      } else {
        _accountId = next;
        if (_counterAccountId == next) _counterAccountId = null;
      }
    });
  }

  Future<void> _showRecurringCategoryPicker(LedgerState state) async {
    final next = await showCategoryHierarchyPicker(
      context: context,
      state: state,
      selectedCategoryId: _categoryId,
    );
    if (next == null) return;
    setState(() => _categoryId = next);
  }

  Future<void> _pickRecurringDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _nextDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() => _nextDate = picked);
  }

  Future<void> _saveRecurring(
    LedgerState state,
    TransactionRecord? existing,
  ) async {
    if (_isSaving) return;
    final amountMinor = _amountMinorFromInput(
      _amountController.text,
      _currency ?? state.preferences.baseCurrency,
    ).abs();
    final account = accountById(state, _accountId);
    if (amountMinor <= 0) {
      return;
    }
    if (account == null) {
      return;
    }
    if (_needsCounterAccount && _counterAccountId == null) {
      return;
    }
    if (_frequency != 'once' &&
        _recurrenceEnds == 'occurrences' &&
        (_recurrenceLimit == null || _recurrenceLimit! < 1)) {
      return;
    }
    setState(() => _isSaving = true);
    try {
      final originalCurrency = _currency ?? state.preferences.baseCurrency;
      final amountUnchanged = recurringPlanAmountUnchanged(
        existing,
        accountId: account.id,
        amountMinor: amountMinor,
        currency: originalCurrency,
      );

      int finalAmountMinor = amountMinor;
      if (originalCurrency.toUpperCase() != account.currency.toUpperCase()) {
        final converted = convertMoneyForDisplay(
          state,
          Money(amountMinor: amountMinor, currency: originalCurrency),
          account.currency,
        );
        if (converted.currency.toUpperCase() ==
            account.currency.toUpperCase()) {
          finalAmountMinor = converted.amountMinor;
        } else if (amountUnchanged &&
            existing!.amount.currency.toUpperCase() ==
                account.currency.toUpperCase()) {
          finalAmountMinor = existing.amount.amountMinor;
        } else {
          if (mounted) {
            await showAppConfirmDialog(
              context,
              title: 'Exchange rate required',
              message:
                  'Add an exchange rate from $originalCurrency to ${account.currency} before saving this plan.',
              confirmLabel: 'OK',
              showCancel: false,
            );
          }
          return;
        }
      }

      int? counterAmountMinor;
      if (_needsCounterAccount && _counterAccountId != null) {
        final counterAccount = accountById(state, _counterAccountId);
        if (counterAccount != null &&
            counterAccount.currency.toUpperCase() !=
                account.currency.toUpperCase()) {
          final converted = convertMoneyForDisplay(
            state,
            Money(amountMinor: finalAmountMinor, currency: account.currency),
            counterAccount.currency,
          );
          if (converted.currency.toUpperCase() ==
              counterAccount.currency.toUpperCase()) {
            counterAmountMinor = converted.amountMinor;
          } else if (amountUnchanged &&
              existing!.counterAmount != null &&
              existing.counterAmount!.currency.toUpperCase() ==
                  counterAccount.currency.toUpperCase()) {
            counterAmountMinor = existing.counterAmount!.amountMinor;
          } else {
            if (mounted) {
              await showAppConfirmDialog(
                context,
                title: 'Exchange rate required',
                message:
                    'Add an exchange rate from ${account.currency} to ${counterAccount.currency} before saving this plan.',
                confirmLabel: 'OK',
                showCancel: false,
              );
            }
            return;
          }
        }
      }

      await ref
          .read(ledgerProvider.notifier)
          .upsertTransaction(
            id: existing?.id,
            type: _type,
            accountId: account.id,
            counterAccountId: _needsCounterAccount ? _counterAccountId : null,
            counterAmountMinor: counterAmountMinor,
            categoryId: _type == 'loan_repayment'
                ? (firstActiveCategory(state, preferred: 'emi')?.id ??
                      categoryById(state, 'cat-emi')?.id)
                : (_needsCounterAccount ? null : _categoryId),
            amountMinor: finalAmountMinor,
            originalCurrency: originalCurrency,
            originalAmountMinor: amountMinor,
            clearOriginalAmount:
                originalCurrency.toUpperCase() ==
                account.currency.toUpperCase(),
            status: existing?.status ?? 'scheduled',
            source: 'recurring',
            name: _nameController.text,
            notes: _notesController.text,
            occurredAt: _nextDate,
            recurrenceFrequency: _frequency,
            recurrenceInterval: _interval,
            recurrenceDaysOfWeek: List<int>.from(_daysOfWeek)..sort(),
            recurrenceDaysOfMonth: _frequency == 'yearly'
                ? (_nextDate.day >= 29 ? <int>[_nextDate.day] : <int>[])
                : (List<int>.from(_daysOfMonth)..sort()),
            recurrenceEndDate: _frequency == 'once'
                ? null
                : (_recurrenceEnds == 'date' ? _recurrenceEndDate : null),
            recurrenceLimit: _frequency == 'once'
                ? 1
                : (_recurrenceEnds == 'occurrences' ? _recurrenceLimit : null),
            clearRecurrenceEndDate:
                _frequency == 'once' || _recurrenceEnds != 'date',
            clearRecurrenceLimit:
                _frequency != 'once' && _recurrenceEnds != 'occurrences',
            postMode: _postMode == 'auto' ? 'auto' : 'manual',
          );
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/recurring');
      }
    } catch (error) {
      debugPrint('Failed to save scheduled record: $error');
      if (mounted) {
        await showAppConfirmDialog(
          context,
          title: 'Could not save plan',
          message: 'Your changes are still here. ${_saveErrorText(error)}',
          confirmLabel: 'OK',
          showCancel: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}

String _saveErrorText(Object error) =>
    error is StateError ? error.message : '$error';

class RecurringDetailView extends ConsumerWidget {
  const RecurringDetailView({required this.transaction, super.key});

  final TransactionRecord transaction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final account = accountById(state, transaction.accountId);
    final counter = accountById(state, transaction.counterAccountId);
    final category = categoryById(state, transaction.categoryId);
    final scheme = Theme.of(context).colorScheme;
    final loanDetails = account?.loanDetails ?? counter?.loanDetails;
    final stackDetails = MediaQuery.textScalerOf(context).scale(14) > 20;
    final status = _recurringStatus(
      context,
      transaction.occurredAt,
      locale: state.preferences.locale,
      historyMode:
          transaction.status == 'finished' || transaction.status == 'void',
      isVoid: transaction.status == 'void',
      isPaused: transaction.status == 'paused',
    );

    Widget detailField(
      String label,
      String value, {
      bool accountValue = false,
    }) {
      final labelText = Text(
        label,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      );
      final valueText = Text(
        value,
        textAlign: stackDetails ? TextAlign.start : TextAlign.end,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: accountValue ? scheme.primary : null,
        ),
      );
      return stackDetails
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                labelText,
                const SizedBox(height: AppSpacing.xxs),
                valueText,
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: labelText),
                const SizedBox(width: AppSpacing.sm),
                Flexible(child: valueText),
              ],
            );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppPanel(
          glass: true,
          padding: EdgeInsets.zero,
          radius: AppRadii.md,
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _RecurringCardHeader(
                    key: ValueKey('recurring-header-${transaction.id}'),
                    leading: _RoundRecurringIcon(
                      icon: category == null
                          ? transactionIcon(transaction)
                          : categoryIcon(category),
                      color: categoryColor(category, context),
                    ),
                    title: transaction.name?.trim().isNotEmpty == true
                        ? transaction.name!.trim()
                        : _recurringPrimaryTitle(state, transaction),
                    amount: PrivacyText(
                      _recurringAmountLabel(state, transaction),
                      maxLines: 1,
                      style: _recurringAmountStyle(context, transaction),
                    ),
                    status: status,
                    details: [
                      Tooltip(
                        message: category == null
                            ? _recurringPrimaryTitle(state, transaction)
                            : categoryPath(state, category),
                        child: Text(
                          category == null
                              ? _recurringPrimaryTitle(state, transaction)
                              : categoryPath(state, category),
                          key: const ValueKey('recurring-header-category'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxxs),
                  Padding(
                    padding: const EdgeInsets.only(
                      left: _RoundRecurringIcon.size + AppSpacing.sm,
                    ),
                    child: _RecurringScheduleLine(
                      key: const ValueKey('recurring-schedule'),
                      transaction: transaction,
                      account: account,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  AppPanel(
                    key: const ValueKey('recurring-payment-summary'),
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if ((loanDetails?.principal?.amountMinor.abs() ?? 0) ==
                            0) ...[
                          _RecurringPaymentSummary(
                            state: state,
                            plan: transaction,
                          ),
                          Divider(
                            height: AppSpacing.md,
                            color: scheme.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ],
                        detailField(
                          'Next payment',
                          formatLedgerDate(
                            transaction.occurredAt,
                            state.preferences.locale,
                          ),
                        ),
                        SizedBox(
                          height: stackDetails ? AppSpacing.sm : AppSpacing.xxs,
                        ),
                        detailField(
                          counter != null ? 'From account' : 'Account',
                          account?.name ?? 'Unknown',
                          accountValue: true,
                        ),
                        if (counter != null) ...[
                          SizedBox(
                            height: stackDetails
                                ? AppSpacing.sm
                                : AppSpacing.xxs,
                          ),
                          detailField(
                            'To account',
                            counter.name,
                            accountValue: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (account?.loanDetails != null ||
                      counter?.loanDetails != null)
                    Builder(
                      builder: (context) {
                        final loanAccount = account?.loanDetails != null
                            ? account
                            : counter;
                        final principal = loanAccount
                            ?.loanDetails
                            ?.principal
                            ?.amountMinor
                            .abs();
                        if (principal == null || principal <= 0) {
                          return const SizedBox();
                        }

                        final remainingMinor = loanOutstandingMinor(
                          state,
                          loanAccount!,
                        );
                        final paid = loanRepaidMinor(state, loanAccount);
                        final progress = loanRepaidProgress(
                          paid,
                          remainingMinor,
                        );

                        final remaining = remainingMinor;

                        final paidText = PrivacyText(
                          'Paid: ${maskMoneyIfPrivate(state, formatMoney(Money(amountMinor: paid, currency: loanAccount.currency), state.preferences.locale))}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        );
                        final remainingText = PrivacyText(
                          '${maskMoneyIfPrivate(state, formatMoney(Money(amountMinor: remaining > 0 ? remaining : 0, currency: loanAccount.currency), state.preferences.locale))} left',
                          textAlign: TextAlign.end,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        );
                        final stackProgress =
                            MediaQuery.textScalerOf(context).scale(14) > 20;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: AppSpacing.md),
                            if (stackProgress)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  paidText,
                                  const SizedBox(height: AppSpacing.xxxs),
                                  remainingText,
                                ],
                              )
                            else
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(child: paidText),
                                  const SizedBox(width: AppSpacing.sm),
                                  Flexible(child: remainingText),
                                ],
                              ),
                            const SizedBox(height: AppSpacing.xs),
                            AppProgressBar(value: progress),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        const Gap(AppSpacing.lg),

        // Action Buttons
        AppActionGroup(
          children: [
            if (transaction.status == 'scheduled')
              FilledButton.icon(
                onPressed: () => _postNow(context, ref),
                icon: const Icon(Icons.check_circle_rounded),
                label: const Text('Post now'),
                style: AppButtonStyles.compact(context),
              ),
            OutlinedButton(
              onPressed: transaction.status == 'scheduled'
                  ? () => _postpone(context, ref)
                  : null,
              style: AppButtonStyles.compact(context),
              child: const Text('Postpone'),
            ),
            OutlinedButton(
              onPressed: transaction.status == 'scheduled'
                  ? () => _skip(context, ref)
                  : null,
              style: AppButtonStyles.compact(context),
              child: const Text('Skip next'),
            ),
            if (transaction.status == 'scheduled' ||
                transaction.status == 'paused')
              OutlinedButton(
                onPressed: () => transaction.status == 'paused'
                    ? _resume(context, ref)
                    : _pause(context, ref),
                style: AppButtonStyles.compact(context),
                child: Text(
                  transaction.status == 'paused' ? 'Resume' : 'Pause',
                ),
              ),
          ],
        ),
        const Gap(AppSpacing.xxl),

        // History
        _RecurringHistoryList(plan: transaction),
      ],
    );
  }

  Future<void> _postNow(BuildContext context, WidgetRef ref) async {
    await context.push('/add?plannedId=${transaction.id}');
  }

  Future<void> _postpone(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: transaction.occurredAt.isBefore(now)
          ? now.add(const Duration(days: 1))
          : transaction.occurredAt.add(const Duration(days: 1)),
      firstDate: today,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (picked == null) return;

    await ref
        .read(ledgerProvider.notifier)
        .postponeTransaction(transaction.id, picked);
    if (!context.mounted) return;

    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/recurring');
    }
  }

  Future<void> _skip(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(ledgerProvider.notifier);
    // Work from the latest plan, not the snapshot this screen was built
    // with, so a repeated tap cannot skip the same occurrence twice.
    final latest = ref.read(ledgerProvider);
    final transaction = latest.transactions
        .where((t) => t.id == this.transaction.id)
        .firstOrNull;
    if (transaction == null ||
        transaction.status != 'scheduled' ||
        _isOccurrenceSkipped(latest, transaction) ||
        !_skipsInFlight.add(transaction.id)) {
      return;
    }
    try {
      await _skipOccurrence(context, notifier, ref, transaction);
    } finally {
      _skipsInFlight.remove(transaction.id);
    }
  }

  Future<void> _skipOccurrence(
    BuildContext context,
    LedgerController notifier,
    WidgetRef ref,
    TransactionRecord transaction,
  ) async {
    final nextDate = advanceTransactionRecurrence(
      transaction.occurredAt,
      transaction,
    );

    await notifier.upsertTransaction(
      type: transaction.type,
      accountId: transaction.accountId,
      amountMinor: transaction.amount.amountMinor,
      status: 'void',
      source: transaction.source,
      counterAccountId: transaction.counterAccountId,
      categoryId: transaction.categoryId,
      paymentMethod: transaction.paymentMethod,
      notes: 'Skipped',
      occurredAt: transaction.occurredAt,
      originalTransactionId: transaction.id,
      recurrenceFrequency: transaction.recurrenceFrequency,
      originalAmountMinor: transaction.originalAmount?.amountMinor,
      originalCurrency: transaction.originalAmount?.currency,
      counterAmountMinor: transaction.counterAmount?.amountMinor,
    );

    final latestLedger = ref.read(ledgerProvider);
    final historyCount = latestLedger.transactions
        .where(
          (t) => t.originalTransactionId == transaction.id && isPostedRecord(t),
        )
        .length;
    final limitReached =
        transaction.recurrenceLimit != null &&
        historyCount >= transaction.recurrenceLimit!;
    final pastEndDate = !isWithinRecurrenceEnd(
      nextDate,
      transaction.recurrenceEndDate,
    );
    final freq = transaction.recurrenceFrequency;
    if (freq == 'once' || freq == null || limitReached || pastEndDate) {
      await notifier.updateTransactionStatus(transaction.id, 'finished');
    } else {
      await notifier.updateTransactionStatus(
        transaction.id,
        'scheduled',
        occurredAt: nextDate,
      );
    }
    if (!context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/recurring');
    }
  }

  Future<void> _pause(BuildContext context, WidgetRef ref) async {
    await ref
        .read(ledgerProvider.notifier)
        .updateTransactionStatus(transaction.id, 'paused');
    if (!context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/recurring');
    }
  }

  Future<void> _resume(BuildContext context, WidgetRef ref) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var nextDate = transaction.occurredAt;
    final notifier = ref.read(ledgerProvider.notifier);

    // Advance the date until it is today or later
    final freq = transaction.recurrenceFrequency;
    if (freq == 'once' || freq == null) {
      if (nextDate.isBefore(today)) {
        nextDate = today;
      }
    } else {
      var iterations = 0;
      while (nextDate.isBefore(today)) {
        final advanced = advanceTransactionRecurrence(nextDate, transaction);
        if (advanced == nextDate) break;
        nextDate = advanced;
        iterations++;
        if (iterations > 500) break; // Safety guard against runaway loops
      }
    }

    await notifier.updateTransactionStatus(
      transaction.id,
      'scheduled',
      occurredAt: nextDate,
    );
    if (!context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/recurring');
    }
  }
}

class _RecurringPaymentSummary extends StatelessWidget {
  const _RecurringPaymentSummary({required this.state, required this.plan});

  final LedgerState state;
  final TransactionRecord plan;

  @override
  Widget build(BuildContext context) {
    final summary = recurringPlanPaymentSummary(state, plan);
    final isIncome = incomeTypes.contains(plan.type);
    final isTransfer = transferTypes.contains(plan.type);
    final label = isIncome
        ? 'Received so far'
        : isTransfer
        ? 'Transferred so far'
        : plan.type == 'expense' ||
              plan.type == 'fee' ||
              plan.type == 'interest_out' ||
              plan.type == 'investment_buy'
        ? 'Spent so far'
        : 'Paid so far';
    final noun = isIncome
        ? 'receipt'
        : isTransfer
        ? 'transfer'
        : 'payment';
    final limit = (plan.recurrenceFrequency ?? 'once') == 'once'
        ? 1
        : plan.recurrenceLimit;
    final hasLimit = limit != null && limit > 0;
    final countLabel = hasLimit
        ? '${summary.paymentCount} of $limit $noun${limit == 1 ? '' : 's'}'
        : '${summary.paymentCount} $noun${summary.paymentCount == 1 ? '' : 's'}';
    final textTheme = Theme.of(context).textTheme;
    final captionStyle = textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );

    final endLabel = plan.recurrenceEndDate != null
        ? '${plan.status == 'finished' ? 'Ended' : 'Ends'} ${formatLedgerDate(plan.recurrenceEndDate!, state.preferences.locale)}'
        : hasLimit
        ? null
        : 'No end date';
    final stack = MediaQuery.textScalerOf(context).scale(14) > 20;

    final totals = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: captionStyle),
        for (final total in summary.totals)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: PrivacyText(
              formatMoney(total, state.preferences.locale),
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
      ],
    );
    final meta = Column(
      crossAxisAlignment: stack
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          countLabel,
          textAlign: stack ? TextAlign.start : TextAlign.end,
          style: captionStyle,
        ),
        if (endLabel != null)
          Text(
            endLabel,
            textAlign: stack ? TextAlign.start : TextAlign.end,
            style: captionStyle,
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stack) ...[
          totals,
          const SizedBox(height: AppSpacing.xxs),
          meta,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: totals),
              const SizedBox(width: AppSpacing.sm),
              // Align fills the flexible slot so the count/end date sit
              // flush against the panel's right edge.
              Flexible(
                child: Align(
                  alignment: AlignmentDirectional.bottomEnd,
                  child: meta,
                ),
              ),
            ],
          ),
        if (hasLimit) ...[
          const SizedBox(height: AppSpacing.xs),
          AppProgressBar(
            value: summary.paymentCount / limit,
            semanticLabel: countLabel,
          ),
        ],
      ],
    );
  }
}

class _RecurringHistoryList extends ConsumerWidget {
  const _RecurringHistoryList({required this.plan});

  final TransactionRecord plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final history = recurringPlanHistory(state, plan);

    if (history.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Text(
            'Past payments',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        for (final item in history) ...[
          _RecurringCompactCard(
            state: state,
            transaction: item,
            onTap: () => context.push('/transaction/${item.id}'),
            historyMode: true,
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }
}

String? _firstCategoryId(LedgerState state, {String? preferred}) {
  return firstActiveCategory(state, preferred: preferred)?.id;
}

/// Whether an edited plan still has the stored amount, so its stored
/// converted amounts may be reused when no exchange rate is available.
bool recurringPlanAmountUnchanged(
  TransactionRecord? existing, {
  required String accountId,
  required int amountMinor,
  required String currency,
}) {
  if (existing == null || existing.accountId != accountId) return false;
  final entered = existing.originalAmount ?? existing.amount;
  return entered.amountMinor == amountMinor &&
      entered.currency.toUpperCase() == currency.toUpperCase();
}

String _formatAmountInput(int amountMinor, String currency) {
  if (amountMinor == 0) return '';
  final minors = math.pow(10, minorUnits(currency)).toInt();
  final integer = amountMinor ~/ minors;
  final fraction = amountMinor % minors;
  if (fraction == 0) return '$integer';
  return '$integer.${fraction.toString().padLeft(minorUnits(currency), '0')}';
}

int _amountMinorFromInput(String value, String currency) {
  final clean = value.replaceAll(RegExp(r'[^0-9.]'), '');
  if (clean.isEmpty) return 0;
  return parseDecimalMinorUnits(clean, minorUnits(currency)) ?? 0;
}

String _recurringPrimaryTitle(
  LedgerState state,
  TransactionRecord transaction,
) {
  final category = categoryById(state, transaction.categoryId);
  final counter = accountById(state, transaction.counterAccountId);
  if (transaction.type == 'loan_repayment' && counter != null) {
    return counter.name;
  }
  if (transaction.type == 'transfer' && counter != null) {
    return 'Transfer to ${counter.name}';
  }
  return category?.name ?? transactionTypeLabel(transaction.type);
}

String _recurringCadenceLabel(
  String? frequency, [
  int interval = 1,
  List<int>? daysOfMonth,
]) {
  final n = interval < 1 ? 1 : interval;
  if (frequency == 'once') return 'One-time';
  if (frequency == 'monthly' && daysOfMonth != null && daysOfMonth.isNotEmpty) {
    final daysStr = daysOfMonth
        .map((d) => d >= 32 || d == -1 ? 'Last day' : '$d')
        .join(', ');
    return n == 1 ? 'Monthly on $daysStr' : 'Every $n months on $daysStr';
  }
  final unit = switch (frequency) {
    'daily' => n == 1 ? 'day' : 'days',
    'weekly' => n == 1 ? 'week' : 'weeks',
    'yearly' => n == 1 ? 'year' : 'years',
    'monthly' || null => n == 1 ? 'month' : 'months',
    _ => frequency,
  };
  return 'Every $n $unit';
}

class _RecurringScheduleLine extends StatelessWidget {
  const _RecurringScheduleLine({
    required this.transaction,
    required this.account,
    super.key,
  });

  final TransactionRecord transaction;
  final Account? account;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = account?.name.trim();
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: _recurringCadenceLabel(
              transaction.recurrenceFrequency,
              transaction.recurrenceInterval,
              transaction.recurrenceDaysOfMonth,
            ),
          ),
          if (name != null && name.isNotEmpty) ...[
            TextSpan(text: transaction.type == 'income' ? ' into ' : ' from '),
            TextSpan(
              text: name,
              style: TextStyle(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (transaction.postMode == 'auto') const TextSpan(text: ' · AUTO'),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: scheme.onSurfaceVariant),
    );
  }
}

final _skipsInFlight = <String>{};

bool _isOccurrenceSkipped(LedgerState state, TransactionRecord plan) {
  final due = plan.occurredAt;
  return state.transactions.any(
    (t) =>
        t.status == 'void' &&
        t.originalTransactionId == plan.id &&
        t.occurredAt.year == due.year &&
        t.occurredAt.month == due.month &&
        t.occurredAt.day == due.day,
  );
}

/// User notes shown under the plan card header. Notes the app writes itself
/// (EMI schedules and skipped markers) and notes that only repeat the plan
/// name stay hidden.
String? _recurringCardNotes(TransactionRecord transaction) {
  final notes = transaction.notes?.trim();
  if (notes == null || notes.isEmpty) return null;
  if (RegExp(r'^Scheduled EMI for\s', caseSensitive: false).hasMatch(notes)) {
    return null;
  }
  if (transaction.status == 'void' && notes == 'Skipped') return null;
  if (notes.toLowerCase() == transaction.name?.trim().toLowerCase()) {
    return null;
  }
  return notes;
}

({String label, IconData icon, Color color}) _recurringStatus(
  BuildContext context,
  DateTime date, {
  required String locale,
  required bool historyMode,
  bool isVoid = false,
  bool isPaused = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  if (historyMode) {
    if (isVoid) {
      return (
        // Short month keeps "Skipped <date>" on one line beside its icon.
        label: 'Skipped ${formatLedgerDate(date, locale, abbreviated: true)}',
        icon: Icons.block_rounded,
        color: scheme.outline,
      );
    }
    return (
      label: formatLedgerDate(date, locale),
      icon: Icons.history_rounded,
      color: scheme.primary,
    );
  }
  if (isPaused) {
    return (
      label: 'Paused',
      icon: Icons.pause_circle_outline_rounded,
      color: scheme.outline,
    );
  }
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = calendarDaysBetween(today, target);
  if (diff < 0) {
    return (
      label: formatDueDate(date, locale),
      icon: Icons.warning_rounded,
      color: scheme.error,
    );
  }
  if (diff == 0) {
    return (
      label: formatDueDate(date, locale),
      icon: Icons.notification_important_outlined,
      color: scheme.warning,
    );
  }
  if (diff == 1) {
    return (
      label: formatDueDate(date, locale),
      icon: Icons.history_toggle_off_rounded,
      color: scheme.warning,
    );
  }
  return (
    label: formatDueDate(date, locale),
    icon: Icons.history_toggle_off_rounded,
    color: scheme.secondary,
  );
}

String _recurringAmountLabel(LedgerState state, TransactionRecord transaction) {
  final isNegative = !incomeTypes.contains(transaction.type);
  final sign = isNegative ? '-' : '+';
  final displayMoney = transaction.originalAmount ?? transaction.amount;
  return maskMoneyIfPrivate(
    state,
    '$sign${formatMoney(displayMoney.copyWith(amountMinor: displayMoney.amountMinor.abs()), state.preferences.locale)}',
  );
}

TextStyle? _recurringAmountStyle(
  BuildContext context,
  TransactionRecord transaction,
) {
  return Theme.of(context).textTheme.titleMedium?.copyWith(
    fontWeight: FontWeight.w900,
    color: (transaction.status == 'void' || transaction.status == 'paused')
        ? Theme.of(context).colorScheme.outline
        : _recurringAmountColor(context, transaction),
    decoration: transaction.status == 'void'
        ? TextDecoration.lineThrough
        : null,
  );
}

Color _recurringAmountColor(
  BuildContext context,
  TransactionRecord transaction,
) {
  if (incomeTypes.contains(transaction.type)) {
    return amountColor(context, transaction.amount.amountMinor.abs());
  }
  return Theme.of(context).colorScheme.error;
}
