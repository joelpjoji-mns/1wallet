import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:g1455/g1455.dart' as g1455;

import '../common/route_scaffold.dart';
import '../../data/exchange_rate_service.dart';
import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../utils/currency_utils.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../../utils/number_formatter.dart';
import '../common/full_screen_picker.dart';

class CurrenciesScreen extends ConsumerStatefulWidget {
  const CurrenciesScreen({super.key});

  @override
  ConsumerState<CurrenciesScreen> createState() => _CurrenciesScreenState();
}

class _CurrenciesScreenState extends ConsumerState<CurrenciesScreen> {
  final _selectedForDeletion = <String>{};

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);
    final currencies = availableCurrencies(state);
    final total = totalBalance(state);
    final missingRates = unconvertedBalances(state);
    final isSelectionMode = _selectedForDeletion.isNotEmpty;

    return RouteScaffold(
      title: isSelectionMode
          ? '${_selectedForDeletion.length} selected'
          : 'Currencies',
      actions: [
        if (isSelectionMode)
          HeaderIconButton(
            destructive: true,
            tooltip: 'Delete selected',
            semanticLabel: 'Delete selected',
            icon: Icons.delete_outline_rounded,
            onPressed: () {
              for (final c in _selectedForDeletion) {
                ref.read(ledgerProvider.notifier).removeEnabledCurrency(c);
              }
              setState(() => _selectedForDeletion.clear());
            },
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: g1455.GlassButtonGroup(
              finish: ref.watch(toolbarsGlassFinishProvider),
              items: [
                g1455.GlassToolbarItem(
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 20,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  label: 'Refresh rates',
                  onPressed: () async {
                    try {
                      await ref
                          .read(exchangeRateServiceProvider)
                          .refreshRates();
                    } catch (e) {
                      debugPrint('Failed to update exchange rates: $e');
                    }
                  },
                ),
                g1455.GlassToolbarItem(
                  icon: const Icon(Icons.currency_exchange_rounded, size: 20),
                  label: 'Choose display currency',
                  onPressed: () => _chooseDisplayCurrency(context, ref, state),
                ),
              ],
            ),
          ),
        ],
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Display currency',
            subtitle:
                'Totals and approximate secondary values use this currency.',
            actionLabel: 'Change',
            onAction: () => _chooseDisplayCurrency(context, ref, state),
            child: AppMetricRow(
              children: [
                MetricTile(
                  label: 'Current',
                  value: state.preferences.displayCurrency,
                  icon: Icons.currency_exchange_outlined,
                  compact: true,
                ),
                MetricTile(
                  label: 'Total',
                  value: maskMoneyIfPrivate(
                    state,
                    formatMoney(total, state.preferences.locale),
                  ),
                  icon: Icons.account_balance_wallet_outlined,
                  compact: true,
                ),
              ],
            ),
          ),
          if (missingRates.isNotEmpty) ...[
            const Gap(AppSpacing.md),
            Text(
              key: const ValueKey('currencies-unconverted-warning'),
              'Total incomplete. Add exchange rates for '
              '${missingRates.map((item) => item.balance.currency).toSet().join(', ')} '
              'to ${state.preferences.displayCurrency}.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Available currencies',
            subtitle: 'Collected from preferences, accounts, transactions, original amounts, and rates.',
            actionLabel: 'Add',
            onAction: () => _addCurrency(context, ref, state),
            child: Column(
              children: [
                for (final currency in currencies) ...[
                  Dismissible(
                    key: ValueKey(currency),
                    direction: currency == state.preferences.baseCurrency
                        ? DismissDirection.none
                        : DismissDirection.endToStart,
                    confirmDismiss: (_) async {
                      final inUse =
                          state.accounts.any(
                            (a) =>
                                !a.isDeleted &&
                                a.currency.toUpperCase() ==
                                    currency.toUpperCase(),
                          ) ||
                          state.transactions.any(
                            (t) =>
                                t.amount.currency.toUpperCase() ==
                                    currency.toUpperCase() ||
                                t.originalAmount?.currency.toUpperCase() ==
                                    currency.toUpperCase(),
                          );
                      if (!inUse) return true;
                      return showAppConfirmDialog(
                        context,
                        title: 'Remove $currency?',
                        message:
                            '$currency is used by existing accounts or transactions. Removing it only hides it from enabled currencies.',
                        confirmLabel: 'Remove',
                        destructive: true,
                      );
                    },
                    onDismissed: (_) {
                      ref
                          .read(ledgerProvider.notifier)
                          .removeEnabledCurrency(currency);
                    },
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: AppSpacing.lg),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.error,
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                      ),
                      child: Icon(
                        Icons.delete_outline_rounded,
                        color: Theme.of(context).colorScheme.onError,
                      ),
                    ),
                    child: PremiumRow(
                      icon: currency == state.preferences.baseCurrency
                          ? Icons.flag_rounded
                          : iconForCurrency(currency),
                      title: getCurrencyInfo(currency).fullName,
                      subtitle: _currencySubtitle(state, currency),
                      selected: isSelectionMode
                          ? _selectedForDeletion.contains(currency)
                          : currency == state.preferences.displayCurrency,
                      onTap: () {
                        if (isSelectionMode) {
                          if (currency == state.preferences.baseCurrency) {
                            return;
                          }
                          setState(() {
                            if (_selectedForDeletion.contains(currency)) {
                              _selectedForDeletion.remove(currency);
                            } else {
                              _selectedForDeletion.add(currency);
                            }
                          });
                        } else {
                          ref
                              .read(ledgerProvider.notifier)
                              .setDisplayCurrency(currency);
                        }
                      },
                      onLongPress: currency == state.preferences.baseCurrency
                          ? null
                          : () {
                              setState(() {
                                if (_selectedForDeletion.contains(currency)) {
                                  _selectedForDeletion.remove(currency);
                                } else {
                                  _selectedForDeletion.add(currency);
                                }
                              });
                            },
                    ),
                  ),
                  if (currency != currencies.last)
                    const SizedBox(height: AppSpacing.sm),
                ],
              ],
            ),
          ),
          const Gap(AppSpacing.lg),
          SectionCard(
            title: 'Rates',
            subtitle: state.exchangeRates.isEmpty
                ? 'No explicit rates saved; inferred ledger rates are used when possible.'
                : '${state.exchangeRates.length} explicit rate records saved.',
            actionLabel: 'Refresh',
            onAction: () async {
              try {
                await ref.read(exchangeRateServiceProvider).refreshRates();
              } catch (e) {
                debugPrint('Failed to update exchange rates: $e');
              }
            },
            child: Column(
              children: [
                for (final currency in currencies)
                  if (currency != state.preferences.baseCurrency) ...[
                    PremiumRow(
                      icon: Icons.swap_horiz_rounded,
                      title:
                          '${getCurrencyInfo(currency).shortName} to ${getCurrencyInfo(state.preferences.baseCurrency).shortName}',
                      subtitle: _rateSubtitle(state, currency),
                      onTap: () => _editRate(context, ref, state, currency),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                if (currencies.length <= 1)
                  const Padding(
                    padding: EdgeInsets.all(AppSpacing.md),
                    child: Text('Add another currency to set exchange rates.'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseDisplayCurrency(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
  ) async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Display currency',
      searchHint: 'Search currencies',
      selectedValue: state.preferences.displayCurrency,
      options: [
        for (final currency in availableCurrencies(state))
          PickerOption(
            value: currency,
            title: getCurrencyInfo(currency).shortName,
            searchText: '$currency ${getCurrencyInfo(currency).name}',
            subtitle: _currencySubtitle(state, currency),
            icon: currency == state.preferences.baseCurrency
                ? Icons.flag_rounded
                : iconForCurrency(currency),
          ),
      ],
    );
    if (next == null) return;
    await ref.read(ledgerProvider.notifier).setDisplayCurrency(next);
  }

  String _currencySubtitle(LedgerState state, String currency) {
    final parts = <String>[];
    if (currency == state.preferences.baseCurrency) parts.add('Base');
    if (currency == state.preferences.displayCurrency) parts.add('Display');
    if (state.preferences.enabledCurrencies.contains(currency)) {
      parts.add('Enabled');
    }
    final accountCount = state.accounts
        .where((account) => account.currency.toUpperCase() == currency)
        .length;
    if (accountCount > 0) {
      parts.add(accountCount == 1 ? '1 account' : '$accountCount accounts');
    }
    final movementCount = state.transactions
        .where(
          (transaction) =>
              transaction.amount.currency.toUpperCase() == currency ||
              transaction.baseAmount.currency.toUpperCase() == currency ||
              transaction.originalAmount?.currency.toUpperCase() == currency ||
              transaction.counterAmount?.currency.toUpperCase() == currency,
        )
        .length;
    if (movementCount > 0) {
      parts.add(movementCount == 1 ? '1 movement' : '$movementCount movements');
    }
    return parts.isEmpty ? 'Available for display' : parts.join(' · ');
  }

  Future<void> _addCurrency(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
  ) async {
    final next = await showFullScreenPicker<String>(
      context: context,
      title: 'Add currency',
      searchHint: 'Search currencies',
      options: [
        for (final currency
            in currencyDetails.keys
                .where((c) => !state.preferences.enabledCurrencies.contains(c))
                .toList()
              ..sort())
          PickerOption(
            value: currency,
            title: getCurrencyInfo(currency).fullName,
            searchText: '$currency ${getCurrencyInfo(currency).name}',
            icon: iconForCurrency(currency),
          ),
      ],
    );
    if (next != null) {
      await ref.read(ledgerProvider.notifier).addEnabledCurrency(next);
      // Fetch rates immediately so the new currency has a valid rate
      try {
        await ref.read(exchangeRateServiceProvider).refreshRates();
      } catch (e) {
        debugPrint('Failed to fetch initial rate for new currency: $e');
      }
    }
  }

  String _rateSubtitle(LedgerState state, String currency) {
    final rate = latestExchangeRate(
      state,
      currency,
      state.preferences.baseCurrency,
    );
    if (rate != null) {
      return '1 $currency = ${rate.rate} ${state.preferences.baseCurrency}';
    }
    final inferred = rateBetween(
      state,
      currency,
      state.preferences.baseCurrency,
    );
    if (inferred != null) {
      return 'Inferred: 1 $currency = ${inferred.toStringAsFixed(4)} ${state.preferences.baseCurrency}';
    }
    return 'Not set. Tap to set explicit rate.';
  }

  Future<void> _editRate(
    BuildContext context,
    WidgetRef ref,
    LedgerState state,
    String currency,
  ) async {
    final rate = latestExchangeRate(
      state,
      currency,
      state.preferences.baseCurrency,
    );
    var initialText = '';
    if (rate != null) {
      final raw = rate.rate.toString();
      initialText = raw.contains('e') || raw.contains('E')
          ? rate.rate
                .toStringAsFixed(10)
                .replaceAll(RegExp(r'0+$'), '')
                .replaceAll(RegExp(r'\.$'), '')
          : raw;
    }

    final result = await showDialog<String>(
      context: context,
      builder: (_) => _EditExchangeRateDialog(
        currency: currency,
        baseCurrency: state.preferences.baseCurrency,
        initialText: initialText,
      ),
    );

    if (result != null && result.isNotEmpty) {
      final value = double.tryParse(result.replaceAll(',', ''));
      if (value != null && value.isFinite && value > 0) {
        await ref
            .read(ledgerProvider.notifier)
            .setExchangeRate(
              base: currency,
              quote: state.preferences.baseCurrency,
              rate: value,
            );
      }
    }
  }
}

class _EditExchangeRateDialog extends StatefulWidget {
  const _EditExchangeRateDialog({
    required this.currency,
    required this.baseCurrency,
    required this.initialText,
  });

  final String currency;
  final String baseCurrency;
  final String initialText;

  @override
  State<_EditExchangeRateDialog> createState() =>
      _EditExchangeRateDialogState();
}

class _EditExchangeRateDialogState extends State<_EditExchangeRateDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Set rate for ${widget.currency}'),
      content: AppGlassTextField(
        controller: _controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [ThousandsSeparatorInputFormatter()],
        decoration: InputDecoration(
          labelText: '1 ${widget.currency} = ? ${widget.baseCurrency}',
        ),
      ),
      actions: appDialogActions([
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
