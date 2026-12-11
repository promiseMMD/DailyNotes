import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'appflowy_preview_page.dart';
import 'folder_pinyin_match.dart';
import 'rich_note_editor_page.dart';

class DailyNotesNotesPage extends StatefulWidget {
  const DailyNotesNotesPage({super.key, required this.store})
    : manageTopics = false;

  const DailyNotesNotesPage.manageTopics({super.key, required this.store})
    : manageTopics = true;

  final bool manageTopics;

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
  final _noteSearch = TextEditingController();
  final List<String> _topicPath = [];

  bool get isKnowledgeContext => _tabs.index == 1;
  String? get currentTopicId => _topicPath.lastOrNull;

  @override
  void initState() {
    super.initState();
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

  Future<void> _openNote([DailyNote? note]) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => RichNoteEditorPage(
        store: widget.store,
        note: note,
        folderId: _folderId,
      ),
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

  Future<void> _createTopic() async {
    final parentId = currentTopicId;
    final name = await _askName(
      context,
      currentTopicId == null
          ? context.l10n.dailynotes.newTopic
          : context.l10n.dailynotes.newSubtopic,
    );
    if (name == null || !mounted) return;
    try {
      await widget.store.createTopic(name, parentId: parentId);
    } catch (_) {
      _error();
    }
  }

  Future<void> _browseFolders() async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            _FolderBrowser(store: widget.store, onCreate: _createFolder),
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        _folderId = selected.isEmpty ? null : selected;
        _allNotes = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        // A removed topic must never leave an editable orphan context.
        if (_topicPath.any((id) => !widget.store.topics.any((t) => t.id == id))) {
          _topicPath.clear();
        }
        if (_folderId != null &&
            !widget.store.folders.any((f) => f.id == _folderId)) {
          _folderId = null;
          _allNotes = true;
        }
        final topic = widget.store.topics
            .where((t) => t.id == currentTopicId)
            .firstOrNull;
        return Scaffold(
          appBar: AppBar(
            leading: isKnowledgeContext && currentTopicId != null
                ? BackButton(
                    onPressed: () => setState(() => _topicPath.removeLast()),
                  )
                : null,
            title: Text(
              isKnowledgeContext
                  ? topic?.title ?? l10n.dailynotes.knowledgeBase
                  : l10n.dailynotes.notesTitle,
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
                  tooltip: l10n.dailynotes.searchNotes,
                  icon: Icon(
                    _noteSearchOpen ? LucideIcons.x : LucideIcons.search,
                  ),
                  onPressed: () => setState(() {
                    _noteSearchOpen = !_noteSearchOpen;
                    if (!_noteSearchOpen) _noteSearch.clear();
                  }),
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
              if (isKnowledgeContext && topic != null)
                IconButton(
                  onPressed: () => _deleteTopic(topic),
                  tooltip: l10n.dailynotes.deleteTopic,
                  icon: const Icon(LucideIcons.trash2),
                ),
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
              ? _knowledge(context)
              : TabBarView(
                  controller: _tabs,
                  children: [_notes(context), _knowledge(context)],
                ),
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
    final selected = <String>{};
    String title(DailyNote note) =>
        note.title.trim().isEmpty ? text.untitledNote : note.title;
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
          path.folderId == null ? text.uncategorized : path.path;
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
              for (final note in batch) Text(title(note)),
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
      final failed = <DailyNote>[];
      for (final note in batch) {
        try {
          await store.moveNoteIfUnchanged(
            note.id,
            expectedRevision: note.storageRevision!,
            expectedSourceFolderId: note.folderId,
            destination: target,
          );
        } catch (_) {
          failed.add(note);
        }
      }
      var refreshed = true;
      try {
        await store.refresh();
      } catch (_) {
        refreshed = false;
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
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
              for (final note in failed) Text(title(note)),
              if (!refreshed) Text(text.storeOpenFailed),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(text.confirm),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _managingFolder = false);
    }
  }

  Widget _notes(BuildContext context) {
    final l10n = context.l10n;
    final folders = widget.store.folders;
    final query = _noteSearchOpen ? _noteSearch.text.trim().toLowerCase() : '';
    final tagQuery = query.startsWith('#') ? query.substring(1).trim() : query;
    final notes = widget.store.unarchivedNotes.where((n) {
      if (query.isEmpty) return _allNotes || n.folderId == _folderId;
      return _cardTitle(n, l10n.dailynotes.untitledNote)
              .toLowerCase()
              .contains(query) ||
          n.body.toLowerCase().contains(query) ||
          (tagQuery.isNotEmpty &&
              n.tags.any((tag) => tag.toLowerCase().contains(tagQuery)));
    }).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final folder = folders.where((f) => f.id == _folderId).firstOrNull;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        120 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (_noteSearchOpen)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _noteSearch,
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
                for (final f in folders.take(4))
                  ActionChip(
                    avatar: const Icon(LucideIcons.folder, size: 16),
                    label: Text(
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
                    : folder?.name ?? l10n.dailynotes.uncategorized,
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
                onPressed: () => setState(() {
                  _allNotes = true;
                  _folderId = null;
                }),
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
          )
        else
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DailyNoteCard(note: note, onTap: () => _openNote(note)),
            ),
      ],
    );
  }

  Widget _knowledge(BuildContext context) {
    final l10n = context.l10n;
    final topics = widget.store.topics
        .where((t) => t.parentId == currentTopicId)
        .toList();
    final notes = currentTopicId == null
        ? <DailyNote>[]
        : widget.store.unarchivedNotesForTopic(currentTopicId!);
    if (currentTopicId == null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          120 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (_topicPath.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => setState(_topicPath.clear),
                    child: Text(l10n.dailynotes.knowledgeBase),
                  ),
                  for (var i = 0; i < _topicPath.length; i++) ...[
                    const Icon(LucideIcons.chevronRight, size: 14),
                    TextButton(
                      onPressed: () => setState(
                        () => _topicPath.removeRange(i + 1, _topicPath.length),
                      ),
                      child: Text(
                        widget.store.topics
                                .where((t) => t.id == _topicPath[i])
                                .firstOrNull
                                ?.title ??
                            '',
                      ),
                    ),
                  ],
                ],
              ),
            ),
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
                    title: Text(
                      topic.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

    final scheme = Theme.of(context).colorScheme;
    final groupDecoration = BoxDecoration(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
    );

    return CustomScrollView(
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
                  for (var i = 0; i < _topicPath.length; i++) ...[
                    const Icon(LucideIcons.chevronRight, size: 14),
                    TextButton(
                      onPressed: () => setState(
                        () => _topicPath.removeRange(i + 1, _topicPath.length),
                      ),
                      child: Text(
                        widget.store.topics
                                .where((t) => t.id == _topicPath[i])
                                .firstOrNull
                                ?.title ??
                            '',
                      ),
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
                            title: Text(
                              topic.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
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
                      child: Row(
                        children: [
                          Expanded(
                            child: _SectionTitle(l10n.dailynotes.linkedNotes),
                          ),
                          TextButton.icon(
                            onPressed: _linkNotes,
                            icon: const Icon(LucideIcons.link, size: 16),
                            label: Text(l10n.dailynotes.linkNotes),
                          ),
                          TextButton(
                            key: const Key('topic-links-manage'),
                            onPressed: _manageTopicLinks,
                            child: Text(context.l10n.dailynotes.manage),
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
                            onTap: () => _openNote(note),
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
    if (topicId == null) return;
    final existing = widget.store
        .notesForTopic(topicId)
        .map((n) => n.id)
        .toSet();
    final selected = <String>{};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(context.l10n.dailynotes.selectNotes),
          content: SizedBox(
            width: double.maxFinite,
            child: widget.store.unarchivedNotes.isEmpty
                ? Text(context.l10n.dailynotes.noneAvailable)
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final n in widget.store.unarchivedNotes)
                        CheckboxListTile(
                          title: Text(
                            n.title.trim().isEmpty
                                ? context.l10n.dailynotes.untitledNote
                                : n.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: existing.contains(n.id)
                              ? Text(context.l10n.dailynotes.linked)
                              : null,
                          value:
                              existing.contains(n.id) ||
                              selected.contains(n.id),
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
                  ),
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
      ),
    );
    if (confirmed != true) return;
    final linkedIds = selected.take(0).toList();
    var allSucceeded = true;
    for (final id in selected) {
      try {
        await widget.store.linkNote(id, topicId);
        linkedIds.add(id);
      } catch (_) {
        allSucceeded = false;
        _error();
      }
    }
    if (allSucceeded && mounted && linkedIds.isNotEmpty) {
      final l10n = context.l10n.dailynotes;
      final titlesById = {for (final n in widget.store.notes) n.id: n.title};
      final linkedTitles = <String>[];
      for (final id in linkedIds) {
        final title = (titlesById[id] ?? '').trim();
        linkedTitles.add(title.isEmpty ? l10n.untitledNote : title);
      }
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('topic-link-result'),
          scrollable: true,
          title: Text('${l10n.linked} (${linkedIds.length})'),
          content: SizedBox(
            width: double.maxFinite,
            child: ExpansionTile(
              key: const ValueKey('topic-link-result-details'),
              initiallyExpanded: false,
              title: Text(l10n.linkedNotes),
              children: [
                for (final title in linkedTitles)
                  ListTile(dense: true, title: Text(title)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.confirm),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _manageTopicLinks() async {
    final topicId = currentTopicId;
    if (topicId == null || !mounted) return;

    final l10n = context.l10n.dailynotes;

    String displayTitle(String? rawTitle) {
      final trimmed = rawTitle?.trim() ?? '';
      return trimmed.isEmpty ? l10n.untitledNote : trimmed;
    }

    final seenIds = <String>{};
    final snapshot = <MapEntry<String, String>>[];
    for (final note in widget.store.unarchivedNotesForTopic(topicId)) {
      final id = note.id;
      if (seenIds.add(id)) {
        snapshot.add(MapEntry(id, displayTitle(note.title)));
      }
    }

    final selectedIds = <String>{};
    final pickedIds = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              key: const Key('topic-links-select'),
              scrollable: true,
              title: Text(l10n.linkedNotes),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in snapshot)
                    CheckboxListTile(
                      key: ValueKey<String>('topic-links-item-${item.key}'),
                      value: selectedIds.contains(item.key),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(item.value),
                      onChanged: (checked) {
                        setDialogState(() {
                          if (checked ?? false) {
                            selectedIds.add(item.key);
                          } else {
                            selectedIds.remove(item.key);
                          }
                        });
                      },
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(l10n.cancel),
                ),
                TextButton(
                  onPressed: selectedIds.isEmpty
                      ? null
                      : () =>
                            Navigator.of(dialogContext)
                                .pop(Set<String>.from(selectedIds)),
                  child: Text(l10n.unlink),
                ),
              ],
            );
          },
        );
      },
    );

    if (pickedIds == null || pickedIds.isEmpty) return;
    if (!mounted || currentTopicId != topicId) return;

    final selectedItems = snapshot
        .where((item) => pickedIds.contains(item.key))
        .toList(growable: false);
    if (selectedItems.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('topic-links-confirm'),
          scrollable: true,
          title: Text('${l10n.unlink} (${selectedItems.length})'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${l10n.linkedNotes}: ${selectedItems.length}'),
              const SizedBox(height: 8),
              for (final item in selectedItems)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(item.value),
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

    if (confirmed != true) return;
    if (!mounted || currentTopicId != topicId) return;

    bool isStillLinked(String noteId) {
      return widget.store
          .notesForTopic(topicId)
          .any((note) => note.id == noteId);
    }

    final succeeded = <MapEntry<String, String>>[];
    final failed = <({MapEntry<String, String> item, String reason})>[];

    for (final item in selectedItems) {
      if (!mounted || currentTopicId != topicId) return;

      bool linkedBefore;
      try {
        linkedBefore = isStillLinked(item.key);
      } catch (_) {
        failed.add((item: item, reason: l10n.topicUnlinkReadFailed));
        continue;
      }

      if (!linkedBefore) {
        failed.add((item: item, reason: l10n.topicUnlinkLinkUnavailable));
        continue;
      }

      try {
        await widget.store.unlinkNote(item.key, topicId);
      } catch (_) {
        failed.add((item: item, reason: l10n.topicUnlinkWriteFailed));
        continue;
      }

      if (!mounted || currentTopicId != topicId) return;

      bool linkedAfter;
      try {
        linkedAfter = isStillLinked(item.key);
      } catch (_) {
        failed.add((item: item, reason: l10n.topicUnlinkReadFailed));
        continue;
      }

      if (linkedAfter) {
        failed.add((item: item, reason: l10n.topicUnlinkStillLinked));
      } else {
        succeeded.add(item);
      }
    }

    if (!mounted || currentTopicId != topicId) return;
    setState(() {});

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const Key('topic-links-result'),
          scrollable: true,
          title: Text(l10n.unlink),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${l10n.unlink}: ${succeeded.length}',
                key: const Key('topic-links-success'),
                style: Theme.of(dialogContext).textTheme.titleSmall,
              ),
              for (final item in succeeded)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(item.value),
                ),
              const SizedBox(height: 12),
              Text(
                '${l10n.saveFailed}: ${failed.length}',
                key: const Key('topic-links-failure'),
                style: Theme.of(dialogContext).textTheme.titleSmall,
              ),
              if (failed.isNotEmpty)
                ExpansionTile(
                  key: const Key('topic-links-failure-details'),
                  initiallyExpanded: false,
                  tilePadding: EdgeInsets.zero,
                  expandedAlignment: Alignment.centerLeft,
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text(l10n.topicUnlinkFailureDetails),
                  children: [
                    for (final entry in failed)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(entry.item.value),
                            SelectableText(entry.reason),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(
                MaterialLocalizations.of(dialogContext).closeButtonLabel,
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _unlink(DailyNote note) async {
    final topicId = currentTopicId;
    if (topicId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.l10n.dailynotes.unlink),
        content: Text(context.l10n.dailynotes.unlinkConfirm),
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
    if (confirmed == true) {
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.theme.typography.titleSmall.emphasized.onSurface,
  );
}

String _cardTitle(DailyNote note, String untitled) =>
    note.title.trim().isEmpty ? untitled : note.title;

class DailyNoteCard extends StatelessWidget {
  const DailyNoteCard({
    super.key,
    required this.note,
    required this.onTap,
    this.trailing,
  });
  final DailyNote note;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final date = note.updatedAt;
    final time =
        '${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _cardTitle(note, context.l10n.dailynotes.untitledNote),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.theme.typography.titleSmall.onSurface,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    time,
                    style: context.theme.typography.labelSmall.onSurfaceVariant,
                  ),
                  ?trailing,
                ],
              ),
              if (note.body.trim().isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  note.body.replaceAll(RegExp(r'\s+'), ' '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.bodyMedium.onSurfaceVariant,
                ),
              ],
              if (note.tags.isNotEmpty) ...[
                const SizedBox(height: 7),
                if (note.tags.length <= 2)
                  Text(
                    [for (final tag in note.tags.take(2)) '#$tag'].join('  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.theme.typography.labelSmall.primary,
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          [for (final tag in note.tags.take(2)) '#$tag']
                              .join('  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.theme.typography.labelSmall.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '+${note.tags.length - 2}',
                        maxLines: 1,
                        softWrap: false,
                        style: context.theme.typography.labelSmall.primary,
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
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

Future<String?> _askName(BuildContext context, String title) {
  var input = '';
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        onChanged: (value) => input = value,
        autofocus: true,
        maxLength: 120,
        onSubmitted: (name) {
          if (name.trim().isNotEmpty) Navigator.pop(c, name.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(context.l10n.dailynotes.cancel),
        ),
        TextButton(
          onPressed: () {
            if (input.trim().isNotEmpty) Navigator.pop(c, input.trim());
          },
          child: Text(context.l10n.dailynotes.confirm),
        ),
      ],
    ),
  );
}

Future<void> _createFolderIn(
  BuildContext context,
  DailyNotesStore store, {
  String? parentId,
}) async {
  final name = await _askName(context, context.l10n.dailynotes.newFolder);
  if (name == null || !context.mounted) return;
  try {
    await store.createFolder(name, parentId: parentId);
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.dailynotes.saveFailed)));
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
  });
  final bool manage;
  final DailyNotesStore store;
  final Future<void> Function({String? parentId}) onCreate;

  @override
  State<_FolderBrowser> createState() => _FolderBrowserState();
}

enum _FolderAction { add, rename, remove }

class _FolderPath {
  const _FolderPath(this.folder, this.path);
  final DailyFolder folder;
  final String path;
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

List<_FolderPath> _searchFolderPaths(DailyNotesStore store, String query) {
  final matches = _folderPaths(store)
      .where((entry) => entry.path.toLowerCase().contains(query))
      .toList();
  // Preserve the original tree order within the exact and partial groups.
  return [
    ...matches.where((entry) => _exactFolderPath(entry, query)),
    ...matches.where((entry) => !_exactFolderPath(entry, query)),
  ];
}

bool _exactFolderPath(_FolderPath entry, String query) =>
    entry.folder.name.toLowerCase() == query ||
    entry.path.toLowerCase() == query;

/// Exact local full-pinyin and conservative name-only typo suggestions.
List<_FolderPath> _suggestFolderPaths(
  DailyNotesStore store,
  String query,
  List<_FolderPath> matches,
) {
  if (query.isEmpty || matches.any((entry) => _exactFolderPath(entry, query))) {
    return const [];
  }
  final name = query.split('/').last.trim();
  final input = name.runes.toList();
  if (input.length < 2 || input.length > 40) return const [];
  final limit = input.length >= 6 ? 2 : 1;
  final matchedIds = matches.map((entry) => entry.folder.id).toSet();
  final suggestions = <(int, int, _FolderPath)>[];
  final indexed = _folderPaths(store);
  for (var index = 0; index < indexed.length; index++) {
    final entry = indexed[index];
    if (matchedIds.contains(entry.folder.id)) continue;
    if (matchesFullFolderPinyin(entry.folder.name, query)) {
      suggestions.add((0, index, entry));
      continue;
    }
    final candidate = entry.folder.name.toLowerCase().runes.toList();
    if (candidate.length > 40 ||
        (candidate.length - input.length).abs() > limit) {
      continue;
    }
    final distance = _editDistanceWithin(input, candidate, limit);
    if (distance != null && distance > 0) {
      suggestions.add((distance, index, entry));
    }
  }
  suggestions.sort((a, b) {
    final byDistance = a.$1.compareTo(b.$1);
    return byDistance == 0 ? a.$2.compareTo(b.$2) : byDistance;
  });
  return suggestions.take(3).map((item) => item.$3).toList();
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
  bool _searchOpen = false;
  String? _branchId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<DailyFolder> _branchPath() => _folderBranchPath(widget.store, _branchId);

  void _goUp() {
    final path = _branchPath();
    setState(
      () => _branchId = path.length > 1 ? path[path.length - 2].id : null,
    );
  }

  void _selectFolder(String id) {
    if (widget.manage) {
      setState(() {
        _branchId = id;
        _search.clear();
        _searchOpen = false;
      });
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
            onPressed: () => setState(() => _branchId = null),
            child: Text(context.l10n.dailynotes.folderTree),
          ),
          for (var i = 0; i < shown.length; i++) ...[
            if (path.length > 3 && i == 1)
              TextButton(onPressed: _openPathList, child: const Text('…')),
            const Icon(LucideIcons.chevronRight, size: 14),
            TextButton(
              onPressed: () => setState(() => _branchId = shown[i].id),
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
      builder: (_) => _FolderPathSheet(store: widget.store, branchId: branchId),
    );
    if (!mounted || selected == null) return;
    if (!widget.store.folders.any((folder) => folder.id == selected)) {
      _showError(changed: true);
      return;
    }
    setState(() => _branchId = selected);
  }

  Future<void> _act(DailyFolder folder, _FolderAction action) async {
    if (action == _FolderAction.add) {
      await widget.onCreate(parentId: folder.id);
      return;
    }
    if (action == _FolderAction.rename) {
      var name = folder.name;
      final result = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(context.l10n.dailynotes.renameFolder),
          content: TextFormField(
            initialValue: folder.name,
            maxLength: 120,
            onChanged: (value) => name = value,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(context.l10n.dailynotes.cancel),
            ),
            TextButton(
              onPressed: () {
                if (name.trim().isNotEmpty) Navigator.pop(dialog, name.trim());
              },
              child: Text(context.l10n.dailynotes.confirm),
            ),
          ],
        ),
      );
      if (result == null || !mounted) return;
      try {
        final renamed = await widget.store.renameFolder(folder.id, result);
        if (mounted && renamed.name != result) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.l10n.dailynotes.folderRenamedTo(name: renamed.name),
              ),
            ),
          );
        }
      } catch (_) {
        _showError();
      }
      return;
    }
    try {
      final plan = await widget.store.planFolderRemoval(folder.id);
      if (!mounted) return;
      final parent = widget.store.folders
          .where((f) => f.id == plan.parentId)
          .firstOrNull;
      final destination = parent?.name ?? context.l10n.dailynotes.uncategorized;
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
    }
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

  Widget _menu(DailyFolder folder) => PopupMenuButton<_FolderAction>(
    tooltip: context.l10n.dailynotes.folderMore,
    onSelected: (action) => _act(folder, action),
    itemBuilder: (context) => [
      PopupMenuItem(
        value: _FolderAction.add,
        child: Text(context.l10n.dailynotes.newFolder),
      ),
      PopupMenuItem(
        value: _FolderAction.rename,
        child: Text(context.l10n.dailynotes.rename),
      ),
      PopupMenuItem(
        value: _FolderAction.remove,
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
        title: Text(context.l10n.dailynotes.folderTree),
        actions: [
          IconButton(
            onPressed: () => setState(() {
              _searchOpen = !_searchOpen;
              if (!_searchOpen) _search.clear();
            }),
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
          final ordered = _searchFolderPaths(widget.store, query);
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              if (branchId != null && query.isEmpty) _breadcrumbs(branchPath),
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
                    subtitle: Text(
                      '${context.l10n.dailynotes.folderTree} / ${entry.path}',
                    ),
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
                    onTap: () => setState(() => _branchId = folder.id),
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
  const _FolderPathSheet({required this.store, required this.branchId});
  final DailyNotesStore store;
  final String branchId;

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
                : _searchFolderPaths(widget.store, query);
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
                            subtitle: Text(
                              '${context.l10n.dailynotes.folderTree} / ${entry.path}',
                            ),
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
