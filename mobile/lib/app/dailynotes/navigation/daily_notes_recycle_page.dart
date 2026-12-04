import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

enum _RecycleFilter { all, diaries, notes }

class DailyNotesRecyclePage extends StatefulWidget {
  final DailyNotesStore store;
  const DailyNotesRecyclePage({super.key, required this.store});

  @override
  State<DailyNotesRecyclePage> createState() => _DailyNotesRecyclePageState();
}

class _DailyNotesRecyclePageState extends State<DailyNotesRecyclePage> {
  var _filter = _RecycleFilter.all;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final store = widget.store;
    Future<void> restore(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        if (!context.mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(text.restoreFailed),
            content: SelectableText(error.toString()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.l10n.common.cancel),
              ),
            ],
          ),
        );
      }
    }

    Widget deleted(String title, String kind, Future<void> Function() action) =>
        ListTile(
          dense: true,
          title: Text(
            title.isEmpty ? text.untitled : title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(kind),
          trailing: TextButton(
            onPressed: () => restore(action),
            child: Text(text.restore),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(text.recycle)),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final showDiaries = _filter != .notes;
          final showNotes = _filter != .diaries;
          final showOther = _filter == .all;
          final notes = showNotes ? store.deletedNotes : const <DailyNote>[];
          final tasks = showOther ? store.deletedTasks : const <DailyTask>[];
          final topics = showOther
              ? store.deletedTopics
              : const <KnowledgeTopic>[];
          final labels = {
            _RecycleFilter.all: text.recycleAll,
            _RecycleFilter.diaries: text.archiveDiary,
            _RecycleFilter.notes: text.archiveNotes,
          };
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in labels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _filter == entry.key,
                      onSelected: (_) => setState(() => _filter = entry.key),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (showDiaries)
                Card.filled(
                  child: ListTile(
                    dense: true,
                    leading: const Icon(LucideIcons.bookText),
                    title: Text(text.diaryRecycle),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => const RecycleRoute().push(context),
                  ),
                ),
              if (showNotes) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    text.recycleScope,
                    style: context.theme.typography.bodySmall.onSurfaceVariant,
                  ),
                ),
                if (notes.isEmpty && tasks.isEmpty && topics.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        showOther ? text.recycleEmpty : text.recycleNotesEmpty,
                      ),
                    ),
                  ),
              ],
              for (final note in notes)
                deleted(
                  note.title,
                  text.archiveNotes,
                  () => store.restoreNote(note.id),
                ),
              for (final task in tasks)
                deleted(
                  task.title,
                  context.l10n.dailynotes.todosTitle,
                  () => store.restoreTask(task.id),
                ),
              for (final topic in topics)
                deleted(
                  topic.title,
                  text.topics,
                  () => store.restoreTopic(topic.id),
                ),
            ],
          );
        },
      ),
    );
  }
}
