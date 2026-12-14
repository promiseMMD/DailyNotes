// Use UTC only for calendar arithmetic, without converting the input instant.
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// Count scheduled dates from the earliest outstanding date up to, but
/// excluding, the observation day.
int missedWeeklyDates(DateTime firstDue, DateTime observed) {
  final days = _day(observed).difference(_day(firstDue)).inDays;
  return days <= 0 ? 0 : (days + 6) ~/ 7;
}

/// Only for overdue catch-up. Returns a calendar date in the anchor's
/// representation, strictly after the actual completion day.
DateTime nextWeeklyAfterCatchUp(DateTime firstDue, DateTime completed) {
  final day = _day(completed);
  if (!day.isAfter(_day(firstDue))) {
    throw ArgumentError.value(completed, 'completed', 'Expected overdue catch-up');
  }
  final gap = (firstDue.weekday - day.weekday) % 7;
  final next = day.day + (gap == 0 ? 7 : gap);
  return firstDue.isUtc
      ? DateTime.utc(day.year, day.month, next)
      : DateTime(day.year, day.month, next);
}
