import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart' hide TextDirection;
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';

import '../common/route_scaffold.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/currency_picker.dart';
import '../../utils/currency_utils.dart';
import '../../utils/date_range_utils.dart';
import '../accounts/account_delete_dialog.dart';
import '../common/full_screen_picker.dart';
import '../transactions/transaction_row.dart';
import '../../utils/number_formatter.dart';
import '../../widgets/privacy_text.dart';
import 'loan_forecast_simulator.dart';
import '../onboarding/feature_discovery_guide.dart';

class LoansScreen extends ConsumerWidget {
  const LoansScreen({super.key, this.mode = 'overview', this.accountId});

  final String mode;
  final String? accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    if (mode == 'new' || mode == 'edit') {
      return LoanForm(accountId: accountId);
    }
    final allLoans = state.accounts
        .where(
          (account) =>
              !account.isDeleted &&
              (account.type == 'loan' || account.type == 'overdraft'),
        )
        .toList();
    final activeLoans = allLoans
        .where((account) => !isPastLoan(state, account))
        .toList();
    final pastLoans = allLoans
        .where((account) => isPastLoan(state, account))
        .toList();
    final listedLoans = mode == 'past' ? pastLoans : activeLoans;
    final rawSelected = accountById(state, accountId);
    final selectedLoan =
        rawSelected != null &&
            !rawSelected.isDeleted &&
            (rawSelected.type == 'loan' || rawSelected.type == 'overdraft')
        ? rawSelected
        : null;
    final displayCurrency = state.preferences.displayCurrency;
    final emi = scheduledTransactions(state)
        .where(
          (record) =>
              record.type == 'loan_repayment' && record.status == 'scheduled',
        )
        .fold<int>(0, (sum, record) {
          final converted = tryConvertMoney(
            state,
            record.amount,
            displayCurrency,
          );
          return converted == null ? sum : sum + converted.amountMinor;
        });
    return RouteScaffold(
      discoveryFeature: mode == 'forecast' ? 'loan-forecast' : 'loans',
      title: switch (mode) {
        'forecast' => 'Loan forecast',
        'new' => 'New loan',
        'edit' => 'Edit loan',
        'detail' => selectedLoan?.name ?? 'Loan detail',
        'past' => 'Past loans',
        _ => 'Loans',
      },
      actions: [
        HeaderIconButton(
          icon: Icons.add_rounded,
          tooltip: 'Add loan',
          semanticLabel: 'Add loan',
          onPressed: () => context.push('/loans/new'),
        ),
      ],
      scrollView: ListView(
        padding: EdgeInsets.fromLTRB(
          mode == 'detail' ? AppSpacing.md : AppSpacing.lg,
          AppSpacing.md,
          mode == 'detail' ? AppSpacing.md : AppSpacing.lg,
          AppSpacing.xxl,
        ),
        children: [
          if (mode == 'forecast')
            const DiscoveryGuideSample(feature: 'loan-forecast')
          else if (mode == 'overview')
            const DiscoveryGuideSample(feature: 'loans'),
          if (mode != 'detail' &&
              mode != 'edit' &&
              mode != 'new' &&
              mode != 'forecast') ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: SectionCard(
                title: 'Loan control center',
                subtitle: 'Loan count and next scheduled EMI.',
                child: AppMetricRow(
                  children: [
                    MetricTile(
                      label: mode == 'past' ? 'Past loans' : 'Loans',
                      value: '${listedLoans.length}',
                      icon: Icons.account_balance_outlined,
                      compact: true,
                      tone: mode == 'past'
                          ? MetricTone.standard
                          : MetricTone.warning,
                    ),
                    MetricTile(
                      label: mode == 'past' ? 'Archived' : 'Total EMI',
                      value: mode == 'past'
                          ? '${pastLoans.length}'
                          : maskMoneyIfPrivate(
                              state,
                              formatMoney(
                                Money(
                                  amountMinor: emi,
                                  currency: displayCurrency,
                                ),
                                state.preferences.locale,
                              ),
                            ),
                      icon: mode == 'past'
                          ? Icons.archive_outlined
                          : Icons.event_repeat_outlined,
                      compact: true,
                      tone: mode == 'past'
                          ? MetricTone.warning
                          : MetricTone.danger,
                    ),
                  ],
                ),
              ),
            ),
            const Gap(AppSpacing.lg),
          ],
          if (mode == 'new' || mode == 'edit')
            LoanForm(accountId: accountId)
          else if (mode == 'detail')
            selectedLoan == null
                ? EmptyState(
                    icon: Icons.account_balance_outlined,
                    title: 'Loan not found',
                    body: 'This loan account is not available in the local ledger.',
                    actionLabel: 'Back to loans',
                    onAction: () => context.push('/loans'),
                  )
                : LoanDetailView(loan: selectedLoan)
          else if (mode == 'forecast')
            LoanForecastView(
              state: state,
              // Receivables are not debts to pay down.
              loans: activeLoans.where((loan) => !isLentLoan(loan)).toList(),
            )
          else if (listedLoans.isEmpty && (mode == 'past' || pastLoans.isEmpty))
            EmptyState(
              icon: mode == 'past'
                  ? Icons.history_rounded
                  : Icons.account_balance_outlined,
              title: mode == 'past' ? 'No past loans yet' : 'No loans yet',
              body: mode == 'past'
                  ? 'Paid-off loans automatically close here. You can also manually archive a loan from its detail page.'
                  : 'Create a loan account to track EMIs, balances, and payoff progress.',
              actionLabel: mode == 'past' ? 'Back to loans' : 'Create loan',
              onAction: () =>
                  context.push(mode == 'past' ? '/loans' : '/loans/new'),
            )
          else ...[
            for (final loan in listedLoans) ...[
              _LoanCompactCard(
                state: state,
                loan: loan,
                mode: mode,
                onTap: () => context.push('/loans/${loan.id}'),
              ),
              const SizedBox(height: AppSpacing.xs),
            ],
            // Closed loans stay visible on the overview, greyed out below the
            // active ones.
            if (mode == 'overview' && pastLoans.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  AppSpacing.xs,
                ),
                child: Text(
                  'Closed loans',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              for (final loan in pastLoans) ...[
                Opacity(
                  key: ValueKey('closed-loan-${loan.id}'),
                  opacity: 0.5,
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.matrix(_greyscaleMatrix),
                    child: _LoanCompactCard(
                      state: state,
                      loan: loan,
                      mode: 'past',
                      onTap: () => context.push('/loans/${loan.id}'),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

const List<double> _greyscaleMatrix = [
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0, //
];

class LoanForm extends ConsumerStatefulWidget {
  const LoanForm({super.key, this.accountId});

  final String? accountId;

  @override
  ConsumerState<LoanForm> createState() => _LoanFormState();
}

class _LoanFormState extends ConsumerState<LoanForm> {
  final _nameController = TextEditingController();
  final _lenderController = TextEditingController();
  final _principalController = TextEditingController();
  final _currentBalanceController = TextEditingController();
  final _emiController = TextEditingController();
  final _rateController = TextEditingController();
  final _tenureController = TextEditingController();
  String? _loadedAccountId;
  String? _sourceAccountId;
  var _loanKind = 'loan';
  var _currency =
      kDefaultCurrency; // will be synced from state in _syncLoanDraft
  var _frequency = 'monthly';
  int _interval = 1;
  final Set<int> _daysOfWeek = {};
  final Set<int> _daysOfMonth = {};
  var _hideInterestInLedger = true;
  var _includeInTotals = false;
  var _includeInReports = true;
  var _includeInNetWorth = true;
  var _showOnHome = true;
  DateTime _nextEmiDate = DateTime.now().add(const Duration(days: 30));
  bool _isSaving = false;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _principalController.addListener(_autoCalculateEmi);
    _rateController.addListener(_autoCalculateEmi);
    _tenureController.addListener(_autoCalculateEmi);
  }

  String? _lastAutoEmiText;

  void _autoCalculateEmi() {
    final principalMinor = _amountMinorFromInput(
      _principalController.text,
      _currency,
    );
    final rate = _optionalDouble(_rateController.text);
    final tenure = _optionalInt(_tenureController.text);

    if (principalMinor > 0 &&
        rate != null &&
        rate > 0 &&
        tenure != null &&
        tenure > 0 &&
        _frequency == 'monthly' &&
        _interval == 1) {
      final monthlyRate = rate / 100 / 12;
      final factor = math.pow(1 + monthlyRate, tenure).toDouble();
      final double emiDouble;
      if (!factor.isFinite) {
        emiDouble = principalMinor * monthlyRate;
      } else {
        final denominator = factor - 1;
        if (denominator <= 0) return;
        emiDouble = (principalMinor * monthlyRate * factor) / denominator;
      }
      if (!emiDouble.isFinite || emiDouble <= 0 || emiDouble > 9e15) return;
      final emiMinor = emiDouble.round();

      final newText = _formatAmountInput(emiMinor, _currency);
      // Only auto-fill when the field is empty or still shows the last
      // value we auto-calculated; never clobber a user-typed EMI.
      if (_emiController.text.isEmpty ||
          _emiController.text == _lastAutoEmiText) {
        _emiController.text = newText;
      }
      _lastAutoEmiText = newText;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _lenderController.dispose();
    _principalController.dispose();
    _currentBalanceController.dispose();
    _emiController.dispose();
    _rateController.dispose();
    _tenureController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final loan = accountById(state, widget.accountId);
    _syncLoanDraft(state, loan);
    final sourceAccount = accountById(state, _sourceAccountId);
    Widget fieldPair(Widget first, Widget second) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          if (constraints.maxWidth < 480 * textScale) {
            return Column(
              children: [
                first,
                const SizedBox(height: AppSpacing.sm),
                second,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: second),
            ],
          );
        },
      );
    }

    return RouteScaffold(
      discoveryFeature: 'loans',
      title: loan == null ? 'New loan' : 'Edit loan',
      actions: [
        DiscoveryGuideAnchor(
          id: 'save',
          child: HeaderSaveAction(onPressed: () => _saveLoan(state, loan)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_formError != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: EmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Cannot save loan',
                body: _formError!,
                tone: MetricTone.danger,
              ),
            ),
            const Gap(AppSpacing.md),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: SectionCard(
              title: loan == null ? 'Loan details' : 'Edit loan details',
              subtitle: 'Create a loan account and optional scheduled EMI.',
              child: Column(
                children: [
                  DiscoveryGuideAnchor(
                    id: 'loan-fields',
                    child: GlassTextField(
                      controller: _nameController,
                      placeholder: 'Loan name',
                      prefixIcon: const Icon(Icons.account_balance_outlined),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  GlassTextField(
                    controller: _lenderController,
                    placeholder: 'Lender / institution',
                    prefixIcon: const Icon(Icons.business_outlined),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  fieldPair(
                    GlassTextField(
                      controller: _principalController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        ThousandsSeparatorInputFormatter(
                          state.preferences.locale,
                        ),
                      ],
                      placeholder: 'Original Principal',
                      prefixIcon: const Icon(Icons.payments_outlined),
                    ),
                    GlassTextField(
                      controller: _currentBalanceController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        ThousandsSeparatorInputFormatter(
                          state.preferences.locale,
                        ),
                      ],
                      placeholder: 'Current Balance',
                      prefixIcon: const Icon(
                        Icons.account_balance_wallet_outlined,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  fieldPair(
                    GlassTextField(
                      controller: _emiController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        ThousandsSeparatorInputFormatter(
                          state.preferences.locale,
                        ),
                      ],
                      placeholder: 'Repayment amount',
                      prefixIcon: const Icon(Icons.event_repeat_outlined),
                    ),
                    GlassTextField(
                      controller: _rateController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        ThousandsSeparatorInputFormatter(
                          state.preferences.locale,
                        ),
                      ],
                      placeholder: 'Rate %',
                      prefixIcon: const Icon(Icons.percent_rounded),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  GlassTextField(
                    controller: _tenureController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    placeholder: 'Tenure count',
                    prefixIcon: const Icon(Icons.timelapse_outlined),
                  ),
                ],
              ),
            ),
          ),
          const Gap(AppSpacing.lg),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: SectionCard(
              title: 'Repayment schedule',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PremiumRow(
                    icon: Icons.category_outlined,
                    title: 'Loan type',
                    subtitle: accountTypeLabel(_loanKind),
                    onTap: _showLoanKindPicker,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue:
                        const [
                          'daily',
                          'weekly',
                          'monthly',
                          'yearly',
                        ].contains(_frequency)
                        ? _frequency
                        : 'monthly',
                    decoration: const InputDecoration(
                      labelText: 'EMI Frequency',
                      prefixIcon: Icon(Icons.repeat_outlined),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'daily', child: Text('Daily')),
                      DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                      DropdownMenuItem(
                        value: 'monthly',
                        child: Text('Monthly'),
                      ),
                      DropdownMenuItem(value: 'yearly', child: Text('Yearly')),
                    ],
                    onChanged: (value) =>
                        setState(() => _frequency = value ?? 'monthly'),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppGlassTextField(
                    initialValue: _interval.toString(),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText:
                          'Every X ${_frequency == 'daily' ? 'day' : _frequency.replaceAll('ly', '')}s',
                      prefixIcon: const Icon(Icons.timer_outlined),
                    ),
                    onChanged: (value) => _interval = int.tryParse(value) ?? 1,
                  ),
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
                                  if (_daysOfWeek.length < _interval) {
                                    _daysOfWeek.add(i);
                                  }
                                } else {
                                  _daysOfWeek.remove(i);
                                }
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
                                  if (_daysOfMonth.length < _interval) {
                                    _daysOfMonth.add(i);
                                  }
                                } else {
                                  _daysOfMonth.remove(i);
                                }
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
                                if (_daysOfMonth.length < _interval) {
                                  _daysOfMonth.add(32);
                                }
                              } else {
                                _daysOfMonth.remove(32);
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  PremiumRow(
                    icon: sourceAccount == null
                        ? Icons.account_balance_wallet_outlined
                        : accountIcon(sourceAccount),
                    title: 'Pay from',
                    subtitle:
                        sourceAccount?.name ??
                        'Choose or create paying account',
                    iconColor: sourceAccount == null
                        ? null
                        : accountDisplayColor(sourceAccount),
                    onTap: () => _showSourceAccountPicker(state),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppSwitchListTile(
                    title: const Text('Hide interest in main ledger'),
                    value: _hideInterestInLedger,
                    onChanged: (value) =>
                        setState(() => _hideInterestInLedger = value),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  PremiumRow(
                    icon: Icons.calendar_month_outlined,
                    title: 'Next EMI date',
                    subtitle: formatLedgerDate(
                      _nextEmiDate,
                      state.preferences.locale,
                    ),
                    onTap: _pickNextEmiDate,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  PremiumRow(
                    icon: iconForCurrency(_currency),
                    title: 'Currency',
                    subtitle: _currency,
                    onTap: () => _showCurrencyPicker(state),
                  ),
                ],
              ),
            ),
          ),
          const Gap(AppSpacing.lg),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: SectionCard(
              title: 'Account visibility',
              subtitle: 'Loans are stored as accounts so you can track balances and delete them anytime.',
              child: Column(
                children: [
                  AppSwitchListTile(
                    value: !_showOnHome,
                    onChanged: (hidden) =>
                        setState(() => _showOnHome = !hidden),
                    title: const Text('Hide from All accounts'),
                    subtitle: const Text(
                      'Keep this loan off the All accounts home tile.',
                    ),
                  ),
                  AppSwitchListTile(
                    value: _includeInTotals,
                    onChanged: (value) =>
                        setState(() => _includeInTotals = value),
                    title: const Text('Include in totals'),
                  ),
                  AppSwitchListTile(
                    value: _includeInReports,
                    onChanged: (value) =>
                        setState(() => _includeInReports = value),
                    title: const Text('Include in reports'),
                  ),
                  AppSwitchListTile(
                    value: _includeInNetWorth,
                    onChanged: (value) =>
                        setState(() => _includeInNetWorth = value),
                    title: const Text('Include in net worth'),
                  ),
                ],
              ),
            ),
          ),
          if (loan != null) ...[
            const Gap(AppSpacing.lg),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: SectionCard(
                title: 'Account & deletion',
                subtitle: 'Manage full account settings or permanently delete this loan and its linked records.',
                child: AppActionGroup(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => context.push('/account/${loan.id}'),
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Account settings'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('loan-form-delete-forever'),
                      onPressed: () => _deleteLoanFromForm(state, loan),
                      icon: const Icon(Icons.delete_forever_outlined),
                      label: const Text('Delete loan'),
                      style: AppButtonStyles.destructiveOutlined(context),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const Gap(AppSpacing.lg),
        ],
      ),
    );
  }

  String? _usableSourceAccountId(
    LedgerState state,
    String? candidateId, {
    String? excludeLoanId,
  }) {
    if (candidateId != null) {
      final candidate = accountById(state, candidateId);
      if (candidate != null &&
          !candidate.isDeleted &&
          !candidate.isArchived &&
          candidate.id != excludeLoanId) {
        return candidate.id;
      }
    }
    return state.accounts
        .firstWhereOrNull(
          (account) =>
              !account.isDeleted &&
              !account.isArchived &&
              !isLiabilityAccount(account) &&
              account.id != excludeLoanId,
        )
        ?.id;
  }

  void _syncLoanDraft(LedgerState state, Account? loan) {
    final key = loan?.id ?? '__new__';
    if (_loadedAccountId == key) return;
    _loadedAccountId = key;
    final details = loan == null ? null : effectiveLoanDetails(state, loan);
    _currency = loan?.currency ?? state.preferences.baseCurrency;
    _loanKind = loan?.type ?? 'loan';
    _nameController.text = loan?.name ?? '';
    _lenderController.text = loan?.institution ?? '';
    _principalController.text = details?.principal == null
        ? loan == null
              ? ''
              : _formatAmountInput(
                  loan.openingBalance.amountMinor.abs(),
                  _currency,
                )
        : _formatAmountInput(details!.principal!.amountMinor.abs(), _currency);
    final balance = loan == null ? null : accountBalance(state, loan);
    _currentBalanceController.text = balance == null
        ? ''
        : _formatAmountInput(balance.amountMinor.abs(), _currency);
    final existingEmi = existingLoanEmi(state, loan?.id, includeHidden: true);
    final repaymentAmount = details?.repaymentAmount;
    final emiMoney = existingEmi == null
        ? repaymentAmount
        : (existingEmi.counterAmount != null &&
                  existingEmi.counterAmount!.currency.toUpperCase() ==
                      _currency.toUpperCase()
              ? existingEmi.counterAmount!
              : (existingEmi.originalAmount != null &&
                        existingEmi.originalAmount!.currency.toUpperCase() ==
                            _currency.toUpperCase()
                    ? existingEmi.originalAmount!
                    : existingEmi.amount));
    _emiController.text = emiMoney == null
        ? ''
        : _formatAmountInput(emiMoney.amountMinor.abs(), _currency);
    _rateController.text = _formatOptionalDecimal(details?.interestRatePercent);
    _tenureController.text = (details?.repaymentCount ?? '').toString();
    _sourceAccountId = _usableSourceAccountId(
      state,
      details?.repaymentSourceAccountId ??
          (existingEmi != null && existingEmi.accountId == loan?.id
              ? existingEmi.counterAccountId
              : existingEmi?.accountId),
      excludeLoanId: loan?.id,
    );
    _nextEmiDate =
        details?.repaymentStartsOn ??
        existingEmi?.occurredAt ??
        DateTime.now().add(const Duration(days: 30));
    _hideInterestInLedger = details?.hideInterestInLedger ?? true;
    _includeInTotals = loan?.includeInTotals ?? false;
    _includeInReports = loan?.includeInReports ?? true;
    _includeInNetWorth = loan?.includeInNetWorth ?? true;
    _showOnHome = loan?.showOnHome ?? true;
    _frequency =
        existingEmi?.recurrenceFrequency ??
        details?.recurrenceFrequency ??
        'monthly';
    _interval =
        existingEmi?.recurrenceInterval ?? details?.recurrenceInterval ?? 1;
    _daysOfWeek.clear();
    if (existingEmi?.recurrenceDaysOfWeek != null) {
      _daysOfWeek.addAll(existingEmi!.recurrenceDaysOfWeek!);
    } else if (details?.recurrenceDaysOfWeek != null) {
      _daysOfWeek.addAll(details!.recurrenceDaysOfWeek!);
    }
    _daysOfMonth.clear();
    if (existingEmi?.recurrenceDaysOfMonth != null) {
      _daysOfMonth.addAll(existingEmi!.recurrenceDaysOfMonth!);
    } else if (details?.recurrenceDaysOfMonth != null) {
      _daysOfMonth.addAll(details!.recurrenceDaysOfMonth!);
    }
  }

  Future<void> _showLoanKindPicker() async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Loan type',
      searchable: false,
      selectedValue: _loanKind,
      options: const [
        PickerOption(
          value: 'loan',
          title: 'Loan',
          subtitle: 'Personal, home, education, vehicle, or business loan',
          icon: Icons.account_balance_outlined,
        ),
        PickerOption(
          value: 'overdraft',
          title: 'Overdraft',
          subtitle: 'Credit line or overdraft balance',
          icon: Icons.account_balance_wallet_outlined,
        ),
      ],
    );
    if (next == null || !mounted) return;
    setState(() => _loanKind = next);
  }

  Future<void> _showSourceAccountPicker(LedgerState state) async {
    const createAccountValue = '__create_account__';
    final eligible = state.accounts
        .where(
          (account) =>
              !account.isDeleted &&
              !account.isArchived &&
              !isLiabilityAccount(account) &&
              account.id != widget.accountId,
        )
        .toList();
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'EMI source account',
      searchHint: 'Search accounts',
      selectedValue: _sourceAccountId,
      options: [
        for (final account in eligible)
          PickerOption(
            value: account.id,
            title: account.name,
            subtitle:
                '${accountTypeLabel(account.type)} · ${maskMoneyIfPrivate(state, formatMoney(accountBalance(state, account), state.preferences.locale))}',
            icon: accountIcon(account),
            iconColor: accountDisplayColor(account),
          ),
        const PickerOption(
          value: createAccountValue,
          title: 'Create paying account',
          subtitle: 'Add a bank, cash, or wallet account',
          icon: Icons.add_circle_outline_rounded,
        ),
      ],
    );
    if (next == null || !mounted) return;
    if (next == createAccountValue) {
      final beforeIds = {for (final a in state.accounts) a.id};
      await context.push('/account/new');
      if (!mounted) return;
      final latestState = ref.read(ledgerProvider);
      final created = latestState.accounts.firstWhereOrNull(
        (a) =>
            !beforeIds.contains(a.id) &&
            !a.isDeleted &&
            !a.isArchived &&
            !isLiabilityAccount(a),
      );
      setState(() {
        _sourceAccountId =
            created?.id ??
            _usableSourceAccountId(
              latestState,
              _sourceAccountId,
              excludeLoanId: widget.accountId,
            );
        _formError = null;
      });
      return;
    }
    setState(() {
      _sourceAccountId = next;
      _formError = null;
    });
  }

  Future<void> _deleteLoanFromForm(LedgerState state, Account loan) async {
    final deleted = await confirmAndDeleteAccountPermanently(
      context: context,
      ref: ref,
      state: state,
      account: loan,
    );
    if (!deleted || !mounted) return;
    context.go('/loans');
  }

  Future<void> _showCurrencyPicker(LedgerState state) async {
    final next = await showCurrencyPicker(
      context: context,
      state: state,
      selectedValue: _currency,
    );
    if (next == null || !mounted) return;
    setState(() => _currency = next);
  }

  Future<void> _pickNextEmiDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _nextEmiDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _nextEmiDate = picked);
  }

  Future<void> _saveLoan(LedgerState state, Account? existingLoan) async {
    // Guard against double-tap re-entry while a save is already in flight.
    if (_isSaving) return;
    final name = _nameController.text.trim();
    final principalMinor = _amountMinorFromInput(
      _principalController.text,
      _currency,
    ).abs();
    final currentBalanceInput = _amountMinorFromInput(
      _currentBalanceController.text,
      _currency,
    ).abs();
    final effectiveCurrentBalanceMinor = _currentBalanceController.text.isEmpty
        ? principalMinor
        : currentBalanceInput;
    final emiMinor = _amountMinorFromInput(
      _emiController.text,
      _currency,
    ).abs();
    final rate = _optionalDouble(_rateController.text);
    final tenure = _optionalInt(_tenureController.text);
    if (name.isEmpty) {
      setState(() => _formError = 'Enter a loan name.');
      return;
    }
    if (principalMinor <= 0) {
      setState(
        () => _formError = 'Enter an original principal greater than 0.',
      );
      return;
    }
    if (rate != null && rate < 0) {
      setState(() => _formError = 'Interest rate cannot be negative.');
      return;
    }
    if (tenure != null && tenure <= 0) {
      setState(() => _formError = 'Tenure must be greater than 0.');
      return;
    }
    final resolvedSourceId = _usableSourceAccountId(
      state,
      _sourceAccountId,
      excludeLoanId: existingLoan?.id,
    );
    final sourceAccount = resolvedSourceId == null
        ? null
        : accountById(state, resolvedSourceId);
    if (emiMinor > 0 && sourceAccount == null) {
      setState(
        () => _formError =
            'Select or create a paying account for the scheduled EMI.',
      );
      return;
    }
    setState(() {
      _formError = null;
      _isSaving = true;
    });
    try {
      // MCP/PWA record the loan direction as 'borrowed'/'lent'; keep it rather
      // than overwriting it with the account type chosen in this form.
      final existingKind = existingLoan?.loanDetails?.loanKind;
      final isLent = existingKind == 'lent';
      // The plan's occurrence limit follows the tenure: a changed tenure
      // replaces it, an unchanged one keeps a limit set in the plan editor.
      final tenureChanged = tenure != existingLoan?.loanDetails?.repaymentCount;
      int? limitFor(int? currentLimit) =>
          tenureChanged ? tenure : (currentLimit ?? tenure);
      final loanDetails = AccountLoanDetails(
        loanKind: existingKind == 'lent' || existingKind == 'borrowed'
            ? existingKind
            : _loanKind,
        principal: Money(amountMinor: principalMinor, currency: _currency),
        repaymentAmount: emiMinor <= 0
            ? null
            : Money(amountMinor: emiMinor, currency: _currency),
        interestRatePercent: rate,
        repaymentCount: tenure,
        repaymentStartsOn: _nextEmiDate,
        repaymentSourceAccountId: sourceAccount?.id,
        recurrenceFrequency: _frequency,
        recurrenceInterval: _interval,
        recurrenceDaysOfWeek: _daysOfWeek.isEmpty
            ? null
            : (List<int>.from(_daysOfWeek)..sort()),
        recurrenceDaysOfMonth: _daysOfMonth.isEmpty
            ? null
            : (List<int>.from(_daysOfMonth)..sort()),
        recurrenceEndDate: existingLoan?.loanDetails?.recurrenceEndDate,
        recurrenceLimit: limitFor(existingLoan?.loanDetails?.recurrenceLimit),
        hideInterestInLedger: _hideInterestInLedger,
      );
      int transactionsSum = 0;
      int? existingBalanceMinor;
      if (existingLoan != null) {
        existingBalanceMinor = accountBalance(state, existingLoan).amountMinor;
        transactionsSum =
            existingBalanceMinor - existingLoan.openingBalance.amountMinor;
      }
      // The form shows the balance without its sign. An unchanged value keeps
      // the stored sign (overpaid loans are positive); a new value is owed by
      // the user, or owed to the user for a lent loan.
      final int targetBalanceMinor;
      if (existingBalanceMinor != null &&
          effectiveCurrentBalanceMinor == existingBalanceMinor.abs()) {
        targetBalanceMinor = existingBalanceMinor;
      } else {
        targetBalanceMinor = isLent
            ? effectiveCurrentBalanceMinor
            : -effectiveCurrentBalanceMinor;
      }
      final newOpeningBalanceMinor = targetBalanceMinor - transactionsSum;

      // Work out everything the plan needs before writing anything, so a
      // missing exchange rate leaves the wallet untouched.
      final current = ref.read(ledgerProvider);
      final existingEmi = existingLoan == null
          ? null
          : existingLoanEmi(current, existingLoan.id, includeHidden: true);
      final sameCurrency =
          sourceAccount == null ||
          sourceAccount.currency.toUpperCase() == _currency.toUpperCase();
      // Lent loan: what the paying account receives for each repayment.
      int? receivedMinor;
      // Borrowed loan: what leaves the paying account for each EMI.
      var sourceAmountMinor = emiMinor;
      int? counterAmountMinor;
      if (emiMinor > 0 && sourceAccount != null && !sameCurrency) {
        final emi = Money(amountMinor: emiMinor, currency: _currency);
        if (isLent) {
          receivedMinor =
              tryConvertMoney(
                current,
                emi,
                sourceAccount.currency,
              )?.amountMinor ??
              (existingEmi != null &&
                      existingEmi.counterAccountId == sourceAccount.id &&
                      existingEmi.counterAmount?.currency.toUpperCase() ==
                          sourceAccount.currency.toUpperCase()
                  ? existingEmi.counterAmount!.amountMinor
                  : null);
          if (receivedMinor == null) {
            throw StateError(
              'No exchange rate found between $_currency and ${sourceAccount.currency.toUpperCase()}. Add an exchange rate first.',
            );
          }
        } else {
          counterAmountMinor = emiMinor;
          final converted = convertMoneyForDisplay(
            current,
            emi,
            sourceAccount.currency,
          );
          if (converted.currency.toUpperCase() ==
              sourceAccount.currency.toUpperCase()) {
            sourceAmountMinor = converted.amountMinor;
          } else if (existingEmi != null &&
              existingEmi.accountId == sourceAccount.id &&
              existingEmi.amount.currency.toUpperCase() ==
                  sourceAccount.currency.toUpperCase()) {
            sourceAmountMinor = existingEmi.amount.amountMinor;
          } else {
            throw StateError(
              'No exchange rate found between $_currency and ${sourceAccount.currency.toUpperCase()}. Add an exchange rate first.',
            );
          }
        }
      }
      final previousLoan = existingLoan == null
          ? null
          : (accountById(current, existingLoan.id) ?? existingLoan);
      final previousRecords = [
        if (existingLoan != null)
          for (final t in current.transactions)
            if (t.accountId == existingLoan.id ||
                t.counterAccountId == existingLoan.id)
              t,
      ];

      final notifier = ref.read(ledgerProvider.notifier);
      final loan = await notifier.upsertAccount(
        id: existingLoan?.id,
        name: name,
        type: _loanKind,
        currency: _currency,
        openingBalanceMinor: newOpeningBalanceMinor,
        institution: _lenderController.text,
        groupName: _nonLoanGroupName(existingLoan?.groupName),
        loanDetails: loanDetails,
        includeInTotals: _includeInTotals,
        includeInReports: _includeInReports,
        includeInNetWorth: _includeInNetWorth,
        showOnHome: _showOnHome,
        isArchived: existingLoan?.isArchived ?? false,
      );
      try {
        if (emiMinor > 0 && sourceAccount != null && isLent) {
          // The borrower repays a lent loan: money moves out of the
          // receivable into the chosen account, so the plan is a transfer
          // from the loan.
          await notifier.upsertTransaction(
            id: existingEmi?.id,
            type: 'transfer',
            accountId: loan.id,
            counterAccountId: sourceAccount.id,
            amountMinor: emiMinor,
            counterAmountMinor: receivedMinor,
            clearOriginalAmount: true,
            status: loan.isArchived ? 'paused' : 'scheduled',
            source: 'recurring',
            notes: 'Scheduled repayment from ${loan.name}',
            occurredAt: _nextEmiDate,
            recurrenceFrequency: _frequency,
            recurrenceInterval: _interval,
            recurrenceLimit: limitFor(existingEmi?.recurrenceLimit),
            clearRecurrenceLimit:
                limitFor(existingEmi?.recurrenceLimit) == null,
            recurrenceDaysOfWeek: List<int>.from(_daysOfWeek)..sort(),
            recurrenceDaysOfMonth: List<int>.from(_daysOfMonth)..sort(),
          );
        } else if (emiMinor > 0 && sourceAccount != null) {
          await notifier.upsertTransaction(
            id: existingEmi?.id,
            type: 'loan_repayment',
            accountId: sourceAccount.id,
            counterAccountId: loan.id,
            amountMinor: sourceAmountMinor,
            counterAmountMinor: counterAmountMinor,
            originalAmountMinor: emiMinor,
            originalCurrency: _currency,
            clearOriginalAmount: sameCurrency,
            status: loan.isArchived ? 'paused' : 'scheduled',
            source: 'recurring',
            categoryId: _firstCategoryId(
              ref.read(ledgerProvider),
              preferred: 'emi',
            ),
            paymentMethod: 'Auto debit',
            notes: 'Scheduled EMI for ${loan.name}',
            occurredAt: _nextEmiDate,
            recurrenceFrequency: _frequency,
            recurrenceInterval: _interval,
            recurrenceLimit: limitFor(existingEmi?.recurrenceLimit),
            clearRecurrenceLimit:
                limitFor(existingEmi?.recurrenceLimit) == null,
            recurrenceDaysOfWeek: List<int>.from(_daysOfWeek)..sort(),
            recurrenceDaysOfMonth: List<int>.from(_daysOfMonth)..sort(),
          );
        } else if (existingEmi != null) {
          await notifier.deleteTransaction(existingEmi.id);
        }
      } catch (_) {
        // All or nothing: undo the account change when its plan fails.
        try {
          await notifier.revertLoanSave(
            loan.id,
            previous: previousLoan,
            previousRecords: previousRecords,
          );
        } catch (revertError) {
          debugPrint('Failed to undo the loan save: $revertError');
        }
        rethrow;
      }
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/loans');
      }
    } catch (error) {
      debugPrint('Failed to save loan: $error');
      if (mounted) {
        setState(
          () => _formError = error is StateError
              ? error.message
              : 'Could not save the loan: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}

class LoanDetailView extends ConsumerWidget {
  const LoanDetailView({required this.loan, super.key});

  final Account loan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ledgerProvider);
    final balance = accountBalance(state, loan);
    final outstandingMinor = loanOutstandingMinor(state, loan);
    // Repaying a borrowed loan pays into it; a lent loan is repaid by moving
    // money out of the receivable into one of the user's accounts.
    final repaymentRoute = isLentLoan(loan)
        ? '/add?type=transfer&accountId=${loan.id}'
        : '/add?type=loan_repayment&counterAccountId=${loan.id}';
    final nextEmi = existingLoanEmi(state, loan.id);
    final details = effectiveLoanDetails(state, loan);
    final projection = loanProjection(state, loan);
    final repaymentHistory = _loanHistoryRepayments(state, loan.id);
    final isAmoled = AppSurfaces.isAmoled(context);
    final stackLarge = MediaQuery.textScalerOf(context).scale(14) > 20;
    final cardBody = Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppDetailHeader(
              leading: IconBubble(
                icon: Icons.account_balance_rounded,
                color: Theme.of(context).colorScheme.primary,
                compact: true,
              ),
              title: loan.name,
              subtitle: loan.institution?.trim().isNotEmpty == true
                  ? loan.institution!.trim()
                  : 'Outstanding',
              meta:
                  '${loan.isArchived && outstandingMinor > 0
                      ? 'CLOSED'
                      : isPastLoan(state, loan)
                      ? 'PAID OFF'
                      : 'ACTIVE'} · ${accountTypeLabel(loan.type).toUpperCase()} ACCOUNT',
              amount: PrivacyText(
                formatMoney(
                  balance.copyWith(amountMinor: balance.amountMinor.abs()),
                  state.preferences.locale,
                ),
                maxLines: 1,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
            ),
            if (details.principal != null) ...[
              const SizedBox(height: AppSpacing.md),
              Builder(
                builder: (context) {
                  final remaining = outstandingMinor;
                  final paid = loanRepaidMinor(state, loan);
                  final progress = loanRepaidProgress(paid, remaining);
                  final paidText = PrivacyText(
                    'Paid: ${formatMoney(Money(amountMinor: paid, currency: loan.currency), state.preferences.locale)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  );
                  final leftText = projection.monthsRemaining == null
                      ? null
                      : Text(
                          '${projection.monthsRemaining} mos left',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: stackLarge
                              ? TextAlign.start
                              : TextAlign.end,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                        );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (stackLarge) ...[
                        paidText,
                        ?leftText,
                      ] else
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: paidText),
                            if (leftText != null) ...[
                              const SizedBox(width: AppSpacing.sm),
                              Flexible(child: leftText),
                            ],
                          ],
                        ),
                      const SizedBox(height: AppSpacing.xs),
                      AppProgressBar(value: progress),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );

    final headerCard = !isAmoled
        ? GlassContainer.card(
            key: const ValueKey('loanDetailHeaderCard'),
            margin: EdgeInsets.zero,
            padding: EdgeInsets.zero,
            shape: const LiquidRoundedSuperellipse(borderRadius: AppRadii.md),
            quality: GlassQuality.standard,
            child: cardBody,
          )
        : DecoratedBox(
            key: const ValueKey('loanDetailHeaderCard'),
            decoration: AppSurfaces.panel(
              context,
              color: Theme.of(context).colorScheme.surface,
            ),
            child: cardBody,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        headerCard,
        const Gap(AppSpacing.lg),

        // Metadata Grid
        _LoanMetricGrid(
          stack: stackLarge,
          tiles: [
            MetricTile(
              label: 'Next EMI',
              value: _nextEmiLabel(
                state,
                details,
                nextEmi,
                isPaidOff: isPastLoan(state, loan),
              ),
              valueMaxLines: null,
              icon: Icons.event_repeat_rounded,
              compact: true,
              tone: projection.monthlyEmi <= 0 || nextEmi?.status == 'paused'
                  ? MetricTone.warning
                  : MetricTone.danger,
              onTap: nextEmi == null
                  ? null
                  : () => context.push('/recurring/${nextEmi.id}'),
            ),
            MetricTile(
              label: 'Est. Payoff',
              value: projection.payoffLabel,
              valueMaxLines: null,
              icon: Icons.timeline_rounded,
              compact: true,
            ),
            MetricTile(
              label: 'Interest Rate',
              value: details.interestRatePercent != null
                  ? '${_formatOptionalDecimal(details.interestRatePercent)}% p.a.'
                  : 'N/A',
              icon: Icons.percent_rounded,
              compact: true,
            ),
            MetricTile(
              label: 'Tenure',
              value: details.repaymentCount != null
                  ? '${details.repaymentCount} mo'
                  : 'N/A',
              icon: Icons.timelapse_rounded,
              compact: true,
            ),
          ],
        ),
        const Gap(AppSpacing.xl),

        // Action Buttons
        if (!isPastLoan(state, loan)) ...[
          if (nextEmi != null && nextEmi.status == 'scheduled') ...[
            FilledButton.icon(
              onPressed: () => context.push('/add?plannedId=${nextEmi.id}'),
              icon: const Icon(Icons.check_circle_rounded),
              label: const Text('Pay EMI'),
              style: AppButtonStyles.cta,
            ),
          ] else ...[
            FilledButton.icon(
              onPressed: () => context.push(repaymentRoute),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Record repayment'),
              style: AppButtonStyles.cta,
            ),
          ],
          const Gap(AppSpacing.sm),
        ],
        AppActionGroup(
          children: [
            if (!isPastLoan(state, loan)) ...[
              if (nextEmi != null)
                FilledButton.tonalIcon(
                  onPressed: () => context.push(
                    '$repaymentRoute'
                    '&notes=${Uri.encodeQueryComponent('Part payment')}',
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(
                    'Part payment',
                    semanticsLabel: 'Loan part payment',
                  ),
                ),
              if (outstandingMinor > 0)
                FilledButton.tonalIcon(
                  key: const ValueKey('loan-pay-off'),
                  onPressed: () => context.push(
                    '$repaymentRoute'
                    '&amountMinor=$outstandingMinor'
                    '&notes=${Uri.encodeQueryComponent('Loan foreclosure')}',
                  ),
                  icon: const Icon(Icons.task_alt_rounded),
                  label: const Text(
                    'Pay off',
                    semanticsLabel: 'Pay off loan in full',
                  ),
                ),
              if (nextEmi != null)
                OutlinedButton.icon(
                  onPressed: () => context.push('/recurring/${nextEmi.id}'),
                  icon: const Icon(Icons.event_repeat_rounded),
                  label: const Text('View plan'),
                ),
            ],
            FilledButton.tonalIcon(
              onPressed: () => context.push('/loans/${loan.id}/edit'),
              icon: const Icon(Icons.edit_rounded),
              label: const Text('Edit details'),
            ),
            FilledButton.tonalIcon(
              onPressed: () => context.push('/loans/forecast'),
              icon: const Icon(Icons.show_chart_rounded),
              label: const Text('Forecast'),
            ),
            OutlinedButton.icon(
              onPressed: () => _confirmArchiveLoan(context, ref, loan, balance),
              icon: Icon(
                loan.isArchived
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined,
              ),
              label: Text(loan.isArchived ? 'Reopen loan' : 'Close loan'),
            ),
            OutlinedButton.icon(
              onPressed: () => context.push('/account/${loan.id}'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Account settings'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('loan-detail-delete-forever'),
              onPressed: () => _confirmDeleteLoan(context, ref, state, loan),
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('Delete loan'),
              style: AppButtonStyles.destructiveOutlined(context),
            ),
          ],
        ),
        const Gap(AppSpacing.xxl),

        // Repayment History
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Repayment history',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: AppSpacing.xxxs),
                  Text(
                    repaymentHistory.isEmpty
                        ? 'Posted EMI and repayment entries will appear here.'
                        : '${repaymentHistory.length} posted repayment${repaymentHistory.length == 1 ? '' : 's'}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            repaymentHistory.isEmpty
                ? const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No repayment history yet',
                    body: 'Once repayments are posted, this loan will show the real timeline here.',
                  )
                : AppGroupedSection(
                    children: [
                      for (
                        var index = 0;
                        index < repaymentHistory.length;
                        index++
                      ) ...[
                        if (index > 0) const GlassDivider(),
                        TransactionRow(
                          state: state,
                          transaction: repaymentHistory[index],
                          showSurface: false,
                          onTap: () => context.push(
                            '/transaction/${repaymentHistory[index].id}',
                          ),
                        ),
                      ],
                    ],
                  ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmDeleteLoan(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    Account loan,
  ) async {
    final deleted = await confirmAndDeleteAccountPermanently(
      context: context,
      ref: ref,
      state: state,
      account: loan,
    );
    if (!deleted || !context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/loans');
    }
  }

  Future<void> _confirmArchiveLoan(
    BuildContext context,
    WidgetRef ref,
    Account loan,
    Money balance,
  ) async {
    final reopen = loan.isArchived;
    final state = ref.read(ledgerProvider);
    final outstandingMinor = loanOutstandingMinor(state, loan);
    final outstanding = outstandingMinor > 0
        ? formatMoney(
            balance.copyWith(amountMinor: outstandingMinor),
            state.preferences.locale,
          )
        : null;
    final confirmed = await showAppConfirmDialog(
      context,
      title: reopen ? 'Reopen loan?' : 'Close loan?',
      message: reopen
          ? 'The loan becomes active again. Resume its EMI plan from Planned payments if you still pay it.'
          : outstanding == null
          ? 'The loan moves to Closed loans, greyed out with its full history, and its EMI plan is paused.'
          : '$outstanding is still outstanding. To settle it, use Pay off instead. '
                'Closing moves the loan to Closed loans and pauses its EMI plan; the balance stays on record.',
      confirmLabel: reopen ? 'Reopen' : 'Close loan',
    );
    if (!confirmed) return;
    await ref
        .read(ledgerProvider.notifier)
        .setAccountArchived(loan.id, !reopen);
    if (!context.mounted) return;
    if (reopen) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/loans');
    }
  }
}

class _LoanCompactCard extends StatelessWidget {
  const _LoanCompactCard({
    required this.state,
    required this.loan,
    required this.mode,
    required this.onTap,
  });

  final LedgerState state;
  final Account loan;
  final String mode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final balance = accountBalance(state, loan);
    final details = effectiveLoanDetails(state, loan);
    final projection = loanProjection(state, loan);
    final repayments = _postedLoanRepayments(state, loan.id);
    final nextEmi = existingLoanEmi(state, loan.id);
    final isPaid = isPastLoan(state, loan);
    final scheduleDate = isPaid ? null : nextEmi?.occurredAt;
    final status = _scheduleStatus(
      context,
      scheduleDate,
      locale: state.preferences.locale,
      historyMode: mode == 'past',
    );
    final scheme = Theme.of(context).colorScheme;
    final cadence = _loanCadenceLabel(details);
    final cadenceSummary = [
      cadence,
      if (details.repaymentCount != null)
        'for ${details.repaymentCount} time${details.repaymentCount == 1 ? '' : 's'}',
      if (mode == 'past' && repayments.isNotEmpty)
        '${repayments.length} repayment${repayments.length == 1 ? '' : 's'}',
    ].join(' · ');
    final primaryTitle = loan.institution ?? accountTypeLabel(loan.type);
    final tertiaryLine = loan.institution != null
        ? '"${loan.institution}"'
        : null;
    final rightAmount = details.repaymentAmount != null
        ? details.repaymentAmount!
        : balance.copyWith(amountMinor: balance.amountMinor.abs());
    final rightAmountText = _formatSignedMoney(
      rightAmount,
      negative: mode != 'past',
      locale: state.preferences.locale,
    );
    final stackAmount = MediaQuery.textScalerOf(context).scale(14) > 20;
    final amountInfo = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        PrivacyText(
          rightAmountText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w900,
            color: mode == 'past' ? scheme.onSurface : scheme.error,
          ),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          status.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: status.color, fontWeight: FontWeight.w700),
        ),
      ],
    );

    return AppPanel(
      glass: true,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  loan.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w900),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(status.icon, color: status.color, size: 26),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _RoundTileIcon(
                icon: accountIcon(loan),
                color: loan.color ?? scheme.primary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primaryTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: AppSpacing.xxxs),
                    Text(
                      cadenceSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (tertiaryLine != null) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        tertiaryLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                    if (mode == 'past') ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        projection.payoffLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!stackAmount) ...[
                const SizedBox(width: AppSpacing.md),
                Flexible(child: amountInfo),
              ],
            ],
          ),
          if (stackAmount) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(alignment: Alignment.centerRight, child: amountInfo),
          ],
          if (details.principal != null) ...[
            const SizedBox(height: AppSpacing.md),
            Builder(
              builder: (context) {
                final remaining = loanOutstandingMinor(state, loan);
                final paid = loanRepaidMinor(state, loan);
                final progress = loanRepaidProgress(paid, remaining);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: PrivacyText(
                            'Paid: ${formatMoney(Money(amountMinor: paid, currency: loan.currency), state.preferences.locale)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        if (projection.monthsRemaining != null) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Flexible(
                            child: Text(
                              '${projection.monthsRemaining} mos left',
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
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    AppProgressBar(value: progress),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _RoundTileIcon extends StatelessWidget {
  const _RoundTileIcon({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final foreground =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(icon, color: foreground, size: 28),
    );
  }
}

class NumberedDotPainter extends FlDotPainter {
  final String label;
  final Color color;
  final Color textColor;
  final TextStyle? labelStyle;
  final TextScaler textScaler;
  final double radius;

  NumberedDotPainter(
    this.label, {
    required this.color,
    required this.textColor,
    this.labelStyle,
    this.textScaler = TextScaler.noScaling,
    this.radius = 10,
  });

  TextPainter _labelPainter() {
    final textSpan = TextSpan(
      text: label,
      style: (labelStyle ?? const TextStyle()).copyWith(
        color: textColor,
        fontWeight: FontWeight.bold,
      ),
    );
    return TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
  }

  Size _markerSize(TextPainter textPainter) {
    final height = math.max(
      radius * 2,
      textPainter.height + AppSpacing.xxs * 2,
    );
    return Size(
      math.max(height, textPainter.width + AppSpacing.xxs * 2),
      height,
    );
  }

  @override
  void draw(Canvas canvas, FlSpot spot, Offset offsetInCanvas) {
    final clip = canvas.getLocalClipBounds();
    if (offsetInCanvas.dx < clip.left ||
        offsetInCanvas.dx > clip.right ||
        offsetInCanvas.dy < clip.top ||
        offsetInCanvas.dy > clip.bottom) {
      return;
    }

    final textPainter = _labelPainter();
    final size = _markerSize(textPainter);
    double fitCenter(double value, double extent, double start, double end) {
      final min = start + extent / 2 + AppSpacing.xxxs;
      final max = end - extent / 2 - AppSpacing.xxxs;
      return min <= max ? value.clamp(min, max) : (start + end) / 2;
    }

    final center = Offset(
      fitCenter(offsetInCanvas.dx, size.width, clip.left, clip.right),
      fitCenter(offsetInCanvas.dy, size.height, clip.top, clip.bottom),
    );
    final rect = Rect.fromCenter(
      center: center,
      width: size.width,
      height: size.height,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(size.height / 2)),
      Paint()..color = color,
    );
    textPainter.paint(
      canvas,
      Offset(
        center.dx - textPainter.width / 2,
        center.dy - textPainter.height / 2,
      ),
    );
    textPainter.dispose();
  }

  @override
  Size getSize(FlSpot spot) {
    final textPainter = _labelPainter();
    final size = _markerSize(textPainter);
    textPainter.dispose();
    return size;
  }

  @override
  Color get mainColor => color;

  @override
  FlDotPainter lerp(FlDotPainter a, FlDotPainter b, double t) {
    return this;
  }

  @override
  List<Object?> get props => [
    label,
    color,
    textColor,
    labelStyle,
    textScaler,
    radius,
  ];
}

String _forecastAxisLabel(NumberFormat format, double value, bool isPrivate) {
  final formatted = format.format(value);
  return isPrivate ? maskAmountDigits(formatted) : formatted;
}

double _forecastYAxisInterval(double min, double max) {
  final raw = (max - min) / 5;
  if (raw <= 0 || !raw.isFinite) return 1;
  if (raw >= 1) return raw.roundToDouble();
  final magnitude = math
      .pow(10, (math.log(raw) / math.ln10).floor())
      .toDouble();
  return (raw / magnitude).roundToDouble() * magnitude;
}

List<double> _forecastAxisTicks(double min, double max, double interval) {
  final first = (min / interval).ceilToDouble() * interval;
  final values = <double>[];
  for (var i = 0; i < 9; i++) {
    final tick = first + i * interval;
    if (tick >= max) break;
    if (tick > min) values.add(tick);
  }
  return values;
}

NumberFormat _forecastNumberFormat(
  String locale,
  String symbol,
  double min,
  double max,
  double interval,
) {
  final values = _forecastAxisTicks(min, max, interval);
  var format = NumberFormat.compactCurrency(locale: locale, symbol: symbol);
  for (var digits = 4; digits <= 17; digits++) {
    if (values.map(format.format).toSet().length == values.length) break;
    format =
        NumberFormat.compactCurrency(
            locale: locale,
            symbol: symbol,
            decimalDigits: digits - 2,
          )
          ..minimumSignificantDigits = digits
          ..minimumSignificantDigitsStrict = false;
  }
  return format;
}

double _forecastYAxisWidth(
  BuildContext context,
  NumberFormat format,
  double min,
  double max,
  double interval,
  bool isPrivate,
) {
  final style = Theme.of(context).textTheme.labelSmall
      ?.copyWith(fontWeight: FontWeight.w600);
  final values = _forecastAxisTicks(min, max, interval);
  var width = 0.0;
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );
  for (final value in values) {
    painter.text = TextSpan(
      text: _forecastAxisLabel(format, value, isPrivate),
      style: style,
    );
    painter.layout();
    width = math.max(width, painter.width);
  }
  painter.dispose();
  return math.max(50, width.ceilToDouble() + AppSpacing.xs);
}

Size _forecastDateLabelSize(BuildContext context, String pattern) {
  final formatter = DateFormat(pattern);
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );
  var width = 0.0;
  for (var month = 1; month <= 12; month++) {
    painter.text = TextSpan(
      text: formatter.format(DateTime(2088, month, 28)),
      style: Theme.of(context).textTheme.labelSmall,
    );
    painter.layout();
    width = math.max(width, painter.width);
  }
  final size = Size(width, painter.height);
  painter.dispose();
  return size;
}

const _maxForecastDateLabels = 4;

int _forecastDateLabelCount(double plotWidth, double labelWidth) {
  return (plotWidth / (labelWidth + AppSpacing.xs)).floor().clamp(
    1,
    _maxForecastDateLabels,
  );
}

class DynamicForecastLineChart extends StatefulWidget {
  final List<FlSpot> spots;
  final double chartWidth;
  final Color lineColor;
  final List<dynamic> balanceCurve;
  final String locale;
  final Map<double, String> payoffDots;
  final String currencySymbol;
  final bool isPrivate;

  const DynamicForecastLineChart({
    super.key,
    required this.spots,
    required this.chartWidth,
    required this.lineColor,
    required this.balanceCurve,
    required this.locale,
    required this.payoffDots,
    required this.currencySymbol,
    this.isPrivate = false,
  });

  @override
  State<DynamicForecastLineChart> createState() =>
      _DynamicForecastLineChartState();
}

class _DynamicForecastLineChartState extends State<DynamicForecastLineChart> {
  double _currentMinX = 0;
  double _currentMaxX = 100;
  double _currentMinY = 0;
  double _currentMaxY = 100;

  static const double _minRange = 14; // most zoomed-in: ~2 weeks visible

  // Window captured at the start of a pinch/drag gesture, used for stable
  // scale + pan math.
  double _startMinX = 0;
  double _startMaxX = 0;
  double _startFocalPx = 0;

  @override
  void initState() {
    super.initState();
    _initBounds();
  }

  double get _totalRange {
    if (widget.spots.length < 2) return 0;
    return widget.spots.last.x - widget.spots.first.x;
  }

  void _initBounds() {
    if (widget.spots.isEmpty) return;
    final firstX = widget.spots.first.x;
    final lastX = widget.spots.last.x;
    // Default view: focus on the near term (~3 months back to ~15 months
    // ahead of today at x=0), the most actionable window. Pinch/scroll to
    // explore the full 6-year range.
    double minX = math.max(firstX, -90);
    double maxX = math.min(lastX, 455);
    if (maxX - minX < _minRange) {
      minX = firstX;
      maxX = lastX;
    }
    _setWindow(minX, maxX);
  }

  /// Applies a visible X window, clamping it to the data bounds and the
  /// minimum zoom range, then refreshes the Y limits to fit what's visible.
  void _setWindow(double minX, double maxX) {
    if (widget.spots.isEmpty) return;
    final first = widget.spots.first.x;
    final last = widget.spots.last.x;
    final total = last - first;
    if (total <= 0) {
      _currentMinX = first - 1;
      _currentMaxX = last + 1;
      _updateYLimits();
      return;
    }
    double range = maxX - minX;
    if (range < _minRange) range = _minRange;
    if (range >= total) {
      minX = first;
      maxX = last;
    } else {
      if (minX < first) {
        minX = first;
        maxX = first + range;
      }
      if (maxX > last) {
        maxX = last;
        minX = last - range;
      }
    }
    _currentMinX = minX;
    _currentMaxX = maxX;
    _updateYLimits();
  }

  @override
  void didUpdateWidget(DynamicForecastLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spots != widget.spots) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setState(() => _updateYLimits());
      });
    }
  }

  void _updateYLimits() {
    if (widget.spots.isEmpty) return;

    double minY = double.infinity;
    double maxY = double.negativeInfinity;

    for (final spot in widget.spots) {
      if (spot.x >= _currentMinX && spot.x <= _currentMaxX) {
        if (spot.y < minY) minY = spot.y;
        if (spot.y > maxY) maxY = spot.y;
      }
    }

    if (minY == double.infinity) {
      minY = 0;
      maxY = 100;
    }

    if (minY == maxY) {
      minY -= 50;
      maxY += 50;
    }

    final range = maxY - minY;
    minY -= range * 0.1;
    maxY += range * 0.1;

    _currentMinY = minY;
    _currentMaxY = maxY;
  }

  /// Zoom around a fractional focal point (0 = left edge .. 1 = right edge) by
  /// [factor] (< 1 zooms in, > 1 zooms out).
  void _applyZoom(double factor, double focalFrac) {
    if (_totalRange <= 0) return;
    final range = _currentMaxX - _currentMinX;
    final newRange = (range * factor).clamp(_minRange, _totalRange);
    final focalDataX = _currentMinX + focalFrac * range;
    final newMinX = focalDataX - focalFrac * newRange;
    setState(() => _setWindow(newMinX, newMinX + newRange));
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startMinX = _currentMinX;
    _startMaxX = _currentMaxX;
    _startFocalPx = details.localFocalPoint.dx;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_totalRange <= 0) return;
    final width = context.size?.width ?? 300;
    if (width <= 0) return;
    final startRange = _startMaxX - _startMinX;
    final focalFrac = (_startFocalPx / width).clamp(0.0, 1.0);
    // Pinch to zoom relative to the window captured at gesture start.
    final newRange = (startRange / details.scale).clamp(_minRange, _totalRange);
    final focalDataX = _startMinX + focalFrac * startRange;
    double newMinX = focalDataX - focalFrac * newRange;
    // Drag to pan by how far the focal point moved since the gesture started.
    final panPx = details.localFocalPoint.dx - _startFocalPx;
    newMinX -= (panPx / width) * newRange;
    setState(() => _setWindow(newMinX, newMinX + newRange));
  }

  // Mouse-wheel / trackpad zoom for web & desktop, centred on the pointer.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final width = context.size?.width ?? 300;
      final focalFrac = width <= 0
          ? 0.5
          : (event.localPosition.dx / width).clamp(0.0, 1.0);
      final zoomingIn = event.scrollDelta.dy < 0;
      _applyZoom(zoomingIn ? 0.85 : 1.0 / 0.85, focalFrac);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.spots.isEmpty) return const SizedBox.shrink();

    final yInterval = _forecastYAxisInterval(_currentMinY, _currentMaxY);

    final numberFormat = _forecastNumberFormat(
      widget.locale,
      widget.currencySymbol,
      _currentMinY,
      _currentMaxY,
      yInterval,
    );
    final yAxisWidth = _forecastYAxisWidth(
      context,
      numberFormat,
      _currentMinY,
      _currentMaxY,
      yInterval,
      widget.isPrivate,
    );
    // Themed marker color for payoff milestones so they stay legible (and
    // don't clash with the primary "today" line) across light/dark/AMOLED.
    final scheme = Theme.of(context).colorScheme;
    final payoffColor = scheme.tertiary;
    final onPayoffColor = scheme.onTertiary;
    final xRange = _currentMaxX - _currentMinX;
    // Choose enough detail even when the maximum number of ticks fits.
    final minimumTickSpacing = xRange / _maxForecastDateLabels;
    final datePattern = minimumTickSpacing <= 31
        ? 'dd MMM'
        : minimumTickSpacing <= 366
        ? 'MMM yy'
        : 'yyyy';
    final dateLabelSize = _forecastDateLabelSize(context, datePattern);

    return LayoutBuilder(
      builder: (context, constraints) {
        final plotWidth = math.max(
          0.0,
          constraints.maxWidth - yAxisWidth - AppSpacing.md,
        );
        final labelCount = _forecastDateLabelCount(
          plotWidth,
          dateLabelSize.width,
        );
        final xInterval = math.max(1.0, (xRange / labelCount).ceilToDouble());
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Listener(
                onPointerSignal: _onPointerSignal,
                child: GestureDetector(
                  onScaleStart: _onScaleStart,
                  onScaleUpdate: _onScaleUpdate,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      top: AppSpacing.xs,
                      bottom: AppSpacing.xs,
                      right: AppSpacing.md,
                    ),
                    child: RepaintBoundary(
                      child: LineChart(
                        LineChartData(
                          minY: _currentMinY,
                          maxY: _currentMaxY,
                          minX: _currentMinX,
                          maxX: _currentMaxX,
                          baselineX: labelCount == 1
                              ? (_currentMinX + _currentMaxX) / 2
                              : 0,
                          clipData: const FlClipData.all(),
                          lineTouchData: LineTouchData(
                            touchTooltipData: LineTouchTooltipData(
                              getTooltipColor: (spot) =>
                                  Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHigh,
                              getTooltipItems: (touchedSpots) {
                                return touchedSpots.map((spot) {
                                  final now = DateTime.now();
                                  final today = DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                  );
                                  final date = addCalendarDays(
                                    today,
                                    spot.x.toInt(),
                                  );
                                  final dateStr = DateFormat('dd MMM yyyy')
                                      .format(date);

                                  final amt = NumberFormat.decimalPattern(
                                    widget.locale,
                                  ).format(spot.y);
                                  final rawMoneyStr =
                                      '${widget.currencySymbol}$amt';
                                  final moneyStr = widget.isPrivate
                                      ? maskAmountDigits(rawMoneyStr)
                                      : rawMoneyStr;

                                  return LineTooltipItem(
                                    '$moneyStr\n',
                                    TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: dateStr,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                              fontWeight: FontWeight.normal,
                                            ),
                                      ),
                                    ],
                                  );
                                }).toList();
                              },
                            ),
                          ),
                          extraLinesData: ExtraLinesData(
                            verticalLines: [
                              VerticalLine(
                                x: 0,
                                color: Theme.of(context).colorScheme.primary
                                    .withValues(alpha: 0.5),
                                dashArray: [5, 5],
                                label: VerticalLineLabel(
                                  show: true,
                                  padding: const EdgeInsets.only(
                                    bottom: AppSpacing.xl,
                                    left: AppSpacing.xxs,
                                  ),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                  labelResolver: (_) => "Today",
                                ),
                              ),
                              ...widget.payoffDots.keys.map((x) {
                                final now = DateTime.now();
                                final today = DateTime(
                                  now.year,
                                  now.month,
                                  now.day,
                                );
                                final date = addCalendarDays(today, x.toInt());
                                final dateStr = DateFormat('dd MMM yy')
                                    .format(date);

                                return VerticalLine(
                                  x: x,
                                  color: payoffColor.withValues(alpha: 0.5),
                                  strokeWidth: 1,
                                  dashArray: [3, 3],
                                  label: VerticalLineLabel(
                                    show: true,
                                    padding: const EdgeInsets.only(
                                      bottom: AppSpacing.xxs,
                                      left: AppSpacing.xxs,
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: payoffColor,
                                          fontWeight: FontWeight.bold,
                                        ),
                                    labelResolver: (_) => dateStr,
                                  ),
                                );
                              }),
                            ],
                          ),
                          lineBarsData: [
                            LineChartBarData(
                              spots: widget.spots,
                              isCurved: true,
                              color: widget.lineColor,
                              barWidth: 4,
                              shadow: BoxShadow(
                                color: widget.lineColor.withValues(alpha: 0.5),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                              belowBarData: BarAreaData(
                                show: true,
                                cutOffY: _currentMinY,
                                gradient: LinearGradient(
                                  colors: [
                                    widget.lineColor.withValues(alpha: 0.5),
                                    widget.lineColor.withValues(alpha: 0.0),
                                  ],
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                ),
                              ),
                              dotData: FlDotData(
                                checkToShowDot: (spot, barData) =>
                                    widget.payoffDots.containsKey(spot.x),
                                getDotPainter: (spot, percent, barData, index) {
                                  final label = widget.payoffDots[spot.x];
                                  if (label != null) {
                                    return NumberedDotPainter(
                                      label,
                                      color: payoffColor,
                                      textColor: onPayoffColor,
                                      labelStyle: Theme.of(context)
                                          .textTheme
                                          .labelMedium,
                                      textScaler: MediaQuery.textScalerOf(
                                        context,
                                      ),
                                    );
                                  }
                                  return FlDotCirclePainter(
                                    radius: 0,
                                    color: Colors.transparent,
                                  );
                                },
                              ),
                            ),
                          ],
                          titlesData: FlTitlesData(
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: math.max(
                                  30,
                                  dateLabelSize.height + AppSpacing.xs,
                                ),
                                interval: xInterval,
                                minIncluded: false,
                                maxIncluded: false,
                                getTitlesWidget: (value, meta) {
                                  final now = DateTime.now();
                                  final today = DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                  );
                                  final date = addCalendarDays(
                                    today,
                                    value.toInt(),
                                  );

                                  final dateStr = DateFormat(datePattern)
                                      .format(date);
                                  return Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppSpacing.xs,
                                    ),
                                    child: Text(
                                      dateStr,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                  );
                                },
                              ),
                            ),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: yAxisWidth,
                                interval: yInterval,
                                minIncluded: false,
                                maxIncluded: false,
                                getTitlesWidget: (value, meta) {
                                  return Padding(
                                    padding: const EdgeInsets.only(
                                      right: AppSpacing.xs,
                                    ),
                                    child: Text(
                                      _forecastAxisLabel(
                                        numberFormat,
                                        value,
                                        widget.isPrivate,
                                      ),
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            topTitles: const AxisTitles(),
                            rightTitles: const AxisTitles(),
                          ),
                          gridData: FlGridData(
                            verticalInterval: xInterval,
                            horizontalInterval: yInterval,
                          ),
                          borderData: FlBorderData(show: false),
                        ),
                        duration: Duration.zero,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _ChartZoomControls(
              onZoomIn: () => _applyZoom(0.6, 0.5),
              onZoomOut: () => _applyZoom(1.0 / 0.6, 0.5),
              onReset: () => setState(_initBounds),
            ),
          ],
        );
      },
    );
  }
}

/// Zoom controls for devices without pinch or scroll gestures.
class _ChartZoomControls extends StatelessWidget {
  const _ChartZoomControls({
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onReset,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(IconData icon, VoidCallback onTap, String tooltip) {
      return Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.92),
        shape: const CircleBorder(),
        elevation: 2,
        child: IconButton(
          tooltip: tooltip,
          iconSize: 20,
          visualDensity: VisualDensity.standard,
          constraints: const BoxConstraints.tightFor(
            width: kMinInteractiveDimension,
            height: kMinInteractiveDimension,
          ),
          padding: EdgeInsets.zero,
          onPressed: onTap,
          icon: Icon(icon, color: scheme.onSurface),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(Icons.add_rounded, onZoomIn, 'Zoom in'),
        const SizedBox(width: AppSpacing.xs),
        button(Icons.remove_rounded, onZoomOut, 'Zoom out'),
        const SizedBox(width: AppSpacing.xs),
        button(Icons.center_focus_strong_outlined, onReset, 'Reset view'),
      ],
    );
  }
}

class DynamicForecastBarChart extends StatefulWidget {
  final List<BarChartGroupData> barGroups;
  final double chartWidth;
  final List<DateTime> timeKeys;
  final String locale;
  final String currencySymbol;
  final bool isPrivate;

  const DynamicForecastBarChart({
    super.key,
    required this.barGroups,
    required this.chartWidth,
    required this.timeKeys,
    required this.locale,
    required this.currencySymbol,
    this.isPrivate = false,
  });

  @override
  State<DynamicForecastBarChart> createState() =>
      _DynamicForecastBarChartState();
}

class _DynamicForecastBarChartState extends State<DynamicForecastBarChart> {
  double _currentMinX = 0;
  double _currentMaxX = 100;
  double _currentMinY = 0;
  double _currentMaxY = 100;

  double _zoomPercent = 0.5;

  @override
  void initState() {
    super.initState();
    _initBounds();
  }

  void _initBounds() {
    if (widget.barGroups.isNotEmpty) {
      final totalRange = widget.barGroups.length - 1.0;

      final initialRange = (totalRange / 3.0).clamp(4.0, totalRange);

      _currentMinX = 0;
      _currentMaxX = initialRange;
      if (_currentMaxX > totalRange) _currentMaxX = totalRange;

      _zoomPercent = totalRange > 0 ? 1.0 - (initialRange / totalRange) : 0.0;
      if (_zoomPercent < 0) _zoomPercent = 0;
      if (_zoomPercent > 1) _zoomPercent = 1;

      _updateYLimits();
    }
  }

  @override
  void didUpdateWidget(DynamicForecastBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.barGroups != widget.barGroups) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setState(() => _updateYLimits());
      });
    }
  }

  void _updateYLimits() {
    if (widget.barGroups.isEmpty) return;

    double minY = double.infinity;
    double maxY = double.negativeInfinity;

    for (int i = 0; i < widget.barGroups.length; i++) {
      if (i >= _currentMinX - 1 && i <= _currentMaxX + 1) {
        final group = widget.barGroups[i];
        if (group.barRods.isNotEmpty) {
          final y = group.barRods.first.toY;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }

    if (minY == double.infinity) {
      minY = 0;
      maxY = 100;
    }
    if (minY == maxY) {
      minY -= 50;
      maxY += 50;
    }

    final range = maxY - minY;
    minY -= range * 0.1;
    maxY += range * 0.1;

    _currentMinY = minY;
    _currentMaxY = maxY;
  }

  void _onSliderChange(double val) {
    if (widget.barGroups.isEmpty) return;
    final totalRange = widget.barGroups.length - 1.0;
    if (totalRange <= 0) return;

    setState(() {
      _zoomPercent = val;
      const minRange = 4.0;
      final newRange = minRange + (1.0 - val) * (totalRange - minRange);

      final center = (_currentMinX + _currentMaxX) / 2;
      _currentMinX = center - newRange / 2;
      _currentMaxX = center + newRange / 2;

      if (_currentMinX < 0) {
        _currentMinX = 0;
        _currentMaxX = _currentMinX + newRange;
      }
      if (_currentMaxX > totalRange) {
        _currentMaxX = totalRange;
        _currentMinX = _currentMaxX - newRange;
      }

      _updateYLimits();
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (widget.barGroups.isEmpty) return;

    final width = context.size?.width ?? 300;
    final range = _currentMaxX - _currentMinX;
    final deltaX = -(details.delta.dx / width) * range;

    setState(() {
      _currentMinX += deltaX;
      _currentMaxX += deltaX;

      final totalRange = widget.barGroups.length - 1.0;

      if (_currentMinX < 0) {
        final diff = 0 - _currentMinX;
        _currentMinX += diff;
        _currentMaxX += diff;
      }
      if (_currentMaxX > totalRange) {
        final diff = _currentMaxX - totalRange;
        _currentMinX -= diff;
        _currentMaxX -= diff;
      }

      _updateYLimits();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.barGroups.isEmpty) return const SizedBox.shrink();

    final yInterval = _forecastYAxisInterval(_currentMinY, _currentMaxY);

    final numberFormat = _forecastNumberFormat(
      widget.locale,
      widget.currencySymbol,
      _currentMinY,
      _currentMaxY,
      yInterval,
    );
    final yAxisWidth = _forecastYAxisWidth(
      context,
      numberFormat,
      _currentMinY,
      _currentMaxY,
      yInterval,
      widget.isPrivate,
    );

    final visibleGroups = widget.barGroups
        .where((g) => g.x >= _currentMinX.floor() && g.x <= _currentMaxX.ceil())
        .toList();

    final widthAvailable = MediaQuery.of(context).size.width - 64;
    final visibleCount = visibleGroups.length;
    double dynamicBarWidth = visibleCount > 0
        ? (widthAvailable / visibleCount) * 0.5
        : 12.0;
    if (dynamicBarWidth > 20) dynamicBarWidth = 20;
    if (dynamicBarWidth < 2) dynamicBarWidth = 2;

    final updatedVisibleGroups = visibleGroups.map((g) {
      final oldRod = g.barRods.first;
      return BarChartGroupData(
        x: g.x,
        barRods: [oldRod.copyWith(width: dynamicBarWidth)],
      );
    }).toList();
    final xRange = _currentMaxX - _currentMinX;
    final datePattern = xRange <= 12
        ? 'dd MMM'
        : xRange <= 52
        ? 'MMM yy'
        : 'yyyy';
    final dateLabelSize = _forecastDateLabelSize(context, datePattern);

    return LayoutBuilder(
      builder: (context, constraints) {
        final plotWidth = math.max(
          0.0,
          constraints.maxWidth - yAxisWidth - AppSpacing.md,
        );
        final labelCount = _forecastDateLabelCount(
          plotWidth,
          dateLabelSize.width,
        );
        final labelEvery = math.max(1, (visibleCount / labelCount).ceil());
        final labelGroups = <int>{
          if (labelCount == 1 && visibleGroups.isNotEmpty)
            visibleGroups[visibleCount ~/ 2].x
          else
            for (var i = 0; i < visibleCount; i += labelEvery)
              visibleGroups[i].x,
        };
        return Column(
          children: [
            Expanded(
              child: GestureDetector(
                onHorizontalDragUpdate: _onPanUpdate,
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.xs,
                    bottom: AppSpacing.xs,
                    right: AppSpacing.md,
                  ),
                  child: RepaintBoundary(
                    child: BarChart(
                      BarChartData(
                        minY: _currentMinY,
                        maxY: _currentMaxY,
                        barGroups: updatedVisibleGroups,
                        titlesData: FlTitlesData(
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: math.max(
                                36,
                                dateLabelSize.height + AppSpacing.xs,
                              ),
                              minIncluded: false,
                              maxIncluded: false,
                              getTitlesWidget: (value, meta) {
                                final idx = value.toInt();
                                if (labelGroups.contains(idx) &&
                                    idx >= 0 &&
                                    idx < widget.timeKeys.length) {
                                  final date = widget.timeKeys[idx];
                                  final str = DateFormat(datePattern)
                                      .format(date);
                                  return Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppSpacing.xs,
                                    ),
                                    child: Text(
                                      str,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            ),
                          ),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: yAxisWidth,
                              interval: yInterval,
                              minIncluded: false,
                              maxIncluded: false,
                              getTitlesWidget: (value, meta) {
                                return Padding(
                                  padding: const EdgeInsets.only(
                                    right: AppSpacing.xs,
                                  ),
                                  child: Text(
                                    _forecastAxisLabel(
                                      numberFormat,
                                      value,
                                      widget.isPrivate,
                                    ),
                                    textAlign: TextAlign.right,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                );
                              },
                            ),
                          ),
                          topTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                        ),
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          horizontalInterval: yInterval,
                        ),
                        borderData: FlBorderData(show: false),
                      ),
                      duration: Duration.zero,
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Icon(
                  Icons.zoom_out_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                Expanded(
                  child: GlassSlider(
                    value: _zoomPercent,
                    onChanged: _onSliderChange,
                  ),
                ),
                Icon(
                  Icons.zoom_in_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class LoanForecastView extends ConsumerStatefulWidget {
  const LoanForecastView({required this.state, required this.loans, super.key});

  final LedgerState state;
  final List<Account> loans;

  @override
  ConsumerState<LoanForecastView> createState() => _LoanForecastViewState();
}

class _LoanForecastViewState extends ConsumerState<LoanForecastView> {
  /// Screen-reader summary of the projected cash chart.
  String _forecastChartSummary(List<ForecastDataPoint> curve) {
    if (curve.isEmpty) return 'Projected liquid cash chart, no data';
    final preferences = widget.state.preferences;
    String spoken(int minor) => spokenMoneyIfPrivate(
      widget.state,
      formatMoney(
        Money(amountMinor: minor, currency: preferences.baseCurrency),
        preferences.locale,
      ),
    );
    final lowest = curve.reduce(
      (a, b) => b.netBalanceMinor < a.netBalanceMinor ? b : a,
    );
    return 'Projected liquid cash chart, from '
        '${spoken(curve.first.netBalanceMinor)} to '
        '${spoken(curve.last.netBalanceMinor)}, lowest '
        '${spoken(lowest.netBalanceMinor)}';
  }

  late final TextEditingController _emergencyController;
  late double _extraAllocationPercent;
  late double _debouncedExtraAllocationPercent;
  late List<Account> _priorityLoans;
  Timer? _forecastDebounce;
  Timer? _emergencyDebounce;
  LoanForecastSimulationResult? _cachedResult;
  List<FlSpot>? _cachedSpots;
  Map<double, String>? _cachedPayoffDots;
  Object? _cachedSimKey;

  void _syncPriorityLoans() {
    final prefs = widget.state.preferences;
    _priorityLoans = List.from(widget.loans);

    final savedOrder = prefs.loanPriorityIds;
    _priorityLoans.sort((a, b) {
      final aIndex = savedOrder.indexOf(a.id);
      final bIndex = savedOrder.indexOf(b.id);
      if (aIndex != -1 && bIndex != -1) {
        return aIndex.compareTo(bIndex);
      }
      if (aIndex != -1) return -1;
      if (bIndex != -1) return 1;

      final aRate =
          effectiveLoanDetails(widget.state, a).interestRatePercent ?? 0;
      final bRate =
          effectiveLoanDetails(widget.state, b).interestRatePercent ?? 0;
      return bRate.compareTo(aRate);
    });
  }

  @override
  void initState() {
    super.initState();
    final prefs = widget.state.preferences;
    final digits = minorUnits(prefs.baseCurrency);
    final baseMinors = math.pow(10, digits).toInt();
    final emergencyText =
        digits == 0 || prefs.forecastEmergencyCashMinor % baseMinors == 0
        ? (prefs.forecastEmergencyCashMinor ~/ baseMinors).toString()
        : (prefs.forecastEmergencyCashMinor / baseMinors).toStringAsFixed(
            digits,
          );
    _emergencyController = TextEditingController(text: emergencyText);
    _extraAllocationPercent = prefs.forecastExtraAllocationPercent;
    _debouncedExtraAllocationPercent = _extraAllocationPercent;
    _syncPriorityLoans();
  }

  @override
  void didUpdateWidget(LoanForecastView oldWidget) {
    super.didUpdateWidget(oldWidget);

    final currentIds = _priorityLoans.map((l) => l.id).toSet();
    final newIds = widget.loans.map((l) => l.id).toSet();

    bool needsSync = false;

    if (currentIds.length != newIds.length || !currentIds.containsAll(newIds)) {
      needsSync = true;
    }

    final savedOrder = widget.state.preferences.loanPriorityIds;
    if (!needsSync && savedOrder.length == _priorityLoans.length) {
      for (int i = 0; i < savedOrder.length; i++) {
        if (savedOrder[i] != _priorityLoans[i].id) {
          needsSync = true;
          break;
        }
      }
    } else if (savedOrder.length != _priorityLoans.length) {
      needsSync = true;
    }

    if (needsSync) {
      _syncPriorityLoans();
    } else {
      final newLoansMap = {for (var l in widget.loans) l.id: l};
      for (int i = 0; i < _priorityLoans.length; i++) {
        if (newLoansMap.containsKey(_priorityLoans[i].id)) {
          _priorityLoans[i] = newLoansMap[_priorityLoans[i].id]!;
        }
      }
    }
  }

  void _flushEmergencyCash() {
    _emergencyDebounce?.cancel();
    if (!mounted) return;
    final newMinor = _amountMinorFromInput(
      _emergencyController.text,
      widget.state.preferences.baseCurrency,
    ).abs();
    ref
        .read(ledgerProvider.notifier)
        .updatePreferencesWith(
          (livePreferences) =>
              livePreferences.copyWith(forecastEmergencyCashMinor: newMinor),
        );
  }

  @override
  void dispose() {
    _forecastDebounce?.cancel();
    _emergencyDebounce?.cancel();
    _emergencyController.dispose();
    super.dispose();
  }

  // Snap a stored allocation fraction to the nearest preset segment.
  double _snapAllocation(double value) {
    if (value < 0.25) return 0.0;
    if (value < 0.75) return 0.5;
    return 1.0;
  }

  String _allocationHint(double value) {
    if (value <= 0.0) {
      return 'Only the scheduled EMI is paid — no early payoff.';
    }
    if (value < 1.0) {
      return 'Half of your spare cash accelerates the priority loan.';
    }
    return 'All spare cash above your buffer goes to the priority loan.';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loans.isEmpty) {
      return const EmptyState(
        icon: Icons.account_balance_outlined,
        title: 'No loans yet',
        body: 'Create a loan account to see payoff projections.',
      );
    }

    final baseCurrency = widget.state.preferences.baseCurrency;
    final baseMinorsScale = math.pow(10, minorUnits(baseCurrency)).toInt();
    final emergencyMinor = _amountMinorFromInput(
      _emergencyController.text,
      baseCurrency,
    ).abs();

    final activeLoans = widget.loans.map((loan) {
      final details = effectiveLoanDetails(widget.state, loan);
      final emiTx = existingLoanEmi(widget.state, loan.id);
      final rawEmi =
          details.repaymentAmount?.amountMinor.abs() ??
          emiTx?.amount.amountMinor.abs() ??
          0;
      final emiCurrency =
          details.repaymentAmount?.currency ??
          emiTx?.amount.currency ??
          loan.currency;
      final convertedEmi =
          tryConvertMoney(
            widget.state,
            Money(amountMinor: rawEmi, currency: emiCurrency),
            baseCurrency,
          )?.amountMinor ??
          0;
      final frequency =
          emiTx?.recurrenceFrequency ?? details.recurrenceFrequency;
      final interval = emiTx?.recurrenceInterval ?? details.recurrenceInterval;

      double monthlyMultiplier = 1.0;
      if (frequency == 'yearly') {
        monthlyMultiplier = 1 / 12;
      } else if (frequency == 'weekly') {
        monthlyMultiplier = 52 / 12;
      } else if (frequency == 'daily') {
        monthlyMultiplier = 365 / 12;
      }
      final effectiveInterval = interval > 0 ? interval : 1;
      monthlyMultiplier = monthlyMultiplier / effectiveInterval;

      final emi = (convertedEmi * monthlyMultiplier).round();
      final rate = details.interestRatePercent ?? 0;
      final rawBal = accountBalance(widget.state, loan);
      final convertedBal =
          tryConvertMoney(widget.state, rawBal, baseCurrency)?.amountMinor ?? 0;
      final remaining = convertedBal < 0 ? -convertedBal : 0;
      return ActiveLoan(
        account: loan,
        principalMinor: remaining,
        monthlyEmiMinor: emi,
        annualRatePercent: rate,
      );
    }).toList();

    final simKey = (
      widget.state,
      widget.loans,
      emergencyMinor,
      _debouncedExtraAllocationPercent,
      _priorityLoans,
      widget.state.preferences.loanPayoffDelayDays,
      baseMinorsScale,
    );

    if (_cachedSimKey != simKey ||
        _cachedResult == null ||
        _cachedSpots == null ||
        _cachedPayoffDots == null) {
      final computedResult = simulateForecastPayoffGraph(
        state: widget.state,
        activeLoans: activeLoans,
        emergencySavingMinor: emergencyMinor,
        extraPaymentAllocationPercent: _debouncedExtraAllocationPercent,
        loanPriorityIds: _priorityLoans.map((l) => l.id).toList(),
        payoffDelayDays: widget.state.preferences.loanPayoffDelayDays,
      );

      final computedSpots = <FlSpot>[];
      final now = DateTime.now();
      final todayMillis = DateTime(
        now.year,
        now.month,
        now.day,
      ).millisecondsSinceEpoch.toDouble();

      for (int i = 0; i < computedResult.balanceCurve.length; i++) {
        final pt = computedResult.balanceCurve[i];
        final x = (pt.date.millisecondsSinceEpoch - todayMillis) / 86400000.0;
        final y = pt.netBalanceMinor / baseMinorsScale;
        computedSpots.add(FlSpot(x, y));
      }

      if (computedSpots.isEmpty) {
        computedSpots.add(const FlSpot(0, 0));
      }

      final loanNumberMap = <String, int>{};
      for (int i = 0; i < _priorityLoans.length; i++) {
        loanNumberMap[_priorityLoans[i].id] = i + 1;
      }

      final computedPayoffDots = <double, String>{};
      for (final event in computedResult.payoffEvents) {
        final eventX =
            (event.payoffDate.millisecondsSinceEpoch - todayMillis) /
            86400000.0;
        final number = loanNumberMap[event.loan.id]?.toString() ?? '';

        double closestX = 0;
        double minDiff = double.infinity;
        for (final spot in computedSpots) {
          final diff = (spot.x - eventX).abs();
          if (diff < minDiff) {
            minDiff = diff;
            closestX = spot.x;
          }
        }

        if (computedPayoffDots.containsKey(closestX)) {
          computedPayoffDots[closestX] =
              '${computedPayoffDots[closestX]},$number';
        } else {
          computedPayoffDots[closestX] = number;
        }
      }

      _cachedSimKey = simKey;
      _cachedResult = computedResult;
      _cachedSpots = computedSpots;
      _cachedPayoffDots = computedPayoffDots;
    }

    final result = _cachedResult!;
    final spots = _cachedSpots!;
    final payoffDots = _cachedPayoffDots!;

    final locale = widget.state.preferences.locale;
    final scheme = Theme.of(context).colorScheme;
    final currencyFormat = NumberFormat.simpleCurrency(
      locale: locale,
      name: widget.state.preferences.displayCurrency,
    );
    final currencySymbol = currencyFormat.currencySymbol;
    final lineChartWidth = math.max(
      MediaQuery.of(context).size.width - 64,
      spots.length * 1.5,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result.impact.interestSavedMinor > 0 ||
            result.impact.monthsSaved > 0)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.lg),
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [scheme.primary, scheme.tertiary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(AppRadii.md),
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.4),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.bolt_rounded, color: scheme.onPrimary, size: 28),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        'Accelerated Impact',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: scheme.onPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Builder(
                  builder: (context) {
                    final savedText = maskMoneyIfPrivate(
                      widget.state,
                      formatMoney(
                        Money(
                          amountMinor: result.impact.interestSavedMinor,
                          currency: widget.state.preferences.baseCurrency,
                        ),
                        locale,
                      ),
                    );
                    final monthsSaved = result.impact.monthsSaved;
                    return MaskedAmountText(
                      'You could save $savedText in interest and finish $monthsSaved month${monthsSaved == 1 ? '' : 's'} early!',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: scheme.onPrimary,
                            fontWeight: FontWeight.w900,
                            height: 1.2,
                          ),
                    );
                  },
                ),
              ],
            ),
          ),
        SectionCard(
          title: 'Payoff Simulation',
          subtitle: 'Adjust your emergency fund and extra cash allocation to see the payoff graph.',
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: DiscoveryGuideAnchor(
                    id: 'forecast-controls',
                    child: Text(
                      'Emergency Fund / Savings Buffer',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              GlassTextField(
                controller: _emergencyController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  ThousandsSeparatorInputFormatter(
                    widget.state.preferences.locale,
                  ),
                ],
                placeholder: 'Enter amount to protect ($currencySymbol)',
                prefixIcon: const Icon(Icons.savings_outlined),
                onSubmitted: (_) => _flushEmergencyCash(),
                onChanged: (val) {
                  final newMinor = _amountMinorFromInput(
                    val,
                    baseCurrency,
                  ).abs();
                  _emergencyDebounce?.cancel();
                  _emergencyDebounce = Timer(
                    const Duration(milliseconds: 120),
                    () {
                      if (!mounted) return;
                      ref
                          .read(ledgerProvider.notifier)
                          .updatePreferencesWith(
                            (livePreferences) => livePreferences.copyWith(
                              forecastEmergencyCashMinor: newMinor,
                            ),
                          );
                      setState(() {});
                    },
                  );
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue:
                    const [
                      0,
                      7,
                      14,
                      30,
                    ].contains(widget.state.preferences.loanPayoffDelayDays)
                    ? widget.state.preferences.loanPayoffDelayDays
                    : 0,
                decoration: const InputDecoration(
                  labelText: 'Delay before closing loan',
                  prefixIcon: Icon(Icons.timer_outlined),
                ),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Close immediately')),
                  DropdownMenuItem(value: 7, child: Text('Wait 1 week')),
                  DropdownMenuItem(value: 14, child: Text('Wait 2 weeks')),
                  DropdownMenuItem(value: 30, child: Text('Wait 1 month')),
                ],
                onChanged: (val) {
                  if (val != null) {
                    ref
                        .read(ledgerProvider.notifier)
                        .updatePreferencesWith(
                          (livePreferences) => livePreferences.copyWith(
                            loanPayoffDelayDays: val,
                          ),
                        );
                  }
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Extra cash toward loans',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: GlassSegmentedControl(
                  segments: const [
                    GlassSegment(label: 'Base'),
                    GlassSegment(label: 'Balanced'),
                    GlassSegment(label: 'Max'),
                  ],
                  selectedIndex: switch (_snapAllocation(
                    _debouncedExtraAllocationPercent,
                  )) {
                    0.5 => 1,
                    1.0 => 2,
                    _ => 0,
                  },
                  onSegmentSelected: (index) {
                    final val = switch (index) {
                      1 => 0.5,
                      2 => 1.0,
                      _ => 0.0,
                    };
                    setState(() {
                      _extraAllocationPercent = val;
                      _debouncedExtraAllocationPercent = val;
                    });
                    ref
                        .read(ledgerProvider.notifier)
                        .updatePreferencesWith(
                          (livePreferences) => livePreferences.copyWith(
                            forecastExtraAllocationPercent: val,
                          ),
                        );
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _allocationHint(
                  _snapAllocation(_debouncedExtraAllocationPercent),
                ),
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const Gap(AppSpacing.lg),

        SectionCard(
          title: 'Projected Liquid Cash',
          subtitle: 'Pinch, scroll, or tap +/− to zoom · drag to pan. Numbered dots mark when each loan is paid off.',
          child: Semantics(
            container: true,
            label: _forecastChartSummary(result.balanceCurve),
            child: SizedBox(
              height: 380,
              child: DynamicForecastLineChart(
                spots: spots,
                chartWidth: lineChartWidth,
                lineColor: scheme.primary,
                balanceCurve: result.balanceCurve,
                locale: locale,
                payoffDots: payoffDots,
                currencySymbol: currencySymbol,
                isPrivate: widget.state.preferences.privacyModeEnabled,
              ),
            ),
          ),
        ),

        const Gap(AppSpacing.lg),

        SectionCard(
          title: 'Payoff Priority & Timeline',
          subtitle: 'Drag and drop to change priority. The timeline reflects exactly when each loan pays off.',
          child: ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            onReorderItem: (oldIndex, newIndex) {
              setState(() {
                final item = _priorityLoans.removeAt(oldIndex);
                _priorityLoans.insert(newIndex, item);
              });
              final newOrder = _priorityLoans.map((l) => l.id).toList();
              // Important: Delay updatePreferences slightly so the ReorderableListView finishes its animation
              // before the parent triggers a rebuild with the new state.
              Future.delayed(const Duration(milliseconds: 50), () {
                if (mounted) {
                  ref
                      .read(ledgerProvider.notifier)
                      .updatePreferencesWith(
                        (livePreferences) =>
                            livePreferences.copyWith(loanPriorityIds: newOrder),
                      );
                }
              });
            },
            children: _priorityLoans.asMap().entries.map((entry) {
              final index = entry.key;
              final loan = entry.value;
              final event = result.payoffEvents.firstWhereOrNull(
                (e) => e.loan.id == loan.id,
              );
              final payoffStr = event != null
                  ? ' · Pays off ${formatLedgerDate(event.payoffDate, locale)}'
                  : ' · No payoff date (check EMI)';
              final rawBal = accountBalance(widget.state, loan);
              final outstandingBal = rawBal.copyWith(
                amountMinor: rawBal.amountMinor < 0 ? -rawBal.amountMinor : 0,
              );
              final balStr = maskMoneyIfPrivate(
                widget.state,
                'Outstanding: ${formatMoney(outstandingBal, locale)}',
              );

              return AppGroupedTile(
                key: ValueKey(loan.id),
                leading: ReorderableDragStartListener(
                  index: index,
                  child: const Icon(Icons.drag_handle_rounded),
                ),
                title: Row(
                  children: [
                    Semantics(
                      label: 'Priority ${index + 1}',
                      child: CircleAvatar(
                        radius: 12,
                        backgroundColor: scheme.primary,
                        child: Text(
                          '${index + 1}',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: scheme.onPrimary,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(child: Text(loan.name)),
                  ],
                ),
                subtitle: MaskedAmountText('$balStr$payoffStr'),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}

List<TransactionRecord> _postedLoanRepayments(
  LedgerState state,
  String loanId,
) {
  return sortedTransactions(state, includeScheduled: false)
      .where(
        (transaction) =>
            (transaction.accountId == loanId ||
                transaction.counterAccountId == loanId) &&
            (transaction.type == 'loan_repayment' ||
                transaction.type == 'transfer' ||
                (transaction.status == 'void' &&
                    transaction.notes?.toLowerCase() == 'skipped')),
      )
      .toList();
}

List<TransactionRecord> _loanHistoryRepayments(
  LedgerState state,
  String loanId,
) {
  return sortedTransactions(state, includeScheduled: false, hideInterest: true)
      .where(
        (transaction) =>
            transaction.status != 'void' &&
            (transaction.accountId == loanId ||
                transaction.counterAccountId == loanId),
      )
      .toList();
}

String _loanCadenceLabel(AccountLoanDetails details) {
  if (details.repaymentAmount == null) return 'No EMI schedule';
  final n = details.recurrenceInterval < 1 ? 1 : details.recurrenceInterval;
  final unit = switch (details.recurrenceFrequency) {
    'daily' => n == 1 ? 'day' : 'days',
    'weekly' => n == 1 ? 'week' : 'weeks',
    'yearly' => n == 1 ? 'year' : 'years',
    'monthly' => n == 1 ? 'month' : 'months',
    _ => n == 1 ? 'month' : 'months',
  };
  return 'Every $n $unit';
}

({String label, IconData icon, Color color}) _scheduleStatus(
  BuildContext context,
  DateTime? date, {
  required String locale,
  required bool historyMode,
}) {
  final scheme = Theme.of(context).colorScheme;
  if (date == null) {
    return (
      label: historyMode ? 'Past loan' : 'No due date',
      icon: historyMode ? Icons.history_rounded : Icons.schedule_outlined,
      color: scheme.outline,
    );
  }
  final tone = _scheduleTone(date);
  final color = tone.resolve(scheme);
  return (
    label: _scheduleStatusLabel(date, locale: locale, historyMode: historyMode),
    icon: historyMode
        ? Icons.history_rounded
        : tone == MetricTone.danger
        ? Icons.warning_rounded
        : Icons.history_toggle_off_rounded,
    color: color,
  );
}

MetricTone _scheduleTone(DateTime date) {
  final today = DateTime.now();
  final startToday = DateTime(today.year, today.month, today.day);
  final startDate = DateTime(date.year, date.month, date.day);
  final diff = calendarDaysBetween(startToday, startDate);
  if (diff < 0) return MetricTone.danger;
  if (diff <= 7) return MetricTone.warning;
  return MetricTone.standard;
}

String _scheduleStatusLabel(
  DateTime date, {
  required String locale,
  required bool historyMode,
}) {
  return formatLedgerDate(date, locale);
}

String _formatSignedMoney(
  Money money, {
  required bool negative,
  required String locale,
}) {
  final sign = negative ? '-' : '';
  return '$sign${formatMoney(money.copyWith(amountMinor: money.amountMinor.abs()), locale)}';
}

String _nextEmiLabel(
  LedgerState state,
  AccountLoanDetails details,
  TransactionRecord? scheduledEmi, {
  bool isPaidOff = false,
}) {
  if (isPaidOff) return 'Paid off';
  if (scheduledEmi == null) {
    return 'Not scheduled';
  }
  final amount = scheduledEmi.originalAmount ?? scheduledEmi.amount;
  final formattedAmount = maskMoneyIfPrivate(
    state,
    formatMoney(amount, state.preferences.locale),
  );
  if (scheduledEmi.status == 'paused') {
    return 'Paused · $formattedAmount';
  }
  final date = scheduledEmi.occurredAt;
  final parts = [
    formatLedgerDate(date, state.preferences.locale),
    formattedAmount,
  ];
  return parts.join(' · ');
}

double? _optionalDouble(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return double.tryParse(trimmed);
}

int? _optionalInt(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return int.tryParse(trimmed);
}

final _trailingZerosRegex = RegExp(r'0+$');
final _trailingDotRegex = RegExp(r'\.$');
final _nonNumericDotRegex = RegExp(r'[^0-9.]');

String _formatOptionalDecimal(double? value) {
  if (value == null) return '';
  if (value == value.roundToDouble()) return value.round().toString();
  return value
      .toStringAsFixed(2)
      .replaceFirst(_trailingZerosRegex, '')
      .replaceFirst(_trailingDotRegex, '');
}

String? _nonLoanGroupName(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final parts = trimmed
      .split('|')
      .where((part) {
        final key = part.split(':').first.trim().toLowerCase();
        return key != 'rate' && key != 'tenure';
      })
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  return parts.isEmpty ? null : parts.join('|');
}

String? _firstCategoryId(LedgerState state, {String? preferred}) {
  return firstActiveCategory(state, preferred: preferred)?.id;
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
  final clean = value.replaceAll(_nonNumericDotRegex, '');
  if (clean.isEmpty) return 0;
  return parseDecimalMinorUnits(clean, minorUnits(currency)) ?? 0;
}

/// Loan metrics in equal-height pairs; one tile per row at large text so
/// values wrap at word boundaries instead of mid-word.
class _LoanMetricGrid extends StatelessWidget {
  const _LoanMetricGrid({required this.tiles, required this.stack});

  final List<Widget> tiles;
  final bool stack;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    final step = stack ? 1 : 2;
    for (var i = 0; i < tiles.length; i += step) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: AppSpacing.sm));
      rows.add(
        stack || i + 1 >= tiles.length
            ? tiles[i]
            : IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: tiles[i]),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: tiles[i + 1]),
                  ],
                ),
              ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}
