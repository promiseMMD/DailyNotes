import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../../home/mod_month_native.dart';
import '../../home/mod_month_store.dart';
import '../data/daily_notes_store.dart';
import '../notes/rich_note_editor_page.dart';
import 'long_record_recycle_page.dart';

enum _RecycleFilter { all, diaries, notes, longRecords, topics }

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

  Widget _noteDetails(DailyNote note, {bool compact = true}) {
    final t = context.l10n;
    final path = note.folderId == null
        ? t.dailynotes.uncategorized
        : widget.store.folderPathSnapshot(note.folderId)?.path ??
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
        Text(
          '${t.dailynotesNavigation.archiveNotes} · $path',
          maxLines: compact ? 2 : null,
          overflow: compact ? TextOverflow.ellipsis : TextOverflow.visible,
        ),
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
    final open = await showDialog<bool>(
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
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(text.recycleDone),
          ),
          if (!archived)
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(t.editor.toolbar.open),
            ),
        ],
      ),
    );
    if (open != true || !mounted) return;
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
        builder: (_) => RichNoteEditorPage(store: store, note: current),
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
    setState(() => _restoring = true);
    final text = context.l10n.dailynotesNavigation;
    final failures = <(String, String)>[];
    final notices = <String>[];
    for (final (index, note) in selected.indexed) {
      try {
        final report = await widget.store.restoreNote(
          note.id,
          expectedRevision: note.storageRevision!,
        );
        if (report != null) {
          notices.add(_notice(report, position: index + 1));
        }
      } on DailyNoteRevisionConflict {
        failures.add((note.title, text.recycleRevisionConflict));
      } on DailyNoteRestoreFolderConflict {
        failures.add((note.title, text.recycleFolderConflict));
      } catch (_) {
        failures.add((note.title, text.restoreFailed));
      }
    }
    if (!mounted) return;
    setState(() {
      _restoring = false;
      _selectedNotes.clear();
    });
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
              for (final notice in notices)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(notice),
                ),
              for (final (title, reason) in failures)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${title.isEmpty ? text.untitled : title}\n$reason',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(text.recycleDone),
          ),
        ],
      ),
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
          title: Text(
            title.isEmpty ? text.untitled : title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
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
                              _selectedNotes.clear();
                              if (!_canManageNotes) _managing = false;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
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
              if (_filter == .topics && topics.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: Text(context.l10n.diary.recycleEmpty)),
                ),
              for (final topic in topics)
                deleted(
                  ('topic', topic.id),
                  topic.title,
                  Text(text.topics),
                  () async {
                    final result = await store.restoreTopicWithResult(topic.id);
                    if (!context.mounted) return;
                    final message = [
                      if (result.movedToRoot) text.recycleTopicRestoredToRoot,
                      if (result.pendingNotes > 0)
                        text.recycleTopicPendingNotes(count: result.pendingNotes),
                    ].join('\n');
                    if (message.isEmpty) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(message)),
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}
