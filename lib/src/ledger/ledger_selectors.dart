import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../utils/currency_utils.dart';
import '../data/ledger_models.dart';
import '../design/tokens.dart';
import '../utils/date_range_utils.dart';

const incomeTypes = {
  'income',
  'refund',
  'interest_in',
  'cashback',
  'borrowed',
  'investment_sell',
};

const expenseTypes = {
  'expense',
  'fee',
  'interest_out',
  'lent',
  'investment_buy',
  'loan_repayment',
};

const transferTypes = {'transfer'};

/// Paying a credit card bill moves money between the user's own accounts, so
/// it lowers the paying account but is not spending. The card purchases were
/// already counted as expenses when they were made.
const cardPaymentType = 'card_payment';

/// Types that move money between two of the user's accounts and so need a
/// counter account; without one the money leaves and arrives nowhere. Same
/// set as `COUNTER_ACCOUNT_TYPES` in pwa/src/lib/ledgerSelectors.ts.
const counterAccountTypes = {'transfer', cardPaymentType, 'loan_repayment'};

/// Plan templates (scheduled, paused, finished) and voided records never move
/// money. A finished template keeps the date of its last run, so counting it
/// would show that payment twice.
const nonPostedTransactionStatuses = {
  'scheduled',
  'paused',
  'void',
  'finished',
};

/// Whether [transaction] moved money and belongs in totals and history.
bool isPostedRecord(TransactionRecord transaction) =>
    !nonPostedTransactionStatuses.contains(transaction.status);

/// Types that take money out of the source account.
bool debitsSourceAccount(String type) =>
    expenseTypes.contains(type) ||
    transferTypes.contains(type) ||
    type == cardPaymentType;

bool isHiddenInterest(LedgerState state, TransactionRecord transaction) {
  if (transaction.type != 'interest_in' && transaction.type != 'interest_out') {
    return false;
  }

  final account = accountById(state, transaction.accountId);
  if (account != null && account.type == 'loan') {
    if (account.loanDetails?.hideInterestInLedger ?? true) return true;
  }

  final counterAccount = accountById(state, transaction.counterAccountId);
  if (counterAccount != null && counterAccount.type == 'loan') {
    if (counterAccount.loanDetails?.hideInterestInLedger ?? true) return true;
  }

  return false;
}

final _sortedIncludeScheduledExpando = Expando<List<TransactionRecord>>();
final _sortedExcludeScheduledExpando = Expando<List<TransactionRecord>>();

List<TransactionRecord> sortedTransactions(
  LedgerState state, {
  bool includeScheduled = true,
  bool hideInterest = false,
}) {
  final canCache = !hideInterest;
  if (canCache) {
    final cached = includeScheduled
        ? _sortedIncludeScheduledExpando[state]
        : _sortedExcludeScheduledExpando[state];
    if (cached != null) return cached;
  }

  final items = state.transactions
      .where(
        (transaction) =>
            includeScheduled ||
            (transaction.status != 'scheduled' &&
                transaction.status != 'paused' &&
                transaction.status != 'finished'),
      )
      .where(
        (transaction) => !hideInterest || !isHiddenInterest(state, transaction),
      )
      .toList();
  items.sort((left, right) => right.occurredAt.compareTo(left.occurredAt));

  if (canCache) {
    if (includeScheduled) {
      _sortedIncludeScheduledExpando[state] = items;
    } else {
      _sortedExcludeScheduledExpando[state] = items;
    }
  }

  return items;
}

List<TransactionRecord> recurringPlanHistory(
  LedgerState state,
  TransactionRecord plan,
) {
  return sortedTransactions(state).where((transaction) {
    if (transaction.id == plan.id ||
        transaction.status == 'scheduled' ||
        transaction.status == 'finished') {
      return false;
    }
    if (transaction.originalTransactionId == plan.id) return true;
    if (plan.type == 'loan_repayment' &&
        (transaction.type == 'loan_repayment' ||
            transaction.type == 'transfer')) {
      return plan.counterAccountId != null &&
          (transaction.counterAccountId == plan.counterAccountId ||
              transaction.accountId == plan.counterAccountId);
    }
    return false;
  }).toList();
}

({int paymentCount, List<Money> totals}) recurringPlanPaymentSummary(
  LedgerState state,
  TransactionRecord plan,
) {
  var paymentCount = 0;
  final totals = <String, int>{};
  for (final transaction in recurringPlanHistory(state, plan)) {
    if (transaction.status != 'posted' && transaction.status != 'cleared') {
      continue;
    }
    paymentCount++;
    final money = transaction.originalAmount ?? transaction.amount;
    final currency = money.currency.toUpperCase();
    totals[currency] = (totals[currency] ?? 0) + money.amountMinor.abs();
  }
  if (totals.isEmpty) {
    final money = plan.originalAmount ?? plan.amount;
    totals[money.currency.toUpperCase()] = 0;
  }
  final currencies = totals.keys.toList()..sort();
  return (
    paymentCount: paymentCount,
    totals: [
      for (final currency in currencies)
        Money(amountMinor: totals[currency]!, currency: currency),
    ],
  );
}

final _accountBalanceMapExpando = Expando<Map<String, Money>>();

Map<String, Money> accountBalanceMap(LedgerState state) {
  final cached = _accountBalanceMapExpando[state];
  if (cached != null) return cached;

  final balances = <String, Money>{
    for (final account in state.accounts)
      account.id: account.openingBalance.copyWith(currency: account.currency),
  };

  for (final transaction in state.transactions) {
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }

    final sourceBalance = balances[transaction.accountId];
    if (sourceBalance != null) {
      final deltaMoney = Money(
        amountMinor: sourceDelta(transaction),
        currency: transaction.amount.currency,
      );
      final converted =
          deltaMoney.currency.toUpperCase() ==
              sourceBalance.currency.toUpperCase()
          ? deltaMoney
          : tryConvertMoney(state, deltaMoney, sourceBalance.currency);
      if (converted != null) {
        balances[transaction.accountId] = sourceBalance.copyWith(
          amountMinor: sourceBalance.amountMinor + converted.amountMinor,
        );
      }
    }

    final counterAccountId = transaction.counterAccountId;
    if (counterAccountId != null) {
      final counterBalance = balances[counterAccountId];
      if (counterBalance != null) {
        final counterMoney = Money(
          amountMinor: counterDelta(transaction),
          currency: (transaction.counterAmount ?? transaction.amount).currency,
        );
        final converted =
            counterMoney.currency.toUpperCase() ==
                counterBalance.currency.toUpperCase()
            ? counterMoney
            : tryConvertMoney(state, counterMoney, counterBalance.currency);
        if (converted != null) {
          balances[counterAccountId] = counterBalance.copyWith(
            amountMinor: counterBalance.amountMinor + converted.amountMinor,
          );
        }
      }
    }
  }

  for (final account in state.accounts) {
    if (account.type == 'cash') {
      final cashBalances = cashCurrencyBalancesForAccount(state, account);
      var totalConvertedMinor = 0;
      for (final b in cashBalances) {
        final converted = tryConvertMoney(state, b, account.currency);
        if (converted != null) {
          totalConvertedMinor += converted.amountMinor;
        }
      }
      balances[account.id] = Money(
        amountMinor: totalConvertedMinor,
        currency: account.currency,
      );
    }
  }

  _accountBalanceMapExpando[state] = balances;
  return balances;
}

Money accountBalanceFromMap(Map<String, Money> balances, Account account) {
  return balances[account.id] ??
      account.openingBalance.copyWith(currency: account.currency);
}

Money accountBalance(LedgerState state, Account account) {
  // Reuse the memoized per-account balance map so repeated per-account calls
  // in list builds stay O(1) instead of O(transactions) each.
  final cached = accountBalanceMap(state)[account.id];
  if (cached != null) return cached;
  if (account.type == 'cash') {
    final cashBalances = cashCurrencyBalancesForAccount(state, account);
    var totalConvertedMinor = 0;
    for (final b in cashBalances) {
      final converted = tryConvertMoney(state, b, account.currency);
      if (converted != null) {
        totalConvertedMinor += converted.amountMinor;
      }
    }
    return Money(amountMinor: totalConvertedMinor, currency: account.currency);
  }
  var amountMinor = account.openingBalance.amountMinor;
  for (final transaction in state.transactions) {
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }
    if (transaction.accountId == account.id) {
      final deltaMoney = Money(
        amountMinor: sourceDelta(transaction),
        currency: transaction.amount.currency,
      );
      final converted =
          deltaMoney.currency.toUpperCase() == account.currency.toUpperCase()
          ? deltaMoney
          : tryConvertMoney(state, deltaMoney, account.currency);
      if (converted != null) amountMinor += converted.amountMinor;
    }
    if (transaction.counterAccountId == account.id) {
      final counterMoney = Money(
        amountMinor: counterDelta(transaction),
        currency: (transaction.counterAmount ?? transaction.amount).currency,
      );
      final converted =
          counterMoney.currency.toUpperCase() == account.currency.toUpperCase()
          ? counterMoney
          : tryConvertMoney(state, counterMoney, account.currency);
      if (converted != null) amountMinor += converted.amountMinor;
    }
  }
  return Money(amountMinor: amountMinor, currency: account.currency);
}

Money cashSourceTransactionMoney(
  TransactionRecord transaction, {
  Set<String>? heldCurrencies,
}) {
  final originalCurrency = transaction.originalAmount?.currency.toUpperCase();
  final amountCurrency = transaction.amount.currency.toUpperCase();

  final hasDistinctOriginal =
      originalCurrency != null && originalCurrency != amountCurrency;
  if (!hasDistinctOriginal) {
    return transaction.amount;
  }

  // Only deduct/credit the foreign original currency pocket if the cash account
  // actually holds that currency (or if the account-currency amount is zero).
  // Otherwise respect the equivalent amount recorded in the account's currency.
  if (heldCurrencies == null ||
      heldCurrencies.contains(originalCurrency) ||
      transaction.amount.amountMinor == 0) {
    return transaction.originalAmount!;
  }
  return transaction.amount;
}

Money cashDestinationTransferMoney(
  TransactionRecord transaction,
  Account cashAccount,
) {
  return transaction.counterAmount ?? transaction.amount;
}

Set<String> cashHeldCurrenciesForAccount(LedgerState state, Account account) {
  final held = <String>{
    account.currency.toUpperCase(),
    for (final opening in account.effectiveOpeningBalances)
      opening.currency.toUpperCase(),
  };
  for (final transaction in state.transactions) {
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }
    if ((transferTypes.contains(transaction.type) ||
            transaction.type == cardPaymentType ||
            transaction.type == 'loan_repayment') &&
        transaction.counterAccountId == account.id) {
      held.add(
        cashDestinationTransferMoney(
          transaction,
          account,
        ).currency.toUpperCase(),
      );
    }
  }
  return held;
}

List<Money> cashCurrencyBalancesForAccount(LedgerState state, Account account) {
  if (account.type != 'cash') return [];

  final heldCurrencies = cashHeldCurrenciesForAccount(state, account);
  final balancesByCurrency = <String, Money>{};
  void addMoney(Money? money, int direction, {bool preserveSign = false}) {
    if (money == null || money.amountMinor == 0) return;
    final currency = money.currency.toUpperCase();
    final current =
        balancesByCurrency[currency] ??
        Money(amountMinor: 0, currency: currency);
    final delta = preserveSign
        ? money.amountMinor * direction
        : money.amountMinor.abs() * direction;
    balancesByCurrency[currency] = current.copyWith(
      amountMinor: current.amountMinor + delta,
    );
  }

  for (final opening in account.effectiveOpeningBalances) {
    final currency = opening.currency.toUpperCase();
    balancesByCurrency.putIfAbsent(
      currency,
      () => Money(amountMinor: 0, currency: currency),
    );
    addMoney(opening, 1, preserveSign: true);
  }

  for (final transaction in state.transactions) {
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }

    if (transaction.accountId == account.id) {
      if (incomeTypes.contains(transaction.type) ||
          transaction.type == 'adjustment') {
        addMoney(
          cashSourceTransactionMoney(
            transaction,
            heldCurrencies: heldCurrencies,
          ),
          1,
          preserveSign: true,
        );
      } else if (debitsSourceAccount(transaction.type)) {
        addMoney(
          cashSourceTransactionMoney(
            transaction,
            heldCurrencies: heldCurrencies,
          ),
          -1,
        );
      }
    }

    if ((transferTypes.contains(transaction.type) ||
            transaction.type == cardPaymentType ||
            transaction.type == 'loan_repayment') &&
        transaction.counterAccountId == account.id) {
      addMoney(cashDestinationTransferMoney(transaction, account), 1);
    }
  }

  final balances = balancesByCurrency.values
      .where(
        (m) =>
            m.amountMinor != 0 ||
            account.effectiveOpeningBalances.any(
              (o) => o.currency.toUpperCase() == m.currency.toUpperCase(),
            ),
      )
      .toList();
  balances.sort((left, right) {
    final accountCurrency = account.currency.toUpperCase();
    final leftIsAccount = left.currency.toUpperCase() == accountCurrency;
    final rightIsAccount = right.currency.toUpperCase() == accountCurrency;
    if (leftIsAccount && !rightIsAccount) return -1;
    if (!leftIsAccount && rightIsAccount) return 1;
    return right.amountMinor.compareTo(left.amountMinor);
  });

  return balances;
}

/// Largest integer that JSON, the PWA and the MCP host can hold exactly
/// (JavaScript `Number.MAX_SAFE_INTEGER`).
const int kMaxSafeMinorUnits = 9007199254740991;

/// Converts [money] into [targetCurrency] when a finite positive exchange rate
/// is available, returning `null` otherwise so callers never sum mismatched
/// currencies as raw minor units. A result outside the safe-integer range
/// ([kMaxSafeMinorUnits]) is also `null`: it cannot be stored exactly, so no
/// client may show a rounded figure.
Money? tryConvertMoney(
  LedgerState state,
  Money money, [
  String? targetCurrency,
]) {
  final target = (targetCurrency ?? state.preferences.displayCurrency)
      .toUpperCase();
  final source = money.currency.toUpperCase();
  if (source == target) return money.copyWith(currency: target);
  final rate = rateBetween(state, source, target);
  if (rate == null || rate <= 0 || !rate.isFinite) {
    return null;
  }
  final sourceValue = money.amountMinor / math.pow(10, minorUnits(source));
  final converted = sourceValue * rate * math.pow(10, minorUnits(target));
  if (!converted.isFinite || converted.abs() > kMaxSafeMinorUnits) {
    return null;
  }
  return Money(amountMinor: converted.round(), currency: target);
}

/// [money] in [targetCurrency] minor units, or `0` when no exchange rate is
/// available. Use this for totals: [convertMoneyForDisplay] falls back to the
/// original currency, whose minor units must never be added to a total.
int convertedMinorOrZero(
  LedgerState state,
  Money money, [
  String? targetCurrency,
]) => tryConvertMoney(state, money, targetCurrency)?.amountMinor ?? 0;

/// [transaction]'s amount in the current base currency. Prefers the stored
/// `baseAmount`, which keeps the rate from when it was recorded, and converts
/// when that was saved in another currency (no rate at the time, or the base
/// currency changed since). `null` when no rate is available.
int? transactionBaseMinor(LedgerState state, TransactionRecord transaction) {
  final base = state.preferences.baseCurrency.toUpperCase();
  final stored = transaction.baseAmount;
  if (stored.currency.toUpperCase() == base) return stored.amountMinor;
  return tryConvertMoney(state, transaction.amount, base)?.amountMinor ??
      tryConvertMoney(state, stored, base)?.amountMinor;
}

/// [money], the full amount of one side of [transaction], in [targetCurrency]
/// for a report. Prefers a value recorded with the transaction in that
/// currency (the other side of a transfer, the original amount or the stored
/// `baseAmount`), so past periods keep the rate from when they happened.
/// Converts at today's rate only when nothing was recorded in
/// [targetCurrency]; `null` when there is no rate either.
Money? recordedTransactionValue(
  LedgerState state,
  TransactionRecord transaction,
  Money money,
  String targetCurrency,
) {
  final target = targetCurrency.toUpperCase();
  if (money.currency.toUpperCase() == target) {
    return money.copyWith(currency: target);
  }
  final sign = money.amountMinor < 0 ? -1 : 1;
  for (final recorded in [
    transaction.amount,
    transaction.counterAmount,
    transaction.originalAmount,
    transaction.baseAmount,
  ]) {
    if (recorded != null &&
        recorded.amountMinor != 0 &&
        recorded.currency.toUpperCase() == target) {
      return Money(
        amountMinor: sign * recorded.amountMinor.abs(),
        currency: target,
      );
    }
  }
  return tryConvertMoney(state, money, target);
}

Money convertMoneyForDisplay(
  LedgerState state,
  Money money, [
  String? targetCurrency,
]) {
  final source = money.currency.toUpperCase();
  return tryConvertMoney(state, money, targetCurrency) ??
      money.copyWith(currency: source);
}

final _rateBetweenCacheExpando = Expando<Map<String, double?>>();

double? rateBetween(LedgerState state, String from, String to) {
  final source = from.toUpperCase();
  final target = to.toUpperCase();
  if (source == target) return 1;

  final cache = _rateBetweenCacheExpando[state] ??= <String, double?>{};
  final cacheKey = '$source|$target';
  if (cache.containsKey(cacheKey)) return cache[cacheKey];

  final direct = latestExchangeRate(state, source, target);
  final inverse = latestExchangeRate(state, target, source);
  if (direct != null && inverse != null && inverse.rate > 0) {
    // A rate the user typed always beats a fetched one, whichever direction
    // it was entered in; between two of the same kind the newer one wins.
    final directManual = isManualExchangeRate(direct);
    final inverseManual = isManualExchangeRate(inverse);
    final directDate = direct.updatedAt ?? direct.asOfDate;
    final inverseDate = inverse.updatedAt ?? inverse.asOfDate;
    final useInverse = directManual != inverseManual
        ? inverseManual
        : inverseDate.isAfter(directDate);
    final result = useInverse ? 1 / inverse.rate : direct.rate;
    cache[cacheKey] = result;
    return result;
  }
  if (direct != null) {
    cache[cacheKey] = direct.rate;
    return direct.rate;
  }
  if (inverse != null && inverse.rate > 0) {
    final result = 1 / inverse.rate;
    cache[cacheKey] = result;
    return result;
  }

  final base = state.preferences.baseCurrency.toUpperCase();
  if (source != base && target != base) {
    final r1 = rateBetween(state, source, base);
    final r2 = rateBetween(state, base, target);
    if (r1 != null && r2 != null && r1 > 0 && r2 > 0) {
      final result = r1 * r2;
      cache[cacheKey] = result;
      return result;
    }
  }

  final inferred = _inferredRateBetween(state, source, target);
  cache[cacheKey] = inferred;
  return inferred;
}

ExchangeRateRecord? latestExchangeRate(
  LedgerState state,
  String base,
  String quote,
) {
  final matches = state.exchangeRates
      .where(
        (rate) =>
            rate.base.toUpperCase() == base.toUpperCase() &&
            rate.quote.toUpperCase() == quote.toUpperCase() &&
            rate.rate > 0,
      )
      .toList();
  matches.sort((left, right) {
    final leftManual = isManualExchangeRate(left);
    if (leftManual != isManualExchangeRate(right)) return leftManual ? -1 : 1;
    final leftDate = left.updatedAt ?? left.asOfDate;
    final rightDate = right.updatedAt ?? right.asOfDate;
    return rightDate.compareTo(leftDate);
  });
  return matches.isEmpty ? null : matches.first;
}

/// Whether [rate] was entered by the user rather than fetched from a rate
/// provider. Manual rates win over fetched ones in [rateBetween].
bool isManualExchangeRate(ExchangeRateRecord rate) =>
    rate.provider == null || rate.provider!.trim().isEmpty;

int sourceDelta(TransactionRecord transaction) {
  if (incomeTypes.contains(transaction.type)) {
    return transaction.amount.amountMinor;
  }
  if (debitsSourceAccount(transaction.type)) {
    return -transaction.amount.amountMinor.abs();
  }
  if (transaction.type == 'adjustment') return transaction.amount.amountMinor;
  return 0;
}

int counterDelta(TransactionRecord transaction) {
  if (transferTypes.contains(transaction.type) ||
      transaction.type == cardPaymentType ||
      transaction.type == 'loan_repayment') {
    final counterAmt = transaction.counterAmount ?? transaction.amount;
    if (counterAmt.amountMinor == 0 && transaction.amount.amountMinor != 0) {
      if (transaction.counterAmount?.currency.toUpperCase() ==
          transaction.amount.currency.toUpperCase()) {
        return transaction.amount.amountMinor.abs();
      }
    }
    return counterAmt.amountMinor.abs();
  }
  return 0;
}

Money totalBalance(
  LedgerState state, {
  String? accountId,
  String? targetCurrency,
}) {
  final currency = targetCurrency ?? state.preferences.displayCurrency;
  final balances = accountBalanceMap(state);
  final accounts = accountId != null
      ? (accountId == 'cash_group'
            ? state.accounts.where((a) => a.type == 'cash' && !a.isDeleted)
            : state.accounts.where((a) => a.id == accountId && !a.isDeleted))
      : state.accounts.where((account) => account.countsInTotals);
  final total = accounts.fold<int>(0, (sum, account) {
    final converted = tryConvertMoney(
      state,
      accountBalanceFromMap(balances, account),
      currency,
    );
    return converted == null ? sum : sum + converted.amountMinor;
  });
  return Money(amountMinor: total, currency: currency);
}

({Money total, Money assets, Money liabilities}) netWorth(LedgerState state) {
  var assets = 0;
  var liabilities = 0;
  final balances = accountBalanceMap(state);
  for (final account in state.accounts) {
    if (!account.countsInNetWorth) {
      continue;
    }
    final converted = tryConvertMoney(
      state,
      accountBalanceFromMap(balances, account),
      state.preferences.displayCurrency,
    );
    if (converted == null) continue;
    final balance = converted.amountMinor;
    if (balance < 0) {
      liabilities += balance;
    } else {
      assets += balance;
    }
  }
  final currency = state.preferences.displayCurrency;
  return (
    total: Money(amountMinor: assets + liabilities, currency: currency),
    assets: Money(amountMinor: assets, currency: currency),
    liabilities: Money(amountMinor: liabilities, currency: currency),
  );
}

/// A balance that a total leaves out because no exchange rate converts it.
typedef UnconvertedBalance = ({Account account, Money balance});

/// Balances that [totalBalance] (or [netWorth] when [forNetWorth] is true)
/// cannot convert into [targetCurrency] and therefore leaves out, so screens
/// can warn instead of silently showing a smaller total. Uses the same
/// accounts as the total. For cash accounts each non-zero foreign pocket with
/// no rate into the account currency is listed too, matching the PWA's
/// `unconvertedCashPockets`.
List<UnconvertedBalance> unconvertedBalances(
  LedgerState state, {
  String? accountId,
  String? targetCurrency,
  bool forNetWorth = false,
}) {
  final currency = (targetCurrency ?? state.preferences.displayCurrency)
      .toUpperCase();
  final balances = accountBalanceMap(state);
  final Iterable<Account> accounts;
  if (forNetWorth) {
    accounts = state.accounts.where((account) => account.countsInNetWorth);
  } else if (accountId == 'cash_group') {
    accounts = state.accounts.where((a) => a.type == 'cash' && !a.isDeleted);
  } else if (accountId != null) {
    accounts = state.accounts.where((a) => a.id == accountId && !a.isDeleted);
  } else {
    accounts = state.accounts.where((account) => account.countsInTotals);
  }
  final missing = <UnconvertedBalance>[];
  for (final account in accounts) {
    if (account.type == 'cash') {
      for (final pocket in cashCurrencyBalancesForAccount(state, account)) {
        if (pocket.amountMinor != 0 &&
            tryConvertMoney(state, pocket, account.currency) == null) {
          missing.add((account: account, balance: pocket));
        }
      }
    }
    final balance = accountBalanceFromMap(balances, account);
    if (balance.amountMinor != 0 &&
        tryConvertMoney(state, balance, currency) == null) {
      missing.add((account: account, balance: balance));
    }
  }
  return missing;
}

({Money income, Money expense}) flowForPeriod(
  LedgerState state,
  String period, {
  String? accountId,
  String? targetCurrency,
}) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime start;
  DateTime end;

  if (period.startsWith('custom:') || period.startsWith('Custom:')) {
    final range = parseCustomDateRange(period);
    if (range != null) {
      start = range.start;
      end = addCalendarDays(range.end, 1);
    } else {
      start = DateTime(now.year, now.month);
      end = DateTime(now.year, now.month + 1);
    }
  } else {
    switch (period) {
      case 'Today':
      case 'today':
        start = today;
        end = addCalendarDays(today, 1);
        break;
      case 'This week':
      case 'thisWeek':
      case 'this_week':
        final diff = now.weekday - 1; // 0 for Monday
        start = DateTime(today.year, today.month, today.day - diff);
        end = DateTime(start.year, start.month, start.day + 7);
        break;
      case 'This month':
      case 'thisMonth':
      case 'this_month':
        start = DateTime(now.year, now.month);
        end = DateTime(now.year, now.month + 1);
        break;
      case 'Last month':
      case 'lastMonth':
      case 'last_month':
        start = DateTime(now.year, now.month - 1);
        end = DateTime(now.year, now.month);
        break;
      case '30 days':
      case '30_days':
      case '30Days':
        start = DateTime(today.year, today.month, today.day - 30);
        end = DateTime(today.year, today.month, today.day + 1);
        break;
      case '6 months':
      case '6_months':
      case '6Months':
        final targetMonth = now.month - 6;
        final targetYear = now.year;
        final lastDay = DateTime(targetYear, targetMonth + 1, 0).day;
        start = DateTime(
          targetYear,
          targetMonth,
          now.day > lastDay ? lastDay : now.day,
        );
        end = DateTime(today.year, today.month, today.day + 1);
        break;
      case '1 year':
      case '1_year':
      case '1Year':
        start = DateTime(today.year, today.month, today.day - 365);
        end = DateTime(today.year, today.month, today.day + 1);
        break;
      case 'This year':
      case 'thisYear':
      case 'this_year':
        start = DateTime(now.year, 1, 1);
        end = DateTime(now.year + 1, 1, 1);
        break;
      case 'All time':
      case 'allTime':
      case 'all':
        start = DateTime(1970, 1, 1);
        end = DateTime(2100, 1, 1);
        break;
      default:
        start = DateTime(now.year, now.month);
        end = DateTime(now.year, now.month + 1);
    }
  }

  final displayCurrency = targetCurrency ?? state.preferences.displayCurrency;
  var income = 0;
  var expense = 0;
  final cashAccountIds = accountId == 'cash_group'
      ? state.accounts
            .where((a) => a.type == 'cash' && !a.isDeleted)
            .map((a) => a.id)
            .toSet()
      : const <String>{};

  for (final transaction in state.transactions) {
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }
    if (transaction.isExcludedFromReports) continue;
    if (isHiddenInterest(state, transaction)) continue;
    if (accountId != null) {
      if (accountId == 'cash_group') {
        if (!cashAccountIds.contains(transaction.accountId) &&
            !cashAccountIds.contains(transaction.counterAccountId)) {
          continue;
        }
      } else if (transaction.accountId != accountId &&
          transaction.counterAccountId != accountId) {
        continue;
      }
    }
    if (transaction.occurredAt.isBefore(start) ||
        !transaction.occurredAt.isBefore(end)) {
      continue;
    }

    if (accountId != null) {
      if (accountId == 'cash_group') {
        final hasSource = cashAccountIds.contains(transaction.accountId);
        final hasCounter = cashAccountIds.contains(
          transaction.counterAccountId,
        );
        if (hasSource && hasCounter) {
          continue;
        }
        if (hasSource) {
          final delta = sourceDelta(transaction);
          final converted = recordedTransactionValue(
            state,
            transaction,
            Money(
              amountMinor: delta.abs(),
              currency: transaction.amount.currency,
            ),
            displayCurrency,
          );
          if (converted != null) {
            if (delta > 0) income += converted.amountMinor;
            if (delta < 0) expense += converted.amountMinor;
          }
        }
        if (hasCounter) {
          final delta = counterDelta(transaction);
          final converted = recordedTransactionValue(
            state,
            transaction,
            Money(
              amountMinor: delta.abs(),
              currency:
                  (transaction.counterAmount ?? transaction.amount).currency,
            ),
            displayCurrency,
          );
          if (converted != null) {
            if (delta > 0) income += converted.amountMinor;
            if (delta < 0) expense += converted.amountMinor;
          }
        }
      } else {
        if (transaction.accountId == accountId) {
          final delta = sourceDelta(transaction);
          final converted = recordedTransactionValue(
            state,
            transaction,
            Money(
              amountMinor: delta.abs(),
              currency: transaction.amount.currency,
            ),
            displayCurrency,
          );
          if (converted != null) {
            if (delta > 0) income += converted.amountMinor;
            if (delta < 0) expense += converted.amountMinor;
          }
        }
        if (transaction.counterAccountId == accountId) {
          final delta = counterDelta(transaction);
          final converted = recordedTransactionValue(
            state,
            transaction,
            Money(
              amountMinor: delta.abs(),
              currency:
                  (transaction.counterAmount ?? transaction.amount).currency,
            ),
            displayCurrency,
          );
          if (converted != null) {
            if (delta > 0) income += converted.amountMinor;
            if (delta < 0) expense += converted.amountMinor;
          }
        }
      }
    } else {
      final account = accountById(state, transaction.accountId);
      if (account != null && !account.countsInReports) {
        continue;
      }
      if (incomeTypes.contains(transaction.type)) {
        final converted = recordedTransactionValue(
          state,
          transaction,
          transaction.amount,
          displayCurrency,
        );
        if (converted != null) income += converted.amountMinor;
      }
      if (expenseTypes.contains(transaction.type)) {
        final converted = recordedTransactionValue(
          state,
          transaction,
          transaction.amount,
          displayCurrency,
        );
        if (converted != null) expense += converted.amountMinor;
      }
    }
  }
  return (
    income: Money(amountMinor: income, currency: displayCurrency),
    expense: Money(amountMinor: expense, currency: displayCurrency),
  );
}

final _scheduledTransactionsExpando = Expando<List<TransactionRecord>>();

List<TransactionRecord> scheduledTransactions(LedgerState state) {
  final cached = _scheduledTransactionsExpando[state];
  if (cached != null) return cached;

  final items = <TransactionRecord>[];
  for (final transaction in state.transactions) {
    if (transaction.status != 'scheduled' && transaction.status != 'paused') {
      continue;
    }
    // Plans tied to a deleted account can never run again and cannot be
    // edited (deleted accounts are not selectable), so they are not listed.
    if (accountById(state, transaction.accountId)?.isDeleted == true ||
        accountById(state, transaction.counterAccountId)?.isDeleted == true) {
      continue;
    }
    final loan = loanForPlan(state, transaction);
    if (loan != null && isPastLoan(state, loan)) {
      continue;
    }
    items.add(transaction);
  }
  items.sort((left, right) => left.occurredAt.compareTo(right.occurredAt));
  _scheduledTransactionsExpando[state] = items;
  return items;
}

/// Planned payments shown in Planned payments that use [accountId] as either
/// side. Hidden templates (past-loan EMIs, plans on deleted accounts) are
/// excluded so callers never block on plans the user cannot see or edit.
List<TransactionRecord> visiblePlansLinkedToAccount(
  LedgerState state,
  String accountId,
) {
  return [
    for (final plan in scheduledTransactions(state))
      if (plan.accountId == accountId || plan.counterAccountId == accountId)
        plan,
  ];
}

/// User-facing name of a planned payment, matching Planned payments cards.
String planDisplayName(LedgerState state, TransactionRecord plan) {
  final name = plan.name?.trim();
  if (name != null && name.isNotEmpty) return name;
  final counter = accountById(state, plan.counterAccountId);
  if (plan.type == 'loan_repayment' && counter != null) return counter.name;
  if (plan.type == 'transfer' && counter != null) {
    return 'Transfer to ${counter.name}';
  }
  return categoryById(state, plan.categoryId)?.name ??
      transactionTypeLabel(plan.type);
}

/// A loan the user gave to someone else (MCP/PWA `loanKind: 'lent'`). Its
/// balance is positive while the borrower still owes money, and repayments
/// move money out of it into one of the user's accounts.
bool isLentLoan(Account? account) => account?.loanDetails?.loanKind == 'lent';

/// Amount still owed on [loan] in its own currency, never negative.
int loanOutstandingMinor(LedgerState state, Account loan) {
  final balance = accountBalance(state, loan).amountMinor;
  if (isLentLoan(loan)) return balance > 0 ? balance : 0;
  return balance < 0 ? -balance : 0;
}

/// The loan a recurring plan repays: a `loan_repayment` into a borrowed loan,
/// or a `transfer` out of a lent loan (the borrower paying the user back).
Account? loanForPlan(LedgerState state, TransactionRecord plan) {
  if (plan.type == 'loan_repayment') {
    return accountById(state, plan.counterAccountId);
  }
  if (plan.type == 'transfer') {
    final source = accountById(state, plan.accountId);
    if (isLentLoan(source)) return source;
  }
  return null;
}

/// Tracks how much is still owed on each loan while a run of plan occurrences
/// is posted or projected, so the run stops once the loan is settled instead
/// of overpaying it. Loans with nothing outstanding up front (no principal)
/// are never capped, matching [isPastLoan].
class LoanPayoffTracker {
  LoanPayoffTracker(this._state);

  final LedgerState _state;
  final _remaining = <String, int?>{};

  int? _remainingFor(Account loan) => _remaining.putIfAbsent(loan.id, () {
    final outstanding = loanOutstandingMinor(_state, loan);
    return outstanding > 0 ? outstanding : null;
  });

  /// Whether earlier recorded occurrences already settled [loan].
  bool isSettled(Account? loan) {
    if (loan == null) return false;
    final remaining = _remainingFor(loan);
    return remaining != null && remaining <= 0;
  }

  /// What is still owed on [loan] after the occurrences recorded so far, or
  /// `null` when the loan is not capped (no loan, or nothing owed up front).
  int? remainingFor(Account? loan) => loan == null ? null : _remainingFor(loan);

  /// Records one occurrence of [plan] repaying [loan].
  void record(Account? loan, TransactionRecord plan) {
    if (loan == null) return;
    final remaining = _remainingFor(loan);
    if (remaining == null) return;
    _remaining[loan.id] =
        remaining - _loanSideMoney(plan, loan).amountMinor.abs();
  }
}

/// The side of [plan] that moves money in or out of [loan], in the loan's
/// currency when the plan recorded it that way.
Money _loanSideMoney(TransactionRecord plan, Account loan) {
  if (plan.accountId == loan.id) return plan.amount;
  final counter = plan.counterAmount;
  // A legacy zero counter amount in the same currency means "same as amount",
  // matching [counterDelta].
  if (counter == null ||
      (counter.amountMinor == 0 &&
          counter.currency.toUpperCase() ==
              plan.amount.currency.toUpperCase())) {
    return plan.amount;
  }
  return counter;
}

/// [value] × [numerator] / [denominator], rounded half away from zero, without
/// overflowing for large minor-unit amounts.
int _scaleMinor(int value, int numerator, int denominator) {
  final product = BigInt.from(value.abs()) * BigInt.from(numerator);
  final divisor = BigInt.from(denominator);
  final scaled = ((product + divisor ~/ BigInt.two) ~/ divisor).toInt();
  return value < 0 ? -scaled : scaled;
}

/// [occurrence] reduced so it repays at most [remainingMinor] of [loan], the
/// amount still owed, so a final repayment never overpays the loan. Both sides
/// of a cross-currency repayment shrink in proportion. Unchanged when it does
/// not overpay or its loan side is not in the loan's currency.
TransactionRecord capLoanRepayment(
  TransactionRecord occurrence,
  Account loan,
  int remainingMinor,
) {
  final loanSide = _loanSideMoney(occurrence, loan);
  final loanSideMinor = loanSide.amountMinor.abs();
  if (remainingMinor <= 0 ||
      loanSideMinor <= remainingMinor ||
      loanSide.currency.toUpperCase() != loan.currency.toUpperCase()) {
    return occurrence;
  }
  Money scaled(Money money) {
    if (money.currency.toUpperCase() == loanSide.currency.toUpperCase() &&
        money.amountMinor.abs() == loanSideMinor) {
      return money.copyWith(
        amountMinor: money.amountMinor < 0 ? -remainingMinor : remainingMinor,
      );
    }
    return money.copyWith(
      amountMinor: _scaleMinor(
        money.amountMinor,
        remainingMinor,
        loanSideMinor,
      ),
    );
  }

  return occurrence.copyWith(
    amount: scaled(occurrence.amount),
    baseAmount: scaled(occurrence.baseAmount),
    counterAmount: occurrence.counterAmount == null
        ? null
        : scaled(occurrence.counterAmount!),
    originalAmount: occurrence.originalAmount == null
        ? null
        : scaled(occurrence.originalAmount!),
  );
}

/// The amounts one occurrence of [plan] posts. Auto-post and the calendar
/// forecast both use it so the forecast shows exactly what will be posted:
/// the amounts stored on the plan (never re-converted at today's rate), the
/// stored base amount while it is still in the base currency, and a loan
/// repayment capped at what [payoff] says is still owed on [repaidLoan].
TransactionRecord planOccurrence(
  LedgerState state,
  TransactionRecord plan, {
  Account? repaidLoan,
  LoanPayoffTracker? payoff,
}) {
  final base = state.preferences.baseCurrency.toUpperCase();
  var occurrence = plan;
  if (plan.baseAmount.currency.toUpperCase() != base) {
    final converted =
        tryConvertMoney(state, plan.amount, base) ??
        tryConvertMoney(state, plan.baseAmount, base);
    if (converted != null) occurrence = plan.copyWith(baseAmount: converted);
  }
  final remaining = payoff?.remainingFor(repaidLoan);
  if (repaidLoan != null && remaining != null) {
    occurrence = capLoanRepayment(occurrence, repaidLoan, remaining);
  }
  return occurrence;
}

/// Whether a plan occurrence on [occurrence] is still within its end date
/// [end]. The end date includes the whole end day in local time, whatever
/// time of day either value carries (pickers return midnight, plans keep the
/// clock time they were created at).
bool isWithinRecurrenceEnd(DateTime occurrence, DateTime? end) {
  if (end == null) return true;
  int dayKey(DateTime value) {
    final local = value.toLocal();
    return local.year * 10000 + local.month * 100 + local.day;
  }

  return dayKey(occurrence) <= dayKey(end);
}

bool isPastLoan(LedgerState state, Account loan) {
  if (loan.isArchived) return true;
  final remaining = accountBalance(state, loan).amountMinor;
  final settled = isLentLoan(loan) ? remaining <= 0 : remaining >= 0;
  if (settled) {
    final principalMinor =
        loan.loanDetails?.principal?.amountMinor.abs() ??
        loan.openingBalance.amountMinor.abs();
    if (principalMinor > 0) return true;
  }
  return false;
}

final _categoryByIdMapExpando = Expando<Map<String, Category>>();
final _accountByIdMapExpando = Expando<Map<String, Account>>();

Map<String, Category> _categoryByIdMap(LedgerState state) {
  final cached = _categoryByIdMapExpando[state];
  if (cached != null) return cached;
  final map = <String, Category>{};
  for (final category in state.categories) {
    map.putIfAbsent(category.id, () => category);
  }
  _categoryByIdMapExpando[state] = map;
  return map;
}

Map<String, Account> _accountByIdMap(LedgerState state) {
  final cached = _accountByIdMapExpando[state];
  if (cached != null) return cached;
  final map = <String, Account>{};
  for (final account in state.accounts) {
    map.putIfAbsent(account.id, () => account);
  }
  _accountByIdMapExpando[state] = map;
  return map;
}

Category? categoryById(LedgerState state, String? id) {
  if (id == null) return null;
  return _categoryByIdMap(state)[id];
}

Account? accountById(LedgerState state, String? id) {
  if (id == null) return null;
  return _accountByIdMap(state)[id];
}

final _categoryPathCacheExpando = Expando<Map<String, String>>();

String categoryPath(LedgerState state, Category? category) {
  if (category == null) return '';
  final cache = _categoryPathCacheExpando[state] ??= <String, String>{};
  final cached = cache[category.id];
  if (cached != null) return cached;

  final byId = _categoryByIdMap(state);
  final names = <String>[];
  Category? current = category;
  final seen = <String>{};
  while (current != null && seen.add(current.id)) {
    names.insert(0, current.name);
    current = byId[current.parentId];
  }
  final path = names.join(' > ');
  cache[category.id] = path;
  return path;
}

int compareCategories(Category left, Category right) {
  final orderCompare = left.sortOrder.compareTo(right.sortOrder);
  return orderCompare != 0
      ? orderCompare
      : left.name.toLowerCase().compareTo(right.name.toLowerCase());
}

int compareCategoriesByUsage(LedgerState state, Category left, Category right) {
  final leftUsage = categoryUsageCount(state, left, includeDescendants: true);
  final rightUsage = categoryUsageCount(state, right, includeDescendants: true);
  final usageCompare = rightUsage.compareTo(leftUsage);
  return usageCompare != 0 ? usageCompare : compareCategories(left, right);
}

final _directCategoryUsageExpando = Expando<Map<String, int>>();
final _descendantCategoryUsageExpando = Expando<Map<String, int>>();

Map<String, int> _directCategoryUsageMap(LedgerState state) {
  final cached = _directCategoryUsageExpando[state];
  if (cached != null) return cached;
  final counts = <String, int>{};
  for (final transaction in state.transactions) {
    if (transaction.status == 'void' ||
        transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'finished') {
      continue;
    }
    final categoryId = transaction.categoryId;
    if (categoryId != null) {
      counts[categoryId] = (counts[categoryId] ?? 0) + 1;
    }
  }
  _directCategoryUsageExpando[state] = counts;
  return counts;
}

Map<String, int> _descendantCategoryUsageMap(LedgerState state) {
  final cached = _descendantCategoryUsageExpando[state];
  if (cached != null) return cached;
  final direct = _directCategoryUsageMap(state);
  final childrenByParent = <String, List<String>>{};
  for (final cat in state.categories) {
    final parentId = cat.parentId;
    if (parentId != null) {
      (childrenByParent[parentId] ??= <String>[]).add(cat.id);
    }
  }
  final totals = <String, int>{};
  for (final cat in state.categories) {
    final visited = <String>{cat.id};
    final stack = <String>[cat.id];
    var sum = 0;
    while (stack.isNotEmpty) {
      final currentId = stack.removeLast();
      sum += direct[currentId] ?? 0;
      final children = childrenByParent[currentId];
      if (children != null) {
        for (final childId in children) {
          if (visited.add(childId)) {
            stack.add(childId);
          }
        }
      }
    }
    totals[cat.id] = sum;
  }
  _descendantCategoryUsageExpando[state] = totals;
  return totals;
}

int categoryUsageCount(
  LedgerState state,
  Category category, {
  bool includeDescendants = false,
}) {
  if (!includeDescendants) {
    return _directCategoryUsageMap(state)[category.id] ?? 0;
  }
  final totals = _descendantCategoryUsageMap(state);
  return totals[category.id] ??
      (_directCategoryUsageMap(state)[category.id] ?? 0);
}

List<Category> sortedCategoriesByUsage(
  LedgerState state,
  Iterable<Category> categories,
) {
  return categories.toList()
    ..sort((left, right) => compareCategoriesByUsage(state, left, right));
}

List<Category> activeCategories(LedgerState state) {
  return sortedCategoriesByUsage(
    state,
    state.categories.where((category) => !category.isArchived),
  );
}

List<Category> categoryLevel(
  LedgerState state, {
  String? parentId,
  bool includeArchived = false,
}) {
  final source = includeArchived
      ? state.categories
      : state.categories.where((category) => !category.isArchived).toList();
  final byId = {for (final category in source) category.id: category};
  return sortedCategoriesByUsage(
    state,
    source.where((category) {
      final directParentId =
          category.parentId != null && byId.containsKey(category.parentId)
          ? category.parentId
          : null;
      return directParentId == parentId;
    }),
  );
}

List<Category> rootCategories(
  LedgerState state, {
  bool includeArchived = false,
}) {
  return categoryLevel(state, includeArchived: includeArchived);
}

List<Category> childCategories(
  LedgerState state,
  String parentId, {
  bool includeArchived = false,
}) {
  return categoryLevel(
    state,
    parentId: parentId,
    includeArchived: includeArchived,
  );
}

Category rootCategoryFor(LedgerState state, Category category) {
  final byId = {for (final item in state.categories) item.id: item};
  var current = category;
  final seen = <String>{category.id};
  while (current.parentId != null) {
    final parent = byId[current.parentId];
    if (parent == null || !seen.add(parent.id)) break;
    current = parent;
  }
  return current;
}

Category? firstActiveCategory(LedgerState state, {String? preferred}) {
  final normalizedPreferred = preferred?.trim().toLowerCase();
  final active = activeCategories(state);
  if (normalizedPreferred != null && normalizedPreferred.isNotEmpty) {
    for (final category in active) {
      if (category.name.toLowerCase().contains(normalizedPreferred)) {
        return category;
      }
    }
  }
  return active.isEmpty ? null : active.first;
}

List<String> availableCurrencies(LedgerState state) {
  final values = <String>{
    state.preferences.baseCurrency.toUpperCase(),
    state.preferences.displayCurrency.toUpperCase(),
    for (final currency in state.preferences.enabledCurrencies)
      currency.toUpperCase(),
    for (final account in state.accounts) account.currency.toUpperCase(),
    for (final transaction in state.transactions) ...[
      transaction.amount.currency.toUpperCase(),
      transaction.baseAmount.currency.toUpperCase(),
      if (transaction.counterAmount != null)
        transaction.counterAmount!.currency.toUpperCase(),
      if (transaction.originalAmount != null)
        transaction.originalAmount!.currency.toUpperCase(),
    ],
    for (final rate in state.exchangeRates) ...[
      rate.base.toUpperCase(),
      rate.quote.toUpperCase(),
    ],
  };
  final items = values.where((value) => value.trim().isNotEmpty).toList()
    ..sort();
  return items;
}

final _currencyFormatCache = <String, NumberFormat>{};
final _dateFormatCache = <String, DateFormat>{};

NumberFormat _cachedSimpleCurrencyFormat(
  String normalizedLocale,
  String currency, [
  int? decimalDigits,
]) {
  final key = '$normalizedLocale|$currency|${decimalDigits ?? ''}';
  return _currencyFormatCache.putIfAbsent(
    key,
    () => NumberFormat.simpleCurrency(
      locale: normalizedLocale,
      name: currency,
      decimalDigits: decimalDigits,
    ),
  );
}

DateFormat _cachedDateFormat(String pattern, [String? normalizedLocale]) {
  final key = normalizedLocale == null ? pattern : '$pattern|$normalizedLocale';
  return _dateFormatCache.putIfAbsent(
    key,
    () => normalizedLocale == null
        ? DateFormat(pattern)
        : DateFormat(pattern, normalizedLocale),
  );
}

/// Formats [money] with its currency's minor-unit digits (IDR 2, IQD 3, JPY 0),
/// not intl's display defaults, and from integers, so no amount up to
/// [kMaxSafeMinorUnits] is rounded on screen.
String formatMoney(Money money, String locale) {
  final digits = minorUnits(money.currency);
  final normalizedLocale = locale.replaceAll('_', '-');
  try {
    return _formatMinorExactly(
      _cachedSimpleCurrencyFormat(normalizedLocale, money.currency, digits),
      money.amountMinor,
      digits,
    );
  } catch (_) {
    return '${money.currency} ${_plainDecimal(money.amountMinor, digits)}';
  }
}

String _formatMinorExactly(NumberFormat format, int minor, int digits) {
  if (digits <= 0) return format.format(minor);
  final scale = _pow10(digits);
  final whole = minor.abs() ~/ scale;
  final fraction = minor.abs() % scale;
  // Below one major unit a double is exact, and it keeps the minus sign of
  // amounts such as -0.50 that an integer whole part (0) would lose.
  if (whole == 0) return format.format(minor / scale);
  final text = format.format(minor < 0 ? -whole : whole);
  final symbols = format.symbols;
  final zero = symbols.ZERO_DIGIT.codeUnitAt(0);
  final zeros = String.fromCharCodes(List.filled(digits, zero));
  final marker = '${symbols.DECIMAL_SEP}$zeros';
  final at = text.lastIndexOf(marker);
  if (at < 0) throw StateError('Unexpected currency pattern: $text');
  final fractionText = String.fromCharCodes(
    fraction
        .toString()
        .padLeft(digits, '0')
        .codeUnits
        .map((unit) => zero + unit - 0x30),
  );
  final start = at + symbols.DECIMAL_SEP.length;
  return text.replaceRange(start, start + digits, fractionText);
}

String _plainDecimal(int minor, int digits) {
  if (digits <= 0) return minor.toString();
  final scale = _pow10(digits);
  final sign = minor < 0 ? '-' : '';
  final whole = minor.abs() ~/ scale;
  final fraction = (minor.abs() % scale).toString().padLeft(digits, '0');
  return '$sign$whole.$fraction';
}

int _pow10(int digits) {
  var result = 1;
  for (var i = 0; i < digits; i++) {
    result *= 10;
  }
  return result;
}

String formatCompactMoney(Money money, String locale) {
  final amount =
      money.amountMinor.abs() / math.pow(10, minorUnits(money.currency));
  final sign = money.amountMinor < 0 ? '-' : '';
  final normalizedLocale = locale.replaceAll('_', '-');
  String symbol;
  try {
    symbol = _cachedSimpleCurrencyFormat(
      normalizedLocale,
      money.currency,
    ).currencySymbol;
  } catch (_) {
    symbol = money.currency;
  }
  // Indian (lakh/crore) grouping only for INR; Western (M/B) for everything else.
  final units = money.currency.toUpperCase() == 'INR'
      ? const <(int, String)>[(1000, 'k'), (100000, 'L'), (10000000, 'Cr')]
      : const <(int, String)>[(1000, 'k'), (1000000, 'M'), (1000000000, 'B')];
  final minorPerMajor = math.pow(10, minorUnits(money.currency)).toInt();
  final absMinor = money.amountMinor.abs();
  int tenthsOf(int size) => (absMinor * 10 / (size * minorPerMajor)).round();
  var unit = -1;
  for (var i = 0; i < units.length; i++) {
    if (amount >= units[i].$1) unit = i;
  }
  if (unit < 0 && amount.round() >= 1000) unit = 0;
  // Promote when rounding reaches the next unit (999,950 → 1.0M, not 1000.0k).
  while (unit >= 0 &&
      unit + 1 < units.length &&
      tenthsOf(units[unit].$1) * units[unit].$1 >= units[unit + 1].$1 * 10) {
    unit++;
  }
  if (unit >= 0) {
    final (size, suffix) = units[unit];
    return '$sign$symbol${(tenthsOf(size) / 10).toStringAsFixed(1)}$suffix';
  }
  final rounded = amount.round();
  if (rounded == 0) {
    return '${symbol}0';
  }
  return '$sign$symbol$rounded';
}

String formatLedgerDate(
  DateTime date,
  String locale, {
  bool abbreviated = false,
}) {
  final localDate = date.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(localDate.year, localDate.month, localDate.day);
  final diff = calendarDaysBetween(today, target);

  if (diff == 0) return 'Today';
  if (diff == -1) return 'Yesterday';
  if (diff == 1) return 'Tomorrow';

  final normalizedLocale = locale.replaceAll('_', '-');
  final formatStr = abbreviated
      ? (localDate.year == now.year ? 'MMM d' : 'MMM d, yyyy')
      : (localDate.year == now.year ? 'MMMM d' : 'MMMM d, yyyy');
  try {
    return _cachedDateFormat(formatStr, normalizedLocale).format(localDate);
  } catch (_) {
    return _cachedDateFormat(formatStr).format(localDate);
  }
}

String formatDueDate(DateTime date, String locale) {
  final localDate = date.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(localDate.year, localDate.month, localDate.day);
  final diff = calendarDaysBetween(today, target);

  if (diff == 0) return 'Due today';
  if (diff == 1) return 'Due tomorrow';
  if (diff == -1) return 'Due yesterday';
  if (diff < -1 && diff > -30) return 'Due ${-diff} days ago';
  if (diff > 1 && diff < 30) return 'Due in $diff days';

  return formatLedgerDate(localDate, locale);
}

int minorUnits(String currency) => minorUnitsForCurrency(currency);

double? _inferredRateBetween(LedgerState state, String from, String to) {
  // Falls back to scanning historical transactions for an implied rate when
  // no explicit exchange rate is on file. That scan is O(ledger size), so
  // memoize per (state, from, to): without this, rendering N transactions in
  // a currency lacking an explicit rate re-scans the whole transaction list
  // for every single one of them (O(n^2) on large ledgers). `state` is
  // immutable, so the result is safe to cache for its lifetime.
  final cache = _inferredRateCacheExpando[state] ??= <String, double?>{};
  final cacheKey = '$from|$to';
  if (cache.containsKey(cacheKey)) return cache[cacheKey];

  final transactions = sortedTransactions(state, includeScheduled: false);
  // Newest first. One mistyped transfer must not set the rate, so the result
  // is the newest of the recent rates that agree with their median.
  const maxSamples = 9;
  final samples = <double>[];
  for (final transaction in transactions) {
    final rate =
        _rateFromPair(transaction.amount, transaction.baseAmount, from, to) ??
        (transaction.originalAmount == null
            ? null
            : _rateFromPair(
                transaction.originalAmount!,
                transaction.amount,
                from,
                to,
              )) ??
        (transaction.originalAmount == null
            ? null
            : _rateFromPair(
                transaction.originalAmount!,
                transaction.baseAmount,
                from,
                to,
              )) ??
        (transaction.counterAmount == null
            ? null
            : _rateFromPair(
                transaction.amount,
                transaction.counterAmount!,
                from,
                to,
              ));
    if (rate != null && rate > 0 && rate.isFinite) {
      samples.add(rate);
      if (samples.length >= maxSamples) break;
    }
  }
  final found = robustRecentRate(samples);
  cache[cacheKey] = found;
  return found;
}

/// The rate to infer from [newestFirst] implied rates: the newest one within
/// 1.5× of their median, so a single mistyped amount is ignored. `null` when
/// no rate agrees with the median (two rates far apart cannot say which one
/// is wrong).
double? robustRecentRate(List<double> newestFirst) {
  if (newestFirst.isEmpty) return null;
  if (newestFirst.length == 1) return newestFirst.first;
  final sorted = [...newestFirst]..sort();
  final middle = sorted.length ~/ 2;
  final median = sorted.length.isOdd
      ? sorted[middle]
      : math.sqrt(sorted[middle - 1] * sorted[middle]);
  const tolerance = 1.5;
  for (final rate in newestFirst) {
    final ratio = rate > median ? rate / median : median / rate;
    if (ratio <= tolerance) return rate;
  }
  return null;
}

final _inferredRateCacheExpando = Expando<Map<String, double?>>();

double? _rateFromPair(Money left, Money right, String from, String to) {
  final leftCurrency = left.currency.toUpperCase();
  final rightCurrency = right.currency.toUpperCase();
  if (left.amountMinor == 0 || right.amountMinor == 0) return null;
  final leftValue =
      left.amountMinor.abs() / math.pow(10, minorUnits(leftCurrency));
  final rightValue =
      right.amountMinor.abs() / math.pow(10, minorUnits(rightCurrency));
  if (leftValue <= 0 || rightValue <= 0) return null;
  if (leftCurrency == from && rightCurrency == to) {
    return rightValue / leftValue;
  }
  if (leftCurrency == to && rightCurrency == from) {
    return leftValue / rightValue;
  }
  return null;
}

String transactionTypeLabel(String type) {
  return type
      .split('_')
      .map(
        (part) => part.isEmpty
            ? part
            : '${part[0].toUpperCase()}${part.substring(1)}',
      )
      .join(' ');
}

String accountTypeLabel(String type) => transactionTypeLabel(type);

bool isLiabilityAccount(Account account) {
  return account.type == 'credit_card' ||
      account.type == 'card' ||
      account.type == 'loan' ||
      account.type == 'overdraft';
}

Color amountColor(BuildContext context, int amountMinor) {
  final theme = Theme.of(context);
  if (amountMinor > 0) return theme.colorScheme.positive;
  if (amountMinor < 0) return theme.colorScheme.error;
  return theme.colorScheme.onSurfaceVariant;
}

/// Theme-aware "positive"/success green, matching [amountColor] for positive
/// amounts. Prefer this over hardcoded greens so the color is consistent
/// across the app and adapts to light/dark.
Color positiveTone(BuildContext context) {
  return Theme.of(context).colorScheme.positive;
}

IconData accountIcon(Account account) => accountTypeIcon(account.type);

IconData accountTypeIcon(String type) {
  return switch (type) {
    'cash' => Icons.payments_outlined,
    'bank' => Icons.account_balance_outlined,
    'credit_card' || 'card' => Icons.credit_card_outlined,
    'savings' => Icons.savings_outlined,
    'investment' => Icons.trending_up_rounded,
    'digital' => Icons.account_balance_wallet_outlined,
    'loan' || 'overdraft' => Icons.request_quote_outlined,
    'wallet' => Icons.account_balance_wallet_outlined,
    _ => Icons.wallet_outlined,
  };
}

final _categoryIconExpando = Expando<IconData>();

IconData categoryIcon(Category? category) {
  if (category == null) return Icons.folder_outlined;
  final cached = _categoryIconExpando[category];
  if (cached != null) return cached;
  final resolved = _resolveCategoryIcon(category);
  _categoryIconExpando[category] = resolved;
  return resolved;
}

IconData _resolveCategoryIcon(Category? category) {
  final key = _categoryIconKey(category);
  if (key.contains('income') || key.contains('salary')) {
    return Icons.payments_outlined;
  }
  if (key.contains('freelance') || key.contains('work business')) {
    return Icons.work_outline_rounded;
  }
  if (key.contains('business')) return Icons.storefront_outlined;
  if (key.contains('interest') || key.contains('dividend')) {
    return Icons.trending_up_rounded;
  }
  if (key.contains('refund') || key.contains('cashback')) {
    return Icons.replay_rounded;
  }
  if (key.contains('home') ||
      key.contains('rent') ||
      key.contains('mortgage') ||
      key.contains('furniture')) {
    return Icons.home_outlined;
  }
  if (key.contains('electricity') || key.contains('gas')) {
    return Icons.bolt_outlined;
  }
  if (key.contains('water')) return Icons.water_drop_outlined;
  if (key.contains('internet') || key.contains('mobile')) {
    return Icons.wifi_outlined;
  }
  if (key.contains('coffee') || key.contains('cafe')) {
    return Icons.local_cafe_outlined;
  }
  if (key.contains('delivery') || key.contains('takeout')) {
    return Icons.delivery_dining_outlined;
  }
  if (key.contains('snack') || key.contains('beverage')) {
    return Icons.fastfood_outlined;
  }
  if (key.contains('food') ||
      key.contains('grocer') ||
      key.contains('dining')) {
    return Icons.restaurant_outlined;
  }
  if (key.contains('fastag') || key.contains('toll')) {
    return Icons.toll_outlined;
  }
  if (key.contains('car wash') || key.contains('detailing')) {
    return Icons.local_car_wash_outlined;
  }
  if (key.contains('registration') || key.contains('road tax')) {
    return Icons.assignment_outlined;
  }
  if (key.contains('train') ||
      key.contains('rail') ||
      key.contains('metro') ||
      key.contains('subway')) {
    return Icons.train_outlined;
  }
  if (key.contains('bus') || key.contains('coach')) {
    return Icons.directions_bus_outlined;
  }
  if (key.contains('transport') ||
      key.contains('fuel') ||
      key.contains('taxi') ||
      key.contains('vehicle')) {
    return Icons.directions_car_outlined;
  }
  if (key.contains('transit')) return Icons.directions_bus_outlined;
  if (key.contains('laundry') || key.contains('dry clean')) {
    return Icons.local_laundry_service_outlined;
  }
  if (key.contains('housekeep') || key.contains('maid')) {
    return Icons.cleaning_services_outlined;
  }
  if (key.contains('hoa') || key.contains('society')) {
    return Icons.apartment_outlined;
  }
  if (key.contains('decor') || key.contains('appliance')) {
    return Icons.chair_outlined;
  }
  if (key.contains('lab test') || key.contains('diagnostic')) {
    return Icons.biotech_outlined;
  }
  if (key.contains('supplement') || key.contains('vitamin')) {
    return Icons.medication_outlined;
  }
  if (key.contains('health') ||
      key.contains('doctor') ||
      key.contains('pharmacy')) {
    return Icons.health_and_safety_outlined;
  }
  if (key.contains('fitness')) return Icons.fitness_center_rounded;
  if (key.contains('insurance')) return Icons.verified_user_outlined;
  if (key.contains('sip') ||
      key.contains('mutual fund') ||
      key.contains('stock') ||
      key.contains('equit') ||
      key.contains('crypto') ||
      key.contains('capital gain')) {
    return Icons.trending_up_rounded;
  }
  if (key.contains('loan') ||
      key.contains('debt') ||
      key.contains('emi') ||
      key.contains('credit card')) {
    return Icons.account_balance_outlined;
  }
  if (key.contains('investment') ||
      key.contains('emergency fund') ||
      key.contains('retirement')) {
    return Icons.savings_outlined;
  }
  if (key.contains('tax') || key.contains('fee')) {
    return Icons.receipt_long_outlined;
  }
  if (key.contains('luggage') || key.contains('bag')) {
    return Icons.luggage_outlined;
  }
  if (key.contains('shopping') ||
      key.contains('clothing') ||
      key.contains('footwear') ||
      key.contains('electronics') ||
      key.contains('personal care')) {
    return Icons.shopping_bag_outlined;
  }
  if (key.contains('haircut') || key.contains('barber')) {
    return Icons.content_cut_outlined;
  }
  if (key.contains('recreation') || key.contains('outdoor')) {
    return Icons.park_outlined;
  }
  if (key.contains('family') || key.contains('children')) {
    return Icons.family_restroom_rounded;
  }
  if (key.contains('pet')) return Icons.pets_outlined;
  if (key.contains('celebration') || key.contains('holiday')) {
    return Icons.festival_outlined;
  }
  if (key.contains('gift') || key.contains('charity')) {
    return Icons.card_giftcard_outlined;
  }
  if (key.contains('streaming')) return Icons.play_circle_outline_rounded;
  if (key.contains('cloud') || key.contains('software')) {
    return Icons.cloud_outlined;
  }
  if (key.contains('lifestyle') ||
      key.contains('movie') ||
      key.contains('event') ||
      key.contains('hobb')) {
    return Icons.celebration_outlined;
  }
  if (key.contains('subscription')) return Icons.subscriptions_outlined;
  if (key.contains('course') || key.contains('book') || key.contains('tutor')) {
    return Icons.school_outlined;
  }
  if (key.contains('shipping') || key.contains('courier')) {
    return Icons.local_shipping_outlined;
  }
  if (key.contains('government') || key.contains('legal')) {
    return Icons.gavel_outlined;
  }
  if (key.contains('travel') ||
      key.contains('flight') ||
      key.contains('hotel') ||
      key.contains('stay')) {
    return Icons.flight_takeoff_outlined;
  }
  if (key.contains('misc') || key.contains('uncategorized')) {
    return Icons.more_horiz_rounded;
  }
  return category?.parentId == null
      ? Icons.folder_outlined
      : Icons.label_outline_rounded;
}

final RegExp _nonAlphaNumericRegex = RegExp(r'[^a-z0-9]+');

String _categoryIconKey(Category? category) {
  if (category == null) return '';
  return '${category.id} ${category.name}'
      .toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(_nonAlphaNumericRegex, ' ')
      .trim();
}

Color accountDisplayColor(Account account) {
  if (account.color != null) return account.color!;
  final source = '${account.id}|${account.name}|${account.type}';
  var hash = 0;
  for (final unit in source.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return AppColors.accountPalette[hash % AppColors.accountPalette.length];
}

List<Account> sortAccounts(Iterable<Account> accounts) {
  return accounts.toList()
    ..sort((left, right) => left.sortOrder.compareTo(right.sortOrder));
}

Color categoryColor(Category? category, BuildContext context) {
  if (category?.color != null) return category!.color!;
  final colorScheme = Theme.of(context).colorScheme;
  if (category == null) return colorScheme.secondary;
  if (category.kind == 'income') return colorScheme.positive;
  if (category.kind == 'transfer') return colorScheme.primary;
  final source = '${category.id}|${category.name}|${category.parentId ?? ''}';
  var hash = 0;
  for (final unit in source.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return AppColors.accountPalette[hash % AppColors.accountPalette.length];
}

IconData transactionIcon(TransactionRecord transaction) {
  if (incomeTypes.contains(transaction.type)) {
    return Icons.arrow_downward_rounded;
  }
  if (transaction.type == 'transfer') return Icons.swap_horiz_rounded;
  if (transaction.type == 'card_payment') return Icons.credit_card_outlined;
  if (transaction.type == 'loan_repayment') {
    return Icons.account_balance_outlined;
  }
  return Icons.arrow_upward_rounded;
}

// Loan projection logic
AccountLoanDetails effectiveLoanDetails(LedgerState state, Account loan) {
  final fallbackPrincipal = Money(
    amountMinor: loan.openingBalance.amountMinor.abs(),
    currency: loan.currency,
  );
  final existing = loan.loanDetails;
  if (existing != null) {
    return existing.copyWith(
      principal: existing.principal ?? fallbackPrincipal,
      interestRatePercent:
          existing.interestRatePercent ??
          _doubleTagValue(loan.groupName, 'rate'),
      repaymentCount:
          existing.repaymentCount ?? _intTagValue(loan.groupName, 'tenure'),
    );
  }
  final existingEmi = existingLoanEmi(state, loan.id);
  return AccountLoanDetails(
    loanKind: loan.type,
    principal: fallbackPrincipal,
    repaymentAmount: existingEmi?.amount.copyWith(currency: loan.currency),
    interestRatePercent: _doubleTagValue(loan.groupName, 'rate'),
    repaymentCount: _intTagValue(loan.groupName, 'tenure'),
    repaymentStartsOn: existingEmi?.occurredAt,
    repaymentSourceAccountId: existingEmi?.accountId,
  );
}

TransactionRecord? existingLoanEmi(
  LedgerState state,
  String? loanId, {
  bool includeHidden = false,
}) {
  if (loanId == null) return null;
  final lent = isLentLoan(accountById(state, loanId));
  // A lent loan's plan is a transfer out of it. Older lent plans recorded as a
  // repayment into the loan are still matched so saving the loan fixes them.
  bool repaysLoan(TransactionRecord transaction) =>
      (transaction.type == 'loan_repayment' &&
          transaction.counterAccountId == loanId) ||
      (lent &&
          transaction.type == 'transfer' &&
          transaction.accountId == loanId);
  if (includeHidden) {
    TransactionRecord? earliest;
    for (final transaction in state.transactions) {
      if (repaysLoan(transaction) &&
          (transaction.status == 'scheduled' ||
              transaction.status == 'paused')) {
        if (earliest == null ||
            transaction.occurredAt.isBefore(earliest.occurredAt)) {
          earliest = transaction;
        }
      }
    }
    return earliest;
  }
  TransactionRecord? earliest;
  for (final transaction in scheduledTransactions(state)) {
    if (repaysLoan(transaction)) {
      if (earliest == null ||
          transaction.occurredAt.isBefore(earliest.occurredAt)) {
        earliest = transaction;
      }
    }
  }
  return earliest;
}

/// Total posted repayments on [loan] in the loan's currency: EMIs, custom
/// repayments and transfers into a borrowed loan, or transfers out of a lent
/// loan. Skipped, scheduled and paused entries are excluded, so this matches
/// the count of posted payments.
int loanRepaidMinor(LedgerState state, Account loan) {
  final lent = isLentLoan(loan);
  var total = 0;
  for (final transaction in state.transactions) {
    if (lent
        ? transaction.accountId != loan.id
        : transaction.counterAccountId != loan.id) {
      continue;
    }
    if (transaction.status == 'scheduled' ||
        transaction.status == 'paused' ||
        transaction.status == 'void' ||
        transaction.status == 'finished') {
      continue;
    }
    if (transaction.type != 'loan_repayment' &&
        !transferTypes.contains(transaction.type)) {
      continue;
    }
    final repaid = lent
        ? Money(
            amountMinor: -sourceDelta(transaction),
            currency: transaction.amount.currency,
          )
        : Money(
            amountMinor: counterDelta(transaction),
            currency:
                (transaction.counterAmount ?? transaction.amount).currency,
          );
    final converted =
        repaid.currency.toUpperCase() == loan.currency.toUpperCase()
        ? repaid
        : tryConvertMoney(state, repaid, loan.currency);
    if (converted != null) total += converted.amountMinor;
  }
  return total;
}

/// Share of the loan cleared so far: repaid / (repaid + outstanding).
double loanRepaidProgress(int repaidMinor, int remainingMinor) {
  final total = repaidMinor + remainingMinor;
  if (total <= 0) return 0;
  return (repaidMinor / total).clamp(0.0, 1.0);
}

LoanProjection loanProjection(LedgerState state, Account loan) {
  if (isPastLoan(state, loan)) {
    return const LoanProjection(
      monthlyEmi: 0,
      monthsRemaining: 0,
      estimatedInterestMinor: 0,
    );
  }

  final remaining = loanOutstandingMinor(state, loan);
  final details = effectiveLoanDetails(state, loan);
  final emiTx = existingLoanEmi(state, loan.id);
  int rawEmi = 0;
  if (emiTx != null) {
    final loanCurrency = loan.currency.toUpperCase();
    final counter = emiTx.counterAmount;
    if (counter != null && counter.currency.toUpperCase() == loanCurrency) {
      rawEmi = counter.amountMinor.abs();
    } else if (emiTx.amount.currency.toUpperCase() == loanCurrency) {
      rawEmi = emiTx.amount.amountMinor.abs();
    } else {
      rawEmi =
          tryConvertMoney(
            state,
            emiTx.amount,
            loanCurrency,
          )?.amountMinor.abs() ??
          0;
    }
  } else if (details.repaymentAmount != null) {
    final rep = details.repaymentAmount!;
    final loanCurrency = loan.currency.toUpperCase();
    rawEmi = rep.currency.toUpperCase() == loanCurrency
        ? rep.amountMinor.abs()
        : (tryConvertMoney(state, rep, loanCurrency)?.amountMinor.abs() ?? 0);
  }
  final frequency = emiTx?.recurrenceFrequency ?? details.recurrenceFrequency;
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

  final emi = (rawEmi * monthlyMultiplier).round();
  final rate = details.interestRatePercent ?? 0;
  if (remaining == 0) {
    return const LoanProjection(
      monthlyEmi: 0,
      monthsRemaining: 0,
      estimatedInterestMinor: 0,
    );
  }
  if (emi <= 0) {
    return const LoanProjection(
      monthlyEmi: 0,
      monthsRemaining: null,
      estimatedInterestMinor: 0,
    );
  }
  final forecast = _simulateLoanForecast(
    principalMinor: remaining,
    monthlyEmiMinor: emi,
    annualRatePercent: rate,
  );
  return LoanProjection(
    monthlyEmi: emi,
    monthsRemaining: forecast.monthsRemaining,
    estimatedInterestMinor: forecast.totalInterestMinor,
  );
}

({int? monthsRemaining, int totalInterestMinor, int remainingMinor})
_simulateLoanForecast({
  required int principalMinor,
  required int monthlyEmiMinor,
  required double annualRatePercent,
  int maxMonths = 1200,
}) {
  var balance = principalMinor;
  var interest = 0;
  var months = 0;
  final monthlyRate = annualRatePercent <= 0 ? 0 : annualRatePercent / 100 / 12;
  while (balance > 0 && months < maxMonths) {
    final interestMinor = (balance * monthlyRate).round();
    final principalPaid = (monthlyEmiMinor - interestMinor)
        .clamp(0, balance)
        .toInt();
    if (principalPaid <= 0) break;
    balance -= principalPaid;
    interest += interestMinor;
    months++;
  }
  return (
    monthsRemaining: balance <= 0 ? months : null,
    totalInterestMinor: interest,
    remainingMinor: balance,
  );
}

class LoanProjection {
  const LoanProjection({
    required this.monthlyEmi,
    required this.monthsRemaining,
    required this.estimatedInterestMinor,
  });

  final int monthlyEmi;
  final int? monthsRemaining;
  final int estimatedInterestMinor;

  String get payoffLabel {
    final months = monthsRemaining;
    if (months == null) {
      if (monthlyEmi > 0) return 'EMI too low to cover interest';
      return 'Add an EMI to estimate payoff';
    }
    if (months == 0) return 'Paid off';
    final years = months ~/ 12;
    final extraMonths = months % 12;
    final monthsLabel = months == 1 ? '1 month' : '$months months';
    final yearsLabel = years == 1 ? '1 year' : '$years years';
    final extraMonthsLabel = extraMonths == 1
        ? '1 month'
        : '$extraMonths months';
    if (years == 0) return '$monthsLabel remaining';
    if (extraMonths == 0) return '$yearsLabel remaining';
    return '$yearsLabel $extraMonthsLabel remaining';
  }
}

String? _tagValue(String? source, String key) {
  if (source == null || source.trim().isEmpty) return null;
  for (final part in source.split('|')) {
    final separator = part.indexOf(':');
    if (separator <= 0) continue;
    final itemKey = part.substring(0, separator).trim();
    if (itemKey != key) continue;
    final value = part.substring(separator + 1).trim();
    return value.isEmpty ? null : value;
  }
  return null;
}

double? _doubleTagValue(String? source, String key) {
  final value = _tagValue(source, key);
  return value == null ? null : double.tryParse(value);
}

int? _intTagValue(String? source, String key) {
  final value = _tagValue(source, key);
  return value == null ? null : int.tryParse(value);
}

class CreditCardDueStatus {
  const CreditCardDueStatus({
    required this.account,
    required this.dueDate,
    this.statementDate,
    required this.daysUntilDue,
    required this.isPaid,
    required this.isDueSoon,
    required this.isOverdue,
    required this.cycleKey,
    this.isStatementGenerated = false,
  });

  final Account account;
  final DateTime dueDate;
  final DateTime? statementDate;
  final int daysUntilDue;
  final bool isPaid;
  final bool isDueSoon;
  final bool isOverdue;
  final String cycleKey;
  final bool isStatementGenerated;
}

/// Helper returning ordinal suffix for a day number ('st', 'nd', 'rd', 'th').
String daySuffix(int day) {
  if (day >= 11 && day <= 13) return 'th';
  switch (day % 10) {
    case 1:
      return 'st';
    case 2:
      return 'nd';
    case 3:
      return 'rd';
    default:
      return 'th';
  }
}

CreditCardDueStatus? creditCardDueStatus(
  LedgerState state,
  Account account, {
  DateTime? now,
}) {
  if (account.isArchived ||
      (account.type != 'credit_card' && account.type != 'card')) {
    return null;
  }

  // Must have at least dueDay or statementDay configured
  if (account.dueDay == null && account.statementDay == null) {
    return null;
  }

  final current = now ?? DateTime.now();
  final today = DateTime(current.year, current.month, current.day);
  final dueDay = account.dueDay;
  final statementDay = account.statementDay;

  DateTime targetDueDate;
  DateTime? statementDate;
  String cycleKey;

  if (dueDay != null) {
    final maxDayThisMonth = DateTime(current.year, current.month + 1, 0).day;
    final thisMonthDueDate = DateTime(
      current.year,
      current.month,
      dueDay.clamp(1, maxDayThisMonth),
    );

    final thisMonthCycleKey =
        '${thisMonthDueDate.year}-${thisMonthDueDate.month.toString().padLeft(2, '0')}';

    targetDueDate = thisMonthDueDate;
    cycleKey = thisMonthCycleKey;

    // Before this month's due date, last month's bill is still the one to
    // show while it is unpaid, so an overdue bill stays overdue when the new
    // cycle starts. Only when the card owes money and that bill existed: the
    // user tracks bills, or the card had activity by its due date.
    if (today.isBefore(thisMonthDueDate)) {
      final lastMonth = DateTime(current.year, current.month - 1);
      final maxDayLastMonth = DateTime(
        lastMonth.year,
        lastMonth.month + 1,
        0,
      ).day;
      final lastMonthDueDate = DateTime(
        lastMonth.year,
        lastMonth.month,
        dueDay.clamp(1, maxDayLastMonth),
      );
      final lastMonthCycleKey =
          '${lastMonthDueDate.year}-${lastMonthDueDate.month.toString().padLeft(2, '0')}';
      final lastPaid = account.lastPaidBillMonth;
      final lastMonthPaid =
          lastPaid != null && lastPaid.compareTo(lastMonthCycleKey) >= 0;
      final lastDueEnd = addCalendarDays(lastMonthDueDate, 1);
      final billExisted =
          lastPaid != null ||
          state.transactions.any(
            (t) =>
                (t.accountId == account.id ||
                    t.counterAccountId == account.id) &&
                isPostedRecord(t) &&
                t.occurredAt.isBefore(lastDueEnd),
          );
      if (!lastMonthPaid &&
          billExisted &&
          accountBalance(state, account).amountMinor < 0) {
        targetDueDate = lastMonthDueDate;
        cycleKey = lastMonthCycleKey;
      }
    }

    if (statementDay != null) {
      final stmtMonth = statementDay > dueDay
          ? DateTime(targetDueDate.year, targetDueDate.month - 1)
          : DateTime(targetDueDate.year, targetDueDate.month);
      final maxStmtDay = DateTime(stmtMonth.year, stmtMonth.month + 1, 0).day;
      statementDate = DateTime(
        stmtMonth.year,
        stmtMonth.month,
        statementDay.clamp(1, maxStmtDay),
      );
    }
  } else {
    // Only statementDay is configured (no explicit dueDay)
    final maxStmtDayThisMonth = DateTime(
      current.year,
      current.month + 1,
      0,
    ).day;
    final thisMonthStmtDate = DateTime(
      current.year,
      current.month,
      statementDay!.clamp(1, maxStmtDayThisMonth),
    );

    final thisMonthCycleKey =
        '${thisMonthStmtDate.year}-${thisMonthStmtDate.month.toString().padLeft(2, '0')}';
    final thisMonthPaid = account.lastPaidBillMonth == thisMonthCycleKey;

    if (thisMonthPaid) {
      statementDate = thisMonthStmtDate;
    } else if (today.isBefore(thisMonthStmtDate)) {
      // The statement for this month has not been generated yet.
      // Check the previous month's statement cycle first.
      final lastMonth = DateTime(current.year, current.month - 1);
      final maxStmtDayLastMonth = DateTime(
        lastMonth.year,
        lastMonth.month + 1,
        0,
      ).day;
      final lastMonthStmtDate = DateTime(
        lastMonth.year,
        lastMonth.month,
        statementDay.clamp(1, maxStmtDayLastMonth),
      );
      final lastMonthCycleKey =
          '${lastMonthStmtDate.year}-${lastMonthStmtDate.month.toString().padLeft(2, '0')}';
      final lastMonthPaid = account.lastPaidBillMonth == lastMonthCycleKey;

      if (!lastMonthPaid) {
        // Last month's statement bill is still unpaid (may be overdue or due soon)
        statementDate = lastMonthStmtDate;
      } else {
        // Last month was paid; focus on the upcoming statement this month
        statementDate = thisMonthStmtDate;
      }
    } else {
      statementDate = thisMonthStmtDate;
    }

    // Default 20-day grace period after statement generation
    targetDueDate = addCalendarDays(statementDate, 20);
    cycleKey =
        '${statementDate.year}-${statementDate.month.toString().padLeft(2, '0')}';
  }

  final isPaid = account.lastPaidBillMonth == cycleKey;
  final daysDiff = calendarDaysBetween(today, targetDueDate);
  final notifyDays =
      account.notifyDaysBeforeDue ?? (account.statementDay != null ? 3 : 7);

  final isOverdue = !isPaid && daysDiff < 0;
  final isDueSoon = !isPaid && (daysDiff >= 0 && daysDiff <= notifyDays);
  final isStatementGenerated =
      !isPaid &&
      statementDate != null &&
      (today.isAfter(statementDate) || today.isAtSameMomentAs(statementDate));

  return CreditCardDueStatus(
    account: account,
    dueDate: targetDueDate,
    statementDate: statementDate,
    daysUntilDue: daysDiff,
    isPaid: isPaid,
    isDueSoon: isDueSoon,
    isOverdue: isOverdue,
    cycleKey: cycleKey,
    isStatementGenerated: isStatementGenerated,
  );
}

int creditCardsDueSoonCount(LedgerState state, {DateTime? now}) {
  final currentTime = now ?? DateTime.now();
  final todayKey =
      '${currentTime.year}-${currentTime.month.toString().padLeft(2, '0')}-${currentTime.day.toString().padLeft(2, '0')}';
  final dismissedIds = state.preferences.dismissedNotificationIds.toSet();

  var count = 0;
  for (final account in state.accounts) {
    final status = creditCardDueStatus(state, account, now: currentTime);
    if (status == null || status.isPaid) continue;
    if (status.isDueSoon || status.isOverdue || status.isStatementGenerated) {
      final isDismissed =
          dismissedIds.contains('card_overdue_${account.id}_$todayKey') ||
          dismissedIds.contains('card_due_${account.id}_$todayKey') ||
          dismissedIds.contains(
            'card_statement_${account.id}_${status.cycleKey}_$todayKey',
          );
      if (!isDismissed) {
        count++;
      }
    }
  }
  return count;
}

/// Normalizes a user-entered tag by stripping leading/embedded `#` characters
/// and trimming surrounding whitespace.
String normalizeTagName(String raw) => raw.replaceAll('#', '').trim();

/// Returns all known tags across saved standalone tags and existing
/// transactions, normalized, case-insensitively deduplicated, and sorted.
List<String> collectLedgerTags(LedgerState state) {
  final byKey = <String, String>{};
  for (final raw in [
    ...state.preferences.savedTags,
    ...state.transactions.expand((t) => t.tags),
  ]) {
    final clean = normalizeTagName(raw);
    if (clean.isEmpty) continue;
    byKey.putIfAbsent(clean.toLowerCase(), () => clean);
  }
  final tags = byKey.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return tags;
}

/// Maps lowercase normalized tag names to the number of transactions using
/// each tag.
Map<String, int> tagUsageCounts(LedgerState state) {
  final counts = <String, int>{};
  for (final transaction in state.transactions) {
    final seenInTx = <String>{};
    for (final raw in transaction.tags) {
      final clean = normalizeTagName(raw);
      if (clean.isEmpty) continue;
      final key = clean.toLowerCase();
      if (seenInTx.add(key)) {
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
  }
  return counts;
}

/// Maps lowercase normalized tag names to the number of automation rules that
/// reference each tag.
Map<String, int> automationRuleTagUsageCounts(LedgerState state) {
  final counts = <String, int>{};
  for (final rule in state.preferences.automationRules) {
    final seenInRule = <String>{};
    for (final raw in [
      ...rule.anyTags,
      ...rule.excludeTags,
      ...rule.addTags,
      ...rule.removeTags,
    ]) {
      final clean = normalizeTagName(raw);
      if (clean.isEmpty) continue;
      final key = clean.toLowerCase();
      if (seenInRule.add(key)) {
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
  }
  return counts;
}
