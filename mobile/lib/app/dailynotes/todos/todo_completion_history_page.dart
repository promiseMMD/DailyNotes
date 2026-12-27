import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'weekly_completion.dart';

enum _HistoryType {
  all,
  ordinary,
  fixedCalendar,
  weekly,
  interval;

  bool includes(_HistoryType? type) =>
      this == all || this == type || (this == fixedCalendar && type == weekly);

  String label(BuildContext context) {
    final t = context.l10n.dailynotes;
    return switch (this) {
      all => t.todoHistoryAllTypes,
      ordinary => t.todoHistoryOrdinary,
      fixedCalendar => t.todoHistoryFixedCalendar,
      weekly => t.todoHistoryWeekly,
      interval => t.todoHistoryInterval,
    };
  }
}

class TodoCompletionHistoryPage extends StatefulWidget {
  const TodoCompletionHistoryPage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  State<TodoCompletionHistoryPage> createState() =>
      _TodoCompletionHistoryPageState();
}

class _TodoCompletionHistoryPageState extends State<TodoCompletionHistoryPage> {
  final _search = TextEditingController();
  // Keep the focused field mounted when the keyboard changes the header mode.
  final _filtersKey = GlobalKey();
  DateTime? _month;
  var _type = _HistoryType.all;
  final _collapsed = <(DateTime, String)>{};

  void _filter(VoidCallback change) => setState(() {
    change();
    _collapsed.clear();
  });
  late Future<List<DailyTaskCompletion>> _facts;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
    _facts = widget.store.taskCompletions();
  }

  @override
  void didUpdateWidget(TodoCompletionHistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _collapsed.clear();
      oldWidget.store.removeListener(_reload);
      widget.store.addListener(_reload);
      _facts = widget.store.taskCompletions();
    }
  }

  void _reload() => setState(() {
    _facts = widget.store.taskCompletions();
  });

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    _search.dispose();
    super.dispose();
  }

  DateTime? _completionMonth(DailyTask task) {
    final local = task.completedAt?.toLocal();
    return local == null ? null : DateTime(local.year, local.month);
  }

  Iterable<Widget Function()> _monthRows(
    DateTime? month,
    List<DailyTask> tasks,
    Map<DailyTask, _HistoryType?> types,
    Map<String, DailyTaskCompletion> latest,
  ) sync* {
    final counts = <String, int>{};
    for (final task in tasks) {
      if (month != null && task.isWeekly) {
        counts.update(task.weeklySeriesId!, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    // Keep interleaved facts in place. The number links each row to its header.
    final numbers = <String, int>{};
    for (final task in tasks) {
      final id = task.weeklySeriesId;
      final count = counts[id] ?? 0;
      if (month != null && task.isWeekly && id != null && count > 1) {
        final key = (month, id);
        if (!numbers.containsKey(id)) {
          final number = numbers.length + 1;
          numbers[id] = number;
          final closed = _collapsed.contains(key);
          final label = context.l10n.dailynotes.todoHistoryWeekly;
          yield () => ListTile(
            key: ValueKey(key),
            title: Text('$label #$number · ${task.title} ($count)'),
            trailing: Icon(closed ? LucideIcons.chevronRight : LucideIcons.chevronDown),
            onTap: () => setState(() {
              if (!_collapsed.remove(key)) _collapsed.add(key);
            }),
          );
        }
        if (_collapsed.contains(key)) continue;
      }
      if (task.isWeekly) {
        yield () => WeeklyCompletionTile(task: task, number: numbers[id]);
        continue;
      }
      final type = types[task];
      // Only the matching completion may supply historical details. The live
      // row can have a different title, list or schedule after completion.
      final original = type == null ? null : latest[task.id]?.snapshot;
      yield () => ListTile(
        onTap: original == null
            ? null
            : () => showDialog<void>(
                context: context,
                builder: (_) => CompletionSnapshotDialog(snapshot: original),
              ),
        trailing: original == null
            ? null
            : Tooltip(
                message: context.l10n.dailynotes.todoCompletionSnapshot,
                child: const Icon(LucideIcons.chevronRight),
              ),
        leading: const Icon(LucideIcons.check),
        title: Text(task.title),
        subtitle: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              type?.label(context) ??
                  (LocaleSettings.currentLocale == AppLocale.zh
                      ? '无法核实完成快照，仅显示列表'
                      : 'Completion snapshot unavailable. List only.'),
              style: context.theme.typography.labelMedium.onSurfaceVariant,
            ),
            if (task.body.trim().isNotEmpty) Text(task.body),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t.todoHistory)),
      body: FutureBuilder<List<DailyTaskCompletion>>(
        future: _facts,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          if (snapshot.hasError) {
            return Center(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(t.storeOpenFailed),
                TextButton(onPressed: _reload, child: Text(context.l10n.common.retry)),
              ],
            ));
          }
          final weekly = weeklyCompletions(snapshot.requireData);
          final tasks = completedTasks(widget.store.tasks, weekly).toList()
            ..sort((a, b) {
              final first = a.completedAt;
              final second = b.completedAt;
              if (first == null && second != null) return 1;
              if (second == null && first != null) return -1;
              final dateOrder = first == null ? 0 : second!.compareTo(first);
              return dateOrder == 0 ? a.id.compareTo(b.id) : dateOrder;
            });
          // A later edit can change recurrence. Match the current completion
          // to its frozen type without adding undone or deleted rows.
          final latest = <String, DailyTaskCompletion>{
            for (final fact in snapshot.requireData) fact.taskId: fact,
          };
          _HistoryType? completedType(DailyTask task) {
            if (task.isWeekly) return _HistoryType.weekly;
            final fact = latest[task.id];
            final completedAt = task.completedAt;
            if (fact == null ||
                fact.snapshot.id != task.id ||
                fact.sourceRevision <= 0 ||
                fact.sourceRevision > (task.storageRevision ?? -1) ||
                fact.snapshot.deletedAt != null ||
                !fact.snapshot.completed ||
                completedAt == null ||
                fact.snapshot.completedAt?.isAtSameMomentAs(completedAt) !=
                    true) {
              return null;
            }
            if (fact.isOrdinary) return _HistoryType.ordinary;
            return switch (fact.snapshot.recurrence) {
              TaskRecurrence.fixedCalendar => _HistoryType.fixedCalendar,
              TaskRecurrence.afterCompletion => _HistoryType.interval,
              null => null,
            };
          }

          final types = {for (final task in tasks) task: completedType(task)};
          final filters = [
            _HistoryType.all,
            _HistoryType.ordinary,
            // With only weekly facts, the existing weekly chip covers them all.
            if (_type == _HistoryType.fixedCalendar ||
                types.containsValue(_HistoryType.fixedCalendar))
              _HistoryType.fixedCalendar,
            if (weekly.isNotEmpty || _type == _HistoryType.weekly)
              _HistoryType.weekly,
            if (_type == _HistoryType.interval ||
                types.containsValue(_HistoryType.interval))
              _HistoryType.interval,
          ];
          final hint = switch (_type) {
            _HistoryType.ordinary => t.todoHistoryOrdinaryHint,
            _HistoryType.fixedCalendar when weekly.isNotEmpty =>
              t.todoHistoryFixedCalendarHint,
            _ => null,
          };
          final months = tasks
              .map(_completionMonth)
              .whereType<DateTime>()
              .toSet();
          final selectedMonth = _month;
          if (selectedMonth != null) months.add(selectedMonth);
          final query = _search.text.trim().toLowerCase();
          final groups = <DateTime?, List<DailyTask>>{};
          for (final task in tasks) {
            if (!_type.includes(types[task])) continue;
            final month = _completionMonth(task);
            if (selectedMonth != null && month != selectedMonth) continue;
            if (!task.title.toLowerCase().contains(query) &&
                !task.body.toLowerCase().contains(query)) {
              continue;
            }
            (groups[month] ??= []).add(task);
          }
          final rows = <Widget Function()>[
            for (final group in groups.entries) ...[
              () => Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  group.key == null
                      ? t.todoHistoryUnknownDate
                      : dates.formatMonthYear(group.key!),
                  style: context.theme.typography.titleSmall.onSurface,
                ),
              ),
              ..._monthRows(group.key, group.value, types, latest),
            ],
          ];
          if (tasks.isEmpty &&
              _type == _HistoryType.all &&
              selectedMonth == null &&
              _search.text.isEmpty) {
            return Center(child: Text(t.todoHistoryEmpty));
          }
          final controls = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _search,
                        decoration: InputDecoration(
                          hintText: t.todoHistorySearch,
                          prefixIcon: const Icon(LucideIcons.search),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  key: const ValueKey(
                                    'todo-history-clear-query',
                                  ),
                                  tooltip: t.todoHistoryClearSearch,
                                  icon: const Icon(LucideIcons.x),
                                  onPressed: () => _filter(_search.clear),
                                ),
                        ),
                        onChanged: (_) => _filter(() {}),
                      ),
                    ),
                    PopupMenuButton<DateTime>(
                      icon: const Icon(LucideIcons.calendar),
                      tooltip: selectedMonth == null
                          ? t.todoHistoryAllMonths
                          : dates.formatMonthYear(selectedMonth),
                      onSelected: (choice) => _filter(
                        () => _month = choice == _allMonths ? null : choice,
                      ),
                      itemBuilder: (_) => [
                        CheckedPopupMenuItem(
                          value: _allMonths,
                          checked: selectedMonth == null,
                          child: Text(t.todoHistoryAllMonths),
                        ),
                        for (final month in months)
                          CheckedPopupMenuItem(
                            value: month,
                            checked: month == selectedMonth,
                            child: Text(dates.formatMonthYear(month)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final type in filters)
                    ChoiceChip(
                      label: Text(type.label(context)),
                      selected: _type == type,
                      onSelected: (_) => _filter(() => _type = type),
                    ),
                ],
              ),
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    hint,
                    style: context.theme.typography.bodySmall.onSurfaceVariant,
                  ),
                ),
            ],
          );
          final header = Material(
            key: _filtersKey,
            color: Theme.of(context).scaffoldBackgroundColor,
            child: controls,
          );
          return SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, bounds) {
                // Reserve a row for search, each possible chip line and a result.
                final hintLines = hint == null ? 0 : 1;
                final pin =
                    bounds.maxHeight >=
                    (filters.length + hintLines + 2) * kToolbarHeight;
                return CustomScrollView(
                  slivers: [
                    if (pin)
                      PinnedHeaderSliver(child: header)
                    else
                      SliverToBoxAdapter(child: header),
                    if (rows.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text(t.todoHistoryNoMatches)),
                      )
                    else
                      SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) => rows[index](),
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

final _allMonths = DateTime(0);
