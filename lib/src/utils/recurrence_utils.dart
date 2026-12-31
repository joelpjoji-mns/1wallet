import '../data/ledger_models.dart';

DateTime _buildDate(
  bool isUtc,
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int second = 0,
]) => isUtc
    ? DateTime.utc(year, month, day, hour, minute, second)
    : DateTime(year, month, day, hour, minute, second);

DateTime _addMonths(DateTime date, int months, {int? anchorDay}) {
  var year = date.year;
  var month = date.month + months;
  while (month > 12) {
    year++;
    month -= 12;
  }
  while (month < 1) {
    year--;
    month += 12;
  }
  var day = anchorDay ?? date.day;
  final daysInNextMonth = DateTime(year, month + 1, 0).day;
  if (day > daysInNextMonth) {
    day = daysInNextMonth;
  }
  return _buildDate(
    date.isUtc,
    year,
    month,
    day,
    date.hour,
    date.minute,
    date.second,
  );
}

DateTime advanceRecurrenceCursor({
  required DateTime current,
  required String frequency,
  int interval = 1,
  List<int>? daysOfWeek,
  List<int>? daysOfMonth,
  int? anchorDay,
}) {
  final freq = frequency.toLowerCase();
  if (interval < 1) interval = 1;
  if (freq == 'once') return current;

  if (freq == 'daily') {
    return _buildDate(
      current.isUtc,
      current.year,
      current.month,
      current.day + interval,
      current.hour,
      current.minute,
      current.second,
    );
  }

  if (freq == 'weekly') {
    final validDaysOfWeek = daysOfWeek
        ?.where((day) => day >= 1 && day <= 7)
        .toSet()
        .toList();
    if (validDaysOfWeek != null && validDaysOfWeek.isNotEmpty) {
      final sortedDays = validDaysOfWeek..sort();
      final currentWeekday = current.weekday;

      // Look for the next day in the SAME week
      for (final day in sortedDays) {
        if (day > currentWeekday) {
          final diff = day - currentWeekday;
          return _buildDate(
            current.isUtc,
            current.year,
            current.month,
            current.day + diff,
            current.hour,
            current.minute,
            current.second,
          );
        }
      }

      // If none found in this week, jump to the first day in the NEXT interval week
      final daysToNextWeekMonday = 8 - currentWeekday; // jump to next Monday
      final jumpToIntervalWeek = daysToNextWeekMonday + ((interval - 1) * 7);

      // The first selected day in that target week
      final targetDay = sortedDays.first;
      final diff = jumpToIntervalWeek + (targetDay - 1);
      return _buildDate(
        current.isUtc,
        current.year,
        current.month,
        current.day + diff,
        current.hour,
        current.minute,
        current.second,
      );
    } else {
      return _buildDate(
        current.isUtc,
        current.year,
        current.month,
        current.day + (7 * interval),
        current.hour,
        current.minute,
        current.second,
      );
    }
  }

  if (freq == 'monthly') {
    if (daysOfMonth != null && daysOfMonth.isNotEmpty) {
      // Sort sentinel "last day of month" values (-1 or >= 32) AFTER 1..31 so
      // next-month selection picks the earliest positive day (e.g. 1) first.
      int sortRank(int day) => (day == -1 || day >= 32) ? 32 : day;
      final validDays = daysOfMonth
          .where((day) => day == -1 || day >= 1)
          .toSet()
          .toList();
      if (validDays.isEmpty) {
        return _addMonths(current, interval, anchorDay: anchorDay);
      }
      final sortedDays = validDays
        ..sort((a, b) => sortRank(a).compareTo(sortRank(b)));
      final currentDay = current.day;

      // Look for the next day in the SAME month
      for (final day in sortedDays) {
        // ensure the day exists in the current month (e.g. Feb 30 -> Feb 28, day 32/last day -> maxDay)
        final maxDay = DateTime(current.year, current.month + 1, 0).day;
        final safeDay = (day >= 32 || day == -1)
            ? maxDay
            : (day > maxDay ? maxDay : day);
        if (safeDay > currentDay) {
          return _buildDate(
            current.isUtc,
            current.year,
            current.month,
            safeDay,
            current.hour,
            current.minute,
            current.second,
          );
        }
      }

      // If none found, jump to the next interval month
      final nextMonthDate = _addMonths(current, interval);
      final targetDay = sortedDays.first;
      final maxDayNextMonth = DateTime(
        nextMonthDate.year,
        nextMonthDate.month + 1,
        0,
      ).day;
      final safeDay = (targetDay >= 32 || targetDay == -1)
          ? maxDayNextMonth
          : (targetDay > maxDayNextMonth ? maxDayNextMonth : targetDay);

      return _buildDate(
        current.isUtc,
        nextMonthDate.year,
        nextMonthDate.month,
        safeDay,
        current.hour,
        current.minute,
        current.second,
      );
    } else {
      return _addMonths(current, interval, anchorDay: anchorDay);
    }
  }

  if (freq == 'yearly') {
    return _addMonths(current, 12 * interval, anchorDay: anchorDay);
  }

  return _addMonths(current, interval, anchorDay: anchorDay);
}

DateTime advanceTransactionRecurrence(
  DateTime current,
  TransactionRecord record,
) {
  return advanceRecurrenceCursor(
    current: current,
    frequency: record.recurrenceFrequency ?? 'monthly',
    interval: record.recurrenceInterval,
    daysOfWeek: record.recurrenceDaysOfWeek,
    daysOfMonth: record.recurrenceDaysOfMonth,
    anchorDay: _recurrenceAnchorDay(record),
  );
}

/// Days of month to persist when a monthly/yearly plan's cursor moves, so a
/// month-end or Feb-29 plan returns to its anchor after a short month clamps
/// the cursor (e.g. 31 → Feb 28 → Mar 31, not Mar 28).
List<int>? anchoredRecurrenceDaysOfMonth(TransactionRecord record) {
  final days = record.recurrenceDaysOfMonth;
  if (days != null && days.isNotEmpty) return days;
  final frequency = (record.recurrenceFrequency ?? 'monthly').toLowerCase();
  if ((frequency == 'monthly' || frequency == 'yearly') &&
      record.occurredAt.day >= 29) {
    return <int>[record.occurredAt.day];
  }
  return days;
}

int _recurrenceAnchorDay(TransactionRecord record) {
  final days = record.recurrenceDaysOfMonth;
  if (days != null && days.isNotEmpty) {
    final day = days.first;
    if (day == -1 || day >= 32) return 31;
    if (day >= 1) return day;
  }
  return record.occurredAt.day;
}
