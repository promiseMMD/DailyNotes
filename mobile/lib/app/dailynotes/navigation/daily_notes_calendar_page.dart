import 'package:moodiary_diary/moodiary_diary.dart' show CalendarPage;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../todos/task_groups.dart';
import '../todos/todo_editor_page.dart';

class DailyNotesCalendarPage extends StatelessWidget {
  const DailyNotesCalendarPage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final byDay = <DateTime, List<DailyTask>>{};
      for (final task in store.tasks) {
        if (task.dueAt case final due?) {
          (byDay[taskCalendarDay(due)] ??= []).add(task);
        }
      }
      return CalendarPage(
        scheduledTaskCounts: {
          for (final entry in byDay.entries) entry.key: entry.value.length,
        },
        daySupplement: (_, day) => _CalendarDayTasks(
          store: store,
          day: taskCalendarDay(day),
          tasks: byDay[taskCalendarDay(day)] ?? const [],
        ),
      );
    },
  );
}

/// The same scheduled records as the overview, without the diary section.
/// A task completed on a different day still belongs to its planned date.
class ScheduledTasksPage extends StatelessWidget {
  const ScheduledTasksPage({super.key, required this.store, required this.day});

  final DailyNotesStore store;
  final DateTime day;

  static Iterable<DailyTask> onDay(Iterable<DailyTask> tasks, DateTime day) =>
      tasks.where(
        (task) => task.dueAt != null && taskCalendarDay(task.dueAt!) == day,
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(MaterialLocalizations.of(context).formatFullDate(day)),
    ),
    body: ListenableBuilder(
      listenable: store,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _CalendarDayTasks(
            store: store,
            day: day,
            tasks: onDay(store.tasks, day).toList(),
          ),
        ],
      ),
    ),
  );
}

/// Tasks are read from the same store as the dedicated to-do tab.
class _CalendarDayTasks extends StatelessWidget {
  const _CalendarDayTasks({required this.store, required this.day, required this.tasks});

  final DailyNotesStore store;
  final DateTime day;
  final List<DailyTask> tasks;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final hints = taskListHints(tasks, t.dailynotes.uncategorized);
    final ordered = tasks.toList()
      ..sort((a, b) {
        final byDate = a.dueAt!.compareTo(b.dueAt!);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const Divider(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            t.dailynotes.todosTitle,
            style: context.theme.typography.titleSmall.emphasized.onSurface,
          ),
        ),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Text(t.dailynotesNavigation.calendarNoTasks),
          ),
        for (final task in ordered)
          ListTile(
            key: ValueKey('calendar-task-${task.id}'),
            leading: Icon(
              task.completed ? LucideIcons.check : LucideIcons.circle,
            ),
            title: Text(task.title),
            subtitle: hints.containsKey(task.id) || task.completed
                ? Wrap(
                    spacing: 8,
                    children: [
                      if (hints[task.id] case final list?) Text(list),
                      if (task.completed) Text(t.dailynotes.completed),
                    ],
                  )
                : null,
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () {
              final current = store.tasks.where((t) => t.id == task.id).firstOrNull;
              final due = current?.dueAt;
              if (current == null || due == null || taskCalendarDay(due) != day) {
                return;
              }
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      DailyNotesTodoEditorPage(store: store, task: current),
                ),
              );
            },
          ),
      ],
    );
  }
}
