import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../../home/diary_long_records.dart';
import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart';
import '../notes/note_card.dart';
import '../notes/rich_note_editor_page.dart';
import 'daily_notes_archived_diaries.dart';

/// Browses archived records in their original categories and hierarchies.
class DailyNotesArchivePage extends StatefulWidget {
  const DailyNotesArchivePage({super.key, required this.store});

  final DailyNotesStore store;

  @override
  State<DailyNotesArchivePage> createState() => _DailyNotesArchivePageState();
}

class _DailyNotesArchivePageState extends State<DailyNotesArchivePage>
    with TickerProviderStateMixin {
  late final TabController _categories;
  late final TabController _noteViews;
  final List<String> _folderPath = [];
  final List<String> _topicPath = [];
  final Set<int> _openedCategories = {1};
  int _category = 1;
  int _noteView = 0;
  int _diaryRefresh = 0;
  int _longRecordRefresh = 0;

  @override
  void initState() {
    super.initState();
    _categories = TabController(
      length: 3,
      initialIndex: _category,
      vsync: this,
    );
    _noteViews = TabController(length: 2, vsync: this);
    widget.store.addListener(_storeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void didUpdateWidget(covariant DailyNotesArchivePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_storeChanged);
      widget.store.addListener(_storeChanged);
      _folderPath.clear();
      _topicPath.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    _categories.dispose();
    _noteViews.dispose();
    super.dispose();
  }

  void _storeChanged() {
    if (!mounted) return;
    setState(() {
      _trimPath(_folderPath, {
        for (final f in widget.store.foldersWithArchivedNotes) f.id: f.parentId,
      });
      _trimPath(_topicPath, {
        for (final t in widget.store.topicsWithArchivedNotes) t.id: t.parentId,
      });
    });
  }

  void _trimPath(List<String> path, Map<String, String?> parents) {
    String? parent;
    var valid = 0;
    for (final id in path) {
      if (!parents.containsKey(id) || parents[id] != parent) break;
      parent = id;
      valid++;
    }
    if (valid < path.length) path.removeRange(valid, path.length);
  }

  Future<void> _refresh() async {
    final store = widget.store;
    try {
      await store.refresh();
    } catch (_) {
      if (mounted &&
          identical(store, widget.store) &&
          ModalRoute.of(context)?.isCurrent == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.dailynotesNavigation.archiveLoadFailed),
          ),
        );
      }
    }
  }

  Future<void> _openNote(String id) async {
    final note = widget.store.archivedNotes.where((item) => item.id == id).firstOrNull;
    if (note == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RichNoteEditorPage(
          store: widget.store,
          note: note,
          archivedFolderBuilder: (_) =>
              _ArchivedNoteFolder(store: widget.store, noteId: id),
          archivedTopicsBuilder: (_) =>
              _ArchivedNoteTopics(store: widget.store, noteId: id),
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  List<String> get _activePath => _noteView == 0 ? _folderPath : _topicPath;

  @override
  Widget build(BuildContext context) {
    final canLeave = _category != 1 || _activePath.isEmpty;
    return PopScope(
      canPop: canLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !canLeave) setState(() => _activePath.removeLast());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.dailynotesNavigation.archive),
          actions: [
            IconButton(
              tooltip: context.l10n.dailynotesNavigation.refresh,
              onPressed: () async {
                if (_category == 0) setState(() => _diaryRefresh++);
                if (_category == 2) setState(() => _longRecordRefresh++);
                await _refresh();
              },
              icon: const Icon(LucideIcons.refreshCw),
            ),
          ],
          bottom: TabBar(
            controller: _categories,
            onTap: (value) => setState(() {
              _category = value;
              _openedCategories.add(value);
            }),
            tabs: [
              Tab(text: context.l10n.dailynotesNavigation.archiveDiary),
              Tab(text: context.l10n.dailynotesNavigation.archiveNotes),
              Tab(text: context.l10n.dailynotesNavigation.archiveLongRecords),
            ],
          ),
        ),
        body: IndexedStack(
          index: _category,
          children: [
            if (_openedCategories.contains(0))
              DailyNotesArchivedDiaries(refreshCount: _diaryRefresh)
            else
              const SizedBox.shrink(),
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    context.l10n.dailynotesNavigation.archiveLocalOnly,
                    style: context.theme.typography.labelSmall.onSurfaceVariant,
                  ),
                ),
                TabBar(
                  controller: _noteViews,
                  onTap: (value) => setState(() => _noteView = value),
                  tabs: [
                    Tab(text: context.l10n.dailynotes.ordinaryNotes),
                    Tab(text: context.l10n.dailynotes.knowledgeBase),
                  ],
                ),
                Expanded(
                  child: IndexedStack(
                    index: _noteView,
                    children: [_folders(), _topics()],
                  ),
                ),
              ],
            ),
            if (_openedCategories.contains(2))
              DiaryLongRecords.archived(
                store: widget.store,
                refreshCount: _longRecordRefresh,
              )
            else
              const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }

  Widget _breadcrumbs({
    required String root,
    required List<String> path,
    required Map<String, String> names,
  }) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      TextButton(onPressed: () => setState(path.clear), child: Text(root)),
      for (var i = 0; i < path.length; i++) ...[
        const Icon(LucideIcons.chevronRight, size: 14),
        TextButton(
          onPressed: () => setState(() => path.removeRange(i + 1, path.length)),
          child: Text(names[path[i]] ?? ''),
        ),
      ],
    ],
  );

  Widget _folders() {
    final visible = widget.store.foldersWithArchivedNotes;
    final current = _folderPath.lastOrNull;
    final folders = visible
        .where((folder) => folder.parentId == current)
        .toList();
    final knownIds = widget.store.folders.map((folder) => folder.id).toSet();
    final notes = widget.store.archivedNotes
        .where(
          (note) =>
              note.folderId == current ||
              (current == null &&
                  note.folderId != null &&
                  !knownIds.contains(note.folderId)),
        )
        .toList();
    return ListView(
      key: PageStorageKey('archive-folders-${_folderPath.join('/')}'),
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (_folderPath.isNotEmpty)
          _breadcrumbs(
            root: context.l10n.dailynotes.ordinaryNotes,
            path: _folderPath,
            names: {for (final folder in visible) folder.id: folder.name},
          ),
        for (final folder in folders)
          ListTile(
            key: ValueKey('archive-folder-${folder.id}'),
            leading: const Icon(LucideIcons.folder),
            title: Text(folder.name),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => setState(() => _folderPath.add(folder.id)),
          ),
        if (notes.isNotEmpty && current == null)
          ListTile(title: Text(context.l10n.dailynotes.uncategorized)),
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _noteCard(note, 'folder'),
          ),
        if (folders.isEmpty && notes.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(context.l10n.dailynotesNavigation.archiveNotesEmpty),
          ),
      ],
    );
  }

  Widget _topics() {
    final visible = widget.store.topicsWithArchivedNotes;
    final current = _topicPath.lastOrNull;
    final topics = visible.where((topic) => topic.parentId == current).toList();
    final notes = current == null
        ? <DailyNote>[]
        : widget.store.archivedNotesForTopic(current);
    Widget topicTile(KnowledgeTopic topic) => ListTile(
      key: ValueKey('archive-topic-${topic.id}'),
      leading: const Icon(LucideIcons.folderTree),
      title: Text(topic.title),
      trailing: const Icon(LucideIcons.chevronRight),
      onTap: () => setState(() => _topicPath.add(topic.id)),
    );

    return CustomScrollView(
      key: PageStorageKey('archive-topics-${_topicPath.join('/')}'),
      primary: false,
      slivers: [
        if (current == null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverList.builder(
              itemCount: topics.length,
              itemBuilder: (_, index) => topicTile(topics[index]),
            ),
          ),
        if (current != null) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: _breadcrumbs(
                root: context.l10n.dailynotes.knowledgeBase,
                path: _topicPath,
                names: {for (final topic in visible) topic.id: topic.title},
              ),
            ),
          ),
          if (topics.isNotEmpty)
            _topicGroup(
              context.l10n.dailynotes.subtopics,
              topics.length,
              (index) => topicTile(topics[index]),
            ),
          if (notes.isNotEmpty)
            _topicGroup(
              context.l10n.dailynotes.linkedNotes,
              notes.length,
              (index) => _noteCard(notes[index], 'topic'),
            ),
        ],
        if (topics.isEmpty && notes.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.dailynotesNavigation.archiveNotesEmpty),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 32)),
      ],
    );
  }

  Widget _topicGroup(String title, int count, Widget Function(int) row) {
    final scheme = context.theme.colors;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        sliver: SliverList.builder(
          itemCount: count + 1,
          itemBuilder: (context, index) => Padding(
            padding: EdgeInsets.fromLTRB(12, index == 0 ? 12 : 0, 12, 8),
            child: index == 0
                ? Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: context.theme.typography.titleMedium.onSurface,
                    ),
                  )
                : row(index - 1),
          ),
        ),
      ),
    );
  }

  Widget _noteCard(DailyNote note, String view) => DailyNoteCard(
    key: ValueKey('archive-$view-note-${note.id}'),
    note: note,
    trailing: const Icon(LucideIcons.chevronRight, size: 18),
    onTap: () => _openNote(note.id),
  );
}

/// Direct references only. Ancestors identify the path, not additional links.
class _ArchivedNoteTopics extends StatelessWidget {
  const _ArchivedNoteTopics({required this.store, required this.noteId});

  final DailyNotesStore store;
  final String noteId;

  Map<String, String> _paths() {
    if (!store.archivedNotes.any((note) => note.id == noteId)) return {};
    final visible = {
      for (final topic in store.topicsWithArchivedNotes) topic.id: topic,
    };
    final paths = knowledgeTopicPaths(visible);
    return {
      for (final topic in store.topicsForNote(noteId))
        topic.id: ?paths[topic.id],
    };
  }

  void _open(BuildContext context, String topicId, String path, String id) {
    if (_paths()[topicId] != path) return;
    final note = store.archivedNotesForTopic(topicId)
        .where((item) => item.id == id)
        .firstOrNull;
    if (note == null) return;
    if (id == noteId) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RichNoteEditorPage(store: store, note: note),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final zh = LocaleSettings.currentLocale == AppLocale.zh;
    return Scaffold(
      appBar: AppBar(title: Text(t.dailynotesNavigation.topics)),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final paths = _paths();
          if (paths.isEmpty) {
            return Center(
              child: Text(zh ? '当前没有可查看的归档关联路径' : 'No archived links available'),
            );
          }
          final codes = topicDisplayCodes(paths);
          final entries = paths.entries.toList();
          return ListView.builder(
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              final id = entry.key;
              final notes = store.archivedNotesForTopic(id);
              return ExpansionTile(
                key: PageStorageKey(id),
                title: Text(entry.value),
                subtitle: Text([
                  if (codes[id] case final code?) '#$code',
                  t.dailynotesNavigation.archive,
                  '${t.dailynotes.linkedNotes} · ${notes.length}',
                ].join(' · ')),
                children: [
                  for (final note in notes)
                    DailyNoteCard(
                      key: ValueKey(('archive-linked', id, note.id)),
                      note: note,
                      trailing: note.id == noteId
                          ? Tooltip(
                              message: zh ? '返回当前笔记' : 'Return to this note',
                              child: const Icon(LucideIcons.arrowLeft),
                            )
                          : const Icon(LucideIcons.chevronRight),
                      onTap: () => _open(context, id, entry.value, note.id),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// A separate stack keeps both archive tabs at their original locations.
class _ArchivedNoteFolder extends StatefulWidget {
  const _ArchivedNoteFolder({required this.store, required this.noteId});

  final DailyNotesStore store;
  final String noteId;

  @override
  State<_ArchivedNoteFolder> createState() => _ArchivedNoteFolderState();
}

class _ArchivedNoteFolderState extends State<_ArchivedNoteFolder> {
  final _children = <String>[];
  DailyNotesStore get _store => widget.store;

  DailyNote? _archived(String id) =>
      _store.archivedNotes.where((note) => note.id == id).firstOrNull;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final source = _archived(widget.noteId);
    final visible = {
      for (final folder in _store.foldersWithArchivedNotes) folder.id: folder,
    };
    var parent = source?.folderId;
    var depth = 0;
    if (parent != null) {
      for (final id in _children) {
        if (visible[id]?.parentId != parent) break;
        depth++;
        parent = id;
      }
    }
    setState(() => _children.length = depth);
  }

  DailyFolderPathSnapshot? get _location {
    final source = _archived(widget.noteId);
    if (source == null) return null;
    return _store.folderPathSnapshot(_children.lastOrNull ?? source.folderId);
  }

  void _open(DailyFolderPathSnapshot shown, String id) {
    final note = _archived(id);
    if (note == null || note.folderId != shown.folderId ||
        !shown.matches(_location)) {
      return;
    }
    if (id == widget.noteId) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RichNoteEditorPage(store: _store, note: note),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final path = _location;
    final current = path?.folderId;
    final folders = current == null
        ? const <DailyFolder>[]
        : _store.foldersWithArchivedNotes
              .where((folder) => folder.parentId == current)
              .toList();
    return PopScope(
      canPop: _children.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _children.isNotEmpty) setState(_children.removeLast);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(t.currentFolder)),
        body: path == null
            ? Center(child: Text(t.promotedFolderUnavailable))
            : ListView(
                key: PageStorageKey(('archive-location', current)),
                padding: const EdgeInsets.all(16),
                children: [
                  Text(path.locationLabel(t.uncategorized)),
                  for (final folder in folders)
                    ListTile(
                      leading: const Icon(LucideIcons.folder),
                      title: Text(folder.name),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: () {
                        if (!path.matches(_location)) return;
                        if (_store.foldersWithArchivedNotes.any(
                          (f) => f.id == folder.id && f.parentId == current &&
                              f.name == folder.name,
                        )) {
                          setState(() => _children.add(folder.id));
                        }
                      },
                    ),
                  for (final note in _store.archivedNotes)
                    if (note.folderId == current)
                      DailyNoteCard(
                        key: ValueKey(('archive-location-note', note.id)),
                        note: note,
                        trailing: Icon(
                          note.id == widget.noteId
                              ? LucideIcons.arrowLeft
                              : LucideIcons.chevronRight,
                        ),
                        onTap: () => _open(path, note.id),
                      ),
                ],
              ),
      ),
    );
  }
}
