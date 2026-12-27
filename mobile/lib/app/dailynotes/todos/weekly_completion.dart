import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

/// Each completed weekly occurrence has its own immutable snapshot. A later
/// rename or removal of the live row must not change where it was completed.
List<DailyTask> weeklyCompletions(List<DailyTaskCompletion> facts) => [
  for (final fact in facts)
    if (fact.snapshot.isWeekly && fact.snapshot.completed) fact.snapshot,
];

Iterable<DailyTask> completedTasks(
  List<DailyTask> live,
  List<DailyTask> weekly,
) sync* {
  yield* weekly;
  final frozenIds = weekly.map((task) => task.id).toSet();
  for (final task in live) {
    if (task.completed && !task.isWeekly && !frozenIds.contains(task.id)) {
      yield task;
    }
  }
}

/// The same read-only occurrence is accessible from its day and from history.
/// Never send a historical snapshot to the live task editor.
class WeeklyCompletionTile extends StatelessWidget {
  const WeeklyCompletionTile({super.key, required this.task, this.number});

  final DailyTask task;
  final int? number;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: number == null ? const Icon(LucideIcons.check) : Text('#$number'),
    title: Text(task.title),
    subtitle: Wrap(
      spacing: 8,
      children: [
        Text(context.l10n.dailynotes.todoHistoryWeekly),
        Text(_listLabel(context, task)),
        if (task.body.trim().isNotEmpty) Text(task.body),
      ],
    ),
    trailing: const Icon(LucideIcons.chevronRight),
    onTap: () => showDialog<void>(
      context: context,
      builder: (_) => CompletionSnapshotDialog(snapshot: task),
    ),
  );
}

String _listLabel(BuildContext context, DailyTask task) =>
    task.listName.trim().isEmpty
    ? context.l10n.dailynotes.uncategorized
    : task.listName;

/// Read the type and content from the verified completion, never the live task.
class CompletionSnapshotDialog extends StatelessWidget {
  const CompletionSnapshotDialog({super.key, required this.snapshot});

  final DailyTask snapshot;

  @override
  Widget build(BuildContext context) {
    final task = snapshot;
    final t = context.l10n.dailynotes;
    final dates = MaterialLocalizations.of(context);
    final completed = task.completedAt?.toLocal();
    return AlertDialog(
      scrollable: true,
      title: Text(task.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Text(switch (task.recurrence) {
            TaskRecurrence.fixedCalendar when task.isWeekly => t.todoHistoryWeekly,
            TaskRecurrence.fixedCalendar => t.todoHistoryFixedCalendar,
            TaskRecurrence.afterCompletion => t.todoHistoryInterval,
            null => t.todoHistoryOrdinary,
          }),
          Text(_listLabel(context, task)),
          if (task.dueAt case final due?)
            Text('${t.dueDate} · ${dates.formatFullDate(due)}'),
          if (completed == null)
            Text(t.todoHistoryUnknownDate)
          else
            Text(
              '${t.completed} · ${dates.formatFullDate(completed)} ${TimeOfDay.fromDateTime(completed).format(context)}',
            ),
          if (task.body.trim().isNotEmpty) Text(task.body),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.common.close),
        ),
      ],
    );
  }
}
