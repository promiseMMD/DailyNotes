import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../../home/mod_continuous.dart' show ModDiary;
import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart' show topicDisplayCodes;
import '../notes/rich_note_editor_page.dart';
import '../todos/todo_editor_page.dart';
import 'recent_visits.dart';

typedef _DiaryVisits = ({Map<String, Diary> entries, bool hadError});

class DailyNotesRecentPage extends StatefulWidget {
  const DailyNotesRecentPage({
    super.key,
    required this.store,
    required this.diaries,
    required this.history,
  });

  final DailyNotesStore store;
  final DiaryRepository diaries;
  final RecentVisits history;

  @override
  State<DailyNotesRecentPage> createState() => _DailyNotesRecentPageState();
}

class _DailyNotesRecentPageState extends State<DailyNotesRecentPage> {
  late StreamSubscription<DiaryEvent> _diaryChanges;
  late StreamSubscription<void> _archiveChanges;
  late List<RecentVisit> _visits;
  late Set<String> _diaryIds;
  late Future<_DiaryVisits> _diaries;
  bool _checkingRecord = false;

  @override
  void initState() {
    super.initState();
    _resetReads();
    widget.history.changes.addListener(_historyChanged);
    _listenToDiaries();
  }

  void _listenToDiaries() {
    _diaryChanges = widget.diaries.diaryEvents.listen((_) => _refresh());
    _archiveChanges = widget.diaries.diaryArchiveChanges.listen(
      (_) => _refresh(),
    );
  }

  @override
  void didUpdateWidget(covariant DailyNotesRecentPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.history != widget.history) {
      oldWidget.history.changes.removeListener(_historyChanged);
      widget.history.changes.addListener(_historyChanged);
    }
    if (oldWidget.diaries != widget.diaries) {
      unawaited(_diaryChanges.cancel());
      unawaited(_archiveChanges.cancel());
      _listenToDiaries();
    }
    if (oldWidget.diaries != widget.diaries ||
        oldWidget.history != widget.history) {
      _resetReads();
    }
  }

  Set<String> _visitedDiaries(List<RecentVisit> visits) => {
    for (final visit in visits)
      if (visit.kind == RecentRecordKind.diary) visit.id,
  };

  void _resetReads() {
    _visits = widget.history.read();
    _diaryIds = _visitedDiaries(_visits);
    _diaries = _loadDiaries(_diaryIds);
  }

  void _historyChanged() {
    if (!mounted) return;
    final visits = widget.history.read();
    final ids = _visitedDiaries(visits);
    setState(() {
      _visits = visits;
      if (!setEquals(ids, _diaryIds)) {
        _diaryIds = ids;
        _diaries = _loadDiaries(ids);
      }
    });
  }

  void _refresh() {
    if (!mounted) return;
    final next = _loadDiaries(_diaryIds);
    setState(() {
      _diaries = next;
    });
  }

  @override
  void dispose() {
    widget.history.changes.removeListener(_historyChanged);
    unawaited(_diaryChanges.cancel());
    unawaited(_archiveChanges.cancel());
    super.dispose();
  }

  Future<_DiaryVisits> _loadDiaries(Set<String> ids) async {
    final repository = widget.diaries;
    var hadError = false;
    final entries = await Future.wait(
      ids.map((id) async {
        try {
          return await repository.getActiveOrdinaryDiary(id);
        } catch (_) {
          hadError = true;
          return null;
        }
      }),
    );
    return (
      entries: {
        for (final diary in entries.whereType<Diary>())
          if (diary.show && !ModDiary.hideFromOrdinaryList(diary))
            diary.id: diary,
      },
      hadError: hadError,
    );
  }

  Future<void> _openStoredRecord(RecentVisit visit) async {
    if (_checkingRecord) return;
    final store = widget.store;
    final repository = widget.diaries;
    Diary? currentDiary;
    _checkingRecord = true;
    try {
      // Another store can remove the record without notifying this list.
      if (visit.kind == RecentRecordKind.diary) {
        currentDiary = await repository.getActiveOrdinaryDiary(visit.id);
      } else {
        await store.refresh();
      }
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.storeOpenFailed)),
        );
      }
      return;
    } finally {
      _checkingRecord = false;
    }
    if (!mounted ||
        widget.store != store ||
        widget.diaries != repository ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    WidgetBuilder? editor;
    switch (visit.kind) {
      case RecentRecordKind.note:
        final note = store.unarchivedNotes
            .where((n) => n.id == visit.id)
            .firstOrNull;
        if (note != null) {
          editor = (_) => RichNoteEditorPage(
            store: store,
            note: note,
            browseLocations: true,
          );
        }
      case RecentRecordKind.task:
        final task = store.tasks.where((t) => t.id == visit.id).firstOrNull;
        if (task != null) {
          editor = (_) => DailyNotesTodoEditorPage(store: store, task: task);
        }
      case RecentRecordKind.diary:
        if (currentDiary?.id == visit.id) {
          await DiaryRoute(diaryId: visit.id).push<void>(context);
          return;
        }
        _refresh();
    }
    if (editor == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.dailynotesNavigation.recycleRevisionConflict,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: editor));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(t.dailynotesNavigation.recent)),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => FutureBuilder(
          future: _diaries,
          builder: (context, snapshot) => _list(context, snapshot),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, AsyncSnapshot<_DiaryVisits> snapshot) {
    final t = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final visits = _visits.toList()..sort((a, b) => b.at.compareTo(a.at));
    final diaries = snapshot.data?.entries ?? const <String, Diary>{};
    final refreshing = snapshot.connectionState != ConnectionState.done;
    final notes = {
      for (final note in widget.store.unarchivedNotes) note.id: note,
    };
    final tasks = {for (final task in widget.store.tasks) task.id: task};
    String displayTitle(String title) =>
        title.trim().isEmpty ? t.common.untitled : title;
    // Only visible visits of the same kind compete for a display name.
    // Codes are presentation hints. Opening still uses the full visit key.
    final names = <RecentRecordKind, Map<String, String>>{};
    for (final visit in visits) {
      final title = switch (visit.kind) {
        RecentRecordKind.diary => diaries[visit.id]?.title,
        RecentRecordKind.note => notes[visit.id]?.title,
        RecentRecordKind.task => tasks[visit.id]?.title,
      };
      if (title == null) continue;
      (names[visit.kind] ??= {})[visit.id] = displayTitle(title).trim();
    }
    final codes = names.map(
      (kind, titles) => MapEntry(kind, topicDisplayCodes(titles)),
    );
    final rows = <Widget>[];
    DateTime? previousDay;

    for (final visit in visits) {
      final diary = diaries[visit.id];
      final note = notes[visit.id];
      final task = tasks[visit.id];
      final (
        String title,
        String label,
        IconData icon,
        VoidCallback? open,
      ) = switch (visit.kind) {
        RecentRecordKind.diary when diary != null => (
          diary.title,
          t.dailynotesNavigation.diaries,
          LucideIcons.bookOpen,
          () => _openStoredRecord(visit),
        ),
        RecentRecordKind.note when note != null => (
          note.title,
          t.dailynotesNavigation.notes,
          LucideIcons.notebookPen,
          () => _openStoredRecord(visit),
        ),
        RecentRecordKind.task when task != null => (
          task.title,
          t.dailynotes.todosTitle,
          LucideIcons.listTodo,
          () => _openStoredRecord(visit),
        ),
        _ => ('', '', LucideIcons.history, null),
      };

      final at = visit.at.toLocal();
      final day = DateTime(at.year, at.month, at.day);
      if (open == null) continue;
      if (day != previousDay) {
        rows.add(
          Padding(
            key: ValueKey(day),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              dates.formatFullDate(day),
              style: context.theme.typography.titleSmall.emphasized.onSurface,
            ),
          ),
        );
        previousDay = day;
      }
      final name = displayTitle(title);
      final code = codes[visit.kind]?[visit.id];
      rows.add(
        ListTile(
          key: ValueKey((visit.kind, visit.id)),
          leading: Icon(icon),
          title: Text(name),
          subtitle: code == null
              ? Text(label)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(spacing: 8, children: [Text(label), Text('#$code')]),
                    if (visit.kind == RecentRecordKind.note && note != null)
                      if (widget.store.folderPathSnapshot(note.folderId)
                          case final folder?)
                        Text(folder.locationLabel(t.dailynotes.uncategorized)),
                    if (visit.kind == RecentRecordKind.task &&
                        task != null) ...[
                      Text(task.listName),
                      Text(
                        task.dueAt == null
                            ? t.dailynotes.noDate
                            : '${t.dailynotes.dueDate} · ${dates.formatCompactDate(task.dueAt!)}',
                      ),
                    ],
                    if (visit.kind == RecentRecordKind.diary && diary != null)
                      Text(dates.formatCompactDate(diary.time.toLocal())),
                  ],
                ),
          trailing: const Icon(LucideIcons.chevronRight),
          onTap: refreshing && visit.kind == RecentRecordKind.diary
              ? null
              : open,
        ),
      );
    }
    if (snapshot.hasError || snapshot.data?.hadError == true) {
      rows.insert(
        0,
        ListTile(
          key: const ValueKey('recent-diary-read-error'),
          title: Text(t.dailynotesNavigation.recentDiaryReadFailed),
          trailing: TextButton(
            onPressed: refreshing ? null : _refresh,
            child: Text(t.dailynotes.retry),
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Center(
        child: snapshot.connectionState != ConnectionState.done
            ? const CircularProgressIndicator()
            : Text(t.dailynotesNavigation.recentEmpty),
      );
    }
    final indexByKey = {
      for (var index = 0; index < rows.length; index++) rows[index].key: index,
    };
    return ListView.builder(
      key: const PageStorageKey('recent-visits'),
      padding: EdgeInsets.only(
        bottom: 16 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: rows.length,
      findChildIndexCallback: (key) => indexByKey[key],
      itemBuilder: (_, index) => rows[index],
    );
  }
}
