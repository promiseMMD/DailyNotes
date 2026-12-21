import 'package:moodiary_diary/moodiary_diary.dart' show CategoryDrawer;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../notes/notes_page.dart';
import '../todos/todo_editor_page.dart';

class DailyNotesCategoryPage extends StatelessWidget {
  const DailyNotesCategoryPage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotesNavigation;
    void open(Widget page) =>
        Navigator.of(context)
            .push<void>(MaterialPageRoute(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: Text(t.categories)),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          ListTile(
            title: Text(t.manageDiaryCategories),
            leading: const Icon(LucideIcons.bookOpen),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => const CategoryManagerRoute().push(context),
          ),
          ListTile(
            title: Text(t.categoryFilter),
            leading: const Icon(LucideIcons.listFilter),
            onTap: () => CategoryDrawer.showFilter(context),
          ),
          const Divider(),
          ListTile(
            title: Text(t.manageTaskLists),
            subtitle: Text(t.manageTaskListsScope),
            leading: const Icon(LucideIcons.listTodo),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => open(DailyNotesTaskListsPage(store: store)),
          ),
          const Divider(),
          ListTile(
            title: Text(t.manageNoteFolders),
            leading: const Icon(LucideIcons.folderTree),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => open(DailyNotesFolderManagementPage(store: store)),
          ),
          const Divider(),
          ListTile(
            title: Text(t.topics),
            leading: const Icon(LucideIcons.network),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => open(DailyNotesNotesPage.manageTopics(store: store)),
          ),
        ],
      ),
    );
  }
}

class DailyNotesTaskListsPage extends StatelessWidget {
  const DailyNotesTaskListsPage({
    super.key,
    required this.store,
    this.listName,
  });
  final DailyNotesStore store;
  final String? listName;

  static Map<String, List<DailyTask>> groupTasks(Iterable<DailyTask> tasks) {
    final groups = <String, List<DailyTask>>{};
    for (final task in tasks) {
      if (task.listName.trim().isEmpty) continue;
      (groups[task.listName] ??= []).add(task);
    }
    return groups;
  }

  void _openTask(BuildContext context, DailyTask shown) {
    // A store change can commit before the previous list row is repainted.
    final current = store.tasks
        .where((task) => task.id == shown.id)
        .firstOrNull;
    if (current == null || current.listName != shown.listName) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DailyNotesTodoEditorPage(store: store, task: current),
      ),
    );
  }

  Widget _taskTile(BuildContext context, DailyTask task) => ListTile(
    key: ValueKey(task.id),
    leading: Icon(task.completed ? LucideIcons.check : LucideIcons.circle),
    title: Text(task.title),
    subtitle: Text(
      task.dueAt == null
          ? context.l10n.dailynotes.noDate
          : MaterialLocalizations.of(context).formatShortDate(task.dueAt!),
    ),
    trailing: const Icon(LucideIcons.chevronRight),
    onTap: () => _openTask(context, task),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final title = listName ?? t.dailynotesNavigation.manageTaskLists;
    final titleSize = MediaQuery.textScalerOf(context).scale(16);
    final compact = listName != null &&
        MediaQuery.sizeOf(context).width < 88 + titleSize * 16;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: compact ? titleSize * 3 + 8 : null,
        title: Tooltip(
          message: title,
          excludeFromSemantics: true,
          child: Text(
            title,
            style: compact ? Theme.of(context).textTheme.titleMedium : null,
            maxLines: compact ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final groups = groupTasks(store.tasks);
          if (listName != null) {
            final tasks = groups[listName];
            if (tasks == null) {
              return Center(child: Text(t.dailynotes.noTodos));
            }
            return ListView.builder(
              itemCount: tasks.length,
              itemBuilder: (context, index) => _taskTile(context, tasks[index]),
            );
          }
          if (groups.isEmpty) {
            return Center(
              child: Text(t.dailynotesNavigation.manageNoTaskLists),
            );
          }
          return ListView(
            children: [
              for (final group in groups.entries)
                ExpansionTile(
                  key: PageStorageKey(group.key),
                  title: Text(group.key),
                  subtitle: Text(
                    '${t.dailynotes.todosTitle} · ${group.value.length}',
                  ),
                  children: [
                    for (final task in group.value) _taskTile(context, task),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
