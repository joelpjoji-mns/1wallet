import 'dart:math' as math;

import '../../data/ledger_models.dart';
import '../../ledger/ledger_selectors.dart';
import '../../utils/date_range_utils.dart';
import '../calendar/calendar_forecast.dart';

class ForecastDataPoint {
  final DateTime date;
  final int netBalanceMinor;

  ForecastDataPoint(this.date, this.netBalanceMinor);
}

class PayoffEvent {
  final Account loan;
  final DateTime payoffDate;

  PayoffEvent(this.loan, this.payoffDate);
}

class ForecastImpact {
  final int interestSavedMinor;
  final int monthsSaved;

  ForecastImpact({required this.interestSavedMinor, required this.monthsSaved});
}

class LoanForecastSimulationResult {
  final List<ForecastDataPoint> balanceCurve;
  final List<PayoffEvent> payoffEvents;
  final int initialBalanceMinor;
  final ForecastImpact impact;

  LoanForecastSimulationResult({
    required this.balanceCurve,
    required this.payoffEvents,
    required this.initialBalanceMinor,
    required this.impact,
  });
}

class ActiveLoan {
  final Account account;
  final int principalMinor;
  final int monthlyEmiMinor;
  final double annualRatePercent;

  ActiveLoan({
    required this.account,
    required this.principalMinor,
    required this.monthlyEmiMinor,
    required this.annualRatePercent,
  });
}

class _SimulatedLoan {
  final Account account;
  double balance;
  final double dailyEmi;
  final double dailyRate;

  double totalInterestPaid = 0;
  DateTime? readyToPayoffDate;
  DateTime? payoffDate;

  _SimulatedLoan(ActiveLoan active)
    : account = active.account,
      balance = active.principalMinor.toDouble(),
      // Spread the monthly EMI evenly across the year (12 payments over 365
      // days) so a full year of daily payments equals exactly 12 EMIs
      // instead of the ~12.17 that monthlyEmi/30 produced.
      dailyEmi = active.monthlyEmiMinor.toDouble() * 12.0 / 365.0,
      dailyRate = active.annualRatePercent <= 0
          ? 0
          : (active.annualRatePercent / 100.0 / 365.0);
}

LoanForecastSimulationResult simulateForecastPayoffGraph({
  required LedgerState state,
  required List<ActiveLoan> activeLoans,
  required int emergencySavingMinor,
  required double extraPaymentAllocationPercent,
  required List<String> loanPriorityIds,
  int payoffDelayDays = 0,
}) {
  int initialNetLiquidBalance = 0;

  final validActiveLoans = activeLoans
      .where((l) => l.principalMinor > 0)
      .toList();
  final activeLoanAccountIds = validActiveLoans
      .map((l) => l.account.id)
      .toSet();

  for (final account in state.accounts) {
    if (account.countsInReports) {
      if (!activeLoanAccountIds.contains(account.id)) {
        final balance = tryConvertMoney(
          state,
          accountBalance(state, account),
          state.preferences.baseCurrency,
        );
        if (balance != null) {
          initialNetLiquidBalance += balance.amountMinor;
        }
      }
    }
  }

  final today = DateTime.now();
  final startDate = DateTime(today.year, today.month, today.day);
  final pastStart = startDate.subtract(const Duration(days: 365));
  final futureEnd = startDate.add(const Duration(days: 1825)); // 5 years

  final pastDeltas = <int, int>{};
  final futureDeltas = <int, int>{};

  void addDelta(TransactionRecord tx, Map<int, int> deltas, bool isFuture) {
    if (tx.isExcludedFromReports) return;

    int lDelta = 0;

    final sourceAccount = accountById(state, tx.accountId);
    final isSourceTracked =
        sourceAccount != null && sourceAccount.countsInReports;
    final isSourceIncluded =
        isSourceTracked && !activeLoanAccountIds.contains(sourceAccount.id);

    if (isSourceTracked) {
      final sourceMoney = Money(
        amountMinor: sourceDelta(tx),
        currency: tx.amount.currency,
      );
      final converted = tryConvertMoney(
        state,
        sourceMoney,
        state.preferences.baseCurrency,
      );
      if (isSourceIncluded && converted != null) {
        lDelta += converted.amountMinor;
      }
    }

    if (tx.counterAccountId != null) {
      final counterAccount = accountById(state, tx.counterAccountId);
      final isCounterTracked =
          counterAccount != null && counterAccount.countsInReports;
      final isCounterIncluded =
          isCounterTracked && !activeLoanAccountIds.contains(counterAccount.id);

      if (isCounterTracked) {
        final counterMoney = Money(
          amountMinor: counterDelta(tx),
          currency: tx.counterAmount?.currency ?? tx.amount.currency,
        );
        final converted = tryConvertMoney(
          state,
          counterMoney,
          state.preferences.baseCurrency,
        );
        if (isCounterIncluded && converted != null) {
          lDelta += converted.amountMinor;
        }
      }
    }

    if (lDelta != 0) {
      final txDay = DateTime.utc(
        tx.occurredAt.year,
        tx.occurredAt.month,
        tx.occurredAt.day,
      );
      final baseDay = DateTime.utc(
        startDate.year,
        startDate.month,
        startDate.day,
      );
      int daysSinceStart = txDay.difference(baseDay).inDays;
      if (isFuture) {
        // Anything scheduled for today OR tomorrow applies starting at the end of tomorrow (day 1)
        daysSinceStart = math.max(1, daysSinceStart);
      }
      deltas[daysSinceStart] = (deltas[daysSinceStart] ?? 0) + lDelta;
    }
  }

  final endOfToday = DateTime(
    startDate.year,
    startDate.month,
    startDate.day + 1,
  );
  // Process Past Transactions (including posted entries occurring later today
  // so initialNetLiquidBalance stays aligned with futureDeltas).
  for (final tx in state.transactions) {
    if (tx.status == 'scheduled' ||
        tx.status == 'paused' ||
        tx.status == 'finished' ||
        tx.status == 'void' ||
        tx.status == 'forecast') {
      continue;
    }
    if (tx.occurredAt.isBefore(pastStart) ||
        !tx.occurredAt.isBefore(endOfToday)) {
      continue;
    }
    addDelta(tx, pastDeltas, false);
  }

  // Process Future Forecasts (Base Income/Expenses from recurring templates)
  final forecasts = forecastRecurringTransactions(state, startDate, futureEnd);
  for (final tx in forecasts) {
    // Exclude any future transaction that goes directly to our actively simulated loans,
    // so we don't double count the simulator's own EMI payments!
    if (tx.counterAccountId != null &&
        activeLoanAccountIds.contains(tx.counterAccountId)) {
      continue;
    }
    if (activeLoanAccountIds.contains(tx.accountId)) continue;

    addDelta(tx, futureDeltas, true);
  }

  // Process Future One-Off Transactions (unexecuted scheduled/pending only;
  // posted/cleared entries are already reflected in initialNetLiquidBalance).
  for (final tx in state.transactions) {
    if (tx.status != 'scheduled' && tx.status != 'pending') {
      continue;
    }
    // Recurring templates are already handled by forecastRecurringTransactions above
    if (tx.status == 'scheduled' &&
        (tx.source == 'recurring' ||
            (tx.recurrenceFrequency != null &&
                tx.recurrenceFrequency != 'once'))) {
      continue;
    }

    // Include exactly at startDate in case there are unexecuted transactions scheduled for today
    if (tx.occurredAt.isAfter(startDate) ||
        tx.occurredAt.isAtSameMomentAs(startDate)) {
      if (tx.occurredAt.isBefore(futureEnd) ||
          tx.occurredAt.isAtSameMomentAs(futureEnd)) {
        if (tx.counterAccountId != null &&
            activeLoanAccountIds.contains(tx.counterAccountId)) {
          continue;
        }
        if (activeLoanAccountIds.contains(tx.accountId)) continue;

        addDelta(tx, futureDeltas, true);
      }
    }
  }

  final balanceCurve = <ForecastDataPoint>[];
  final payoffEvents = <PayoffEvent>[];

  // 1. Simulate backwards for past 365 days
  int currentPastLiquid = initialNetLiquidBalance;
  final pastCurve = <ForecastDataPoint>[];
  for (int i = 0; i >= -365; i--) {
    final date = startDate.add(Duration(days: i));
    pastCurve.add(ForecastDataPoint(date, currentPastLiquid));
    final delta = pastDeltas[i] ?? 0;
    currentPastLiquid -= delta;
  }
  balanceCurve.addAll(pastCurve.reversed);

  // Initialize simulation states
  final baseLoans = validActiveLoans.map((l) => _SimulatedLoan(l)).toList();
  final acceleratedLoans = validActiveLoans
      .map((l) => _SimulatedLoan(l))
      .toList();

  // Sort by priority (highest priority first)
  acceleratedLoans.sort((a, b) {
    final aIndex = loanPriorityIds.indexOf(a.account.id);
    final bIndex = loanPriorityIds.indexOf(b.account.id);
    if (aIndex != -1 && bIndex != -1) return aIndex.compareTo(bIndex);
    if (aIndex != -1) return -1;
    if (bIndex != -1) return 1;
    return b.dailyRate.compareTo(a.dailyRate); // Fallback to interest rate
  });

  // 3. Simulate forwards for 5 years
  final rawFutureBalances = List<int>.filled(1826, 0);
  int tempBal = initialNetLiquidBalance;
  for (int i = 1; i <= 1825; i++) {
    tempBal += futureDeltas[i] ?? 0;
    rawFutureBalances[i] = tempBal;
  }

  final minFutureBalance = List<int>.filled(1826, 0);
  minFutureBalance[1825] = rawFutureBalances[1825];
  for (int i = 1824; i >= 1; i--) {
    minFutureBalance[i] = math.min(
      rawFutureBalances[i],
      minFutureBalance[i + 1],
    );
  }

  int baseMaxMonths = 0;
  int acceleratedMaxMonths = 0;

  double currentFutureLiquid = initialNetLiquidBalance.toDouble();
  double baseFutureLiquid = initialNetLiquidBalance.toDouble();

  for (int i = 1; i <= 1825; i++) {
    final date = startDate.add(Duration(days: i));

    currentFutureLiquid += futureDeltas[i] ?? 0;
    baseFutureLiquid += futureDeltas[i] ?? 0;

    // --- BASE SCENARIO (No Extra Payments, just standard EMI) ---
    for (final loan in baseLoans) {
      if (loan.balance > 0) {
        final interest = loan.balance * loan.dailyRate;
        loan.balance += interest;
        loan.totalInterestPaid += interest;

        final rawFutureMin = minFutureBalance[i];
        final dropFromTodayToFutureMin = rawFutureBalances[i] - rawFutureMin;
        final safeBaseLiquid = baseFutureLiquid - dropFromTodayToFutureMin;
        double cashAvailableForEmi = safeBaseLiquid - emergencySavingMinor;
        if (cashAvailableForEmi < 0) cashAvailableForEmi = 0;

        final desiredPayment = math.min(loan.balance, loan.dailyEmi);
        final payment = math.min(desiredPayment, cashAvailableForEmi);

        loan.balance -= payment;
        baseFutureLiquid -= payment;

        if (loan.balance <= 0 && loan.payoffDate == null) {
          loan.payoffDate = date;
          baseMaxMonths = math.max(baseMaxMonths, (i / 30).ceil());
        }
      }
    }

    // --- ACCELERATED SCENARIO (With Extra Payments) ---
    for (final loan in acceleratedLoans) {
      if (loan.balance > 0) {
        final interest = loan.balance * loan.dailyRate;
        loan.balance += interest;
        loan.totalInterestPaid += interest;

        final rawFutureMin = minFutureBalance[i];
        final dropFromTodayToFutureMin = rawFutureBalances[i] - rawFutureMin;
        final safeCurrentLiquid =
            currentFutureLiquid - dropFromTodayToFutureMin;
        double cashAvailableForEmi = safeCurrentLiquid - emergencySavingMinor;
        if (cashAvailableForEmi < 0) cashAvailableForEmi = 0;

        final desiredPayment = math.min(loan.balance, loan.dailyEmi);
        final payment = math.min(desiredPayment, cashAvailableForEmi);

        loan.balance -= payment;
        currentFutureLiquid -= payment;
      }
    }

    final rawFutureMin = minFutureBalance[i];
    final dropFromTodayToFutureMin = rawFutureBalances[i] - rawFutureMin;
    final safeCurrentLiquid = currentFutureLiquid - dropFromTodayToFutureMin;
    final cashAboveEmergency = safeCurrentLiquid - emergencySavingMinor;

    // Save the liquid cash BEFORE any lump-sum payoffs, so the line graph shows the peak!
    final prePayoffLiquid = currentFutureLiquid;

    if (cashAboveEmergency > 0 && extraPaymentAllocationPercent > 0) {
      double extraCashAvailable =
          cashAboveEmergency * extraPaymentAllocationPercent;

      for (final loan in acceleratedLoans) {
        if (loan.balance <= 0) continue;

        // Sinking Fund approach: We only pay off the loan when we have enough
        // allocated extra cash to cover the ENTIRE remaining balance.
        if (loan.balance <= extraCashAvailable) {
          loan.readyToPayoffDate ??= date;
          final daysSinceReady = calendarDaysBetween(
            loan.readyToPayoffDate!,
            date,
          );

          if (daysSinceReady >= payoffDelayDays) {
            final payment = loan.balance;
            loan.balance -= payment;
            extraCashAvailable -= payment;
            currentFutureLiquid -= payment;
          } else {
            // We are waiting for the delay buffer to pass.
            // We do NOT apply the extra cash to the next loan, because this cash
            // is "reserved" for this loan's upcoming payoff.
            extraCashAvailable -= loan.balance;
          }
        } else {
          // We don't have enough to pay off this loan fully.
          // We do NOT make partial payments. We let the cash accumulate in the checking account.
          loan.readyToPayoffDate = null;
          // The cash is "reserved" for this loan (since it's highest priority),
          // so it shouldn't spill over to lower priority loans.
          break;
        }
      }
    }

    for (final loan in acceleratedLoans) {
      if (loan.balance <= 0 && loan.payoffDate == null) {
        loan.payoffDate = date;
        payoffEvents.add(PayoffEvent(loan.account, date));
        acceleratedMaxMonths = math.max(acceleratedMaxMonths, (i / 30).ceil());
      }
    }

    balanceCurve.add(ForecastDataPoint(date, prePayoffLiquid.round()));
  }

  if (validActiveLoans.isNotEmpty) {
    for (final loan in baseLoans) {
      if (loan.payoffDate == null) {
        final expectedMonths = math.max(
          61,
          loan.account.loanDetails?.repaymentCount ?? 61,
        );
        baseMaxMonths = math.max(baseMaxMonths, expectedMonths);
      }
    }
    for (final loan in acceleratedLoans) {
      if (loan.payoffDate == null) {
        final expectedMonths = math.max(
          61,
          loan.account.loanDetails?.repaymentCount ?? 61,
        );
        acceleratedMaxMonths = math.max(acceleratedMaxMonths, expectedMonths);
      }
    }
  }

  final baseTotalInterest = baseLoans
      .fold<double>(0, (sum, loan) => sum + loan.totalInterestPaid)
      .round();
  final acceleratedTotalInterest = acceleratedLoans
      .fold<double>(0, (sum, loan) => sum + loan.totalInterestPaid)
      .round();

  int interestSaved = baseTotalInterest - acceleratedTotalInterest;
  if (interestSaved < 0) interestSaved = 0;

  int monthsSaved = baseMaxMonths - acceleratedMaxMonths;
  if (monthsSaved < 0) monthsSaved = 0;

  return LoanForecastSimulationResult(
    balanceCurve: balanceCurve,
    payoffEvents: payoffEvents,
    initialBalanceMinor: initialNetLiquidBalance,
    impact: ForecastImpact(
      interestSavedMinor: interestSaved,
      monthsSaved: monthsSaved,
    ),
  );
}
