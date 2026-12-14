import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

class TodoCompletionHistoryPage extends StatefulWidget {
  const TodoCompletionHistoryPage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  State<TodoCompletionHistoryPage> createState() =>
      _TodoCompletionHistoryPageState();
}

class _TodoCompletionHistoryPageState extends State<TodoCompletionHistoryPage> {
  final _search = TextEditingController();
  DateTime? _month;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  DateTime? _completionMonth(DailyTask task) {
    final local = task.completedAt?.toLocal();
    return local == null ? null : DateTime(local.year, local.month);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t.todoHistory)),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final tasks =
              widget.store.tasks.where((task) => task.completed).toList()
                ..sort((a, b) {
                  final first = a.completedAt;
                  final second = b.completedAt;
                  if (first == null && second != null) return 1;
                  if (second == null && first != null) return -1;
                  final dateOrder = first == null
                      ? 0
                      : second!.compareTo(first);
                  return dateOrder == 0 ? a.id.compareTo(b.id) : dateOrder;
                });
          final months = tasks
              .map(_completionMonth)
              .whereType<DateTime>()
              .toSet();
          final selectedMonth = _month;
          if (selectedMonth != null) months.add(selectedMonth);
          final query = _search.text.trim().toLowerCase();
          final groups = <DateTime?, List<DailyTask>>{};
          for (final task in tasks) {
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
              for (final task in group.value)
                () => ListTile(
                  leading: const Icon(LucideIcons.check),
                  title: Text(task.title),
                  subtitle: task.body.trim().isEmpty ? null : Text(task.body),
                ),
            ],
          ];
          if (tasks.isEmpty && selectedMonth == null && _search.text.isEmpty) {
            return Center(child: Text(t.todoHistoryEmpty));
          }
          return Column(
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
                                  onPressed: () => setState(_search.clear),
                                ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    PopupMenuButton<DateTime>(
                      icon: const Icon(LucideIcons.calendar),
                      tooltip: selectedMonth == null
                          ? t.todoHistoryAllMonths
                          : dates.formatMonthYear(selectedMonth),
                      onSelected: (choice) => setState(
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
              Expanded(
                child: rows.isEmpty
                    ? Center(child: Text(t.todoHistoryNoMatches))
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) => rows[index](),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

final _allMonths = DateTime(0);
