import 'dart:async';

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../data/folder_alias.dart';
import 'appflowy_preview_page.dart';
import 'batch_move_conflicts_page.dart';
import 'folder_pinyin_match.dart';
import 'knowledge_topic_path.dart';
import 'note_card.dart';
import 'pending_link_conflicts_page.dart';
import 'rich_note_editor_page.dart';

export 'note_card.dart' show DailyNoteCard;

class DailyNotesNotesPage extends StatefulWidget {
  const DailyNotesNotesPage({
    super.key,
    required this.store,
    this.builtInFolderAliases = const <String, List<String>>{},
    this.userFolderAliases = const <String, List<String>>{},
  }) : manageTopics = false,
       initialTopicId = null;

  const DailyNotesNotesPage.manageTopics({
    super.key,
    required this.store,
    this.initialTopicId,
  }) : manageTopics = true,
       builtInFolderAliases = const <String, List<String>>{},
       userFolderAliases = const <String, List<String>>{};

  final bool manageTopics;
  final String? initialTopicId;

  /// Explicit folder aliases (alias -> folder IDs) used only by the plain
  /// notes page folder-tree search. Empty by default; never persisted here.
  final Map<String, List<String>> builtInFolderAliases;
  final Map<String, List<String>> userFolderAliases;

  final DailyNotesStore store;

  @override
  DailyNotesNotesPageState createState() => DailyNotesNotesPageState();
}

/// A stable page key lets the existing circular shell action create in context.
class DailyNotesNotesPageState extends State<DailyNotesNotesPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  String? _folderId;
  bool _allNotes = true;
  bool _noteSearchOpen = false;
  bool _managingFolder = false;
  bool _linkingNotes = false;
  final _noteSearch = TextEditingController();
  final List<String> _topicPath = [];

  bool get isKnowledgeContext => _tabs.index == 1;
  String? get currentTopicId => _topicPath.lastOrNull;

  @override
  void initState() {
    super.initState();
    if (widget.initialTopicId case final id?) _topicPath.add(id);
    _tabs = TabController(
      length: 2,
      initialIndex: widget.manageTopics ? 1 : 0,
      vsync: this,
    );
    _tabs.addListener(_contextChanged);
  }

  void _contextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tabs.removeListener(_contextChanged);
    _tabs.dispose();
    _noteSearch.dispose();
    super.dispose();
  }

  Future<void> createInCurrentContext() async {
    if (isKnowledgeContext) {
      await _createTopic();
    } else {
      await _openNote();
    }
  }

  void _openCard(String id, {String? topicId}) {
    if (topicId != null && currentTopicId != topicId) return;
    final candidates = topicId == null
        ? widget.store.unarchivedNotes
        : widget.store.unarchivedNotesForTopic(topicId);
    final current = candidates.where((note) => note.id == id).firstOrNull;
    if (current != null) _openNote(current);
  }

  Future<void> _openNote([DailyNote? note]) async {
    // Capture the destination on the tap, before the route builder can run
    // against a refreshed list or a different selection.
    final id = _folderId;
    final destination = note == null && id != null
        ? widget.store.folderPathSnapshot(id)
        : null;
    if (note == null && id != null && destination == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dailynotes.moveTargetChanged)),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      _noteRoute(
        note,
        initialFolder: destination,
        onOpenLinkedTopic: _openLinkedTopic,
      ),
    );
  }

  void _openLinkedTopic(String noteId, String topicId) {
    if (!mounted) return;
    final store = widget.store;
    final branch = knowledgeTopicBranch({
      for (final topic in store.topics) topic.id: topic,
    }, topicId);
    if (branch.isEmpty ||
        !store.unarchivedNotesForTopic(topicId).any((n) => n.id == noteId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dailynotes.topicPathUnavailable)),
      );
      return;
    }
    setState(() {
      _topicPath
        ..clear()
        ..addAll(branch.map((topic) => topic.id));
    });
    _tabs.index = 1;
  }

  MaterialPageRoute<void> _noteRoute(
    DailyNote? note, {
    DailyFolderPathSnapshot? initialFolder,
    void Function(String noteId, String topicId)? onOpenLinkedTopic,
  }) => MaterialPageRoute<void>(
    builder: (_) => RichNoteEditorPage(
      browseLocations: true,
      store: widget.store,
      note: note,
      initialFolder: initialFolder,
      onOpenLinkedTopic: onOpenLinkedTopic,
    ),
  );

  void _error() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.dailynotes.saveFailed)));
  }

  Future<void> _createFolder({String? parentId}) =>
      _createFolderIn(context, widget.store, parentId: parentId);

  Future<void> _createTopic() {
    final parentId = currentTopicId;
    final store = widget.store;
    final t = context.l10n.dailynotes;
    return _showNameSaveDialog(
      context,
      title: parentId == null ? t.newTopic : t.newSubtopic,
      // Keep the displayed destination and the write bound to the same ID.
      subtitle: parentId == null
          ? null
          : ListenableBuilder(
              listenable: store,
              builder: (context, _) {
                final paths = knowledgeTopicPaths({
                  for (final topic in store.topics) topic.id: topic,
                });
                final path = paths[parentId];
                final code = topicDisplayCodes(paths)[parentId];
                return Text(
                  path == null
                      ? t.topicPathUnavailable
                      : [path, if (code != null) '#$code'].join(' · '),
                  style: context.theme.typography.bodyMedium.onSurfaceVariant,
                );
              },
            ),
      save: (name) async {
        await store.createTopic(name, parentId: parentId);
      },
    );
  }

  Future<void> _browseFolders() async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _FolderBrowser(
          store: widget.store,
          onCreate: _createFolder,
          builtInFolderAliases: widget.builtInFolderAliases,
          userFolderAliases: widget.userFolderAliases,
        ),
      ),
    );
    if (selected != null && mounted) {
      _showFolder(selected.isEmpty ? null : selected);
    }
  }

  void _setNoteSearch(bool open) {
    setState(() {
      _noteSearchOpen = open;
      if (!open) _noteSearch.clear();
    });
  }

  void _showAllNotes() {
    setState(() {
      _allNotes = true;
      _folderId = null;
    });
  }

  void _showFolder(String? id) {
    setState(() {
      // Cross-folder search would otherwise hide the chosen folder's notes.
      _noteSearchOpen = false;
      _noteSearch.clear();
      _folderId = id;
      _allNotes = false;
    });
  }

  void _openRecentFolder(String noteId, DailyFolderPathSnapshot shown) {
    final store = widget.store;
    final note = store.unarchivedNotes
        .where((n) => n.id == noteId)
        .firstOrNull;
    if (note == null ||
        !shown.matches(store.folderPathSnapshot(note.folderId))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.dailynotes.promotedFolderUnavailable),
        ),
      );
      return;
    }
    _showFolder(shown.folderId);
  }

  void _reconcileTopicPath(Map<String, KnowledgeTopic> topics) {
    if (_topicPath.isEmpty) return;
    // A surviving topic may have been promoted or reattached on restore.
    final id = _topicPath.reversed.where(topics.containsKey).firstOrNull;
    final branch = knowledgeTopicBranch(topics, id);
    _topicPath
      ..clear()
      ..addAll(branch.map((topic) => topic.id));
  }

  void _returnToTopic(String? id) {
    final index = id == null ? -1 : _topicPath.indexOf(id);
    if (id != null && index < 0) return;
    setState(() => _topicPath.removeRange(index + 1, _topicPath.length));
  }

  Future<void> _openTopicPath() async {
    final current = currentTopicId;
    if (current == null) return;
    final store = widget.store;
    final result = await showModalBottomSheet<({String? id})>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          void select(String? id) {
            if (ModalRoute.of(sheet)?.isCurrent == true) {
              Navigator.pop(sheet, (id: id));
            }
          }

          final t = context.l10n.dailynotes;
          final byId = {
            for (final item in store.topics) item.id: item,
          };
          final path = knowledgeTopicBranch(byId, current);
          final codes = topicDisplayCodes(knowledgeTopicPaths(byId));
          return SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    t.topicPath,
                    style: context.theme.typography.titleMedium.onSurface,
                  ),
                  trailing: IconButton(
                    tooltip: t.cancel,
                    onPressed: () => Navigator.pop(sheet),
                    icon: const Icon(LucideIcons.x),
                  ),
                ),
                if (path.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(t.topicPathUnavailable),
                  )
                else
                  Flexible(
                    child: ListView(
                      key: const ValueKey('knowledge-path-list'),
                      shrinkWrap: true,
                      // Keep the current topic and nearest ancestors in view.
                      reverse: true,
                      children: [
                        for (final topic in path.reversed)
                          ListTile(
                            key: ValueKey('knowledge-path-${topic.id}'),
                            title: Text(topic.title),
                            subtitle: codes.containsKey(topic.id)
                                ? Text('#${codes[topic.id]}')
                                : null,
                            leading: const Icon(LucideIcons.network),
                            selected: topic.id == current,
                            trailing: topic.id == current
                                ? const Icon(LucideIcons.check)
                                : null,
                            onTap: () => select(topic.id),
                          ),
                        ListTile(
                          leading: const Icon(LucideIcons.bookOpen),
                          title: Text(t.knowledgeBase),
                          onTap: () => select(null),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || result == null || currentTopicId != current) return;
    _returnToTopic(result.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final topics = {
          for (final topic in widget.store.topics) topic.id: topic,
        };
        _reconcileTopicPath(topics);
        if (_folderId != null &&
            !widget.store.folders.any((f) => f.id == _folderId)) {
          _folderId = null;
          _allNotes = true;
        }
        final topic = topics[currentTopicId];
        void upTopic() {
          if (_topicPath.isNotEmpty) setState(() => _topicPath.removeLast());
        }

        // Resolve only the current view's back action. The covered tab stays
        // mounted and may have its own folder, search or topic selection.
        final VoidCallback? back;
        if (isKnowledgeContext) {
          back = topic == null ? null : upTopic;
        } else if (_noteSearchOpen) {
          back = () => _setNoteSearch(false);
        } else {
          back = _allNotes ? null : _showAllNotes;
        }
        final scaffold = Scaffold(
          appBar: AppBar(
            leading: back == null || (!isKnowledgeContext && _noteSearchOpen)
                ? null
                : BackButton(onPressed: back),
            title: !isKnowledgeContext
                ? Text(l10n.dailynotes.notesTitle)
                : topic == null
                ? Text(l10n.dailynotes.knowledgeBase)
                : SizedBox(
                    height: kToolbarHeight,
                    child: _TopicHeading(topic.title),
                  ),
            actions: [
              if (widget.manageTopics)
                IconButton(
                  tooltip: topic == null
                      ? l10n.dailynotes.newTopic
                      : l10n.dailynotes.newSubtopic,
                  icon: const Icon(LucideIcons.plus),
                  onPressed: _createTopic,
                ),
              if (!isKnowledgeContext)
                IconButton(
                  tooltip: _noteSearchOpen
                      ? l10n.dailynotes.closeNotesSearch
                      : l10n.dailynotes.searchNotes,
                  icon: Icon(
                    _noteSearchOpen ? LucideIcons.x : LucideIcons.search,
                  ),
                  onPressed: () => _setNoteSearch(!_noteSearchOpen),
                ),
              if (!isKnowledgeContext)
                IconButton(
                  tooltip: context.l10n.dailynotes.editorPreview,
                  icon: const Icon(LucideIcons.filePen),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const AppFlowyPreviewPage(),
                    ),
                  ),
                ),
              if (!isKnowledgeContext)
                IconButton(
                  onPressed: _browseFolders,
                  tooltip: l10n.dailynotes.folderTree,
                  icon: const Icon(LucideIcons.folderTree),
                ),
              if (isKnowledgeContext && topic != null) ...[
                IconButton(
                  tooltip: l10n.dailynotes.topicPath,
                  icon: const Icon(LucideIcons.listTree),
                  onPressed: _openTopicPath,
                ),
                IconButton(
                  onPressed: () => _deleteTopic(topic),
                  tooltip: l10n.dailynotes.deleteTopic,
                  icon: const Icon(LucideIcons.trash2),
                ),
              ],
            ],
            bottom: widget.manageTopics
                ? null
                : TabBar(
                    controller: _tabs,
                    tabs: [
                      Tab(text: l10n.dailynotes.ordinaryNotes),
                      Tab(text: l10n.dailynotes.knowledgeBase),
                    ],
                  ),
          ),
          body: widget.manageTopics
              ? _knowledge(context, topics)
              : TabBarView(
                  controller: _tabs,
                  children: [
                    // Only the open search needs a live view. Its query and
                    // position should disappear together when it is closed.
                    KeepAliveWrapper(
                      keepAlive: _noteSearchOpen,
                      child: _notes(context),
                    ),
                    _knowledge(context, topics),
                  ],
                ),
        );
        // Dialogs own input across the whole move, including transitions
        // between confirmation, async writes and result routes.
        final busy = _managingFolder || _linkingNotes;
        // Direct links from the recycle bin still return to their caller.
        final systemBack = widget.initialTopicId == null && Visibility.of(context)
            ? back
            : null;
        return PopScope(
          canPop: systemBack == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !busy) systemBack?.call();
          },
          child: AbsorbPointer(absorbing: busy, child: scaffold),
        );
      },
    );
  }

  Future<void> _manageFolderNotes(List<DailyNote> notes) async {
    if (_managingFolder || notes.isEmpty) return;
    setState(() => _managingFolder = true);
    final store = widget.store;
    final text = context.l10n.dailynotes;
    final source = _folderId;
    final sourcePath =
        store.folderPathSnapshot(source)?.locationLabel(text.uncategorized) ??
        text.batchMoveLocationUnknown;
    final selected = <String>{};
    String title(DailyNote note) =>
        note.title.trim().isEmpty ? text.untitledNote : note.title;
    final titleCounts = <String, int>{};
    for (final note in notes) {
      titleCounts.update(title(note), (count) => count + 1, ifAbsent: () => 1);
    }
    String? sameTitleExcerpt(DailyNote note) {
      if (titleCounts[title(note)] == 1) return null;
      final body = note.body.trim();
      if (body.isEmpty) return null;
      final leading = body.characters.take(80).join();
      final preview = leading.replaceAll(RegExp(r'\s+'), ' ');
      return leading.length < body.length ? '$preview…' : preview;
    }

    Widget? sameTitlePreview(DailyNote note) {
      final excerpt = sameTitleExcerpt(note);
      // The bounded excerpt may only distinguish two notes at its end.
      return excerpt == null ? null : Text(excerpt);
    }

    try {
      final picked = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(text.manage),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: notes.length,
                itemBuilder: (_, index) {
                  final note = notes[index];
                  return CheckboxListTile(
                    value: selected.contains(note.id),
                    title: Text(title(note)),
                    subtitle: sameTitlePreview(note),
                    onChanged: (checked) => update(() {
                      if (checked == true) {
                        selected.add(note.id);
                      } else {
                        selected.remove(note.id);
                      }
                    }),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(text.cancel),
              ),
              TextButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(dialog, true),
                child: Text(text.moveNote),
              ),
            ],
          ),
        ),
      );
      if (picked != true || !mounted) return;
      final batch = notes.where((n) => selected.contains(n.id)).toList();
      final paths = [
        for (final id in <String?>[null, ...store.folders.map((f) => f.id)])
          if (id != source) ?store.folderPathSnapshot(id),
      ];
      String label(DailyFolderPathSnapshot path) =>
          path.locationLabel(text.uncategorized);
      final target = await showDialog<DailyFolderPathSnapshot>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(text.chooseFolder),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: paths.length,
              itemBuilder: (_, index) => ListTile(
                title: Text(label(paths[index])),
                onTap: () => Navigator.pop(dialog, paths[index]),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(text.cancel),
            ),
          ],
        ),
      );
      if (target == null || !mounted) return;
      var submitted = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(text.moveNote),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text.moveConfirmTarget(target: label(target))),
              Text('${text.selected} (${batch.length})'),
              for (final note in batch) ...[
                Text(title(note)),
                ?sameTitlePreview(note),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(text.cancel),
            ),
            TextButton(
              onPressed: () {
                if (submitted) return;
                submitted = true;
                Navigator.pop(dialog, true);
              },
              child: Text(text.confirm),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      Future<({DailyNote note, String reason, bool retryable})?> attempt(
        DailyNote note,
      ) async {
        try {
          await store.moveNoteIfUnchanged(
            note.id,
            expectedRevision: note.storageRevision!,
            expectedSourceFolderId: note.folderId,
            destination: target,
          );
          return null;
        } catch (error) {
          final (reason, retryable) = switch (error) {
            DailyNoteRevisionConflict() => (text.batchMoveNoteChanged, false),
            DailyFolderPathConflict() => (
              text.batchMoveDestinationChanged,
              false,
            ),
            _ => (text.batchMoveWriteFailed, true),
          };
          return (note: note, reason: reason, retryable: retryable);
        }
      }

      final failed = <({DailyNote note, String reason, bool retryable})>[];
      for (final note in batch) {
        final failure = await attempt(note);
        if (failure != null) failed.add(failure);
      }

      Future<Set<String>?> showResult({required bool allowRetry}) async {
        var refreshed = true;
        try {
          await store.refresh();
        } catch (_) {
          refreshed = false;
        }
        if (!mounted) return null;
        final canRetry =
            allowRetry && refreshed && failed.any((item) => item.retryable);
        final conflicts = <BatchMoveConflict>[
          for (final item in failed)
            if (!item.retryable)
              (
                noteId: item.note.id,
                title: title(item.note),
                excerpt: sameTitleExcerpt(item.note),
                reason: item.reason,
              ),
        ];
        final retryIds = <String>{};
        var retrySubmitted = false;
        return showDialog<Set<String>>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              scrollable: true,
              title: Text(text.moveNote),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text.batchMoveResult(
                      moved: batch.length - failed.length,
                      failed: failed.length,
                    ),
                  ),
                  if (conflicts.isNotEmpty)
                    TextButton(
                      key: const ValueKey('batch-move-conflicts'),
                      onPressed: () {
                        if (ModalRoute.of(dialog)?.isCurrent != true) return;
                        Navigator.of(dialog).push<void>(
                          MaterialPageRoute(
                            builder: (_) => BatchMoveConflictsPage(
                              store: store,
                              items: conflicts,
                              source: sourcePath,
                              destination: label(target),
                            ),
                          ),
                        );
                      },
                      child: Text(
                        text.batchMoveShowConflicts(count: conflicts.length),
                      ),
                    ),
                  if (canRetry)
                    Text(text.moveConfirmTarget(target: label(target))),
                  if (failed.isNotEmpty)
                    ExpansionTile(
                      title: Text(text.batchMoveFailureDetails),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        for (final item in failed)
                          if (canRetry && item.retryable)
                            CheckboxListTile(
                              key: ValueKey('batch-move-retry-${item.note.id}'),
                              contentPadding: EdgeInsets.zero,
                              title: Text(title(item.note)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ?sameTitlePreview(item.note),
                                  Text(item.reason),
                                ],
                              ),
                              value: retryIds.contains(item.note.id),
                              onChanged: (checked) => setDialogState(() {
                                if (checked == true) {
                                  retryIds.add(item.note.id);
                                } else {
                                  retryIds.remove(item.note.id);
                                }
                              }),
                            )
                          else
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(title(item.note)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ?sameTitlePreview(item.note),
                                  Text(item.reason),
                                  if (!item.retryable)
                                    Text(text.batchMoveConflictReview),
                                ],
                              ),
                            ),
                      ],
                    ),
                  if (!refreshed) Text(text.storeOpenFailed),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(text.confirm),
                ),
                if (canRetry)
                  TextButton(
                    onPressed: retryIds.isEmpty
                        ? null
                        : () {
                            if (retrySubmitted) return;
                            retrySubmitted = true;
                            Navigator.pop(dialog, Set<String>.of(retryIds));
                          },
                    child: Text(text.batchMoveRetrySelected),
                  ),
              ],
            ),
          ),
        );
      }

      final retryIds = await showResult(allowRetry: true);
      if (retryIds == null || retryIds.isEmpty || !mounted) return;
      for (final item in failed.toList()) {
        if (!item.retryable || !retryIds.contains(item.note.id)) continue;
        final i = failed.indexOf(item);
        final retryFailure = await attempt(item.note);
        if (retryFailure == null) {
          failed.removeAt(i);
        } else {
          failed[i] = retryFailure;
        }
      }
      await showResult(allowRetry: false);
    } finally {
      if (mounted) setState(() => _managingFolder = false);
    }
  }

  Widget _notes(BuildContext context) {
    final l10n = context.l10n;
    final folders = widget.store.folders;
    final frequent = folders.take(4).toList();
    final names = <String>{};
    final duplicates = <String>{
      for (final f in frequent)
        if (!names.add(f.name)) f.name,
    };
    final locations = <String?, DailyFolderPathSnapshot?>{};
    DailyFolderPathSnapshot? location(String? id) =>
        locations.putIfAbsent(id, () => widget.store.folderPathSnapshot(id));
    final uncategorized = l10n.dailynotes.uncategorized;
    // A literal folder name must not look like a different card's breadcrumb.
    final paths = <String, String?>{
      for (final f in frequent)
        if (duplicates.contains(f.name) ||
            f.name == uncategorized ||
            f.name.contains(' / ') ||
            f.name.contains('「') ||
            f.name.contains('」'))
          f.id: location(f.id)?.locationLabel(uncategorized),
    };
    final query = _noteSearchOpen ? _noteSearch.text.trim().toLowerCase() : '';
    final matches = noteCardMatcher(query, l10n.dailynotes.untitledNote);
    final notes = widget.store.unarchivedNotes.where((n) {
      if (query.isEmpty) return _allNotes || n.folderId == _folderId;
      return matches(n);
    }).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    String titleOf(DailyNote n) => noteCardTitle(n, l10n.dailynotes.untitledNote);
    final seenFolders = <String, String?>{};
    final repeated = <String>{};
    if (_allNotes || query.isNotEmpty) {
      for (final note in notes) {
        final title = titleOf(note);
        if (seenFolders.containsKey(title) &&
            (query.isNotEmpty || seenFolders[title] != note.folderId)) {
          repeated.add(title);
        }
        seenFolders[title] = note.folderId;
      }
    }
    final folder = folders.where((f) => f.id == _folderId).firstOrNull;
    final headers = <Widget>[
      if (_noteSearchOpen)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: _noteSearch,
            autofocus: true,
            canRequestFocus: !isKnowledgeContext,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.dailynotes.searchNotesEverywhere,
              suffixIcon: _noteSearch.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: l10n.dailynotes.clearFolderSearch,
                      icon: const Icon(LucideIcons.x),
                      onPressed: () => setState(_noteSearch.clear),
                    ),
            ),
          ),
        ),
      if (query.isEmpty) ...[
        Row(
          children: [
            Expanded(child: _SectionTitle(l10n.dailynotes.frequentFolders)),
            TextButton(
              onPressed: _browseFolders,
              child: Text(l10n.dailynotes.allFolders),
            ),
          ],
        ),
        if (folders.isEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(LucideIcons.folderPlus),
            title: Text(l10n.dailynotes.newFolder),
            subtitle: Text(l10n.dailynotes.noFoldersHint),
            onTap: () => _createFolder(),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // Until ranking is confirmed, stable creation order is a preview choice.
              for (final f in frequent)
                ActionChip(
                  avatar: const Icon(LucideIcons.folder, size: 16),
                  label: Text(
                    paths[f.id] ?? f.name,
                    maxLines: paths.containsKey(f.id) ? null : 1,
                    overflow: paths.containsKey(f.id)
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                  ),
                  onPressed: () => setState(() {
                    _folderId = f.id;
                    _allNotes = false;
                  }),
                ),
            ],
          ),
        const SizedBox(height: 12),
      ],
      Row(
        children: [
          Expanded(
            child: _SectionTitle(
              query.isNotEmpty
                  ? l10n.dailynotes.noteSearchResults
                  : _allNotes
                  ? l10n.dailynotes.recentNotes
                  : location(_folderId)?.locationLabel(uncategorized) ??
                        l10n.dailynotes.promotedFolderUnavailable,
            ),
          ),
          if (!_allNotes &&
              !_noteSearchOpen &&
              notes.isNotEmpty &&
              (folder != null || folders.isNotEmpty))
            TextButton(
              onPressed: _managingFolder
                  ? null
                  : () => _manageFolderNotes(notes),
              child: Text(l10n.dailynotes.manage),
            ),
          if (!_allNotes && query.isEmpty)
            TextButton(
              onPressed: _showAllNotes,
              child: Text(l10n.dailynotes.allNotes),
            ),
        ],
      ),
      if (notes.isEmpty && query.isNotEmpty)
        ListTile(title: Text(l10n.dailynotes.noMatches))
      else if (notes.isEmpty)
        DailyNotesEmptyState(
          icon: LucideIcons.notebookPen,
          title: l10n.dailynotes.noNotes,
          message: l10n.dailynotes.noNotesHint,
        ),
    ];
    return ListView.builder(
      // Keep recent, uncategorized and individual folders distinct. A fresh
      // search starts at its input without overwriting the folder's offset.
      key: _noteSearchOpen
          ? const ValueKey('ordinary-note-search')
          : PageStorageKey(('ordinary-notes', _allNotes, _folderId)),
      primary: false,
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        120 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: headers.length + notes.length,
      itemBuilder: (context, index) {
        if (index < headers.length) return headers[index];
        final note = notes[index - headers.length];
        final path = repeated.contains(titleOf(note))
            ? location(note.folderId)
            : null;
        return Padding(
          key: ValueKey(note.id),
          padding: const EdgeInsets.only(bottom: 8),
          child: DailyNoteCard(
            note: note,
            recent: _allNotes && !_noteSearchOpen,
            onTap: () => _openCard(note.id),
            folderPath: path?.locationLabel(uncategorized),
            trailing: path != null && query.isEmpty
                ? IconButton(
                    tooltip: l10n.dailynotes.viewFolderNotes,
                    icon: const Icon(LucideIcons.folder, size: 18),
                    onPressed: () => _openRecentFolder(note.id, path),
                  )
                : null,
          ),
        );
      },
    );
  }

  Widget _knowledge(BuildContext context, Map<String, KnowledgeTopic> byId) {
    final l10n = context.l10n;
    final topicId = currentTopicId;
    final topics = byId.values
        .where((t) => t.parentId == topicId)
        .toList();
    final siblingCodes = topicDisplayCodes({
      for (final item in topics) item.id: item.title,
    });
    Widget? siblingHint(KnowledgeTopic item) {
      final code = siblingCodes[item.id];
      return code == null ? null : Text('#$code');
    }

    final notes = topicId == null
        ? <DailyNote>[]
        : widget.store.unarchivedNotesForTopic(topicId);
    if (topicId == null) {
      return ListView(
        key: const PageStorageKey('knowledge-roots'),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          120 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          _SectionTitle(l10n.dailynotes.rootTopics),
          const SizedBox(height: 8),
          if (topics.isEmpty)
            DailyNotesEmptyState(
              icon: LucideIcons.network,
              title: l10n.dailynotes.noTopics,
              message: widget.manageTopics
                  ? l10n.dailynotes.newTopic
                  : l10n.dailynotes.noTopicsHint,
            )
          else
            for (final topic in topics)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(LucideIcons.network),
                    subtitle: siblingHint(topic),
                    title: Text(
                      topic.title,
                      style: context.theme.typography.titleSmall.onSurface,
                    ),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18),
                    onTap: () => setState(() => _topicPath.add(topic.id)),
                  ),
                ),
              ),
        ],
      );
    }

    String titleOf(DailyNote n) => noteCardTitle(n, l10n.dailynotes.untitledNote);
    final foldersByTitle = <String, Set<String?>>{};
    for (final note in notes) {
      foldersByTitle.putIfAbsent(titleOf(note), () => <String?>{}).add(note.folderId);
    }
    late final paths = {
      for (final entry in _folderPaths(widget.store)) entry.folder.id: entry.path,
    };
    String? linkedPath(DailyNote note) {
      if (foldersByTitle[titleOf(note)]!.length < 2) return null;
      return note.folderId == null
          ? l10n.dailynotes.uncategorized
          : paths[note.folderId];
    }

    final scheme = Theme.of(context).colorScheme;
    final groupDecoration = BoxDecoration(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    );

    return CustomScrollView(
      key: PageStorageKey('knowledge-topic-$topicId'),
      slivers: [
        if (_topicPath.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => setState(_topicPath.clear),
                    child: Text(l10n.dailynotes.knowledgeBase),
                  ),
                  for (final id in _topicPath) ...[
                    const Icon(LucideIcons.chevronRight, size: 14),
                    TextButton(
                      onPressed: () => _returnToTopic(id),
                      child: Text(byId[id]!.title),
                    ),
                  ],
                ],
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, _topicPath.isEmpty ? 8 : 0, 16, 0),
          sliver: DecoratedSliver(
            key: const ValueKey('knowledge-subtopics-group'),
            decoration: groupDecoration,
            sliver: SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, topics.isEmpty ? 12 : 4),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: topics.isEmpty ? 0 : 8),
                      child: _SectionTitle(l10n.dailynotes.subtopics),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: topics.length,
                    itemBuilder: (context, index) {
                      final topic = topics[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            leading: const Icon(LucideIcons.network),
                            subtitle: siblingHint(topic),
                            title: Text(topic.title),
                            trailing: const Icon(
                              LucideIcons.chevronRight,
                              size: 18,
                            ),
                            onTap: () =>
                                setState(() => _topicPath.add(topic.id)),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            16,
            14,
            16,
            120 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: DecoratedSliver(
            key: const ValueKey('knowledge-linked-notes-group'),
            decoration: groupDecoration,
            sliver: SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, notes.isEmpty ? 12 : 4),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OverflowBar(
                        alignment: MainAxisAlignment.spaceBetween,
                        overflowAlignment: OverflowBarAlignment.start,
                        spacing: 8,
                        children: [
                          _SectionTitle(l10n.dailynotes.linkedNotes),
                          Wrap(
                            children: [
                              TextButton.icon(
                                onPressed: _linkNotes,
                                icon: const Icon(LucideIcons.link, size: 16),
                                label: Text(l10n.dailynotes.linkNotes),
                              ),
                              TextButton(
                                key: const Key('topic-links-manage'),
                                onPressed: _manageTopicLinks,
                                child: Text(l10n.dailynotes.manage),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (notes.isEmpty)
                    SliverToBoxAdapter(
                      child: DailyNotesEmptyState(
                        icon: LucideIcons.link,
                        title: l10n.dailynotes.noLinkedNotes,
                        message: l10n.dailynotes.linkNotesHint,
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: notes.length,
                      itemBuilder: (context, index) {
                        final note = notes[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: DailyNoteCard(
                            note: note,
                            folderPath: linkedPath(note),
                            onTap: () => _openCard(note.id, topicId: topicId),
                            trailing: IconButton(
                              onPressed: () => _unlink(note),
                              tooltip: l10n.dailynotes.unlink,
                              icon: const Icon(LucideIcons.unlink, size: 18),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _linkNotes() async {
    final topicId = currentTopicId;
    if (topicId == null || _linkingNotes || !mounted) return;
    setState(() => _linkingNotes = true);
    try {
      await _runLinkNotes(topicId);
    } finally {
      if (mounted) setState(() => _linkingNotes = false);
    }
  }

  String _linkExcerpt(DailyNote note) =>
      note.body.trim().characters.take(80).join().replaceAll(RegExp(r'\s+'), ' ');

  Map<String, Widget?> _linkSubtitles(
    Iterable<DailyNote> candidates,
    String Function(DailyNote) titleOf, {
    Set<String> linked = const {},
    bool showDetails = false,
    bool wrapLabels = false,
  }) {
    final labels = context.l10n.dailynotes;
    final titleCounts = <String, int>{};
    final seen = <(String?, String)>{};
    final collisions = <(String?, String)>{};
    for (final note in candidates) {
      final title = titleOf(note);
      final key = (note.folderId, title);
      if (!seen.add(key)) collisions.add(key);
      titleCounts.update(title, (n) => n + 1, ifAbsent: () => 1);
    }
    final folderPaths = {
      for (final entry in _folderPaths(widget.store)) entry.folder.id: entry.path,
    };
    String? description(DailyNote note) {
      final isLinked = linked.contains(note.id);
      if (!showDetails && titleCounts[titleOf(note)] == 1) {
        return isLinked ? labels.linked : null;
      }
      final path = note.folderId == null
          ? labels.uncategorized
          : folderPaths[note.folderId];
      return [if (isLinked) labels.linked, if (path != null) path].join(' · ');
    }

    Widget? subtitle(DailyNote note) {
      final detail = description(note);
      if (detail == null) return null;
      // Wrapping must not expand which notes qualify for an excerpt.
      final wrap = showDetails || wrapLabels;
      final pathLabel = wrap
          ? Text(detail)
          : Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis);
      final key = (note.folderId, titleOf(note));
      if (!showDetails && !collisions.contains(key)) return pathLabel;
      final excerpt = _linkExcerpt(note);
      if (excerpt.isEmpty) return pathLabel;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          pathLabel,
          if (wrap)
            Text(excerpt)
          else
            Text(excerpt, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      );
    }

    return {for (final note in candidates) note.id: subtitle(note)};
  }

  Future<({String id, bool settled})?> _showPendingLinks(
    BuildContext picker,
    String topicId, {
    bool unlink = false,
  }) async {
    final store = widget.store;
    final en = LocaleSettings.currentLocale == AppLocale.en;
    final t = context.l10n.dailynotes;
    final history = () async {
      final pending = await store.pendingLinkBatches(topicId, unlink: unlink);
      final settled = await store.settledLinkBatches(topicId, unlink: unlink);
      final reviews = await store.linkReviewIds(topicId, unlink: unlink);
      return (pending, settled, reviews);
    }();
    return showDialog<({String id, bool settled})>(
      context: picker,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        key: const ValueKey('pending-links-dialog'),
        title: Text(unlink
            ? (en ? 'Pending unlinks' : '待处理解除关联')
            : (en ? 'Pending links' : '待处理关联')),
        content: FutureBuilder(
          future: history,
          builder: (c, snapshot) {
            if (snapshot.hasError) return Text(t.storeOpenFailed);
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final (pending, settled, reviews) = snapshot.requireData;
            if (pending.isEmpty && settled.isEmpty) {
              return Text(unlink
                  ? (en ? 'No pending unlinks' : '暂无待处理的解除关联')
                  : (en ? 'No pending links' : '暂无待处理关联'));
            }
            final notes = {for (final n in store.unarchivedNotes) n.id: n};
            Widget item(
              String id,
              bool conflict, {
              bool resolved = false,
              String excerpt = '',
            }) {
              final note = notes[id];
              final path = note == null ? null : store.folderPathSnapshot(note.folderId)?.path;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(note == null
                    ? (en ? 'Note unavailable' : '笔记暂不可用')
                    : noteCardTitle(note, t.untitledNote)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text([
                      if (note != null) path ?? t.uncategorized,
                      if (resolved)
                        (en ? 'Resolved' : '已解决')
                      else if (conflict)
                        (en ? 'State changed' : '状态已变化')
                      else if (unlink)
                        (en ? 'Unlink not confirmed' : '解除关联未确认')
                      else
                        (en ? 'Link not saved' : '关联未保存'),
                    ].join(' · ')),
                    if (excerpt.isNotEmpty) Text(excerpt),
                  ],
                ),
              );
            }

            Iterable<Widget> pendingItems(Map<String, bool> failures, bool reviewable) sync* {
              // Match the picker only for visible, ambiguous originals in this batch.
              (String?, String) key(DailyNote n) =>
                  (n.folderId, noteCardTitle(n, t.untitledNote));
              final seen = <(String?, String)>{};
              final duplicates = <(String?, String)>{};
              if (reviewable) {
                for (final id in failures.keys) {
                  final note = notes[id];
                  if (note != null && !seen.add(key(note))) duplicates.add(key(note));
                }
              }
              for (final failure in failures.entries) {
                final note = notes[failure.key];
                yield item(
                  failure.key,
                  failure.value,
                  excerpt: note != null && duplicates.contains(key(note))
                      ? _linkExcerpt(note)
                      : '',
                );
              }
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, entry) in pending.entries.indexed)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(en ? 'Batch ${i + 1} (${entry.value.length})' : '批次 ${i + 1}（${entry.value.length}）'),
                    children: [
                      if (entry.value.containsValue(true))
                        TextButton(
                          key: ValueKey('pending-conflicts-${entry.key}'),
                          onPressed: () => Navigator.of(dialog).push<void>(
                            MaterialPageRoute(
                              builder: (_) => PendingLinkConflictsPage(
                                store: store,
                                topicId: topicId,
                                unlink: unlink,
                                batchId: entry.key,
                                batchNumber: i + 1,
                              ),
                            ),
                          ),
                          child: Text(t.batchMoveShowConflicts(
                            count: entry.value.values.where((v) => v).length,
                          )),
                        ),
                      ...pendingItems(entry.value, reviews.contains(entry.key)),
                      if (reviews.contains(entry.key))
                        TextButton(
                          key: ValueKey(unlink
                              ? 'review-unlink-batch-${entry.key}'
                              : 'review-link-batch-${entry.key}'),
                          onPressed: () => Navigator.pop(dialog, (id: entry.key, settled: false)),
                          child: Text(unlink
                              ? (en ? 'Review unlinks' : '核对解除关联')
                              : t.reviewFailedLinks),
                        )
                      else
                        Text(t.linkHistoryReadOnly),
                    ],
                  ),
                for (final batch in settled)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(en
                        ? 'Settled · ${batch.ids.length} failures resolved'
                        : '已结清 · 已解决 ${batch.ids.length} 个失败项'),
                    subtitle: Text('${batch.date} UTC'),
                    children: [
                      for (final id in batch.ids) item(id, false, resolved: true),
                      if (reviews.contains(batch.batchId))
                        TextButton(
                          key: ValueKey(unlink
                              ? 'settled-unlink-batch-${batch.batchId}'
                              : 'settled-link-batch-${batch.batchId}'),
                          onPressed: () => Navigator.pop(
                            dialog, (id: batch.batchId, settled: true),
                          ),
                          child: Text(t.linkAttemptHistory),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _runLinkNotes(String topicId) async {
    final store = widget.store;
    final existing = store.notesForTopic(topicId).map((n) => n.id).toSet();
    final candidates = store.unarchivedNotes;
    final snapshots = store.linkCandidates(topicId, candidates);
    final target = store.topics.where((topic) => topic.id == topicId).firstOrNull;
    if (target == null) return;
    Map<String, Widget?> pickerSubtitles() => _linkSubtitles(
      candidates,
      (note) => noteCardTitle(note, context.l10n.dailynotes.untitledNote),
      linked: existing,
      wrapLabels: true,
    );
    var subtitles = pickerSubtitles();
    final selected = <String>{};
    var submitted = false;
    var reviewing = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => _TopicLinkPicker(
          choices: [
            for (final n in candidates)
              CheckboxListTile(
                title: Text(
                  n.title.trim().isEmpty
                      ? context.l10n.dailynotes.untitledNote
                      : n.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: subtitles[n.id],
                value: existing.contains(n.id) || selected.contains(n.id),
                onChanged: existing.contains(n.id)
                    ? null
                    : (value) => update(() {
                        if (value == true) {
                          selected.add(n.id);
                        } else {
                          selected.remove(n.id);
                        }
                      }),
              ),
          ],
          pending: TextButton(
            key: const ValueKey('topic-link-pending'),
            onPressed: () async {
              if (reviewing) return;
              reviewing = true;
              try {
                final choice = await _showPendingLinks(c, topicId);
                if (choice == null || !c.mounted || !mounted) return;
                LinkRetryBatch? batch;
                try {
                  await store.refresh();
                  batch = await store.reviewLinkBatch(topicId, choice.id);
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.l10n.common.loadFailed)),
                    );
                  }
                  return;
                }
                if (!c.mounted || !mounted ||
                    ModalRoute.of(c)?.isCurrent != true) {
                  return;
                }
                if (batch == null || currentTopicId != topicId ||
                    batch.failed.isEmpty != choice.settled) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(context.l10n.dailynotesNavigation.recycleRevisionConflict),
                  ));
                  return;
                }
                await _reviewLinkResults(
                  target, batch.eligible, {...batch.linked, ...batch.failed},
                  resumed: batch,
                );
                if (!c.mounted || !mounted) return;
                update(() {
                  existing.addAll(store.notesForTopic(topicId).map((note) => note.id));
                  selected.removeAll(existing);
                  subtitles = pickerSubtitles();
                });
              } finally {
                reviewing = false;
              }
            },
            child: Text(LocaleSettings.currentLocale == AppLocale.en
                ? 'Pending links' : '待处理关联'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(context.l10n.dailynotes.cancel),
            ),
            TextButton(
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      if (submitted) return;
                      submitted = true;
                      Navigator.pop(c, true);
                    },
              child: Text(context.l10n.dailynotes.confirm),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || selected.isEmpty || !mounted || currentTopicId != topicId) {
      return;
    }
    await _reviewLinkResults(target, snapshots, selected);
  }

  Future<void> _inspectLinkConflict(String topicId, String noteId) {
    final store = widget.store;
    final t = context.l10n.dailynotes;
    final nav = context.l10n.dailynotesNavigation;
    // Re-read the original pair. A skipped write tells us nothing about
    // whether the two records are currently linked.
    final read = store.refresh();
    return showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('link-conflict-detail'),
        scrollable: true,
        title: Text(t.batchMoveDetails),
        content: FutureBuilder<void>(
          future: read,
          builder: (_, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError || !store.isOpen) return Text(t.storeOpenFailed);
            final paths = knowledgeTopicPaths({
              for (final topic in store.topics) topic.id: topic,
            });
            final path = paths[topicId];
            final code = topicDisplayCodes(paths)[topicId];
            final note = store.unarchivedNotes
                .where((item) => item.id == noteId)
                .firstOrNull;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(nav.recycleRevisionConflict),
                const SizedBox(height: 12),
                Text(t.topicPath),
                Text(path == null
                    ? t.topicPathUnavailable
                    : [path, if (code != null) '#$code'].join(' · ')),
                const SizedBox(height: 12),
                if (note == null)
                  Text(t.linkNoteUnavailable)
                else ...[
                  Text(noteCardTitle(note, t.untitledNote)),
                  if (note.folderId == null)
                    Text(t.uncategorized)
                  else if (store.folderPathSnapshot(note.folderId)?.path case final folder?)
                    Text(folder),
                  if (note.body.trim().isNotEmpty)
                    Text(note.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                  if (path != null)
                    Text(store.notesForTopic(topicId).any((n) => n.id == noteId)
                        ? t.linked
                        : nav.linkCurrentlyAbsent),
                ],
              ],
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _reviewLinkResults(
    KnowledgeTopic target,
    Map<String, NoteLinkSnapshot> snapshots,
    Set<String> selected, {
    LinkRetryBatch? resumed,
  }) async {
    final topicId = target.id;
    final store = widget.store;
    final t = context.l10n.dailynotes;
    final picked = store.unarchivedNotes
        .where((n) => selected.contains(n.id))
        .toList();
    String shownTitle(DailyNote note) => noteCardTitle(note, t.untitledNote);
    final titles = {for (final note in picked) note.id: shownTitle(note)};
    final subtitles = _linkSubtitles(picked, shownTitle, wrapLabels: true);
    final batchId = resumed?.batchId ?? store.newLinkBatchId();
    var historyWriteFailed = false;
    final linkedIds = <String>[...?resumed?.linked];
    final failedIds = <String>[...?resumed?.failed];
    final conflicts = <String>{
      for (final id in failedIds)
        if (!snapshots.containsKey(id)) id,
    };
    Future<void> attempt(Iterable<String> ids) async {
      for (final id in ids) {
        final retrying = failedIds.contains(id);
        try {
          final snapshot = snapshots[id];
          if (snapshot == null) throw const NoteLinkConflict();
          await store.linkNoteToTopics(
            id,
            [topicId],
            requireUnarchived: true,
            expected: snapshot,
            retryBatchId: retrying ? batchId : null,
            fromPending: resumed != null,
          );
          linkedIds.add(id);
          failedIds.remove(id);
        } catch (error) {
          if (error is NoteLinkConflict) conflicts.add(id);
          if (!retrying) failedIds.add(id);
          try {
            await store.recordLinkFailure(
              topicId,
              batchId,
              id,
              conflict: error is NoteLinkConflict,
              original: retrying ? null : snapshots[id],
            );
          } catch (_) {
            historyWriteFailed = true;
          }
        }
      }
    }

    if (resumed == null) {
      await attempt(selected);
      if (!historyWriteFailed && failedIds.isNotEmpty) {
        try {
          await store.registerLinkBatch(
            topicId,
            batchId,
            failedIds,
            initiallyLinked: linkedIds,
          );
        } catch (_) {
          historyWriteFailed = true;
        }
      }
    }
    if (!mounted || currentTopicId != topicId) return;
    String titleFor(String id) => titles[id] ?? t.linkNoteUnavailable;

    Widget details(
      String key,
      String label,
      Iterable<String> ids, {
      void Function(String, bool)? select,
      Set<String> checked = const {},
    }) => ExpansionTile(
      key: ValueKey(key),
      title: Text(label),
      children: [
        for (final id in ids)
          if (select != null && !conflicts.contains(id))
            CheckboxListTile(
              dense: true,
              title: Text(titleFor(id)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [?subtitles[id], Text(t.saveFailed)],
              ),
              value: checked.contains(id),
              onChanged: (value) => select(id, value == true),
            )
          else
            ListTile(
              key: conflicts.contains(id) ? ValueKey('link-conflict-$id') : null,
              onTap: conflicts.contains(id)
                  ? () => _inspectLinkConflict(topicId, id)
                  : null,
              trailing: conflicts.contains(id)
                  ? const Icon(Icons.chevron_right)
                  : null,
              dense: true,
              title: Text(titleFor(id)),
              subtitle: conflicts.contains(id)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ?subtitles[id],
                        Text(
                          context
                              .l10n
                              .dailynotesNavigation
                              .recycleRevisionConflict,
                        ),
                      ],
                    )
                  : subtitles[id],
            ),
      ],
    );

    final english = LocaleSettings.currentLocale == AppLocale.en;
    final last = <String>{};
    final history = <LinkRetryAttempt>[...?resumed?.history];

    Widget retryEntry(int index) {
      final attempt = history[index];
      final number = index + 1;
      return ExpansionTile(
        key: ValueKey('topic-link-attempt-$number'),
        title: Text(english ? 'Retry $number' : '第 $number 次重试'),
        children: [
          Text(
            t.batchLinkResult(
              linked: attempt.linked.length,
              failed: attempt.failed.length,
            ),
          ),
          Text(
            english
                ? 'Skipped (${attempt.skipped.length})'
                : '跳过 (${attempt.skipped.length})',
          ),
          for (final (ids, status) in [
            (attempt.linked, t.linked),
            (attempt.failed, t.linkAttemptFailed),
            (attempt.skipped, t.linkAttemptSkipped),
          ])
            for (final id in ids)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(titleFor(id)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [?subtitles[id], Text(status)],
                ),
              ),
        ],
      );
    }

    while (true) {
      if (!mounted || currentTopicId != topicId) return;
      var latest = false;
      final succeeded = linkedIds.where(last.contains).toList();
      final skipped = conflicts.where(last.contains).toList();
      final failed = failedIds
          .where((id) => last.contains(id) && !conflicts.contains(id))
          .toList();
      final checked = <String>{};
      final retry = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (c, update) => AlertDialog(
            key: const ValueKey('topic-link-result'),
            scrollable: true,
            title: Text(
              latest
                  ? t.batchLinkResult(
                      linked: succeeded.length,
                      failed: failed.length,
                    )
                  : failedIds.isEmpty
                  ? '${t.linked} (${linkedIds.length})'
                  : t.batchLinkResult(
                      linked: linkedIds.length,
                      failed: failedIds.length,
                    ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (historyWriteFailed)
                  Text(
                    english
                        ? 'Could not save pending history.'
                        : '待处理记录未能完整保存。',
                  ),
                if (last.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(english ? 'Overall' : '累计结果'),
                        selected: !latest,
                        onSelected: (_) => update(() => latest = false),
                      ),
                      ChoiceChip(
                        label: Text(english ? 'Latest retry' : '本次重试'),
                        selected: latest,
                        onSelected: (_) => update(() => latest = true),
                      ),
                    ],
                  ),
                if (latest) ...[
                  if (skipped.isEmpty)
                    Text(english ? 'Skipped (0)' : '跳过 (0)')
                  else
                    details(
                      'topic-link-skipped',
                      english
                          ? 'Skipped (${skipped.length})'
                          : '跳过 (${skipped.length})',
                      skipped,
                    ),
                  if (succeeded.isNotEmpty)
                    details('topic-link-latest-ok', t.linkedNotes, succeeded),
                  if (failed.isNotEmpty)
                    details(
                      'topic-link-latest-failed',
                      t.topicUnlinkFailureDetails,
                      failed,
                    ),
                ],
                if (!latest && linkedIds.isNotEmpty)
                  details(
                    'topic-link-result-details',
                    t.linkedNotes,
                    linkedIds,
                  ),
                if (!latest && failedIds.isNotEmpty)
                  details(
                    'topic-link-result-failed-details',
                    t.topicUnlinkFailureDetails,
                    failedIds,
                    checked: checked,
                    select: (id, value) => update(() {
                      if (value) {
                        checked.add(id);
                      } else {
                        checked.remove(id);
                      }
                    }),
                  ),
                if (history.isNotEmpty)
                  ExpansionTile(
                    key: const ValueKey('topic-link-history'),
                    title: Text(english ? 'Retry history' : '重试记录'),
                    children: [
                      for (var i = 0; i < history.length; i++) retryEntry(i),
                    ],
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(t.confirm),
              ),
              if (!latest && failedIds.length > conflicts.length)
                TextButton(
                  onPressed: checked.isEmpty
                      ? null
                      : () => Navigator.pop(dialog, true),
                  child: Text(t.batchMoveRetrySelected),
                ),
            ],
          ),
        ),
      );
      if (retry != true ||
          checked.isEmpty ||
          !mounted ||
          currentTopicId != topicId) {
        return;
      }
      var submitted = false;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('topic-link-retry-confirm'),
          scrollable: true,
          title: Text('${t.batchMoveRetrySelected} (${checked.length})'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(t.linkRetryImpact(count: checked.length)),
              details('topic-link-retry-details', target.title, checked),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(t.cancel),
            ),
            TextButton(
              onPressed: () {
                if (submitted) return;
                submitted = true;
                Navigator.pop(dialog, true);
              },
              child: Text(t.confirm),
            ),
          ],
        ),
      );
      if (!mounted || currentTopicId != topicId) return;
      if (proceed == true) {
        await attempt(checked);
        final LinkRetryAttempt entry = (
          linked: linkedIds.where(checked.contains).toList(),
          failed: checked
              .where((id) => failedIds.contains(id) && !conflicts.contains(id))
              .toList(),
          skipped: checked.where(conflicts.contains).toList(),
        );
        history.add(entry);
        try {
          await store.recordLinkAttempt(topicId, batchId, entry);
        } catch (_) {
          historyWriteFailed = true;
        }
        last
          ..clear()
          ..addAll(checked);
      }
    }
  }

  Future<List<DailyNote>?> _chooseLinkedNotes(KnowledgeTopic topic) {
    final store = widget.store;
    final t = context.l10n.dailynotes;
    final selectedIds = <String>{};
    var reading = false;
    var readFailed = false;
    var linkUnavailable = false;
    late List<DailyNote> notes;
    late Map<String, Widget?> subtitles;

    void loadRows() {
      notes = store.unarchivedNotesForTopic(topic.id);
      selectedIds.retainAll(notes.map((note) => note.id));
      subtitles = _linkSubtitles(
        notes,
        (n) => noteCardTitle(n, t.untitledNote),
        showDetails: true,
      );
    }

    loadRows();
    return showDialog<List<DailyNote>>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialog, update) {
          Future<void> reviewPending() async {
            if (reading) return;
            update(() {
              reading = true;
              readFailed = false;
              linkUnavailable = false;
            });
            try {
              final choice = await _showPendingLinks(dialog, topic.id, unlink: true);
              if (choice == null || !dialog.mounted || !mounted) return;
              await store.refresh();
              final batch = await store.reviewUnlinkBatch(topic.id, choice.id);
              if (!mounted || !dialog.mounted ||
                  ModalRoute.of(dialog)?.isCurrent != true) return;
              if (batch == null || currentTopicId != topic.id ||
                  batch.failed.isEmpty != choice.settled ||
                  !store.topics.any((t) => t.id == topic.id)) {
                linkUnavailable = true;
                return;
              }
              await _manageTopicLinks(resumed: batch);
            } catch (_) {
              readFailed = true;
            } finally {
              if (mounted && dialog.mounted) {
                update(() {
                  loadRows();
                  reading = false;
                });
              }
            }
          }

          Future<void> inspect(String id) async {
            if (reading) return;
            update(() {
              reading = true;
              readFailed = false;
              linkUnavailable = false;
            });
            try {
              // A second view may have removed the link since the picker opened.
              await store.refresh();
              if (!mounted ||
                  !dialog.mounted ||
                  ModalRoute.of(dialog)?.isCurrent != true) {
                return;
              }
              loadRows();
              final original = notes.where((n) => n.id == id).firstOrNull;
              if (original == null || currentTopicId != topic.id) {
                linkUnavailable = true;
                return;
              }
              await Navigator.of(dialog).push<void>(_noteRoute(original));
              if (!mounted || !dialog.mounted) return;
              await store.refresh();
            } catch (_) {
              readFailed = true;
            } finally {
              if (mounted && dialog.mounted) {
                update(() {
                  loadRows();
                  reading = false;
                });
              }
            }
          }

          return AlertDialog(
            key: const Key('topic-links-select'),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            scrollable: true,
            title: Text(t.linkedNotes),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  topic.title,
                  style: dialog.theme.typography.titleSmall.primary,
                ),
                if (readFailed) Text(t.topicUnlinkReadFailed),
                if (linkUnavailable) Text(t.topicUnlinkLinkUnavailable),
                if (notes.isEmpty) Text(t.noLinkedNotes),
                for (final note in notes)
                  Row(
                    key: ValueKey(note.id),
                    children: [
                      Expanded(
                        child: CheckboxListTile(
                          key: ValueKey('topic-links-item-${note.id}'),
                          contentPadding: EdgeInsets.zero,
                          value: selectedIds.contains(note.id),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(noteCardTitle(note, t.untitledNote)),
                          subtitle: subtitles[note.id],
                          onChanged: reading
                              ? null
                              : (checked) => update(() {
                                  linkUnavailable = false;
                                  if (checked == true) {
                                    selectedIds.add(note.id);
                                  } else {
                                    selectedIds.remove(note.id);
                                  }
                                }),
                        ),
                      ),
                      IconButton(
                        key: ValueKey('topic-links-open-${note.id}'),
                        tooltip: dialog.l10n.editor.toolbar.open,
                        icon: const Icon(LucideIcons.bookOpen, size: 20),
                        onPressed: reading ? null : () => inspect(note.id),
                      ),
                    ],
                  ),
              ],
            ),
            actions: [
              TextButton(
                key: const Key('topic-unlink-pending'),
                onPressed: reading ? null : reviewPending,
                child: Text(
                  LocaleSettings.currentLocale == AppLocale.en
                      ? 'Pending unlinks'
                      : '待处理解除关联',
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(),
                child: Text(t.cancel),
              ),
              TextButton(
                onPressed: reading || selectedIds.isEmpty || readFailed
                    ? null
                    : () => Navigator.of(dialog).pop([
                        for (final note in notes)
                          if (selectedIds.contains(note.id)) note,
                      ]),
                child: Text(t.unlink),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _manageTopicLinks({UnlinkRetryBatch? resumed}) async {
    final topicId = currentTopicId;
    if (topicId == null || !mounted) return;
    final topic = widget.store.topics.where((t) => t.id == topicId).firstOrNull;
    if (topic == null) return;
    final l10n = context.l10n.dailynotes;
    final batchIds = resumed == null
        ? null
        : {...resumed.linked, ...resumed.failed};
    final picked = batchIds == null
        ? await _chooseLinkedNotes(topic)
        : widget.store.unarchivedNotes.where((n) => batchIds.contains(n.id)).toList();
    if (!mounted || currentTopicId != topicId || picked == null ||
        (picked.isEmpty && resumed == null)) return;
    String titleOf(DailyNote n) => noteCardTitle(n, l10n.untitledNote);
    final subtitles = _linkSubtitles(picked, titleOf, showDetails: true);
    // Determine collisions across both outcomes before splitting the result.
    final resultSubtitles = _linkSubtitles(picked, titleOf);
    final titles = {for (final note in picked) note.id: titleOf(note)};
    final selectedItems = [
      for (final id in batchIds ?? titles.keys)
        MapEntry(id, titles[id] ?? l10n.linkNoteUnavailable),
    ];

    Future<bool?> confirmLinks(
      List<MapEntry<String, String>> items,
    ) => showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const ValueKey('topic-links-confirm'),
          scrollable: true,
          title: Text('${l10n.unlink} (${items.length})'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                topic.title,
                style: dialogContext.theme.typography.titleSmall.primary,
              ),
              Text('${l10n.linkedNotes}: ${items.length}'),
              const SizedBox(height: 8),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.value),
                      if (subtitles[item.key] case final subtitle?) subtitle,
                    ],
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.confirm),
            ),
          ],
        );
      },
    );

    if (resumed == null && await confirmLinks(selectedItems) != true) return;
    if (!mounted || currentTopicId != topicId) return;

    bool isStillLinked(String noteId) {
      return widget.store
          .notesForTopic(topicId)
          .any((note) => note.id == noteId);
    }

    final succeeded = <MapEntry<String, String>>[];
    final failed = <({MapEntry<String, String> item, String reason})>[];
    final retrySnapshots = <String, TopicUnlinkSnapshot>{};
    final originalLinks = <String, TopicUnlinkSnapshot>{};

    final store = widget.store;
    final batchId = resumed?.batchId ?? store.newLinkBatchId();
    var historyWriteFailed = false;
    Future<void> remember(String id, {
      bool conflict = false,
      TopicUnlinkSnapshot? original,
    }) async {
      try {
        await store.recordLinkFailure(
          topicId, batchId, id, conflict: conflict, unlink: true,
          originalUnlink: original,
        );
      } catch (_) {
        historyWriteFailed = true;
      }
    }

    for (final item in selectedItems) {
      if (!mounted || currentTopicId != topicId) return;

      // A reopened review never replays the initial operation.
      if (resumed != null) {
        if (resumed.linked.contains(item.key)) {
          succeeded.add(item);
        } else {
          final snapshot = resumed.eligible[item.key];
          if (snapshot != null) {
            retrySnapshots[item.key] = snapshot;
            originalLinks[item.key] = snapshot;
          }
          failed.add((
            item: item,
            reason: snapshot == null
                ? (LocaleSettings.currentLocale == AppLocale.en
                    ? 'Original link or versions could not be verified. Read only.'
                    : '无法核实首次失败时的关联和版本，仅供查看。')
                : l10n.topicUnlinkWriteFailed,
          ));
        }
        continue;
      }

      bool linkedBefore;
      try {
        linkedBefore = isStillLinked(item.key);
      } catch (_) {
        failed.add((item: item, reason: l10n.topicUnlinkReadFailed));
        await remember(item.key);
        continue;
      }

      if (!linkedBefore) {
        failed.add((item: item, reason: l10n.topicUnlinkLinkUnavailable));
        await remember(item.key, conflict: true);
        continue;
      }

      final snapshot = widget.store.topicUnlinkSnapshot(item.key, topicId);
      if (snapshot != null) originalLinks[item.key] = snapshot;
      try {
        await widget.store.unlinkNote(item.key, topicId);
      } catch (_) {
        if (snapshot != null) retrySnapshots[item.key] = snapshot;
        failed.add((item: item, reason: l10n.topicUnlinkWriteFailed));
        await remember(item.key, original: snapshot);
        continue;
      }

      if (!mounted || currentTopicId != topicId) return;

      bool linkedAfter;
      try {
        linkedAfter = isStillLinked(item.key);
      } catch (_) {
        failed.add((item: item, reason: l10n.topicUnlinkReadFailed));
        await remember(item.key);
        continue;
      }

      if (linkedAfter) {
        failed.add((item: item, reason: l10n.topicUnlinkStillLinked));
        await remember(item.key);
      } else {
        succeeded.add(item);
      }
    }

    if (resumed == null && !historyWriteFailed && failed.isNotEmpty) {
      try {
        await store.registerLinkBatch(
          topicId, batchId, failed.map((e) => e.item.key), unlink: true,
          initiallyUnlinked: succeeded.map((item) => item.key),
        );
      } catch (_) {
        historyWriteFailed = true;
      }
    }
    if (!mounted || currentTopicId != topicId) return;
    setState(() {});

    final retryLabel = context.l10n.common.retry;
    bool stillMatches(TopicUnlinkSnapshot snapshot) =>
        widget.store.topicUnlinkSnapshot(snapshot.noteId, snapshot.topicId) ==
        snapshot;

    final english = LocaleSettings.currentLocale == AppLocale.en;
    final retried = <String>{};
    final skipped = <String>{};
    final history = <LinkRetryAttempt>[...?resumed?.history];

    Widget attemptDetails(int index) {
      final attempt = history[index];
      final counts = (
        ok: attempt.linked.length,
        failed: attempt.failed.length,
        skipped: attempt.skipped.length,
      );
      final number = index + 1;
      return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(english ? 'Retry $number' : '第 $number 次重试'),
        children: [
          Text(english
              ? 'Succeeded: ${counts.ok}, failed: ${counts.failed}, skipped: ${counts.skipped}'
              : '成功 ${counts.ok}，失败 ${counts.failed}，跳过 ${counts.skipped}'),
          for (final (ids, status) in [
            (attempt.linked, english ? 'Unlinked' : '已解除关联'),
            (attempt.failed, l10n.linkAttemptFailed),
            (attempt.skipped, l10n.linkAttemptSkipped),
          ])
            for (final id in ids)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(titles[id] ?? l10n.linkNoteUnavailable),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [?subtitles[id], Text(status)],
                ),
              ),
        ],
      );
    }

    final navigation = context.l10n.dailynotesNavigation;
    // A later read describes the current relation only. Never replace the
    // guarded retry snapshots or reclassify an earlier write from this read.
    Future<Map<String, String>> checkLinks() async {
      await store.refresh();
      final visible = store.unarchivedNotes.map((note) => note.id).toSet();
      final available = store.topics.any((topic) => topic.id == topicId);
      final linked = store.notesForTopic(topicId).map((note) => note.id).toSet();
      String status(String id) {
        if (!available || !visible.contains(id)) return l10n.topicUnlinkReadFailed;
        if (!linked.contains(id)) return navigation.linkCurrentlyAbsent;
        final current = store.topicUnlinkSnapshot(id, topicId);
        final original = originalLinks[id];
        if (current == null || original == null) return l10n.topicUnlinkReadFailed;
        if (current.linkId != original.linkId ||
            current.linkRevision != original.linkRevision) {
          return navigation.linkCurrentlyChanged;
        }
        return l10n.topicUnlinkStillLinked;
      }

      return {for (final item in selectedItems) item.key: status(item.key)};
    }

    while (mounted && currentTopicId == topicId) {
      var latest = false;
      var checking = false;
      var checkFailed = false;
      var statuses = <String, String>{};
      final wantsRetry = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(builder: (dialogContext, update) {
        Future<void> check() async {
          if (checking) return;
          update(() {
            checking = true;
            checkFailed = false;
            statuses.clear();
          });
          Map<String, String>? result;
          try {
            result = await checkLinks();
          } catch (_) {
            // Do not fall back to stale membership after a failed read.
          }
          if (!dialogContext.mounted) return;
          update(() {
            checking = false;
            checkFailed = result == null;
            statuses = result ?? {};
          });
        }

        final shownSuccess = latest
            ? succeeded.where((item) => retried.contains(item.key)).toList()
            : succeeded;
        final shownFailure = latest
            ? failed.where((entry) => retried.contains(entry.item.key) &&
                !skipped.contains(entry.item.key)).toList()
            : failed;
        return AlertDialog(
          key: const Key('topic-links-result'),
          scrollable: true,
          title: Text(l10n.unlink),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (historyWriteFailed)
                Text(english ? 'Could not save pending history.' : '待处理记录未能完整保存。'),
              if (retried.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(english ? 'Overall' : '累计结果'),
                      selected: !latest,
                      onSelected: (_) => update(() => latest = false),
                    ),
                    ChoiceChip(
                      label: Text(english ? 'Latest retry' : '本次重试'),
                      selected: latest,
                      onSelected: (_) => update(() => latest = true),
                    ),
                  ],
                ),
              if (latest)
                Text(english ? 'Skipped: ${skipped.length}' : '跳过: ${skipped.length}'),
              if (!latest && failed.isNotEmpty) ...[
                TextButton.icon(
                  onPressed: checking ? null : check,
                  icon: const Icon(Icons.refresh),
                  label: Text(navigation.checkCurrentLinks),
                ),
                if (checking) const LinearProgressIndicator(),
                if (checkFailed) Text(l10n.topicUnlinkReadFailed),
              ],
              Text(
                '${l10n.unlink}: ${shownSuccess.length}',
                key: const Key('topic-links-success'),
                style: Theme.of(dialogContext).textTheme.titleSmall,
              ),
              for (final item in shownSuccess)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.value),
                      ?resultSubtitles[item.key],
                      if (statuses[item.key] case final message? when !latest)
                        Text(message),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                '${l10n.saveFailed}: ${shownFailure.length}',
                key: const Key('topic-links-failure'),
                style: Theme.of(dialogContext).textTheme.titleSmall,
              ),
              if (shownFailure.isNotEmpty)
                ExpansionTile(
                  key: const Key('topic-links-failure-details'),
                  initiallyExpanded: false,
                  tilePadding: EdgeInsets.zero,
                  expandedAlignment: Alignment.centerLeft,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text(l10n.topicUnlinkFailureDetails),
                  children: [
                    for (final entry in shownFailure)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(entry.item.value),
                            ?resultSubtitles[entry.item.key],
                            SelectableText(entry.reason),
                            if (statuses[entry.item.key] case final message? when !latest)
                              Text(message),
                          ],
                        ),
                      ),
                  ],
                ),
              if (history.isNotEmpty)
                ExpansionTile(
                  key: const ValueKey('topic-unlink-history'),
                  tilePadding: EdgeInsets.zero,
                  title: Text(english
                      ? 'Retry history (${history.length})'
                      : '重试记录 (${history.length})'),
                  children: [
                    for (var i = 0; i < history.length; i++) attemptDetails(i),
                  ],
                ),
            ],
          ),
          actions: [
            if (!latest && retrySnapshots.isNotEmpty)
              TextButton(
                key: const ValueKey('topic-links-retry'),
                onPressed: checking || checkFailed
                    ? null
                    : () => Navigator.of(dialogContext).pop(true),
                child: Text(retryLabel),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(
                MaterialLocalizations.of(dialogContext).closeButtonLabel,
              ),
            ),
          ],
        );
      }),
      );
      if (wantsRetry != true || !mounted || currentTopicId != topicId) return;

      for (var i = 0; i < failed.length; i++) {
        final item = failed[i].item;
        final expected = retrySnapshots[item.key];
        if (expected != null && !stillMatches(expected)) {
          retrySnapshots.remove(item.key);
          if (resumed == null) await remember(item.key, conflict: true);
          failed[i] = (item: item, reason: l10n.topicUnlinkLinkUnavailable);
        }
      }
      final items = [
        for (final entry in failed)
          if (retrySnapshots.containsKey(entry.item.key)) entry.item,
      ];
      if (!mounted || currentTopicId != topicId) return;
      if (items.isEmpty) continue;
      final chosen = {for (final item in items) item.key};
      var retrySubmitted = false;
      final retryIds = await showDialog<Set<String>>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, updateDialog) => AlertDialog(
            key: const ValueKey('topic-links-retry-confirm'),
            scrollable: true,
            title: Text(retryLabel),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (resumed != null) ...[
                  Text('${l10n.unlink} (${chosen.length})'),
                  ExpansionTile(
                    title: Text(english ? 'Impact' : '查看影响范围'),
                    children: [
                      Text(topic.title),
                      Text(english
                          ? 'Only selected links to this topic will be removed. Original notes are kept.'
                          : '仅解除所选笔记与当前主题的关联，保留原笔记。'),
                    ],
                  ),
                ],
                for (final item in items)
                  CheckboxListTile(
                    key: ValueKey('topic-links-retry-item-${item.key}'),
                    value: chosen.contains(item.key),
                    title: Text(item.value),
                    subtitle: subtitles[item.key],
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (checked) => updateDialog(() {
                      if (checked == true) {
                        chosen.add(item.key);
                      } else {
                        chosen.remove(item.key);
                      }
                    }),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(l10n.cancel),
              ),
              TextButton(
                onPressed: chosen.isEmpty
                    ? null
                    : () {
                        if (retrySubmitted) return;
                        retrySubmitted = true;
                        Navigator.of(dialogContext).pop(Set<String>.of(chosen));
                      },
                child: Text(l10n.confirm),
              ),
            ],
          ),
        ),
      );
      if (retryIds == null || retryIds.isEmpty) continue;
      retried.clear();
      skipped.clear();
      for (final item in items) {
        if (!mounted || currentTopicId != topicId) return;
        if (!retryIds.contains(item.key)) continue;
        final expected = retrySnapshots[item.key]!;
        retried.add(item.key);
        try {
          final result = await store.retryTopicUnlink(
            expected, batchId: batchId, fromPending: resumed != null,
          );
          retrySnapshots.remove(item.key);
          if (result) {
            failed.removeWhere((entry) => entry.item.key == item.key);
            succeeded.add(item);
          } else {
            skipped.add(item.key);
            if (resumed == null) await remember(item.key, conflict: true);
            final i = failed.indexWhere((entry) => entry.item.key == item.key);
            failed[i] = (item: item, reason: l10n.topicUnlinkLinkUnavailable);
          }
        } catch (_) {
          // The transaction rolled back. Keep the failed item for explicit retry.
        }
      }
      if (retried.isNotEmpty) {
        final LinkRetryAttempt attempt = (
          linked: succeeded.map((item) => item.key).where(retried.contains).toList(),
          failed: [
            for (final entry in failed)
              if (retried.contains(entry.item.key) && !skipped.contains(entry.item.key))
                entry.item.key,
          ],
          skipped: skipped.toList(),
        );
        history.add(attempt);
        try {
          await store.recordLinkAttempt(topicId, batchId, attempt, unlink: true);
        } catch (_) {
          historyWriteFailed = true;
        }
      }
      if (mounted && currentTopicId == topicId) setState(() {});
    }
  }

  Future<void> _unlink(DailyNote note) async {
    final topicId = currentTopicId;
    if (topicId == null) return;
    final topic = widget.store.topics.where((t) => t.id == topicId).firstOrNull;
    if (topic == null) return;
    final t = context.l10n.dailynotes;
    String titleOf(DailyNote n) => noteCardTitle(n, t.untitledNote);
    final details = _linkSubtitles([note], titleOf, showDetails: true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(t.unlink),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(topic.title, style: c.theme.typography.titleSmall.primary),
            const SizedBox(height: 8),
            Text(titleOf(note)),
            ?details[note.id],
            const SizedBox(height: 12),
            Text(t.unlinkConfirm),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(context.l10n.dailynotes.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(context.l10n.dailynotes.confirm),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && currentTopicId == topicId) {
      try {
        await widget.store.unlinkNote(note.id, topicId);
      } catch (_) {
        _error();
      }
    }
  }

  Future<void> _deleteTopic(KnowledgeTopic topic) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.l10n.dailynotes.deleteTopic),
        content: Text(context.l10n.dailynotes.deleteTopicHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(context.l10n.dailynotes.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(context.l10n.dailynotes.deleteTopicOnly),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(context.l10n.dailynotes.deleteTopicTree),
          ),
        ],
      ),
    );
    if (result == null) return;
    try {
      await widget.store.deleteTopic(topic.id, includeChildren: result);
    } catch (_) {
      _error();
    }
  }
}

class _TopicLinkPicker extends StatelessWidget {
  const _TopicLinkPicker({
    required this.choices,
    required this.pending,
    required this.actions,
  });

  final List<Widget> choices;
  final Widget pending;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return LayoutBuilder(
      builder: (context, constraints) {
        // In a short window the title and wrapped actions can consume the
        // whole list. Scroll the heading and pending links with the choices.
        final short = constraints.maxHeight < 400;
        return AlertDialog(
          insetPadding: short ? const EdgeInsets.all(12) : null,
          contentPadding: short ? const EdgeInsets.all(8) : null,
          actionsPadding: short ? const EdgeInsets.all(8) : null,
          title: short ? null : Text(t.selectNotes),
          semanticLabel: short ? t.selectNotes : null,
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (short) ...[
                  Semantics(
                    header: true,
                    child: Text(
                      t.selectNotes,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: pending,
                  ),
                ],
                if (choices.isEmpty) Text(t.noneAvailable),
                ...choices,
              ],
            ),
          ),
          actions: [if (!short) pending, ...actions],
        );
      },
    );
  }
}

class _TopicHeading extends StatelessWidget {
  const _TopicHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      // Wrap before fitting the two lines into the existing toolbar height.
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: bounds.maxWidth),
        child: Text(
          title,
          style: context.theme.typography.titleMedium.onSurface,
          softWrap: true,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.theme.typography.titleSmall.emphasized.onSurface,
  );
}

class DailyNotesEmptyState extends StatelessWidget {
  const DailyNotesEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
    child: Column(
      children: [
        Icon(icon, size: 34, color: context.theme.colors.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(title, style: context.theme.typography.titleMedium.onSurface),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: context.theme.typography.bodyMedium.onSurfaceVariant,
        ),
      ],
    ),
  );
}

Future<void> _createFolderIn(
  BuildContext context,
  DailyNotesStore store, {
  String? parentId,
}) => _showNameSaveDialog(
  context,
  title: context.l10n.dailynotes.newFolder,
  save: (name) async {
    await store.createFolder(name, parentId: parentId);
  },
);

Future<void> _showNameSaveDialog(
  BuildContext context, {
  required String title,
  Widget? subtitle,
  required Future<void> Function(String name) save,
  String initialName = '',
  int maxLength = 120,
  String? Function(String)? validate,
  String? Function(Object)? errorLabel,
}) {
  final t = context.l10n.dailynotes;
  var input = initialName;
  var saving = false;
  String? failure;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        Future<void> submit() async {
          final name = input.trim();
          if (saving) return;
          final error = validate?.call(name);
          if (error != null) {
            update(() => failure = error);
            return;
          }
          if (name.isEmpty) return;
          update(() {
            saving = true;
            failure = null;
          });
          try {
            await save(name);
            if (dialog.mounted) Navigator.of(dialog).pop();
          } catch (error) {
            if (context.mounted) {
              update(() {
                saving = false;
                failure = errorLabel?.call(error) ?? t.saveFailed;
              });
            }
          }
        }

        return PopScope(
          canPop: !saving,
          child: AlertDialog(
            scrollable: subtitle != null,
            title: subtitle == null
                ? Text(title)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [Text(title), subtitle],
                  ),
            content: TextFormField(
              initialValue: initialName,
              autofocus: true,
              maxLength: maxLength,
              readOnly: saving,
              decoration: InputDecoration(
                errorText: failure,
                errorMaxLines: 3,
              ),
              onChanged: (value) => input = value,
              onFieldSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(dialog).pop(),
                child: Text(t.cancel),
              ),
              TextButton(
                onPressed: saving ? null : submit,
                child: Text(t.confirm),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _FolderAliasPage extends StatelessWidget {
  const _FolderAliasPage({required this.store, required this.folderId});

  final DailyNotesStore store;
  final String folderId;

  Future<void> _edit(
    BuildContext context,
    DailyFolderPathSnapshot path, [
    FolderAlias? original,
  ]) {
    final t = context.l10n.dailynotes;
    return _showNameSaveDialog(
      context,
      title: original == null ? t.addFolderAlias : t.editFolderAlias,
      subtitle: Text(path.locationLabel(t.uncategorized)),
      initialName: original?.name ?? '',
      maxLength: folderAliasMaxLength,
      validate: (name) => name.isEmpty || name.length > folderAliasMaxLength
          ? t.folderAliasLength
          : null,
      errorLabel: (error) => switch (error) {
        DuplicateFolderAlias() => t.folderAliasDuplicate,
        FolderAliasConflict() => t.folderAliasChanged,
        _ => null,
      },
      save: (name) => store.saveFolderAlias(path, name, original: original),
    );
  }

  Future<void> _remove(
    BuildContext context,
    DailyFolderPathSnapshot path,
    FolderAlias alias,
  ) async {
    final t = context.l10n.dailynotes;
    final confirmed = await MAlert.confirm(
      context,
      title: t.removeFolderAlias,
      message: t.removeFolderAliasHint(alias: alias.name),
      confirmLabel: t.confirm,
      cancelLabel: t.cancel,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await store.removeFolderAlias(path, alias);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is FolderAliasConflict ? t.folderAliasChanged : t.saveFailed,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return Scaffold(
      appBar: AppBar(title: Text(t.folderAliases)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final path = store.folderPathSnapshot(folderId);
            if (path == null) return Center(child: Text(t.moveTargetChanged));
            final aliases = store.folderAliases
                .where((alias) => alias.folderId == folderId)
                .toList();
            return ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: [
                Text(
                  path.locationLabel(t.uncategorized),
                  style: context.theme.typography.titleMedium.onSurface,
                ),
                const SizedBox(height: 8),
                Text(t.folderAliasesLocal),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => _edit(context, path),
                  icon: const Icon(LucideIcons.plus),
                  label: Text(t.addFolderAlias),
                ),
                const SizedBox(height: 16),
                if (aliases.isEmpty) Text(t.folderAliasesEmpty),
                for (final alias in aliases)
                  ListTile(
                    key: ValueKey(alias.id),
                    contentPadding: EdgeInsets.zero,
                    title: Text(alias.name),
                    onTap: () => _edit(context, path, alias),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: t.editFolderAlias,
                          onPressed: () => _edit(context, path, alias),
                          icon: const Icon(LucideIcons.pencil),
                        ),
                        IconButton(
                          tooltip: t.removeFolderAlias,
                          onPressed: () => _remove(context, path, alias),
                          icon: const Icon(LucideIcons.x),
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
}

/// Opens the same folder browser used by the notes workspace in manage mode.
class DailyNotesFolderManagementPage extends StatelessWidget {
  const DailyNotesFolderManagementPage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  Widget build(BuildContext context) => _FolderBrowser(
    store: store,
    manage: true,
    onCreate: ({parentId}) =>
        _createFolderIn(context, store, parentId: parentId),
  );
}

class _FolderBrowser extends StatefulWidget {
  const _FolderBrowser({
    required this.store,
    required this.onCreate,
    this.manage = false,
    this.builtInFolderAliases = const <String, List<String>>{},
    this.userFolderAliases = const <String, List<String>>{},
  });
  final bool manage;
  final Map<String, List<String>> builtInFolderAliases;
  final Map<String, List<String>> userFolderAliases;
  final DailyNotesStore store;
  final Future<void> Function({String? parentId}) onCreate;

  @override
  State<_FolderBrowser> createState() => _FolderBrowserState();
}

enum _FolderAction { add, rename, aliases, remove }

class _FolderPath {
  const _FolderPath(this.folder, this.path);
  final DailyFolder folder;
  final String path;

  // A literal " / " in a folder name must not look like a parent boundary.
  // Keep the unquoted search key and folder ID unchanged.
  String resultLabel(BuildContext context, DailyNotesStore store) {
    final t = context.l10n.dailynotes;
    final location = store.folderPathSnapshot(folder.id)
        ?.locationLabel(t.uncategorized);
    return '${t.folderTree} / ${location ?? path}';
  }
}

List<_FolderPath> _folderPaths(DailyNotesStore store) {
  final children = <String?, List<DailyFolder>>{};
  for (final folder in store.folders) {
    children.putIfAbsent(folder.parentId, () => []).add(folder);
  }
  final result = <_FolderPath>[];
  final pending = <(DailyFolder, String)>[];
  for (final root in (children[null] ?? const <DailyFolder>[]).reversed) {
    pending.add((root, ''));
  }
  final seen = <String>{};
  while (pending.isNotEmpty) {
    final (folder, prefix) = pending.removeLast();
    if (!seen.add(folder.id)) continue;
    final path = prefix.isEmpty ? folder.name : '$prefix / ${folder.name}';
    result.add(_FolderPath(folder, path));
    for (final child
        in (children[folder.id] ?? const <DailyFolder>[]).reversed) {
      pending.add((child, path));
    }
  }
  return result;
}

List<DailyFolder> _folderBranchPath(DailyNotesStore store, String? branchId) {
  final folders = {for (final folder in store.folders) folder.id: folder};
  final path = <DailyFolder>[];
  final seen = <String>{};
  var id = branchId;
  while (id != null && seen.add(id)) {
    final folder = folders[id];
    if (folder == null) return [];
    path.add(folder);
    id = folder.parentId;
  }
  if (id != null) return [];
  return path.reversed.toList();
}

String _folderPathQuery(String query) => query.contains('/')
    ? query.split('/').map((part) => part.trim()).join(' / ')
    : query;

List<_FolderPath> _searchFolderPaths(DailyNotesStore store, String query) {
  final pathQuery = _folderPathQuery(query);
  final matches = _folderPaths(store).where((entry) {
    final path = entry.path.toLowerCase();
    // Keep literal matches too: a folder name may itself contain a slash.
    return path.contains(query) ||
        (pathQuery != query && path.contains(pathQuery));
  }).toList();
  // Preserve the original tree order within the exact and partial groups.
  return [
    ...matches.where((entry) => _exactFolderPath(entry, query, pathQuery)),
    ...matches.where((entry) => !_exactFolderPath(entry, query, pathQuery)),
  ];
}

bool _exactFolderPath(_FolderPath entry, String query, String pathQuery) =>
    entry.folder.name.toLowerCase() == query ||
    entry.path.toLowerCase() == query ||
    entry.path.toLowerCase() == pathQuery;

/// Appends explicit-alias hits after the existing [ordered] results.
///
/// Existing literal results keep their order; alias-only folders follow in
/// original tree order, de-duplicated by folder ID. No navigation, no writes.
List<_FolderPath> _appendFolderAliasPaths(
  DailyNotesStore store,
  String query,
  List<_FolderPath> ordered, {
  required Map<String, List<String>> builtInAliases,
  required Map<String, List<String>> userAliases,
}) {
  if (query.isEmpty) return ordered;
  final custom = {
    for (final entry in userAliases.entries) entry.key: [...entry.value],
  };
  for (final alias in store.folderAliases) {
    (custom[alias.name] ??= <String>[]).add(alias.folderId);
  }
  if (builtInAliases.isEmpty && custom.isEmpty) return ordered;
  final paths = _folderPaths(store).toList();
  final aliasIds = matchExplicitFolderAliasIds(
    query: query,
    folderIds: paths.map((entry) => entry.folder.id),
    builtInAliases: builtInAliases,
    userAliases: custom,
  );
  if (aliasIds.isEmpty) return ordered;
  final hits = aliasIds.toSet();
  final seen = {for (final entry in ordered) entry.folder.id};
  return [
    ...ordered,
    for (final entry in paths)
      if (hits.contains(entry.folder.id) && seen.add(entry.folder.id)) entry,
  ];
}

/// Full pinyin for the leaf, or a typo in a single path component.
List<_FolderPath> _suggestFolderPaths(
  DailyNotesStore store,
  String query,
  List<_FolderPath> matches,
) {
  final pathQuery = _folderPathQuery(query);
  if (query.isEmpty ||
      matches.any((entry) => _exactFolderPath(entry, query, pathQuery))) {
    return const [];
  }
  final parts = query.split('/').map((part) => part.trim()).toList();
  final name = parts.last;
  final parentCount = parts.length - 1;
  if (name.isEmpty) return const [];
  final inputs = parts.map((part) => part.runes.toList()).toList();
  final allowLeafTypo = inputs.last.length >= 2 && inputs.last.length <= 40;
  final matchedIds = matches.map((entry) => entry.folder.id).toSet();
  final suggestions = <(int, int, _FolderPath)>[];
  final nameOnly = <(int, int, _FolderPath)>[];
  final indexed = _folderPaths(store);
  // Carry depth and the one correction down real parent links. Never split
  // the display path: a slash inside a folder name is not another level.
  final prefixes = <String?, (int, int)>{null: (0, 0)};
  for (var index = 0; index < indexed.length; index++) {
    final entry = indexed[index];
    final folder = entry.folder;
    final candidate = folder.name.toLowerCase();
    final prefix = prefixes[folder.parentId];
    if (prefix != null && prefix.$1 < parentCount) {
      final (depth, prior) = prefix;
      if (candidate == parts[depth]) {
        prefixes[folder.id] = (depth + 1, prior);
      } else if (prior == 0 && !candidate.contains('/')) {
        final distance = _folderTypoDistance(inputs[depth], candidate);
        if (distance != null) prefixes[folder.id] = (depth + 1, distance);
      }
    }
    if (matchedIds.contains(folder.id)) continue;
    final exactParent = parentCount == 0 || prefix == (parentCount, 0);
    if (prefix != null &&
        prefix.$1 == parentCount &&
        prefix.$2 > 0 &&
        candidate == name) {
      suggestions.add((prefix.$2, index, entry));
      continue;
    }
    if (!allowLeafTypo) continue;
    if (exactParent && matchesFullFolderPinyin(folder.name, name)) {
      suggestions.add((0, index, entry));
      continue;
    }
    final distance = _folderTypoDistance(inputs.last, candidate);
    if (distance != null) {
      // Keep the original name-only suggestions as a fallback, after paths
      // that account for the user's complete query.
      (exactParent ? suggestions : nameOnly).add((distance, index, entry));
    }
  }
  for (final group in [suggestions, nameOnly]) {
    group.sort((a, b) {
      final byDistance = a.$1.compareTo(b.$1);
      return byDistance == 0 ? a.$2.compareTo(b.$2) : byDistance;
    });
  }
  return suggestions
      .followedBy(nameOnly)
      .take(3)
      .map((item) => item.$3)
      .toList();
}

int? _folderTypoDistance(List<int> input, String name) {
  if (input.length < 2 || input.length > 40) return null;
  final limit = input.length >= 6 ? 2 : 1;
  final candidate = name.runes.toList();
  if (candidate.length > 40 ||
      (candidate.length - input.length).abs() > limit) {
    return null;
  }
  final distance = _editDistanceWithin(input, candidate, limit);
  return distance == 0 ? null : distance;
}

int? _editDistanceWithin(List<int> a, List<int> b, int limit) {
  var previous = List<int>.generate(b.length + 1, (index) => index);
  for (var row = 1; row <= a.length; row++) {
    final current = List<int>.filled(b.length + 1, 0)..[0] = row;
    var minimum = current[0];
    for (var column = 1; column <= b.length; column++) {
      final insertion = current[column - 1] + 1;
      final deletion = previous[column] + 1;
      final substitution =
          previous[column - 1] + (a[row - 1] == b[column - 1] ? 0 : 1);
      final best = insertion < deletion ? insertion : deletion;
      current[column] = best < substitution ? best : substitution;
      if (current[column] < minimum) minimum = current[column];
    }
    if (minimum > limit) return null;
    previous = current;
  }
  return previous.last <= limit ? previous.last : null;
}

class _FolderSuggestions extends StatelessWidget {
  const _FolderSuggestions({
    required this.query,
    required this.suggestions,
    required this.onSelect,
  });
  final String query;
  final List<_FolderPath> suggestions;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => suggestions.isEmpty
      ? const SizedBox.shrink()
      : ExpansionTile(
          key: ValueKey('folder-suggestions-$query'),
          title: Text(context.l10n.dailynotes.similarFolders),
          children: [
            for (final entry in suggestions)
              ListTile(
                key: ValueKey('folder-suggestion-${entry.folder.id}'),
                leading: const Icon(LucideIcons.folder),
                title: Text(entry.folder.name),
                subtitle: Text(
                  '${context.l10n.dailynotes.folderTree} / ${entry.path}',
                ),
                onTap: () => onSelect(entry.folder.id),
              ),
          ],
        );
}

class _FolderBrowserState extends State<_FolderBrowser> {
  final _search = TextEditingController();
  final _folderScroll = ScrollController();
  final _returnOffsets = <String, ({String? parent, double offset})>{};
  bool _searchOpen = false;
  String? _branchId;

  @override
  void dispose() {
    _search.dispose();
    _folderScroll.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    if (!_searchOpen && _folderScroll.hasClients) {
      _folderScroll.jumpTo(0);
    }
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) _search.clear();
    });
  }

  List<DailyFolder> _branchPath() => _folderBranchPath(widget.store, _branchId);

  void _enterBranch(String? id, {bool returning = false}) {
    final previous = _branchId;
    final origin = returning ? _returnOffsets.remove(previous) : null;
    if (!returning && id != null) {
      _returnOffsets.remove(id);
      if (!_searchOpen &&
          _folderScroll.hasClients &&
          widget.store.folders.any(
            (f) => f.id == id && f.parentId == previous,
          )) {
        _returnOffsets[id] = (parent: previous, offset: _folderScroll.offset);
      }
    }
    // A whole-tree query hides the current path and its folder actions.
    if (_folderScroll.hasClients) _folderScroll.jumpTo(0);
    setState(() {
      _branchId = id;
      _search.clear();
      _searchOpen = false;
    });
    // Wait for the parent list to lay out before restoring its scroll range.
    if (origin != null && origin.parent == id && origin.offset > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _branchId != id || !_folderScroll.hasClients) return;
        // A lazy list initially estimates its extent. Let the scroll position
        // settle against the actual bounds once the target rows are laid out.
        _folderScroll.jumpTo(origin.offset);
      });
    }
  }

  void _goUp() {
    final path = _branchPath();
    _enterBranch(
      path.length > 1 ? path[path.length - 2].id : null,
      returning: true,
    );
  }

  void _selectFolder(String id) {
    if (widget.manage) {
      _enterBranch(id);
      return;
    }
    if (_branchId == null) {
      Navigator.pop(context, id);
      return;
    }
    setState(() => _branchId = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, id);
    });
  }

  Widget _breadcrumbs(List<DailyFolder> path) {
    final shown = path.length > 3
        ? [path.first, ...path.skip(path.length - 2)]
        : path;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          TextButton(
            onPressed: () => _enterBranch(null),
            child: Text(context.l10n.dailynotes.folderTree),
          ),
          for (var i = 0; i < shown.length; i++) ...[
            if (path.length > 3 && i == 1)
              TextButton(onPressed: _openPathList, child: const Text('…')),
            const Icon(LucideIcons.chevronRight, size: 14),
            TextButton(
              onPressed: () => _enterBranch(shown[i].id),
              child: Text(shown[i].name),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openPathList() async {
    final branchId = _branchId;
    if (branchId == null) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _FolderPathSheet(
        store: widget.store,
        branchId: branchId,
        builtInAliases: widget.builtInFolderAliases,
        userAliases: widget.userFolderAliases,
      ),
    );
    if (!mounted || selected == null) return;
    if (!widget.store.folders.any((folder) => folder.id == selected)) {
      _showError(changed: true);
      return;
    }
    _enterBranch(selected);
  }

  Future<void> _act(DailyFolder folder, _FolderAction action) async {
    if (action == _FolderAction.aliases) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _FolderAliasPage(
            store: widget.store,
            folderId: folder.id,
          ),
        ),
      );
      return;
    }
    if (action == _FolderAction.add) {
      await widget.onCreate(parentId: folder.id);
      return;
    }
    if (action == _FolderAction.rename) {
      String? adjustedName;
      await _showNameSaveDialog(
        context,
        title: context.l10n.dailynotes.renameFolder,
        initialName: folder.name,
        save: (name) async {
          final renamed = await widget.store.renameFolder(folder.id, name);
          if (renamed.name != name) adjustedName = renamed.name;
        },
      );
      if (mounted && adjustedName != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.dailynotes.folderRenamedTo(name: adjustedName!),
            ),
          ),
        );
      }
      return;
    }
    final DailyFolderRemovalPlan plan;
    try {
      plan = await widget.store.planFolderRemoval(folder.id);
      if (!mounted) return;
      final parentPath = _folderBranchPath(widget.store, plan.parentId);
      final destination = parentPath.isEmpty
          ? context.l10n.dailynotes.uncategorized
          : parentPath.map((folder) => folder.name).join(' / ');
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            context.l10n.dailynotes.removeFolderTitle(name: plan.folderName),
          ),
          content: Text(
            context.l10n.dailynotes.removeFolderImpact(
              notes: plan.noteCount,
              trashed: plan.trashedNoteCount,
              folders: plan.childFolderCount,
              destination: destination,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(context.l10n.dailynotes.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(context.l10n.dailynotes.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await widget.store.removeFolder(plan);
    } catch (error) {
      if (!mounted) return;
      final changed =
          error is StateError && error.message == 'folder_removal_plan_changed';
      _showError(changed: changed);
      return;
    }
    if (!mounted ||
        plan.childFolders.isEmpty ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _showPromotedFolders(plan);
  }

  Future<void> _showPromotedFolders(DailyFolderRemovalPlan plan) async {
    final store = widget.store;
    final selected = await showModalBottomSheet<DailyFolderPathSnapshot>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final t = context.l10n.dailynotes;
          final siblings = {
            for (final folder in store.folders)
              if (folder.parentId == plan.parentId) folder.id: folder.name,
          };
          return SafeArea(
            top: false,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: plan.childFolderCount + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return ListTile(
                    title: Text(
                      t.promotedFolders(name: plan.folderName),
                      style: context.theme.typography.titleMedium.onSurface,
                    ),
                    trailing: IconButton(
                      tooltip: context.l10n.common.close,
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(LucideIcons.x),
                    ),
                  );
                }
                final child = plan.childFolders[index - 1];
                final name = siblings[child.id];
                final path = name == null
                    ? null
                    : store.folderPathSnapshot(child.id);
                return ListTile(
                  key: ValueKey('promoted-folder-${child.id}'),
                  enabled: path != null,
                  leading: const Icon(LucideIcons.folder),
                  title: Text(path?.path ?? child.name),
                  subtitle: path == null
                      ? Text(t.promotedFolderUnavailable)
                      : name == child.name
                      ? null
                      : Text(t.promotedFolderOriginal(name: child.name)),
                  trailing: path == null
                      ? null
                      : const Icon(LucideIcons.chevronRight),
                  onTap: path == null
                      ? null
                      : () {
                          if (ModalRoute.of(sheet)?.isCurrent == true) {
                            Navigator.pop(sheet, path);
                          }
                        },
                );
              },
            ),
          );
        },
      ),
    );
    if (!mounted || selected == null) return;
    final id = selected.folderId;
    if (id == null || !selected.matches(store.folderPathSnapshot(id))) {
      _showError(changed: true);
      return;
    }
    _selectFolder(id);
  }

  void _showError({bool changed = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          changed
              ? context.l10n.dailynotes.folderChangedRetry
              : context.l10n.dailynotes.saveFailed,
        ),
      ),
    );
  }

  Future<bool> _checkBranch(DailyFolderPathSnapshot path) async {
    try {
      await widget.store.refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.dailynotes.batchMoveLocationUnknown),
          ),
        );
      }
      return false;
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    if (_branchId != path.folderId ||
        !path.matches(widget.store.folderPathSnapshot(path.folderId))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dailynotes.moveTargetChanged)),
      );
      return false;
    }
    return true;
  }

  Widget _currentFolder(DailyFolder folder, DailyFolderPathSnapshot path) {
    final t = context.l10n.dailynotes;
    return ListTile(
      key: ValueKey('current-folder-${folder.id}'),
      leading: const Icon(LucideIcons.folder),
      title: Text(widget.manage ? t.currentFolder : t.viewFolderNotes),
      subtitle: Text(path.path),
      trailing: _menu(folder, branch: path),
      onTap: widget.manage
          ? null
          : () async {
              if (await _checkBranch(path)) _selectFolder(folder.id);
            },
    );
  }

  Widget _menu(DailyFolder folder, {DailyFolderPathSnapshot? branch}) =>
      PopupMenuButton<(_FolderAction, DailyFolderPathSnapshot?)>(
        tooltip: branch == null
            ? context.l10n.dailynotes.folderMore
            : context.l10n.dailynotes.currentFolderMore(path: branch.path),
        icon: branch == null ? null : const Icon(LucideIcons.ellipsis),
        onSelected: (choice) async {
          final (action, path) = choice;
          if (path != null &&
              (path.folderId != folder.id || !await _checkBranch(path))) {
            return;
          }
          await _act(folder, action);
        },
        // Keep the path the user saw when the menu opened, even if the folder
        // list rebuilds while the popup is on screen.
        itemBuilder: (context) => [
          PopupMenuItem(
            value: (_FolderAction.add, branch),
            child: Text(context.l10n.dailynotes.newFolder),
          ),
          PopupMenuItem(
            value: (_FolderAction.rename, branch),
            child: Text(context.l10n.dailynotes.rename),
          ),
          PopupMenuItem(
            value: (_FolderAction.aliases, branch),
            child: Text(context.l10n.dailynotes.folderAliases),
          ),
          PopupMenuItem(
            value: (_FolderAction.remove, branch),
            child: Text(context.l10n.dailynotes.delete),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _branchId == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _branchId != null) _goUp();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: _branchId == null ? null : BackButton(onPressed: _goUp),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(context.l10n.dailynotes.folderTree),
        ),
        actions: [
          IconButton(
            onPressed: _toggleSearch,
            tooltip: context.l10n.dailynotes.searchFolders,
            icon: Icon(_searchOpen ? LucideIcons.x : LucideIcons.search),
          ),
          IconButton(
            onPressed: () => widget.onCreate(parentId: _branchId),
            tooltip: context.l10n.dailynotes.newFolder,
            icon: const Icon(LucideIcons.folderPlus),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final branchPath = _branchPath();
          if (_branchId != null && branchPath.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _branchId != null && _branchPath().isEmpty) {
                setState(() => _branchId = null);
              }
            });
          }
          final branchId = branchPath.isEmpty ? null : _branchId;
          final query = _search.text.trim().toLowerCase();
          final ordered = _appendFolderAliasPaths(
            widget.store,
            query,
            _searchFolderPaths(widget.store, query),
            builtInAliases: widget.builtInFolderAliases,
            userAliases: widget.userFolderAliases,
          );
          return ListView(
            controller: _folderScroll,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              if (branchId != null && query.isEmpty) ...[
                _breadcrumbs(branchPath),
                if (widget.store.folderPathSnapshot(branchId) case final path?)
                  _currentFolder(branchPath.last, path),
              ],
              if (_searchOpen)
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: context.l10n.dailynotes.searchFolders,
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: context.l10n.dailynotes.clearFolderSearch,
                            icon: const Icon(LucideIcons.x),
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
              if (query.isNotEmpty) ...[
                if (ordered.isEmpty)
                  ListTile(
                    title: Text(context.l10n.dailynotes.noFolderMatches),
                  ),
                for (final entry in ordered)
                  ListTile(
                    key: ValueKey('folder-search-${entry.folder.id}'),
                    leading: const Icon(LucideIcons.folder),
                    title: Text(entry.folder.name),
                    subtitle: Text(entry.resultLabel(context, widget.store)),
                    trailing: _menu(entry.folder),
                    onTap: () => _selectFolder(entry.folder.id),
                  ),
                _FolderSuggestions(
                  query: query,
                  suggestions: _suggestFolderPaths(
                    widget.store,
                    query,
                    ordered,
                  ),
                  onSelect: _selectFolder,
                ),
              ] else ...[
                if (branchId == null && !widget.manage)
                  ListTile(
                    title: Text(context.l10n.dailynotes.uncategorized),
                    leading: const Icon(LucideIcons.folder),
                    onTap: () => _selectFolder(''),
                  ),
                if (widget.manage &&
                    branchId == null &&
                    widget.store.folders.isEmpty)
                  ListTile(title: Text(context.l10n.dailynotes.noFolders)),
                ..._children(context, branchId, <String>{}, 0),
              ],
            ],
          );
        },
      ),
    ),
  );

  List<Widget> _children(
    BuildContext context,
    String? parentId,
    Set<String> ancestors,
    int depth,
  ) => [
    for (final folder in widget.store.folders.where(
      (f) => f.parentId == parentId,
    ))
      if (!ancestors.contains(folder.id))
        _FolderTreeRow(
          key: ValueKey(folder.id),
          folder: folder,
          childRows:
              depth >= 2 &&
                  widget.store.folders.any(
                    (child) =>
                        child.parentId == folder.id &&
                        !ancestors.contains(child.id),
                  )
              ? [
                  ListTile(
                    title: Text(context.l10n.dailynotes.enterFolderBranch),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => _enterBranch(folder.id),
                  ),
                ]
              : _children(context, folder.id, {
                  ...ancestors,
                  folder.id,
                }, depth + 1),
          onOpen: () => _selectFolder(folder.id),
          menu: _menu(folder),
        ),
  ];
}

/// A collapsed breadcrumb opens the current ancestor list. Search is opt-in;
/// when active it searches the entire tree without changing folder identities.
class _FolderPathSheet extends StatefulWidget {
  const _FolderPathSheet({
    required this.store,
    required this.branchId,
    required this.builtInAliases,
    required this.userAliases,
  });
  final DailyNotesStore store;
  final String branchId;
  final Map<String, List<String>> builtInAliases;
  final Map<String, List<String>> userAliases;

  @override
  State<_FolderPathSheet> createState() => _FolderPathSheetState();
}

class _FolderPathSheetState extends State<_FolderPathSheet> {
  final _search = TextEditingController();
  bool _searchOpen = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final available = (MediaQuery.sizeOf(context).height - keyboard).clamp(
      0.0,
      double.infinity,
    );
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(
        height: available * .75,
        child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final query = _search.text.trim().toLowerCase();
            final ancestors = _folderBranchPath(widget.store, widget.branchId);
            final matches = query.isEmpty
                ? <_FolderPath>[]
                : _appendFolderAliasPaths(
                    widget.store,
                    query,
                    _searchFolderPaths(widget.store, query),
                    builtInAliases: widget.builtInAliases,
                    userAliases: widget.userAliases,
                  );
            return Column(
              children: [
                ListTile(
                  title: Text(context.l10n.dailynotes.folderTree),
                  trailing: IconButton(
                    key: const ValueKey('folder-path-search-toggle'),
                    tooltip: context.l10n.dailynotes.searchFolders,
                    icon: Icon(
                      _searchOpen ? LucideIcons.x : LucideIcons.search,
                    ),
                    onPressed: () => setState(() {
                      _searchOpen = !_searchOpen;
                      if (!_searchOpen) _search.clear();
                    }),
                  ),
                ),
                if (_searchOpen)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      key: const ValueKey('folder-path-search'),
                      controller: _search,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: context.l10n.dailynotes.searchFolders,
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip:
                                    context.l10n.dailynotes.clearFolderSearch,
                                icon: const Icon(LucideIcons.x),
                                onPressed: () => setState(_search.clear),
                              ),
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      if (query.isEmpty) ...[
                        for (final folder in ancestors)
                          ListTile(
                            key: ValueKey('folder-path-ancestor-${folder.id}'),
                            title: Text(folder.name),
                            onTap: () => Navigator.pop(context, folder.id),
                          ),
                      ] else ...[
                        if (matches.isEmpty)
                          ListTile(
                            title: Text(
                              context.l10n.dailynotes.noFolderMatches,
                            ),
                          ),
                        for (final entry in matches)
                          ListTile(
                            key: ValueKey(
                              'folder-path-result-${entry.folder.id}',
                            ),
                            leading: const Icon(LucideIcons.folder),
                            title: Text(entry.folder.name),
                            subtitle: Text(entry.resultLabel(context, widget.store)),
                            onTap: () =>
                                Navigator.pop(context, entry.folder.id),
                          ),
                        _FolderSuggestions(
                          query: query,
                          suggestions: _suggestFolderPaths(
                            widget.store,
                            query,
                            matches,
                          ),
                          onSelect: (id) => Navigator.pop(context, id),
                        ),
                      ],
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
}

class _FolderTreeRow extends StatefulWidget {
  const _FolderTreeRow({
    super.key,
    required this.folder,
    required this.childRows,
    required this.onOpen,
    required this.menu,
  });
  final DailyFolder folder;
  final List<Widget> childRows;
  final VoidCallback onOpen;
  final Widget menu;

  @override
  State<_FolderTreeRow> createState() => _FolderTreeRowState();
}

class _FolderTreeRowState extends State<_FolderTreeRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    onExpansionChanged: (value) => setState(() => _expanded = value),
    leading: const Icon(LucideIcons.folder),
    title: InkWell(
      onTap: widget.onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(widget.folder.name),
      ),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          _expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
          size: 18,
        ),
        widget.menu,
      ],
    ),
    childrenPadding: const EdgeInsets.only(left: 16),
    children: widget.childRows.isEmpty
        ? [
            ListTile(
              title: Text(context.l10n.dailynotes.folder),
              onTap: widget.onOpen,
            ),
          ]
        : widget.childRows,
  );
}
