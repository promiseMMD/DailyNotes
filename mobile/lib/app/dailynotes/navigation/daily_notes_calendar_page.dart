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
  Widget build(BuildContext context) => CalendarPage(
    daySupplement: (_, day) => CalendarDayTasks(store: store, day: day),
  );
}

/// Tasks are read from the same store as the dedicated to-do tab.
class CalendarDayTasks extends StatelessWidget {
  const CalendarDayTasks({super.key, required this.store, required this.day});

  final DailyNotesStore store;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final selectedDay = taskCalendarDay(day);
        final tasks =
            store.tasks.where((task) {
              final due = task.dueAt;
              return due != null && taskCalendarDay(due) == selectedDay;
            }).toList()..sort((a, b) {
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 12,
                ),
                child: Text(t.dailynotesNavigation.calendarNoTasks),
              ),
            for (final task in tasks)
              ListTile(
                key: ValueKey('calendar-task-${task.id}'),
                leading: Icon(
                  task.completed ? LucideIcons.check : LucideIcons.circle,
                ),
                title: Text(task.title),
                subtitle: task.completed ? Text(t.dailynotes.completed) : null,
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        DailyNotesTodoEditorPage(store: store, task: task),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
