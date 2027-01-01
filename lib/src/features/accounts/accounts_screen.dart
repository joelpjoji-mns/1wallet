import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:g1455/g1455.dart' as g1455;

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../design/tokens.dart';
import '../../ledger/ledger_selectors.dart';
import '../../widgets/app_kit.dart';
import '../../widgets/privacy_text.dart';
import '../onboarding/feature_discovery_guide.dart';
import 'account_action_error.dart';

class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({this.onMenuPressed, super.key});

  final VoidCallback? onMenuPressed;

  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  var _query = '';
  List<String>? _order;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(ledgerProvider);

    // Initialize or update _order
    _order ??= [];
    final currentIds = state.accounts
        .where((a) => !a.isDeleted)
        .map((a) => a.id)
        .toSet();
    _order!.removeWhere((id) => !currentIds.contains(id));
    final existingIds = _order!.toSet();

    final sortedAccounts = state.accounts.where((a) => !a.isDeleted).toList()
      ..sort((left, right) => left.sortOrder.compareTo(right.sortOrder));
    for (final acc in sortedAccounts) {
      if (!existingIds.contains(acc.id)) {
        _order!.add(acc.id);
      }
    }

    final rows = _filteredRows(state);

    final screen = AppScreen(
      maxWidth: 1400,
      title: 'Accounts',
      onMenuPressed: widget.onMenuPressed,
      scrollable: false,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        0,
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.sm),
          child: g1455.GlassButtonGroup(
            finish: ref.watch(toolbarsGlassFinishProvider),
            items: [
              g1455.GlassToolbarItem(
                icon: Icon(
                  Icons.credit_card_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                label: 'Cards',
                onPressed: () => context.push('/cards'),
              ),
              g1455.GlassToolbarItem(
                icon: Icon(
                  Icons.account_balance_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                label: 'Loans',
                onPressed: () => context.push('/loans'),
              ),
            ],
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DiscoveryGuideAnchor(
            id: 'accounts-search',
            child: PremiumSearchInput(
              hintText: 'Search accounts...',
              value: _query,
              onChanged: (value) => setState(() => _query = value),
              height: 48,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: AppTopFadeMask(
              enabled: rows.isNotEmpty,
              child: rows.isEmpty
                  ? LayoutBuilder(
                      builder: (context, constraints) {
                        final bottomClearance =
                            widget.onMenuPressed != null &&
                                !AppResponsiveLayout.isDesktop(context)
                            ? AppSizes.bottomBarClearance +
                                  AppSizes.islandActionSize +
                                  MediaQuery.paddingOf(context).bottom
                            : 0.0;
                        final reserved =
                            (constraints.maxHeight - AppSizes.rowLarge).clamp(
                              0.0,
                              bottomClearance,
                            );
                        return Padding(
                          padding: EdgeInsets.only(bottom: reserved),
                          child: SingleChildScrollView(
                            padding: EdgeInsets.only(
                              bottom: bottomClearance - reserved,
                            ),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight:
                                    (constraints.maxHeight - bottomClearance)
                                        .clamp(0.0, double.infinity),
                              ),
                              child: EmptyState(
                                icon: _query.isNotEmpty
                                    ? Icons.search_off_rounded
                                    : Icons.wallet_outlined,
                                title: _query.isNotEmpty
                                    ? 'No matching accounts'
                                    : 'No accounts found',
                                body: _query.isNotEmpty
                                    ? 'No accounts match "$_query". Try a different search term.'
                                    : 'Add a cash, bank, card, loan, or wallet account to start tracking.',
                                actionLabel: _query.isNotEmpty
                                    ? 'Clear search'
                                    : 'Add account',
                                actionIcon: _query.isNotEmpty
                                    ? Icons.clear_rounded
                                    : Icons.add_rounded,
                                onAction: _query.isNotEmpty
                                    ? () => setState(() => _query = '')
                                    : () => context.push('/account/new'),
                              ),
                            ),
                          ),
                        );
                      },
                    )
                  : AppResponsiveLayout(
                      mobile: ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        header: _buildListHeader(context, state, rows),
                        padding: EdgeInsets.only(
                          bottom:
                              AppSizes.bottomBarClearance +
                              MediaQuery.paddingOf(context).bottom +
                              AppSpacing.xl,
                        ),
                        itemCount: rows.length,
                        onReorderItem: (oldIndex, newIndex) {
                          setState(() {
                            if (oldIndex == newIndex) return;

                            final ids = _order!.toList();
                            final moved = rows[oldIndex].id;
                            final target = rows[newIndex].id;
                            ids.remove(moved);
                            final targetIndex = ids.indexOf(target);
                            if (targetIndex != -1) {
                              if (oldIndex < newIndex) {
                                ids.insert(targetIndex + 1, moved);
                              } else {
                                ids.insert(targetIndex, moved);
                              }
                            } else {
                              ids.add(moved);
                            }
                            _order = ids;
                            unawaited(
                              ref
                                  .read(ledgerProvider.notifier)
                                  .reorderAccounts(ids)
                                  .catchError((Object error) {
                                    if (!context.mounted) return;
                                    unawaited(
                                      showAccountActionError(
                                        context,
                                        title: 'Order not saved',
                                        error: error,
                                        fallback: 'The new order was not saved. Try again.',
                                      ),
                                    );
                                  }),
                            );
                          });
                        },
                        itemBuilder: (context, index) {
                          final account = rows[index];
                          return Padding(
                            key: ValueKey(account.id),
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.xs,
                            ),
                            child: _AccountRow(
                              state: state,
                              account: account,
                              dragIndex: index,
                            ),
                          );
                        },
                      ),
                      desktop: SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
                        child: Column(
                          children: [
                            _buildListHeader(context, state, rows),
                            Wrap(
                              spacing: AppSpacing.md,
                              runSpacing: AppSpacing.md,
                              children: rows.map((account) {
                                return SizedBox(
                                  width: 360,
                                  child: _AccountRow(
                                    state: state,
                                    account: account,
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
    return FeatureDiscoverySurface(feature: 'account-details', child: screen);
  }

  List<Account> _filteredRows(LedgerState state) {
    final query = _query.trim().toLowerCase();
    final order = _order ?? const <String>[];
    final byId = {for (final account in state.accounts) account.id: account};
    return order.map((id) => byId[id]).whereType<Account>().where((account) {
      if (account.isDeleted) return false;
      if (!state.preferences.showArchivedAccounts && account.isArchived) {
        return false;
      }
      if (!state.preferences.showExcludedAccounts && !account.includeInTotals) {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        account.name,
        account.type,
        account.institution,
        account.groupName,
      ].whereType<String>().join(' ').toLowerCase().contains(query);
    }).toList();
  }

  Widget _buildListHeader(
    BuildContext context,
    LedgerState state,
    List<Account> rows,
  ) {
    return Column(
      children: [
        _CurrencySummaryHeader(state: state, accounts: rows),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                'Accounts\n${rows.length} in current order',
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
      ],
    );
  }
}

class _CurrencySummaryHeader extends StatelessWidget {
  const _CurrencySummaryHeader({required this.state, required this.accounts});

  final LedgerState state;
  final List<Account> accounts;

  @override
  Widget build(BuildContext context) {
    if (accounts.isEmpty) return const SizedBox.shrink();

    final balancesMap = accountBalanceMap(state);
    final totalsByCurrency = <String, int>{};

    for (final account in accounts) {
      final currency = account.currency.toUpperCase();
      final balance = accountBalanceFromMap(balancesMap, account);
      totalsByCurrency.update(
        currency,
        (value) => value + balance.amountMinor,
        ifAbsent: () => balance.amountMinor,
      );
    }

    final currencyEntries = totalsByCurrency.entries.toList()
      ..sort((a, b) {
        if (a.key == state.preferences.baseCurrency) return -1;
        if (b.key == state.preferences.baseCurrency) return 1;
        return b.value.abs().compareTo(a.value.abs());
      });

    return AppPanel(
      glass: false,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in currencyEntries)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xxxs),
              // Wraps so large text keeps the whole amount visible.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                children: [
                  Text(
                    entry.key == state.preferences.baseCurrency
                        ? '${entry.key} (Base)'
                        : entry.key,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: entry.key == state.preferences.baseCurrency
                          ? FontWeight.bold
                          : FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  PrivacyText(
                    formatMoney(
                      Money(amountMinor: entry.value, currency: entry.key),
                      state.preferences.locale,
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: entry.value < 0
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.state,
    required this.account,
    this.dragIndex,
  });

  final LedgerState state;
  final Account account;
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    final balance = accountBalance(state, account);
    final displayCurrency = state.preferences.displayCurrency;
    final displayBalance = convertMoneyForDisplay(
      state,
      balance,
      displayCurrency,
    );
    final isCash = account.type == 'cash';
    final cashBreakdown = isCash
        ? cashCurrencyBalancesForAccount(state, account)
        : <Money>[];
    final isDifferentCurrency =
        account.currency.toUpperCase() != displayCurrency.toUpperCase();

    final String metaText;
    final String? metaSubtitleText;
    if (isCash && cashBreakdown.isNotEmpty) {
      metaText = maskMoneyIfPrivate(
        state,
        formatMoney(displayBalance, state.preferences.locale),
      );
      metaSubtitleText = maskMoneyIfPrivate(
        state,
        cashBreakdown
            .map((m) => formatMoney(m, state.preferences.locale))
            .join(' · '),
      );
    } else {
      metaText = maskMoneyIfPrivate(
        state,
        formatMoney(balance, state.preferences.locale),
      );
      metaSubtitleText = isDifferentCurrency
          ? maskMoneyIfPrivate(
              state,
              formatMoney(displayBalance, state.preferences.locale),
            )
          : null;
    }

    return PremiumRow(
      compact: true,
      icon: accountIcon(account),
      title: account.name,
      subtitle: [
        accountTypeLabel(account.type),
        if (account.displayLast4 != null)
          '${account.displayLast4Label} ${account.displayLast4}',
        if (!isCash) account.currency else 'Multi-currency',
        account.institution,
        account.groupName,
      ].whereType<String>().join(' · '),
      meta: metaText,
      metaSubtitle: metaSubtitleText,
      iconColor: accountDisplayColor(account),
      showDisclosure: dragIndex == null,
      endTrailing: dragIndex == null
          ? null
          : ReorderableDragStartListener(
              index: dragIndex!,
              child: Tooltip(
                message: 'Drag to reorder',
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.drag_handle_rounded,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
      onTap: () => context.push('/account/${account.id}'),
    );
  }
}
