import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../../home/long_record_identity.dart';
import '../../home/mod_continuous.dart' show ModDiary;
import '../../home/mod_month_native.dart';
import '../../home/mod_month_order.dart' show modValidArchiveDay;
import '../../home/mod_month_store.dart';
import '../../home/mod_period_reader.dart';
import '../data/daily_notes_store.dart';

class LongRecordRecyclePage extends StatefulWidget {
  final ModNativeMonthRepository repository;
  final DailyNotesStore archiveStore;

  const LongRecordRecyclePage({
    super.key,
    required this.repository,
    required this.archiveStore,
  });

  @override
  State<LongRecordRecyclePage> createState() => _LongRecordRecyclePageState();
}

typedef _LongRecycleSnapshot = ({
  Map<String, Diary> topics,
  List<ModTrashedAppend> appends,
  List<Diary> legacyAppends,
});

typedef _RecycleDay = ({
  List<ModTrashedAppend> appends,
  List<Diary> legacyAppends,
});

class _LongRecordRecyclePageState extends State<LongRecordRecyclePage> {
  late Future<_LongRecycleSnapshot> _snapshot = _load();
  var _restoring = false;

  Future<_LongRecycleSnapshot> _load() {
    final repository = widget.repository;
    return repository.store.db.transaction(() async {
      final diaries = await repository.diaries.getAllDiaries();
      return (
        topics: {
          for (final diary in diaries)
            if (ModDiary.isTopic(diary) && !ModDiary.isChild(diary))
              diary.id: diary,
        },
        appends: await repository.listTrashedAppends(),
        legacyAppends:
            diaries
                .where(
                  (diary) =>
                      !diary.show &&
                      ModDiary.isChild(diary) &&
                      !ModDiary.isTopic(diary),
                )
                .toList()
              ..sort((a, b) => b.time.compareTo(a.time)),
      );
    });
  }

  void _refresh() {
    setState(() {
      _snapshot = _load();
    });
  }

  String _failureText(String code, Translations translations) {
    final text = translations.dailynotesNavigation;
    return switch (code) {
      'topic_not_available' => text.longRecycleNeedsParent,
      'stale_revision' ||
      'invalid_day_selection' => text.recycleRevisionConflict,
      _ => text.restoreFailed,
    };
  }

  void _reloadAfterRestore() {
    setState(() {
      _restoring = false;
      _snapshot = _load();
    });
  }

  Future<void> _restoreDay(
    Diary topic,
    String day,
    _RecycleDay selection,
  ) async {
    if (_restoring) return;
    final translations = context.l10n;
    final text = translations.dailynotesNavigation;
    final count = selection.appends.length + selection.legacyAppends.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.longRecycleRestoreDay),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(topic.title.isEmpty ? text.untitled : topic.title),
              Text(text.longRecycleDayPreview(day: day, count: count)),
              for (final append in selection.appends)
                Text(_when(append.occurredAtMs, day)),
              for (final append in selection.legacyAppends)
                Text(
                  [
                    append.title.isEmpty ? text.untitled : append.title,
                    TimeFormat.listDateTime(append.time),
                  ].join(' · '),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(translations.common.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.restore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _restoring) return;
    setState(() => _restoring = true);
    final ModDayRestoreResult result;
    try {
      result = await widget.repository.restoreDay(
        topicId: topic.id,
        dayKey: day,
        appends: selection.appends,
        legacyAppends: selection.legacyAppends,
      );
    } on ModMonthStoreException catch (error) {
      if (!mounted) return;
      _reloadAfterRestore();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_failureText(error.code, translations))),
      );
      return;
    }
    if (!mounted) return;
    _reloadAfterRestore();
    await _showResult(
      topic,
      day,
      result.restoredEntries,
      failures: result.failures,
    );
  }

  Future<void> _showResult(
    Diary topic,
    String day,
    Set<ModAppendIdentity> restored, {
    List<ModDayRestoreFailure>? failures,
  }) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final archived = widget.archiveStore.isLongRecordArchived(topic.id);
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          failures == null
              ? text.longRecycleRestored
              : text.recycleRestoreResult,
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(topic.title.isEmpty ? text.untitled : topic.title),
              Text(day),
              if (archived) Text(t.dailynotes.archiveSucceeded),
              if (failures != null)
                Text(
                  text.recycleRestoreCounts(
                    restored: restored.length,
                    failed: failures.length,
                  ),
                ),
              for (final failure in failures ?? const <ModDayRestoreFailure>[])
                Padding(
                  padding: const .only(top: 8),
                  child: Text(
                    [
                      if (failure.title case final title? when title.isNotEmpty)
                        title,
                      _when(failure.occurredAtMs, day),
                      _failureText(failure.code, t),
                    ].join('\n'),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(text.recycleDone),
          ),
          if (!archived && restored.isNotEmpty && modValidArchiveDay(day))
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t.month.openDay),
            ),
        ],
      ),
    );
    if (open != true || !mounted || _restoring) return;
    await _openRestored(topic.id, day, restored);
  }

  // Opening after a successful restore is a separate, read-only operation.
  Future<void> _openRestored(
    String topicId,
    String day,
    Set<ModAppendIdentity> restored,
  ) async {
    setState(() => _restoring = true);
    final month = day.substring(0, 7);
    final ModNativeMonthSnapshot snapshot;
    try {
      await widget.archiveStore.refresh();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (widget.archiveStore.isLongRecordArchived(topicId)) {
        throw const ModMonthStoreException('topic_not_available');
      }
      snapshot = await widget.repository.load(topicId, month);
      if (!isVisibleLongRecord(snapshot.topic) ||
          widget.archiveStore.isLongRecordArchived(topicId)) {
        throw const ModMonthStoreException('topic_not_available');
      }
    } catch (error) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final t = context.l10n;
      final unavailable =
          error is ModMonthStoreException &&
          error.code == 'topic_not_available';
      // Don't queue a changed-state warning behind an earlier success toast.
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(t.month.openDay),
          content: Text(
            unavailable
                ? t.dailynotesNavigation.recycleRevisionConflict
                : t.common.loadFailed,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t.dailynotesNavigation.recycleDone),
            ),
          ],
        ),
      );
      return;
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ModPeriodReader(
          scale: ModReadingScale.month,
          topicId: topicId,
          anchorMonth: month,
          snapshot: snapshot,
          repository: widget.repository,
          showEntryTimes: true,
          initialTarget: (day: day, entries: restored),
        ),
      ),
    );
  }

  Future<void> _restore(
    Future<void> Function() action, {
    Diary? topic,
    String? day,
    ModAppendIdentity? entry,
  }) async {
    if (_restoring) return;
    setState(() => _restoring = true);
    final translations = context.l10n;
    final text = translations.dailynotesNavigation;
    String? failure;
    try {
      await action();
    } on ModMonthStoreException catch (error, stack) {
      failure = _failureText(error.code, translations);
      logger.e('Long record restore failed', error: error, stackTrace: stack);
    } catch (error, stack) {
      failure = text.restoreFailed;
      logger.e('Long record restore failed', error: error, stackTrace: stack);
    }
    if (!mounted) return;
    _reloadAfterRestore();
    if (failure == null && topic != null && day != null && entry != null) {
      await _showResult(topic, day, {entry});
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(failure ?? text.longRecycleRestored)),
    );
  }

  String _when(int occurredAtMs, String fallback) {
    try {
      final time = DateTime.fromMillisecondsSinceEpoch(
        occurredAtMs,
        isUtc: true,
      ).toLocal();
      return TimeFormat.listDateTime(time);
    } on ArgumentError {
      return fallback;
    }
  }

  Widget _legacyRow(Diary append, Map<String, Diary> topics) {
    final text = context.l10n.dailynotesNavigation;
    final parent =
        topics[ModNativeMonthRepository.legacyAppendParentId(append)];
    return ListTile(
      key: ValueKey(append.id),
      dense: true,
      title: Text(append.title.isEmpty ? text.untitled : append.title),
      subtitle: Text(
        [
          TimeFormat.listDateTime(append.time),
          if (parent == null)
            text.longRecycleMissingParent
          else if (!parent.show)
            text.longRecycleNeedsParent
          else if (parent.title.isNotEmpty)
            parent.title,
        ].join('\n'),
      ),
      trailing: TextButton(
        onPressed: _restoring || parent?.show != true
            ? null
            : () => _restore(
                () => widget.repository.restoreLegacyAppend(append),
                topic: parent,
                day: ModNativeMonthRepository.legacyAppendDay(append),
                entry: (id: append.id, legacy: true),
              ),
        child: Text(text.restore),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final repository = widget.repository;
    String title(Diary? topic) =>
        topic == null || topic.title.isEmpty ? text.untitled : topic.title;
    return Scaffold(
      appBar: AppBar(
        title: Text(text.longRecycle),
        actions: [
          IconButton(
            onPressed: _restoring ? null : _refresh,
            tooltip: text.refresh,
            icon: const Icon(LucideIcons.refreshCw),
          ),
        ],
      ),
      body: FutureBuilder<_LongRecycleSnapshot>(
        future: _snapshot,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          if (data == null) {
            return Center(child: Text(text.longRecycleLoadFailed));
          }
          final topics = data.topics.values.where((topic) => !topic.show);
          final days = <(String?, String?), _RecycleDay>{};
          _RecycleDay group(String? topic, String? day) => days.putIfAbsent((
            topic,
            day,
          ), () => (appends: [], legacyAppends: []));
          for (final append in data.appends) {
            group(append.topicId, append.dayKey).appends.add(append);
          }
          for (final append in data.legacyAppends) {
            group(
              ModNativeMonthRepository.legacyAppendParentId(append),
              ModNativeMonthRepository.legacyAppendDay(append),
            ).legacyAppends.add(append);
          }
          final orderedDays = days.entries.toList()
            ..sort((a, b) {
              final byDay = (b.key.$2 ?? '').compareTo(a.key.$2 ?? '');
              return byDay == 0
                  ? (a.key.$1 ?? '').compareTo(b.key.$1 ?? '')
                  : byDay;
            });
          return ListView(
            padding: const .all(12),
            children: [
              if (topics.isEmpty &&
                  data.appends.isEmpty &&
                  data.legacyAppends.isEmpty)
                ListTile(title: Text(text.longRecycleEmpty)),
              if (topics.isNotEmpty) ...[
                ListTile(title: Text(text.longRecycleTopics)),
                for (final topic in topics)
                  ListTile(
                    key: ValueKey(topic.id),
                    dense: true,
                    title: Text(title(topic)),
                    trailing: TextButton(
                      onPressed: _restoring
                          ? null
                          : () => _restore(() async {
                              if (!await repository.restoreTopic(topic)) {
                                throw const ModMonthStoreException(
                                  'stale_revision',
                                );
                              }
                            }),
                      child: Text(text.restore),
                    ),
                  ),
              ],
              if (orderedDays.isNotEmpty) ...[
                ListTile(title: Text(text.longRecycleAppends)),
                for (final group in orderedDays) ...[
                  if (group.key.$2 case final day?)
                    ListTile(
                      dense: true,
                      title: Text(day),
                      subtitle: Text(title(data.topics[group.key.$1])),
                      trailing: TextButton(
                        onPressed:
                            _restoring ||
                                data.topics[group.key.$1]?.show != true
                            ? null
                            : () => _restoreDay(
                                data.topics[group.key.$1]!,
                                day,
                                group.value,
                              ),
                        child: Text(text.longRecycleRestoreDay),
                      ),
                    ),
                  for (final append in group.value.appends)
                    ListTile(
                      key: ValueKey(append.blockId),
                      dense: true,
                      title: Text(title(data.topics[append.topicId])),
                      subtitle: Text(
                        [
                          _when(
                            append.occurredAtMs,
                            append.dayKey ?? append.monthKey,
                          ),
                          if (data.topics[append.topicId]?.show == false)
                            text.longRecycleNeedsParent,
                          if (!data.topics.containsKey(append.topicId))
                            text.longRecycleMissingParent,
                        ].join('\n'),
                      ),
                      trailing: TextButton(
                        onPressed:
                            _restoring ||
                                data.topics[append.topicId]?.show != true
                            ? null
                            : () => _restore(
                                () async {
                                  await repository.restoreAppend(append);
                                },
                                topic: data.topics[append.topicId],
                                day: append.dayKey,
                                entry: (id: append.blockId, legacy: false),
                              ),
                        child: Text(text.restore),
                      ),
                    ),
                  for (final append in group.value.legacyAppends)
                    _legacyRow(append, data.topics),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
