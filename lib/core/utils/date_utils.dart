/// Date helpers used across the app.
///
/// All functions are pure and take an explicit [DateTime] so they are trivial
/// to unit test. Formatting for display belongs to
/// `lib/core/utils/formatters.dart`, not here.
library;

/// Returns the start of day for a given date.
DateTime startOfDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);

/// Returns the end of day for a given date (23:59:59.999).
DateTime endOfDay(DateTime date) =>
    DateTime(date.year, date.month, date.day, 23, 59, 59, 999);

/// Returns the start of month for a given date.
DateTime startOfMonth(DateTime date) => DateTime(date.year, date.month, 1);

/// Returns the last day of the month for a given date.
DateTime endOfMonth(DateTime date) => DateTime(date.year, date.month + 1, 0);

/// Whole days between two dates, ignoring the time component.
int daysBetween(DateTime from, DateTime to) =>
    startOfDay(to).difference(startOfDay(from)).inDays;

/// Whether both dates fall in the same calendar month.
bool isSameMonth(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month;

/// Whether both dates fall in the same calendar year.
bool isSameYear(DateTime a, DateTime b) => a.year == b.year;

/// Whether both dates are the same calendar day.
bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Adds [months] to [date], clamping the day to the last valid day of the
/// resulting month (e.g. Jan 31 + 1 month -> Feb 28/29).
DateTime addMonths(DateTime date, int months) {
  final target = DateTime(date.year, date.month + months, 1);
  final lastDay = endOfMonth(target).day;
  final day = date.day > lastDay ? lastDay : date.day;
  return DateTime(target.year, target.month, day);
}

/// Whether [date] is strictly before today.
bool isPast(DateTime date) => startOfDay(date).isBefore(startOfDay(DateTime.now()));

/// Whether [date] is today or later.
bool isTodayOrFuture(DateTime date) => !isPast(date);
