import '../data/daily_notes_store.dart' show DailyTask;

/// Calendar-day grouping keeps planned dates independent of notification consent.
enum TaskDateGroup { overdue, today, nextSevenDays, later, noDate }

DateTime taskCalendarDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

TaskDateGroup taskDateGroup(DateTime? dueAt, DateTime now) {
  if (dueAt == null) return TaskDateGroup.noDate;
  final today = taskCalendarDay(now);
  final due = taskCalendarDay(dueAt);
  if (due.isBefore(today)) return TaskDateGroup.overdue;
  if (due == today) return TaskDateGroup.today;
  // Calendar arithmetic, rather than a 24-hour duration, also works across DST.
  final weekEnd = DateTime(today.year, today.month, today.day + 7);
  return !due.isAfter(weekEnd)
      ? TaskDateGroup.nextSevenDays
      : TaskDateGroup.later;
}

// Disambiguate across both active and completed rows, so checking one
// task doesn't remove the identifying label from its same-day sibling.
Map<String, String> taskListHints(List<DailyTask> tasks, String uncategorized) {
  (String, DateTime?) key(DailyTask task) =>
      (task.title, task.dueAt == null ? null : taskCalendarDay(task.dueAt!));
  final lists = <(String, DateTime?), Set<String>>{};
  for (final task in tasks) {
    (lists[key(task)] ??= <String>{}).add(task.listName);
  }
  return {
    for (final task in tasks)
      if (lists[key(task)]!.length > 1)
        task.id: task.listName.trim().isEmpty
            ? uncategorized
            : task.listName,
  };
}
