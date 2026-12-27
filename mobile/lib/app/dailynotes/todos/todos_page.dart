import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../navigation/daily_notes_calendar_page.dart' show ScheduledTasksPage;
import '../navigation/daily_notes_category_page.dart' show DailyNotesTaskListsPage;
import 'fixed_weekly.dart';
import 'task_groups.dart';
import 'todo_completion_history_page.dart';
import 'todo_editor_page.dart';
import 'weekly_completion.dart';

/// Both views read the same records. Creating a task never creates a second
/// record for its date or list grouping.
class DailyNotesTodosPage extends StatefulWidget {
  final DailyNotesStore store;

  const DailyNotesTodosPage({super.key, required this.store});

  @override
  State<DailyNotesTodosPage> createState() => DailyNotesTodosPageState();
}

class DailyNotesTodosPageState extends State<DailyNotesTodosPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs;
  // Only an explicit calendar choice pins a date. Otherwise follow today.
  DateTime? _pickedDay;
  bool _calendarVisible = false;
  final Set<String> _mutating = {};
  final _groupScroll = ScrollController(keepScrollOffset: false);
  final _resumeTick = ValueNotifier(0);
  (DailyNotesStore, int)? _completionSource;
  late Future<List<DailyTaskCompletion>> _facts;

  Future<List<DailyTaskCompletion>> _readFacts() {
    final source = (widget.store, widget.store.completionGeneration);
    if (_completionSource != source) {
      _completionSource = source;
      _facts = widget.store.taskCompletions();
    }
    return _facts;
  }

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The pushed upcoming route and the tabs both need a fresh local date
    // even when no task changed while the app was in the background.
    if (state == AppLifecycleState.resumed) _resumeTick.value++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumeTick.dispose();
    _tabs.dispose();
    _groupScroll.dispose();
    super.dispose();
  }

  Future<void> createTodo() => _openEditor(
    initialDueDate: (_tabs.index == 0 ? _pickedDay : null) ??
        taskCalendarDay(widget.store.taskNow),
  );

  Future<void> _openEditor({DailyTask? task, DateTime? initialDueDate}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DailyNotesTodoEditorPage(
          store: widget.store,
          task: task,
          initialDueDate: initialDueDate,
        ),
      ),
    );
  }

  Future<void> _setCompleted(DailyTask task, bool completed) async {
    if (!_mutating.add(task.id)) return;
    setState(() {});
    try {
      if (task.isWeekly) {
        if (!completed || task.completed) return;
        await widget.store.completeFixedWeekly(
          task.id, seriesId: task.weeklySeriesId!,
          expectedRevision: task.storageRevision!,
          operationId: 'weekly:${task.id}:${task.storageRevision}',
        );
      } else {
        await widget.store.setTaskCompleted(task.id, completed);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.saveFailed)),
        );
      }
    } finally {
      _mutating.remove(task.id);
      if (mounted) setState(() {});
    }
  }

  List<DailyTask> _sorted(Iterable<DailyTask> tasks) {
    final result = tasks.toList();
    result.sort((a, b) {
      final dueA = a.dueAt;
      final dueB = b.dueAt;
      if (dueA != null && dueB == null) return -1;
      if (dueA == null && dueB != null) return 1;
      final byDue = dueA == null ? 0 : dueA.compareTo(dueB!);
      return byDue != 0 ? byDue : a.createdAt.compareTo(b.createdAt);
    });
    return result;
  }

  Map<String, String> _listHints(List<DailyTask> tasks) =>
      taskListHints(tasks, context.l10n.dailynotes.uncategorized);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.dailynotes.todosTitle),
        actions: [
          IconButton(
            tooltip: context.l10n.dailynotesNavigation.manageTaskLists,
            icon: const Icon(LucideIcons.listTodo),
            onPressed: () => _openLists(),
          ),
          IconButton(
            tooltip: context.l10n.dailynotes.todoHistory,
            icon: const Icon(LucideIcons.history),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    TodoCompletionHistoryPage(store: widget.store),
              ),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: context.l10n.dailynotes.todayTodos),
            Tab(text: context.l10n.dailynotes.groupedTodos),
          ],
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([widget.store, _resumeTick]),
        builder: (context, _) {
          final tasks = widget.store.tasks;
          final today = taskCalendarDay(widget.store.taskNow);
          final overdue = tasks.where(
            (task) =>
                !task.completed &&
                taskDateGroup(task.dueAt, today) == TaskDateGroup.overdue,
          );
          return FutureBuilder<List<DailyTaskCompletion>>(
            key: ObjectKey(widget.store),
            future: _readFacts(),
            builder: (context, facts) => TabBarView(
              controller: _tabs,
              children: [
                _todayView(
                  tasks,
                  today,
                  overdue.length,
                  facts,
                  onOverdue: () {
                    if (_groupScroll.hasClients) _groupScroll.jumpTo(0);
                    _tabs.animateTo(1);
                  },
                ),
                _groupedView(tasks, today),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _todayView(
    List<DailyTask> tasks,
    DateTime today,
    int overdueCount,
    AsyncSnapshot<List<DailyTaskCompletion>> facts, {
    required VoidCallback onOverdue,
  }) {
    final selectedDay = _pickedDay ?? today;
    final active = tasks.where((task) => !task.completed);
    final planned = ScheduledTasksPage.onDay(tasks, selectedDay).toList();
    final onDay = _sorted(planned.where((task) => !task.completed));
    final showPlan = _calendarVisible && planned.isNotEmpty;
    final upcomingCount = selectedDay == today
        ? _upcoming(tasks, today).length
        : 0;
    final undated = selectedDay == today
        ? _sorted(active.where((task) => task.dueAt == null))
        : <DailyTask>[];
    // Keep the weekly fold mounted during refresh, but never bind a live
    // row to a previous non-weekly snapshot while its facts are reloading.
    final records = facts.connectionState == ConnectionState.done
        ? facts.data ?? const <DailyTaskCompletion>[]
        : const <DailyTaskCompletion>[];
    final completed = _sorted(
      completedTasks(tasks, weeklyCompletions(facts.data ?? const [])).where(
        (task) =>
            task.completedAt != null &&
            taskCalendarDay(task.completedAt!.toLocal()) == selectedDay,
      ),
    );
    final hints = _listHints([...onDay, ...undated, ...completed]);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        110 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                MaterialLocalizations.of(context).formatFullDate(selectedDay),
                style: context.theme.typography.titleSmall.emphasized.onSurface,
              ),
            ),
            IconButton(
              tooltip: context.l10n.dailynotes.chooseDate,
              icon: Icon(
                _calendarVisible
                    ? LucideIcons.chevronUp
                    : LucideIcons.calendarDays,
              ),
              onPressed: () =>
                  setState(() => _calendarVisible = !_calendarVisible),
            ),
            if (selectedDay != today)
              TextButton(
                onPressed: () => setState(() => _pickedDay = null),
                child: Text(context.l10n.dailynotes.today),
              ),
          ],
        ),
        if (selectedDay == today && overdueCount > 0)
          ListTile(
            key: const ValueKey('todo-overdue-shortcut'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(LucideIcons.clock),
            title: Text('${context.l10n.dailynotes.overdue} · $overdueCount'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: onOverdue,
          ),
        if (upcomingCount > 0)
          ListTile(
            key: const ValueKey('todo-upcoming-shortcut'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(LucideIcons.calendarDays),
            title: Text('${context.l10n.dailynotes.nextSevenDays} · $upcomingCount'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: _openUpcoming,
          ),
        if (selectedDay == today) _listShortcuts(tasks),
        if (_calendarVisible)
          CalendarDatePicker(
            key: ValueKey(selectedDay),
            initialDate: selectedDay,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100, 12, 31),
            onDateChanged: (date) => setState(() => _pickedDay = date),
          ),
        if (showPlan)
          ListTile(
            key: const ValueKey('todo-selected-plan'),
            leading: const Icon(LucideIcons.calendarDays),
            title: Text(
              context.l10n.dailynotesNavigation.calendarScheduledTaskCount(
                count: planned.length,
              ),
            ),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => ScheduledTasksPage(
                  store: widget.store,
                  day: selectedDay,
                ),
              ),
            ),
          ),
        if (onDay.isNotEmpty)
          _section(
            selectedDay == today
                ? context.l10n.dailynotes.today
                : MaterialLocalizations.of(context)
                      .formatShortDate(selectedDay),
            onDay,
            hints,
          ),
        if (undated.isNotEmpty)
          _section(context.l10n.dailynotes.noDate, undated, hints),
        if (!facts.hasData && facts.connectionState != ConnectionState.done)
          const LinearProgressIndicator()
        else if (facts.hasError)
          ListTile(
            title: Text(context.l10n.dailynotes.storeOpenFailed),
            trailing: TextButton(
              onPressed: () => setState(() => _completionSource = null),
              child: Text(context.l10n.common.retry),
            ),
          )
        else if (!showPlan &&
            onDay.isEmpty &&
            undated.isEmpty &&
            completed.isEmpty &&
            upcomingCount == 0 &&
            (selectedDay != today || overdueCount == 0))
          _empty(),
        if (completed.isNotEmpty)
          _completedSection(completed, hints, latest: latestCompletions(records)),
      ],
    );
  }

  Future<void> _openLists([String? listName]) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              DailyNotesTaskListsPage(store: widget.store, listName: listName),
        ),
      );

  Widget _listShortcuts(List<DailyTask> tasks) {
    final groups = DailyNotesTaskListsPage.groupTasks(tasks);
    if (groups.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: 8,
        children: [
          for (final entry in groups.entries)
            ActionChip(
              key: ValueKey(entry.key),
              avatar: const Icon(LucideIcons.listTodo, size: 16),
              tooltip: entry.key,
              label: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        entry.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(' · ${entry.value.length}', maxLines: 1),
                  ],
                ),
              ),
              onPressed: () => _openLists(entry.key),
            ),
        ],
      ),
    );
  }

  Iterable<DailyTask> _upcoming(List<DailyTask> tasks, DateTime today) =>
      tasks.where(
        (task) =>
            !task.completed &&
            taskDateGroup(task.dueAt, today) == TaskDateGroup.nextSevenDays,
      );

  Future<void> _openUpcoming() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(context.l10n.dailynotes.nextSevenDays)),
        body: ListenableBuilder(
          listenable: Listenable.merge([widget.store, _resumeTick]),
          builder: (context, _) {
            final tasks = _sorted(_upcoming(widget.store.tasks, widget.store.taskNow));
            if (tasks.isEmpty) return Center(child: Text(context.l10n.dailynotes.noTodos));
            final hints = _listHints(tasks);
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: tasks.length,
              itemBuilder: (_, index) {
                final task = tasks[index];
                return _taskRow(task, canToggle: false, listHint: hints[task.id]);
              },
            );
          },
        ),
      ),
    ),
  );

  Widget _groupedView(List<DailyTask> tasks, DateTime today) {
    final active = tasks.where((task) => !task.completed);
    final completed = _sorted(tasks.where((task) => task.completed));
    final hints = _listHints(tasks);
    return ListView(
      controller: _groupScroll,
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        110 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (active.isEmpty && completed.isEmpty) _empty(),
        for (final group in TaskDateGroup.values)
          if (active.any((task) => taskDateGroup(task.dueAt, today) == group))
            _section(
              _groupLabel(group),
              _sorted(
                active.where(
                  (task) => taskDateGroup(task.dueAt, today) == group,
                ),
              ),
              hints,
            ),
        if (completed.isNotEmpty) _completedSection(completed, hints),
      ],
    );
  }

  String _groupLabel(TaskDateGroup group) => switch (group) {
    TaskDateGroup.overdue => context.l10n.dailynotes.overdue,
    TaskDateGroup.today => context.l10n.dailynotes.today,
    TaskDateGroup.nextSevenDays => context.l10n.dailynotes.nextSevenDays,
    TaskDateGroup.later => context.l10n.dailynotes.later,
    TaskDateGroup.noDate => context.l10n.dailynotes.noDate,
  };

  Widget _section(
    String label,
    List<DailyTask> tasks,
    Map<String, String> hints,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            '$label · ${tasks.length}',
            style: context.theme.typography.labelLarge.onSurfaceVariant,
          ),
        ),
        for (final task in tasks) _taskRow(task, listHint: hints[task.id]),
      ],
    ),
  );

  Widget _completedSection(
    List<DailyTask> tasks,
    Map<String, String> hints, {
    Map<String, DailyTaskCompletion>? latest,
  }) => ExpansionTile(
    tilePadding: const EdgeInsets.symmetric(horizontal: 4),
    title: Text(
      '${context.l10n.dailynotes.completed} · ${tasks.length}',
      style: context.theme.typography.labelLarge.onSurfaceVariant,
    ),
    children: [
      for (final task in tasks)
        if (latest != null && task.isWeekly)
          WeeklyCompletionTile(task: task)
        else
          _taskRow(
            task,
            listHint: hints[task.id],
            completion: verifiedCompletion(task, latest?[task.id]),
          ),
    ],
  );

  bool _blocked(DailyTask task) => task.isWeekly &&
      (task.completed || task.storageRevision == null || task.dueAt == null ||
       task.dueAt!.isAfter(widget.store.taskNow));

  String _weeklyLabel(DailyTask task) {
    final zh = LocaleSettings.currentLocale == AppLocale.zh;
    final label = zh ? '每周重复' : 'Weekly';
    if (task.completed) return zh ? '$label · 暂不支持撤销' : '$label · Undo unavailable';
    if (_blocked(task)) return zh ? '$label · 到期后可完成' : '$label · Complete when due';
    final missed = missedWeeklyDates(task.dueAt!, widget.store.taskNow);
    if (missed == 0) return label;
    return zh ? '$label · 已错过 $missed 次' : '$label · Missed: $missed';
  }

  Widget _taskRow(
    DailyTask task, {
    DailyTask? completion,
    bool canToggle = true,
    String? listHint,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (canToggle)
          Checkbox(
            value: task.completed,
            onChanged: _mutating.contains(task.id) || _blocked(task)
                ? null
                : (value) {
                    if (value != null) _setCompleted(task, value);
                  },
            semanticLabel: [
              task.title,
              ?listHint,
              task.completed
                  ? context.l10n.dailynotes.markIncomplete
                  : context.l10n.dailynotes.markComplete,
            ].join(', '),
          ),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openEditor(task: task),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    style: context.theme.typography.bodyLarge.onSurface
                        .copyWith(
                          decoration: task.completed
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                        ),
                  ),
                  if (task.isWeekly) Text(_weeklyLabel(task)),
                  if (task.body.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      task.body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          context.theme.typography.bodySmall.onSurfaceVariant,
                    ),
                  ],
                  if (task.dueAt != null || listHint != null) ...[
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (task.dueAt case final date?)
                          Text(
                            MaterialLocalizations.of(context).formatShortDate(date),
                            style: context.theme.typography.labelSmall.onSurfaceVariant,
                          ),
                        if (listHint != null)
                          Text(
                            listHint,
                            style: context.theme.typography.labelSmall.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (completion != null)
          IconButton(
            key: ValueKey(('completion', task.id)),
            tooltip: context.l10n.dailynotes.todoCompletionSnapshot,
            icon: const Icon(LucideIcons.history),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => CompletionSnapshotDialog(snapshot: completion),
            ),
          ),
      ],
    ),
  );

  Widget _empty() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        Icon(
          LucideIcons.listChecks,
          size: 36,
          color: context.theme.colors.onSurfaceVariant,
        ),
        const SizedBox(height: 12),
        Text(
          context.l10n.dailynotes.noTodos,
          style: context.theme.typography.titleSmall.onSurface,
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.dailynotes.noTodosHint,
          textAlign: TextAlign.center,
          style: context.theme.typography.bodySmall.onSurfaceVariant,
        ),
      ],
    ),
  );
}
