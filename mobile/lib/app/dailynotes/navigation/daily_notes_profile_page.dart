import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/me/me_page.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'daily_notes_health_page.dart';
import 'daily_notes_recycle_page.dart';
import 'footprint_day_page.dart';

class DailyNotesProfilePage extends StatefulWidget {
  final DailyNotesStore store;
  const DailyNotesProfilePage({super.key, required this.store});

  @override
  State<DailyNotesProfilePage> createState() => _DailyNotesProfilePageState();
}

class _ProfileStats {
  final int diaryCount;
  final int diaryWords;
  final int longCount;
  final int longWords;
  final List<DateTime> writingDates;

  const _ProfileStats({
    required this.diaryCount,
    required this.diaryWords,
    required this.longCount,
    required this.longWords,
    required this.writingDates,
  });
}

class _DailyNotesProfilePageState extends State<DailyNotesProfilePage> {
  late Future<_ProfileStats> _stats = _load();
  bool _expandedWords = false;
  var _trend = _ReviewTrend.writing;

  void _refreshStats() {
    final stats = _load();
    setState(() {
      _stats = stats;
    });
  }

  Future<void> _openRecycle() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DailyNotesRecyclePage(store: widget.store),
      ),
    );
    // Diary and long-record restores do not notify the notes store. Read
    // committed data again, including when only part of a batch succeeded.
    if (mounted) _refreshStats();
  }

  Future<_ProfileStats> _load() async {
    final diaries = (await getIt<DiaryRepository>().getAllDiaries())
        .where((d) => d.show)
        .toList();
    final ordinary = diaries.where((d) => !ModDiary.hideFromOrdinaryList(d));
    final topics = diaries.where(ModDiary.isTopic);
    final liveParents = topics.map((diary) => diary.id).toSet();
    final children = diaries.where(
      (diary) =>
          ModDiary.isChild(diary) &&
          liveParents.contains(ModDiary.topicIdOf(diary)),
    );
    // Ambiguous current heads cannot produce trustworthy word statistics.
    final conflicts = await widget.store.database
        .customSelect(
          'SELECT block_id FROM mod_month_heads GROUP BY block_id HAVING COUNT(*) > 1 LIMIT 1',
        )
        .get();
    if (conflicts.isNotEmpty) {
      throw StateError(
        'Unresolved long-record revisions prevent reliable statistics',
      );
    }
    // Read only current, live monthly revisions, retaining all original rows.
    final blocks = await widget.store.database.customSelect('''
SELECT r.body_json, r.occurred_at_ms, b.kind
FROM mod_month_heads h
JOIN mod_month_revisions r ON r.revision_id = h.revision_id
JOIN mod_month_blocks b ON b.block_id = h.block_id
JOIN diaries d ON d.id = b.topic_id
WHERE r.deleted = 0 AND d.show = 1
''').get();
    final writingDates = [
      for (final diary in ordinary) diary.time,
      for (final entry in children) entry.time,
    ];
    var monthWords = 0;
    for (final block in blocks) {
      monthWords += TiptapContent.countCharacters(
        TiptapContent.parse(block.read<String>('body_json')).plainText,
      );
      if (block.read<String>('kind') == 'entry') {
        writingDates.add(
          DateTime.fromMillisecondsSinceEpoch(
            block.read<int>('occurred_at_ms'),
            isUtc: true,
          ),
        );
      }
    }
    return _ProfileStats(
      diaryCount: ordinary.length,
      diaryWords: ordinary.fold(
        0,
        (sum, d) => sum + TiptapContent.countCharacters(d.contentText),
      ),
      longCount: topics.length,
      longWords:
          children.fold<int>(
            0,
            (sum, d) => sum + TiptapContent.countCharacters(d.contentText),
          ) +
          monthWords,
      writingDates: writingDates,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    return Scaffold(
      appBar: AppBar(
        title: Text(text.profile),
        actions: [
          IconButton(
            tooltip: text.refresh,
            icon: const Icon(LucideIcons.refreshCw),
            onPressed: _refreshStats,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([widget.store, widget.store.usage]),
        builder: (context, _) => FutureBuilder<_ProfileStats>(
          future: _stats,
          builder: (context, result) {
            final stats = result.data;
            final notes = widget.store.notes;
            final topics = widget.store.topics;
            final tasks = widget.store.tasks;
            final usage = widget.store.usage.months;
            final now = DateTime.now();
            final noteWords = notes.fold<int>(
              0,
              (sum, note) => sum + TiptapContent.countCharacters(note.body),
            );
            final totalWords = stats == null
                ? null
                : stats.diaryWords + stats.longWords + noteWords;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Text(
                  text.footprint,
                  style:
                      context.theme.typography.titleMedium.emphasized.onSurface,
                ),
                const SizedBox(height: 10),
                if (result.hasError)
                  Card.filled(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('${text.statsUnavailable}\n${result.error}'),
                    ),
                  )
                else if (stats == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else ...[
                  Card.filled(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _WritingHeatmap(
                            dates: stats.writingDates,
                            today: now,
                            onDay: (day) async {
                              await Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => FootprintDayPage(
                                    day: day,
                                    store: widget.store,
                                  ),
                                ),
                              );
                              if (mounted) _refreshStats();
                            },
                          ),
                          const SizedBox(height: 8),
                          Text(text.footprintHint),
                          Text(
                            text.heatmapScope,
                            style: context
                                .theme
                                .typography
                                .bodySmall
                                .onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Card.filled(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(LucideIcons.text),
                        title: Text(text.totalWords),
                        subtitle: Text(
                          totalWords?.toString() ?? text.notAvailable,
                        ),
                        trailing: Icon(
                          _expandedWords
                              ? LucideIcons.chevronUp
                              : LucideIcons.chevronDown,
                        ),
                        onTap: () =>
                            setState(() => _expandedWords = !_expandedWords),
                      ),
                      if (_expandedWords) ...[
                        _count(text.diaryWords, stats?.diaryWords),
                        _count(text.noteWords, noteWords),
                        _count(text.longWords, stats?.longWords),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Card.filled(
                  child: Column(
                    children: [
                      _count(text.diaries, stats?.diaryCount),
                      _count(text.notes, notes.length),
                      _count(text.longRecords, stats?.longCount),
                      _count(text.topics, topics.length),
                      _count(text.tasks, tasks.length),
                      _count(
                        text.tasksCompleted,
                        tasks.where((task) => task.completed).length,
                      ),
                      ListTile(
                        title: Text(text.usageTotal),
                        subtitle: Text(
                          usage == null
                              ? text.usageError
                              : _usageTime(
                                  context,
                                  usage.values.fold<int>(0, (a, b) => a + b),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _ProfileReview(
                  store: widget.store,
                  onReturn: _refreshStats,
                  usage: usage,
                  trend: _trend,
                  onTrendChanged: (trend) => setState(() => _trend = trend),
                  now: now,
                  writingDates: stats?.writingDates,
                  knowledgeDates: [
                    for (final note in notes) note.createdAt,
                    for (final topic in topics) topic.createdAt,
                  ],
                  completionDates: [
                    for (final task in tasks)
                      if (task.completedAt case final time? when task.completed)
                        time,
                  ],
                ),
                const SizedBox(height: 16),
                Card.filled(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(LucideIcons.trash2),
                        title: Text(text.recycle),
                        trailing: const Icon(LucideIcons.chevronRight),
                        onTap: _openRecycle,
                      ),
                      ListTile(
                        leading: const Icon(LucideIcons.heartPulse),
                        title: Text(text.health),
                        trailing: const Icon(LucideIcons.chevronRight),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                DailyNotesHealthPage(store: widget.store),
                          ),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(LucideIcons.chartNoAxesCombined),
                        title: Text(text.originalReview),
                        trailing: const Icon(LucideIcons.chevronRight),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const MePage(),
                          ),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(LucideIcons.images),
                        title: Text(context.l10n.media.title),
                        trailing: const Icon(LucideIcons.chevronRight),
                        onTap: () => const MediaRoute().push(context),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _count(String label, int? count) => ListTile(
    dense: true,
    title: Text(label),
    trailing: Text(
      count?.toString() ?? context.l10n.dailynotesNavigation.notAvailable,
    ),
  );
}

class _WritingHeatmap extends StatelessWidget {
  final List<DateTime> dates;
  final DateTime today;
  final ValueChanged<DateTime> onDay;
  const _WritingHeatmap({
    required this.dates,
    required this.today,
    required this.onDay,
  });

  @override
  Widget build(BuildContext context) {
    final days = {
      for (final local in dates.map((date) => date.toLocal()))
        DateTime(local.year, local.month, local.day),
    };
    final colors = context.theme.colors;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (var index = 83; index >= 0; index--)
          Builder(
            builder: (context) {
              final day = DateTime(today.year, today.month, today.day - index);
              final written = days.contains(day);
              return Tooltip(
                message:
                    '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
                child: InkWell(
                  key: ValueKey(day),
                  onTap: () => onDay(day),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: written
                          ? colors.primary
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

enum _ReviewTrend { writing, knowledge, tasks, usage }

String _usageTime(BuildContext context, int milliseconds) {
  if (milliseconds <= 0) return '—';
  final value = Duration(milliseconds: milliseconds);
  return context.l10n.dailynotesNavigation.usageFormat(
    hours: value.inHours,
    minutes: value.inMinutes.remainder(60),
    seconds: value.inSeconds.remainder(60),
  );
}

class _ProfileReview extends StatelessWidget {
  final DailyNotesStore store;
  final VoidCallback onReturn;
  final Map<DateTime, int>? usage;
  final _ReviewTrend trend;
  final ValueChanged<_ReviewTrend> onTrendChanged;
  final DateTime now;
  final List<DateTime>? writingDates;
  final List<DateTime> knowledgeDates;
  final List<DateTime> completionDates;

  const _ProfileReview({
    required this.store,
    required this.onReturn,
    required this.usage,
    required this.trend,
    required this.onTrendChanged,
    required this.now,
    required this.writingDates,
    required this.knowledgeDates,
    required this.completionDates,
  });

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final categories = {
      _ReviewTrend.writing: text.reviewWriting,
      _ReviewTrend.knowledge: text.reviewKnowledge,
      _ReviewTrend.tasks: text.reviewTasks,
      _ReviewTrend.usage: text.reviewUsage,
    };
    final end = DateTime(now.year, now.month, now.day + 1);
    Map<DateTime, int> bucket(Iterable<DateTime> dates) {
      final counts = <DateTime, int>{};
      for (final local in dates.map((date) => date.toLocal())) {
        if (!local.isBefore(end)) continue;
        final month = DateTime(local.year, local.month);
        counts.update(month, (count) => count + 1, ifAbsent: () => 1);
      }
      return counts;
    }

    final writing = writingDates == null ? null : bucket(writingDates!);
    final knowledge = bucket(knowledgeDates);
    final tasks = bucket(completionDates);
    final (counts, scope) = switch (trend) {
      .writing => (writing, text.reviewWritingScope),
      .knowledge => (knowledge, text.reviewKnowledgeScope),
      .tasks => (tasks, text.reviewTasksScope),
      .usage => (
        usage == null || usage!.isEmpty ? null : usage,
        usage == null
            ? text.usageError
            : usage!.isEmpty
            ? text.reviewUsageUnavailable
            : text.usageScope,
      ),
    };
    final months = [
      for (var offset = 5; offset >= 0; offset--)
        DateTime(now.year, now.month - offset),
    ];
    final monthlyCounts = [for (final month in months) counts?[month] ?? 0];
    final peak = monthlyCounts.reduce((a, b) => a > b ? a : b);

    Future<void> openMonth(DateTime selected, {bool annual = false}) async {
      // Use the exact same buckets as the chart. Only the day reader resolves
      // live record identities and checks their visibility again.
      final range = annual
          ? [for (var m = 1; m <= now.month; m++) DateTime(now.year, m)]
          : months;
      final days = <DateTime, Set<DateTime>>{};
      for (final date in writingDates ?? const <DateTime>[]) {
        final local = date.toLocal();
        if (local.isBefore(range.first) || !local.isBefore(end)) continue;
        final month = DateTime(local.year, local.month);
        (days[month] ??= {}).add(DateTime(local.year, local.month, local.day));
      }
      final figures = [
        for (final month in range)
          (
            month: month,
            writing: writing == null ? null : writing[month] ?? 0,
            knowledge: knowledge[month] ?? 0,
            tasks: tasks[month] ?? 0,
            days: (days[month]?.toList() ?? <DateTime>[])
              ..sort((a, b) => b.compareTo(a)),
          ),
      ];
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _MonthlyReviewPage(
            store: store,
            figures: figures,
            initialIndex: range.indexOf(selected),
            annual: annual,
          ),
        ),
      );
      if (context.mounted) onReturn();
    }

    String annualTotal(Map<DateTime, int>? counts) => counts == null
        ? text.notAvailable
        : counts.entries
              .where((entry) => entry.key.year == now.year)
              .fold(0, (total, entry) => total + entry.value)
              .toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card.filled(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text.reviewTrend,
                  style: context.theme.typography.titleMedium.onSurface,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final category in categories.entries)
                      ChoiceChip(
                        label: Text(category.value),
                        selected: category.key == trend,
                        onSelected: (_) => onTrendChanged(category.key),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  scope,
                  style: context.theme.typography.bodySmall.onSurfaceVariant,
                ),
                if (counts != null)
                  for (var i = 0; i < months.length; i++)
                    InkWell(
                      key: ValueKey(('review-month', months[i])),
                      onTap: () => openMonth(months[i]),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 92,
                              child: Text(
                                MaterialLocalizations.of(context)
                                    .formatMonthYear(months[i]),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ExcludeSemantics(
                                child: LinearProgressIndicator(
                                  value: peak == 0
                                      ? 0
                                      : monthlyCounts[i] / peak,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (trend == .usage)
                              Flexible(
                                child: Text(
                                  _usageTime(context, monthlyCounts[i]),
                                ),
                              )
                            else
                              Text(monthlyCounts[i].toString()),
                            const Icon(LucideIcons.chevronRight),
                          ],
                        ),
                      ),
                    )
                else if (trend != .usage)
                  Text(text.notAvailable),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card.filled(
          child: Column(
            children: [
              ListTile(
                title: Text(text.reviewAnnual(year: now.year)),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => openMonth(months.last, annual: true),
              ),
              for (final (label, values) in [
                (text.reviewWritingScope, writing),
                (text.reviewKnowledgeScope, knowledge),
                (text.reviewTasksScope, tasks),
              ])
                ListTile(
                  dense: true,
                  title: Text(label),
                  trailing: Text(annualTotal(values)),
                ),
              ListTile(
                dense: true,
                title: Text(text.usageYear),
                subtitle: Text(
                  usage == null
                      ? text.notAvailable
                      : _usageTime(
                          context,
                          usage!.entries
                              .where((e) => e.key.year == now.year)
                              .fold<int>(0, (total, e) => total + e.value),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef _MonthFigures = ({
  DateTime month,
  int? writing,
  int knowledge,
  int tasks,
  List<DateTime> days,
});

class _MonthlyReviewPage extends StatefulWidget {
  final DailyNotesStore store;
  final List<_MonthFigures> figures;
  final int initialIndex;
  final bool annual;

  const _MonthlyReviewPage({
    required this.store,
    required this.figures,
    required this.initialIndex,
    required this.annual,
  });

  @override
  State<_MonthlyReviewPage> createState() => _MonthlyReviewPageState();
}

class _MonthlyReviewPageState extends State<_MonthlyReviewPage> {
  late int _index = widget.initialIndex;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final dates = MaterialLocalizations.of(context);
    final row = widget.figures[_index];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.annual
              ? text.reviewAnnual(year: row.month.year)
              : text.reviewTrend,
        ),
      ),
      body: ListView(
        key: ValueKey(('review-details', row.month)),
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButton<int>(
            isExpanded: true,
            value: _index,
            items: [
              for (final (i, item) in widget.figures.indexed)
                DropdownMenuItem(
                  value: i,
                  child: Text(dates.formatMonthYear(item.month)),
                ),
            ],
            onChanged: (i) {
              if (i != null) setState(() => _index = i);
            },
          ),
          Card.filled(
            child: Column(
              children: [
                for (final (label, value) in [
                  (text.reviewWritingScope, row.writing),
                  (text.reviewKnowledgeScope, row.knowledge),
                  (text.reviewTasksScope, row.tasks),
                ])
                  ListTile(
                    title: Text(label),
                    trailing: Text(value?.toString() ?? text.notAvailable),
                  ),
                ListenableBuilder(
                  listenable: widget.store.usage,
                  builder: (context, _) {
                    final usage = widget.store.usage.months;
                    return ListTile(
                      title: Text(text.reviewUsage),
                      subtitle: Text(
                        usage == null
                            ? text.usageError
                            : usage.isEmpty
                            ? text.reviewUsageUnavailable
                            : '${_usageTime(context, usage[row.month] ?? 0)}\n${text.usageScope}',
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (row.days.isNotEmpty) ...[
            ListTile(
              title: Text(text.footprint),
              subtitle: Text(text.footprintHint),
            ),
            for (final day in row.days)
              ListTile(
                key: ValueKey(('review-day', day)),
                title: Text(dates.formatFullDate(day)),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        FootprintDayPage(store: widget.store, day: day),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
