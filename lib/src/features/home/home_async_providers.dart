import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ledger_models.dart';
import '../../data/ledger_providers.dart';
import '../../ledger/ledger_selectors.dart';
import 'home_dashboard_selectors.dart';

final homeTotalBalanceProvider = Provider.family
    .autoDispose<Money, ({String? accountId, String? targetCurrency})>((
      ref,
      args,
    ) {
      ref.watch(
        ledgerProvider.select(
          (s) => (
            s.accounts,
            s.transactions,
            s.exchangeRates,
            s.preferences.displayCurrency,
          ),
        ),
      );
      final state = ref.read(ledgerProvider);
      return totalBalance(
        state,
        accountId: args.accountId,
        targetCurrency: args.targetCurrency,
      );
    });

/// Balances the home total leaves out because no exchange rate converts them,
/// so the balance card can warn instead of showing a silently smaller total.
final homeUnconvertedBalancesProvider = Provider.family
    .autoDispose<
      List<UnconvertedBalance>,
      ({String? accountId, String? targetCurrency})
    >((ref, args) {
      ref.watch(
        ledgerProvider.select(
          (s) => (
            s.accounts,
            s.transactions,
            s.exchangeRates,
            s.preferences.displayCurrency,
            s.preferences.baseCurrency,
          ),
        ),
      );
      final state = ref.read(ledgerProvider);
      return unconvertedBalances(
        state,
        accountId: args.accountId,
        targetCurrency: args.targetCurrency,
      );
    });

final homeFlowForPeriodProvider = Provider.family
    .autoDispose<
      ({Money income, Money expense}),
      ({String period, String? accountId, String? targetCurrency})
    >((ref, args) {
      ref.watch(
        ledgerProvider.select(
          (s) => (
            s.accounts,
            s.transactions,
            s.exchangeRates,
            s.preferences.displayCurrency,
          ),
        ),
      );
      final state = ref.read(ledgerProvider);
      return flowForPeriod(
        state,
        args.period,
        accountId: args.accountId,
        targetCurrency: args.targetCurrency,
      );
    });

final homeBalanceTrendProvider = FutureProvider.family
    .autoDispose<
      List<BalanceTrendPoint>,
      ({
        DateTime? start,
        DateTime? end,
        String? accountId,
        String? targetCurrency,
      })
    >((ref, args) async {
      final state = ref.watch(ledgerProvider);
      return await compute(
        (msg) {
          return balanceTrendForRange(
            msg.state,
            start: msg.start,
            end: msg.end,
            accountId: msg.accountId,
            targetCurrency: msg.targetCurrency,
          );
        },
        (
          state: state,
          start: args.start,
          end: args.end,
          accountId: args.accountId,
          targetCurrency: args.targetCurrency,
        ),
      );
    });

final homeBalanceFutureTrendProvider = FutureProvider.family
    .autoDispose<
      List<BalanceTrendPoint>,
      ({
        DateTime start,
        DateTime end,
        String? accountId,
        String? targetCurrency,
      })
    >((ref, args) async {
      final state = ref.watch(ledgerProvider);
      return await compute(
        (msg) {
          return balanceFutureTrendForRange(
            msg.state,
            start: msg.start,
            end: msg.end,
            accountId: msg.accountId,
            targetCurrency: msg.targetCurrency,
          );
        },
        (
          state: state,
          start: args.start,
          end: args.end,
          accountId: args.accountId,
          targetCurrency: args.targetCurrency,
        ),
      );
    });

final homeAccountBalanceMapProvider = Provider.autoDispose<Map<String, Money>>((
  ref,
) {
  ref.watch(
    ledgerProvider.select((s) => (s.accounts, s.transactions, s.exchangeRates)),
  );
  final state = ref.read(ledgerProvider);
  return accountBalanceMap(state);
});

final homeCurrencyBreakdownProvider = Provider.family
    .autoDispose<List<Money>, String?>((ref, accountId) {
      ref.watch(
        ledgerProvider.select(
          (s) => (s.accounts, s.transactions, s.preferences.displayCurrency),
        ),
      );
      final state = ref.read(ledgerProvider);
      return balanceBreakdownByCurrency(state, accountId: accountId);
    });
