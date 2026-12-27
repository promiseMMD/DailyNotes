import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../../home/mod_month_native.dart';
import '../../home/mod_month_store.dart';
import '../data/daily_notes_store.dart';
import '../notes/notes_page.dart';
import '../notes/rich_note_editor_page.dart';
import 'long_record_recycle_page.dart';
import 'restored_note_topics_page.dart';

enum _RestoredNoteAction { open, topics }

enum _RecycleFilter { all, diaries, notes, longRecords, topics }

typedef _NoteRestoreFailure = ({String reason, bool retryable});

class DailyNotesRecyclePage extends StatefulWidget {
  final DailyNotesStore store;
  const DailyNotesRecyclePage({super.key, required this.store});

  @override
  State<DailyNotesRecyclePage> createState() => _DailyNotesRecyclePageState();
}

class _DailyNotesRecyclePageState extends State<DailyNotesRecyclePage> {
  var _filter = _RecycleFilter.all;
  bool get _canManageNotes =>
      _filter == .all || _filter == .notes;
  var _managing = false;
  var _restoring = false;
  final _selectedNotes = <String, DailyNote>{};
  final _singleRestores = <(String, String)>{};

  final _scroll = ScrollController();
  ({String id, TopicRestoreResult report})? _restoredTopic;
  bool _openingTopic = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _showRestoredTopic(String id, TopicRestoreResult report) async {
    if (!report.restored) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.dailynotesNavigation.recycleRevisionConflict,
          ),
        ),
      );
      return;
    }
    setState(() => _restoredTopic = (id: id, report: report));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _openTopic(String id) async {
    if (_openingTopic || _restoredTopic?.id != id) return;
    final store = widget.store;
    final t = context.l10n;
    setState(() => _openingTopic = true);
    try {
      await store.refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t.common.loadFailed)));
      }
      return;
    } finally {
      if (mounted) setState(() => _openingTopic = false);
    }
    if (!mounted ||
        _restoredTopic?.id != id ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (!store.topics.any((topic) => topic.id == id)) {
      setState(() => _restoredTopic = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t.dailynotesNavigation.recycleRevisionConflict)),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            DailyNotesNotesPage.manageTopics(store: store, initialTopicId: id),
      ),
    );
  }

  Widget _topicResult(
    KnowledgeTopic topic,
    String path,
    TopicRestoreResult report,
  ) {
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    return Card.filled(
      key: const Key('topic-restore-result'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text.longRecycleRestored,
              style: context.theme.typography.titleSmall.onSurface,
            ),
            Text(path),
            if (report.movedToRoot) Text(text.recycleTopicRestoredToRoot),
            if (report.skippedChildren > 0)
              Text(text.recycleTopicSkipped(count: report.skippedChildren)),
            if (report.pendingNotes > 0)
              Text(text.recycleTopicPendingNotes(count: report.pendingNotes)),
            if (report.missingNotes > 0)
              Text(text.recycleTopicMissingNotes(count: report.missingNotes)),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => setState(() => _restoredTopic = null),
                  child: Text(text.recycleDone),
                ),
                FilledButton(
                  onPressed: _openingTopic ? null : () => _openTopic(topic.id),
                  child: Text(t.editor.toolbar.open),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _topicTile(
    KnowledgeTopic topic,
    _RecycleTopics index,
    Future<void> Function()? restore,
  ) {
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final nested = index.children[topic.id] ?? const <KnowledgeTopic>[];
    final promoted = index.promoted[topic.id] ?? const <KnowledgeTopic>[];
    final path = index.path(topic);
    Future<void> preview() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(text.recycleTopicPreview),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(path),
              if (nested.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  text.recycleTopicIncluded,
                  style: context.theme.typography.titleSmall.onSurface,
                ),
                for (final child in index.descendants(topic))
                  Text(index.path(child)),
              ],
              if (promoted.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  text.recycleTopicPromoted,
                  style: context.theme.typography.titleSmall.onSurface,
                ),
                for (final child in promoted) Text(index.path(child)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(t.common.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(text.restore),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) await restore?.call();
    }

    Widget hint(String label, List<KnowledgeTopic> items) => Text(
      '$label · ${items.map((item) => item.title).join(text.recycleRestoreTopicListSeparator)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return ListTile(
      dense: true,
      leading: Tooltip(
        message: text.recycleTopicPreview,
        child: const Icon(LucideIcons.network),
      ),
      title: Text(topic.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(topic.parentId == null ? t.dailynotes.rootTopics : path),
          if (nested.isNotEmpty) hint(text.recycleTopicIncluded, nested),
          if (promoted.isNotEmpty) hint(text.recycleTopicPromoted, promoted),
        ],
      ),
      onTap: restore == null ? null : preview,
      trailing: TextButton(onPressed: restore, child: Text(text.restore)),
    );
  }

  Widget _noteDetails(
    DailyNote note, {
    bool compact = true,
    String? originalPath,
  }) {
    final t = context.l10n;
    final path =
        originalPath ??
        widget.store
            .folderPathSnapshot(note.folderId)
            ?.locationLabel(t.dailynotes.uncategorized) ??
        t.dailynotesNavigation.recycleFolderConflict;
    final excerpt = note.body
        .trim()
        .characters
        .take(80)
        .join()
        .replaceAll(RegExp(r'\s+'), ' ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${t.dailynotesNavigation.archiveNotes} · $path'),
        if (excerpt.isNotEmpty)
          Text(
            excerpt,
            maxLines: compact ? 1 : 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  Future<void> _showRestoredNote(String id, NoteRestoreNotice? notice) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final store = widget.store;
    final note = store.notes.where((item) => item.id == id).firstOrNull;
    if (note == null) return;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final archived = store.isNoteArchived(id);
    final linked = store.topicsForNote(id);
    final title = note.title.trim().isEmpty ? text.untitled : note.title;
    final action = await showDialog<_RestoredNoteAction>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(text.longRecycleRestored),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(notice == null ? title : _notice(notice)),
              const SizedBox(height: 8),
              _noteDetails(note, compact: false),
              if (archived) Text(t.dailynotes.archiveSucceeded),
              if (linked.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${text.topics} · ${t.dailynotes.linked} (${linked.length})',
                ),
                for (final topic in linked) Text(topic.title),
              ],
              if (!archived && (linked.isNotEmpty || notice != null))
                TextButton(
                  key: const Key('restored-note-topics'),
                  onPressed: () => Navigator.pop(dialog, _RestoredNoteAction.topics),
                  child: Text(LocaleSettings.currentLocale == AppLocale.en
                      ? 'View linked topics'
                      : '查看关联主题'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(text.recycleDone),
          ),
          if (!archived)
            TextButton(
              onPressed: () => Navigator.pop(dialog, _RestoredNoteAction.open),
              child: Text(t.editor.toolbar.open),
            ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    // Opening is a separate read. Never reopen the deleted snapshot, or
    // report a failed read as a failed restore after the transaction committed.
    try {
      await store.refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t.common.loadFailed)));
      }
      return;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final current = store.unarchivedNotes.where((n) => n.id == id).firstOrNull;
    if (current == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.recycleRevisionConflict)));
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => action == _RestoredNoteAction.topics
            ? RestoredNoteTopicsPage(store: store, noteId: current.id)
            : RichNoteEditorPage(store: store, note: current),
      ),
    );
  }

  String _notice(NoteRestoreNotice report, {int? position}) {
    final text = context.l10n.dailynotesNavigation;
    final title = report.title.isEmpty ? text.untitled : report.title;
    final names = report.trashed
        .map((name) => name.isEmpty ? text.untitled : name)
        .join(text.recycleRestoreTopicListSeparator);
    return [
      if (position == null)
        title
      else
        text.recycleRestoreSelectedNote(position: position, title: title),
      if (report.trashed.isNotEmpty)
        text.recycleRestoreTrashedTopicLinks(names: names),
      if (report.missing > 0)
        text.recycleRestoreMissingTopicLinks(count: report.missing),
    ].join('\n');
  }

  Future<void> _restoreSelected(List<DailyNote> visibleNotes) async {
    final selected = [
      for (final note in visibleNotes) ?_selectedNotes[note.id],
    ];
    if (_restoring || selected.isEmpty) return;
    final store = widget.store;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    // Keep the selection and its labels stable while restored items leave the list.
    final paths = {
      for (final note in selected)
        note.id:
            store
                .folderPathSnapshot(note.folderId)
                ?.locationLabel(t.dailynotes.uncategorized) ??
            t.dailynotes.batchMoveLocationUnknown,
    };
    final failures = <String, _NoteRestoreFailure>{};
    final notices = <String>[];
    var listReadFailed = false;

    Future<void> attempt({Set<String>? retryIds}) async {
      var needsRefresh = false;
      for (final (index, note) in selected.indexed) {
        if (retryIds != null &&
            (!retryIds.contains(note.id) ||
                failures[note.id]?.retryable != true)) {
          continue;
        }
        final NoteRestoreNotice? report;
        try {
          report = await store.restoreNote(
            note.id,
            expectedRevision: note.storageRevision!,
          );
        } catch (error) {
          final failure = switch (error) {
            DailyNoteRevisionConflict() => (
              reason: text.recycleRevisionConflict,
              retryable: false,
            ),
            DailyNoteRestoreFolderConflict() => (
              reason: text.recycleFolderConflict,
              retryable: false,
            ),
            _ => (reason: text.restoreFailed, retryable: true),
          };
          failures[note.id] = failure;
          if (!failure.retryable) needsRefresh = true;
          continue;
        }
        failures.remove(note.id);
        if (report != null && mounted) {
          notices.add(_notice(report, position: index + 1));
        }
      }
      // A rejected transaction leaves the old read model in place. Refresh
      // the bin separately without changing this batch's recorded outcomes.
      if (needsRefresh && mounted) {
        try {
          await store.refresh();
        } catch (_) {
          listReadFailed = true;
        }
      }
    }

    Future<Set<String>?> result({required bool allowRetry}) {
      final retryIds = <String>{};
      final canRetry =
          allowRetry &&
          !listReadFailed &&
          failures.values.any((f) => f.retryable);
      var submitted = false;
      return showDialog<Set<String>>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(text.recycleRestoreResult),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text.recycleRestoreCounts(
                      restored: selected.length - failures.length,
                      failed: failures.length,
                    ),
                  ),
                  if (listReadFailed) Text(t.common.loadFailed),
                  for (final notice in notices)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(notice),
                    ),
                  for (final (index, note) in selected.indexed)
                    if (failures[note.id] case final failure?)
                      _restoreFailureRow(
                        note,
                        index + 1,
                        paths[note.id]!,
                        failure.reason,
                        checked: retryIds.contains(note.id),
                        onChanged: canRetry && failure.retryable
                            ? (checked) => update(() {
                                if (checked == true) {
                                  retryIds.add(note.id);
                                } else {
                                  retryIds.remove(note.id);
                                }
                              })
                            : null,
                      ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(text.recycleDone),
              ),
              if (canRetry)
                TextButton(
                  onPressed: retryIds.isEmpty
                      ? null
                      : () {
                          if (submitted) return;
                          submitted = true;
                          Navigator.pop(dialog, Set<String>.of(retryIds));
                        },
                  child: Text(t.dailynotes.batchMoveRetrySelected),
                ),
            ],
          ),
        ),
      );
    }

    setState(() {
      _restoring = true;
      _selectedNotes.clear();
    });
    try {
      await attempt();
      if (!mounted) return;
      final retryIds = await result(allowRetry: true);
      if (retryIds == null || retryIds.isEmpty || !mounted) return;
      // Reuse the original revisions, including when a note was restored and
      // put back in the bin while this dialog was open.
      await attempt(retryIds: retryIds);
      if (mounted) await result(allowRetry: false);
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Widget _restoreFailureRow(
    DailyNote note,
    int position,
    String path,
    String reason, {
    required bool checked,
    required ValueChanged<bool?>? onChanged,
  }) {
    final text = context.l10n.dailynotesNavigation;
    final title = text.recycleRestoreSelectedNote(
      position: position,
      title: note.title.trim().isEmpty ? text.untitled : note.title,
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$title\n$reason'),
        _noteDetails(note, compact: false, originalPath: path),
      ],
    );
    if (onChanged == null) {
      return Padding(padding: const EdgeInsets.only(top: 12), child: details);
    }
    return CheckboxListTile(
      key: ValueKey('restore-retry-${note.id}'),
      contentPadding: EdgeInsets.zero,
      title: details,
      value: checked,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final store = widget.store;
    Future<void> restore<T>(
      (String, String) key,
      Future<T> Function() action,
      Future<void> Function(T)? onRestored,
    ) async {
      if (_singleRestores.contains(key)) return;
      setState(() => _singleRestores.add(key));
      String? reason;
      late final T result;
      try {
        result = await action();
      } catch (error) {
        reason = switch (error) {
          DailyNoteRevisionConflict() => text.recycleRevisionConflict,
          DailyNoteRestoreFolderConflict() => text.recycleFolderConflict,
          _ => text.restoreCheckAfterFailure,
        };
      } finally {
        if (mounted) setState(() => _singleRestores.remove(key));
      }
      if (!context.mounted) return;
      if (reason == null) {
        await onRestored?.call(result);
        return;
      }
      final message = reason;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(text.restoreFailed),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.l10n.common.cancel),
            ),
          ],
        ),
      );
    }

    Widget deleted<T>(
      (String, String) key,
      String title,
      Widget details,
      Future<T> Function() action, {
      Future<void> Function(T)? onRestored,
    }) =>
        ListTile(
          dense: true,
          title: Text(title.isEmpty ? text.untitled : title),
          subtitle: details,
          trailing: TextButton(
            onPressed: _singleRestores.contains(key)
                ? null
                : () => restore(key, action, onRestored),
            child: Text(text.restore),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(text.recycle),
        actions: [
          if (_canManageNotes)
            TextButton(
              onPressed: _restoring
                  ? null
                  : () => setState(() {
                      _managing = !_managing;
                      _selectedNotes.clear();
                    }),
              child: Text(_managing ? text.recycleDone : text.recycleManage),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final showDiaries = !_managing &&
              (_filter == .all || _filter == .diaries);
          final showNotes = _canManageNotes;
          final showOther = !_managing && _filter == .all;
          final showLongRecords = showOther || _filter == .longRecords;
          final showTopics = showOther || _filter == .topics;
          final notes = showNotes ? store.deletedNotes : const <DailyNote>[];
          final tasks = showOther ? store.deletedTasks : const <DailyTask>[];
          final topics = showTopics
              ? store.deletedTopics
              : const <KnowledgeTopic>[];
          final index = _RecycleTopics(
            showTopics && (topics.isNotEmpty || _restoredTopic != null)
                ? store.topics
                : const [],
            topics,
          );
          final restored = index.byId[_restoredTopic?.id];
          final showResult = restored != null && restored.deletedAt == null;
          final selectedCount = notes
              .where((note) => _selectedNotes.containsKey(note.id))
              .length;
          final allSelected = notes.isNotEmpty && selectedCount == notes.length;
          final labels = {
            _RecycleFilter.all: text.recycleAll,
            _RecycleFilter.diaries: text.archiveDiary,
            _RecycleFilter.notes: text.archiveNotes,
            _RecycleFilter.longRecords: text.archiveLongRecords,
            _RecycleFilter.topics: text.topics,
          };
          return ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(12),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in labels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _filter == entry.key,
                      onSelected: _restoring
                          ? null
                          : (_) => setState(() {
                              if (_filter == entry.key) return;
                              _filter = entry.key;
                              _restoredTopic = null;
                              _selectedNotes.clear();
                              if (!_canManageNotes) _managing = false;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (showResult)
                _topicResult(
                  restored,
                  index.path(restored),
                  _restoredTopic!.report,
                ),
              if (_managing) ...[
                Text(
                  text.recycleManageNotes,
                  style: context.theme.typography.bodySmall.onSurfaceVariant,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _restoring || notes.isEmpty
                          ? null
                          : () => setState(() {
                              if (allSelected) {
                                _selectedNotes.clear();
                              } else {
                                for (final note in notes) {
                                  _selectedNotes.putIfAbsent(
                                    note.id,
                                    () => note,
                                  );
                                }
                              }
                            }),
                      child: Text(
                        allSelected
                            ? text.recycleDeselectAll
                            : text.recycleSelectAll,
                      ),
                    ),
                    FilledButton(
                      onPressed: _restoring || selectedCount == 0
                          ? null
                          : () => _restoreSelected(notes),
                      child: Text(
                        _restoring
                            ? text.recycleRestoring
                            : text.recycleRestoreSelected(count: selectedCount),
                      ),
                    ),
                  ],
                ),
              ],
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
              if (showLongRecords)
                Card.filled(
                  child: ListTile(
                    dense: true,
                    leading: const Icon(LucideIcons.notebookPen),
                    title: Text(text.longRecycle),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => LongRecordRecyclePage(
                          archiveStore: store,
                          repository: ModNativeMonthRepository(
                            store: ModMonthStore(store.database),
                            diaries: getIt<DiaryRepository>(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (showNotes) ...[
                if (!_managing)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      text.recycleScope,
                      style:
                          context.theme.typography.bodySmall.onSurfaceVariant,
                    ),
                  ),
                if (!showResult &&
                    notes.isEmpty &&
                    tasks.isEmpty &&
                    topics.isEmpty)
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
                if (_managing)
                  CheckboxListTile(
                    dense: true,
                    title: Text(
                      note.title.isEmpty ? text.untitled : note.title,
                    ),
                    subtitle: _noteDetails(note),
                    value: _selectedNotes.containsKey(note.id),
                    onChanged: _restoring
                        ? null
                        : (checked) => setState(() {
                            if (checked == true) {
                              _selectedNotes[note.id] = note;
                            } else {
                              _selectedNotes.remove(note.id);
                            }
                          }),
                  )
                else
                  deleted(
                    ('note', note.id),
                    note.title,
                    _noteDetails(note),
                    () => store.restoreNote(note.id),
                    onRestored: (report) => _showRestoredNote(note.id, report),
                  ),
              for (final task in tasks)
                deleted(
                  ('task', task.id),
                  task.title,
                  Text(context.l10n.dailynotes.todosTitle),
                  () => store.restoreTask(task.id),
                ),
              if (!showResult && _filter == .topics && topics.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: Text(context.l10n.diary.recycleEmpty)),
                ),
              for (final topic in topics)
                _topicTile(
                  topic,
                  index,
                  _singleRestores.contains(('topic', topic.id))
                      ? null
                      : () => restore(
                          ('topic', topic.id),
                          () => store.restoreTopicWithResult(topic.id),
                          (report) => _showRestoredTopic(topic.id, report),
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Only the descendants from this deletion are restored together.
class _RecycleTopics {
  final byId = <String, KnowledgeTopic>{};
  final children = <String, List<KnowledgeTopic>>{};
  final promoted = <String, List<KnowledgeTopic>>{};

  _RecycleTopics(List<KnowledgeTopic> live, List<KnowledgeTopic> deleted) {
    for (final topic in live) {
      byId[topic.id] = topic;
      if (topic.promotedBy case final id?) {
        (promoted[id] ??= []).add(topic);
      }
    }
    for (final topic in deleted) {
      byId[topic.id] = topic;
    }
    for (final topic in deleted) {
      final parent = byId[topic.parentId];
      if (parent != null &&
          parent.deletedAt != null &&
          parent.deletionGroup == topic.deletionGroup) {
        (children[parent.id] ??= []).add(topic);
      }
    }
  }

  String path(KnowledgeTopic topic) {
    final parts = <String>[];
    final seen = <String>{};
    KnowledgeTopic? node = topic;
    while (node != null && seen.add(node.id)) {
      parts.add(node.title);
      if (node.parentId == null) return parts.reversed.join(' / ');
      node = byId[node.parentId];
    }
    return ['…', ...parts.reversed].join(' / ');
  }

  Iterable<KnowledgeTopic> descendants(KnowledgeTopic topic) sync* {
    final seen = {topic.id};
    final stack = <KnowledgeTopic>[...?children[topic.id]?.reversed];
    while (stack.isNotEmpty) {
      final next = stack.removeLast();
      if (!seen.add(next.id)) continue;
      yield next;
      if (children[next.id] case final nested?) stack.addAll(nested.reversed);
    }
  }
}
