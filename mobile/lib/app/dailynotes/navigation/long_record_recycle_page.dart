import 'package:moodiary_diary/moodiary_diary.dart'
    show RestoreBatchIssue, showRestoreBatchResult;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../../home/long_record_identity.dart';
import '../../home/long_record_impact_page.dart';
import '../../home/mod_continuous.dart' show ModDiary;
import '../../home/mod_month_native.dart';
import '../../home/mod_month_order.dart' show modValidArchiveDay;
import '../../home/mod_month_store.dart';
import '../../home/mod_period_reader.dart';
import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart' show topicDisplayCodes;

part 'long_record_restore_batch.dart';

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

// Recheck and locate a blocked entry by its original snapshot.
typedef _BlockedEntry = ({ModTrashedAppend? native, Diary? legacy});

String _failureText(String code, Translations translations) {
  final text = translations.dailynotesNavigation;
  return switch (code) {
    'topic_not_available' => text.longRecycleNeedsParent,
    'stale_revision' || 'invalid_day_selection' => text.recycleRevisionConflict,
    _ => text.restoreFailed,
  };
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

typedef _DayGroup = MapEntry<(String?, String?), _RecycleDay>;

List<_DayGroup> _orderedDays(_LongRecycleSnapshot data) {
  final days = <(String?, String?), _RecycleDay>{};
  _RecycleDay group(String? topic, String? day) =>
      days.putIfAbsent((topic, day), () => (appends: [], legacyAppends: []));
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
      return byDay == 0 ? (a.key.$1 ?? '').compareTo(b.key.$1 ?? '') : byDay;
    });
  return orderedDays;
}

Map<String, String> _topicLabels(_LongRecycleSnapshot data, Translations t) {
  String title(Diary topic) =>
      topic.title.isEmpty ? t.dailynotesNavigation.untitled : topic.title;
  // A restored namesake can leave the bin between two selections.
  // Keep the same display codes while both records exist.
  final codes = topicDisplayCodes({
    for (final topic in data.topics.values) topic.id: title(topic),
  });
  String label(Diary topic) {
    final code = codes[topic.id];
    return code == null ? title(topic) : '${title(topic)} · #$code';
  }

  return {for (final topic in data.topics.values) topic.id: label(topic)};
}

class _LongRecordRecyclePageState extends State<LongRecordRecyclePage> {
  late Future<_LongRecycleSnapshot> _snapshot = _load();
  var _restoring = false;
  _BlockedEntry? _resume;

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

  Future<void> _manage() async {
    if (_restoring) return;
    final snapshot = _snapshot;
    final _LongRecycleSnapshot data;
    try {
      data = await snapshot;
    } catch (_) {
      return; // The bin already shows the read error and refresh action.
    }
    if (!mounted ||
        _restoring ||
        snapshot != _snapshot ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final labels = _topicLabels(data, context.l10n);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _LongRestoreManager(
          repository: widget.repository,
          topics: data.topics,
          labels: labels,
          groups: _orderedDays(data),
        ),
      ),
    );
    if (mounted && changed == true) _refresh();
  }

  void _refresh() {
    setState(() {
      _resume = null;
      _snapshot = _load();
    });
  }

  void _reloadAfterRestore({_BlockedEntry? resume}) {
    setState(() {
      _resume = resume;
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
              for (final (index, append) in selection.appends.indexed)
                Text('#${index + 1} · ${_when(append.occurredAtMs, day)}'),
              for (final (index, append) in selection.legacyAppends.indexed)
                Text(
                  [
                    '#${selection.appends.length + index + 1}',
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
    final positions = <ModAppendIdentity, int>{
      for (final (i, item) in selection.appends.indexed)
        (id: item.blockId, legacy: false): i + 1,
      for (final (i, item) in selection.legacyAppends.indexed)
        (id: item.id, legacy: true): selection.appends.length + i + 1,
    };
    final restored = <ModAppendIdentity>{};
    final failures =
        <ModAppendIdentity, RestoreBatchIssue<ModAppendIdentity>>{};
    Set<ModAppendIdentity>? retry;
    do {
      final chosen = retry;
      bool included(ModAppendIdentity id) =>
          chosen == null ||
          (chosen.contains(id) && failures[id]?.retryable == true);
      final ModDayRestoreResult result;
      try {
        result = await widget.repository.restoreDay(
          topicId: topic.id,
          dayKey: day,
          appends: [
            for (final item in selection.appends)
              if (included((id: item.blockId, legacy: false))) item,
          ],
          legacyAppends: [
            for (final item in selection.legacyAppends)
              if (included((id: item.id, legacy: true))) item,
          ],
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
      if (ModalRoute.of(context)?.isCurrent != true) return;
      restored.addAll(result.restoredEntries);
      for (final id in result.restoredEntries) {
        failures.remove(id);
      }
      for (final failure in result.failures) {
        final id = failure.identity;
        failures[id] = (
          id: id,
          label: [
            '#${positions[id]}',
            if (failure.title case final title? when title.isNotEmpty) title,
            _when(failure.occurredAtMs, day),
          ].join(' · '),
          reason: _failureText(failure.code, translations),
          retryable: failure.code == 'write_failed',
        );
      }
      final archived = widget.archiveStore.isLongRecordArchived(topic.id);
      final action = await showRestoreBatchResult<ModAppendIdentity>(
        context,
        scope: [
          topic.title.isEmpty ? text.untitled : topic.title,
          day,
          if (archived) translations.dailynotes.archiveSucceeded,
        ],
        restored: restored.length,
        failures: failures.values.toList(),
        allowRetry: chosen == null,
        openLabel: !archived && restored.isNotEmpty && modValidArchiveDay(day)
            ? translations.month.openDay
            : null,
      );
      if (!mounted || _restoring || action == null) return;
      if (action.open) {
        await _openRestored(topic.id, day, restored);
        return;
      }
      if (chosen != null || action.retry.isEmpty) return;
      retry = action.retry;
      setState(() => _restoring = true);
    } while (true);
  }

  Future<void> _showResult(
    Diary topic,
    String day,
    Set<ModAppendIdentity> restored,
  ) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final archived = widget.archiveStore.isLongRecordArchived(topic.id);
    final open = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.longRecycleRestored),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(topic.title.isEmpty ? text.untitled : topic.title),
              Text(day),
              if (archived) Text(t.dailynotes.archiveSucceeded),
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
    _BlockedEntry? resume,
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
    _reloadAfterRestore(resume: failure == null ? resume : null);
    if (failure == null && topic != null && day != null && entry != null) {
      await _showResult(topic, day, {entry});
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (failure != null && resume != null) messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(content: Text(failure ?? text.longRecycleRestored)),
    );
  }

  Future<void> _restoreTopic(Diary parent, {_BlockedEntry? from}) =>
      _restore(() async {
        final repository = widget.repository;
        // An entry may have changed or left the bin while the dialog was open.
        if (from != null) {
          final native = from.native;
          final legacy = from.legacy;
          final matches = native != null
              ? native.topicId == parent.id &&
                    (await repository.listTrashedAppends()).contains(native)
              : legacy != null &&
                    ModNativeMonthRepository.legacyAppendParentId(legacy) ==
                        parent.id &&
                    await repository.diaries.getDiaryByBusinessId(legacy.id) ==
                        legacy;
          if (!matches) throw const ModMonthStoreException('stale_revision');
        }
        if (!await repository.restoreTopic(parent)) {
          throw const ModMonthStoreException('stale_revision');
        }
      }, resume: from);

  Future<void> _viewParent(
    Diary parent,
    String label,
    String entryLabel,
    _BlockedEntry entry,
  ) async {
    if (_restoring || parent.show) return;
    final snapshot = _snapshot;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final restore = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(text.longRecycleViewParent),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: context.theme.typography.titleMedium.onSurface,
              ),
              Text(entryLabel),
              const SizedBox(height: 12),
              Text(text.longRecycleParentScope),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.common.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(text.longRecycleRestoreParent),
          ),
        ],
      ),
    );
    if (restore != true ||
        !mounted ||
        snapshot != _snapshot ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _restoreTopic(parent, from: entry);
  }

  ListTile _entryRow(Diary? parent, String label, _BlockedEntry entry) {
    final text = context.l10n.dailynotesNavigation;
    final native = entry.native;
    final legacy = entry.legacy;
    final id = native?.blockId ?? legacy!.id;
    final title = legacy == null
        ? label
        : legacy.title.isEmpty
        ? text.untitled
        : legacy.title;
    final time = native == null
        ? TimeFormat.listDateTime(legacy!.time)
        : _when(native.occurredAtMs, native.dayKey ?? native.monthKey);
    final blocked = parent != null && !parent.show;
    return ListTile(
      key: ValueKey(id),
      selected: _resume == entry && parent?.show == true,
      dense: true,
      onTap: blocked && !_restoring
          ? () => _viewParent(
              parent,
              label,
              legacy == null ? time : '$title · $time',
              entry,
            )
          : null,
      title: blocked
          ? Wrap(
              spacing: 10,
              children: [
                Text(title),
                Text(
                  text.longRecycleViewParent,
                  style: TextStyle(color: context.theme.colors.primary),
                ),
              ],
            )
          : Text(title),
      subtitle: Text(
        [
          if (legacy != null && parent != null) '$time · $label' else time,
          if (parent == null)
            text.longRecycleMissingParent
          else if (blocked)
            text.longRecycleNeedsParent,
        ].join('\n'),
      ),
      trailing: TextButton(
        onPressed: _restoring || parent?.show != true
            ? null
            : () => _restore(
                () async {
                  if (native != null) {
                    await widget.repository.restoreAppend(native);
                  } else {
                    await widget.repository.restoreLegacyAppend(legacy!);
                  }
                },
                topic: parent,
                day: native == null
                    ? ModNativeMonthRepository.legacyAppendDay(legacy!)
                    : native.dayKey,
                entry: (id: id, legacy: legacy != null),
              ),
        child: Text(text.restore),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    return Scaffold(
      appBar: AppBar(
        title: Text(text.longRecycle),
        actions: [
          TextButton(
            key: const Key('long-bin-manage'),
            onPressed: _restoring ? null : _manage,
            child: Text(text.recycleManage),
          ),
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
          final orderedDays = _orderedDays(data);
          final labels = _topicLabels(data, context.l10n);
          String label(Diary? topic) => labels[topic?.id] ?? text.untitled;

          final rows = <ListTile>[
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
                  title: Text(label(topic)),
                  subtitle: Text(context.l10n.month.impactTitle),
                  onTap: _restoring
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => LongRecordImpactPage(
                              topic: topic,
                              repository: widget.repository,
                              fromRecycleBin: true,
                            ),
                          ),
                        ),
                  trailing: TextButton(
                    onPressed: _restoring ? null : () => _restoreTopic(topic),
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
                    subtitle: Text(label(data.topics[group.key.$1])),
                    trailing: TextButton(
                      onPressed:
                          _restoring || data.topics[group.key.$1]?.show != true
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
                  _entryRow(
                    data.topics[append.topicId],
                    label(data.topics[append.topicId]),
                    (native: append, legacy: null),
                  ),
                for (final append in group.value.legacyAppends)
                  _entryRow(
                    data.topics[group.key.$1],
                    label(data.topics[group.key.$1]),
                    (native: null, legacy: append),
                  ),
              ],
            ],
          ];
          final index = rows.indexWhere((row) => row.selected);
          if (index < 0) {
            return ListView(padding: const .all(12), children: rows);
          }
          // Anchor the refreshed, variable-height list at the exact entry.
          // Earlier rows remain accessible by scrolling up in the same order.
          const start = ValueKey('resume-append');
          return CustomScrollView(
            center: start,
            anchor: 0.25,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                sliver: SliverList.builder(
                  itemCount: index,
                  itemBuilder: (_, i) => rows[index - i - 1],
                ),
              ),
              SliverPadding(
                key: start,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                sliver: SliverList.list(children: rows.sublist(index)),
              ),
            ],
          );
        },
      ),
    );
  }
}
