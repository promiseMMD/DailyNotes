import 'package:moodiary_assistant/moodiary_assistant.dart'
    show AssistantNoteSource, LocalNoteCitationBody;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart';
import '../notes/rich_note_editor_page.dart';
import 'knowledge_index_page.dart';
import 'knowledge_workbench.dart';

/// These entry points only query the app's local knowledge store.
class AssistantKnowledgeActions extends StatelessWidget {
  const AssistantKnowledgeActions({super.key, required this.store});

  final DailyNotesStore store;

  void _open(BuildContext context, {required bool search}) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _KnowledgePage(store: store, search: search),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: () => _open(context, search: true),
            icon: const Icon(LucideIcons.search, size: 18),
            label: Text(t.assistantKnowledgeSearch),
          ),
          TextButton.icon(
            onPressed: () => _open(context, search: false),
            icon: const Icon(LucideIcons.folderTree, size: 18),
            label: Text(t.assistantKnowledgeOrganize),
          ),
        ],
      ),
    );
  }
}

class _KnowledgePage extends StatefulWidget {
  const _KnowledgePage({required this.store, required this.search});

  final DailyNotesStore store;
  final bool search;

  @override
  State<_KnowledgePage> createState() => _KnowledgePageState();
}

class _KnowledgePageState extends State<_KnowledgePage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final index = widget.search ? widget.store.knowledgeIndex : null;
    void showIndex() {
      if (index == null) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => KnowledgeIndexPage(index: index)),
      );
    }

    return Scaffold(
      appBar: AppBar(
        actions: [
          if (index != null)
            if (MediaQuery.sizeOf(context).width >=
                MediaQuery.textScalerOf(context).scale(16) * 22)
              TextButton(onPressed: showIndex, child: Text(KnowledgeIndexPage.title))
            else
              IconButton(
                tooltip: KnowledgeIndexPage.title,
                icon: const Icon(LucideIcons.database),
                onPressed: showIndex,
              ),
        ],
        title: Text(
          widget.search
              ? t.assistantKnowledgeSearch
              : t.assistantKnowledgeOrganize,
        ),
      ),
      body: Column(
        children: [
          if (widget.search)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _search,
                decoration: InputDecoration(
                  labelText: t.assistantKnowledgeSearch,
                  prefixIcon: const Icon(LucideIcons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey(
                            'assistant-knowledge-clear-query',
                          ),
                          tooltip: t.clearFolderSearch,
                          icon: const Icon(LucideIcons.x),
                          onPressed: () => setState(() {
                            _search.clear();
                            _query = '';
                          }),
                        ),
                ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
            ),
          Expanded(
            child: ListenableBuilder(
              listenable: index ?? widget.store,
              builder: (context, _) {
                if (index != null && !index.available) {
                  return Center(child: Text(KnowledgeIndexPage.unavailable));
                }
                if (widget.search && _query.isEmpty) {
                  return Center(child: Text(t.assistantKnowledgeSearchHint));
                }
                final allTopics = index?.topics ?? widget.store.topics;
                final activeIds = {for (final topic in allTopics) topic.id};
                final topics = index?.matchingTopics(_query) ?? allTopics
                    .where((topic) => !activeIds.contains(topic.parentId))
                    .toList(growable: false);
                final topicPaths = widget.search
                    ? _duplicateTopicPaths(topics, allTopics)
                    : const <String, String>{};
                final links = index?.links ?? const <String, Set<String>>{};
                final hits = index != null
                    ? _searchNotes(index, _query, topics, topicPaths)
                    : (
                        notes: const <DailyNote>[],
                        via: const <String, _TopicMatch>{},
                      );
                final notes = hits.notes;
                final rows = _NoteRows(context, widget.store, notes);
                final sources = <int, AssistantNoteSource>{
                  for (final (index, note) in notes.take(5).indexed)
                    index + 1: (
                      id: note.id,
                      title: rows.title(note),
                      excerpt: _searchExcerpt(note.body, _query),
                    ),
                };
                final entries = [
                  if (!widget.search) ...[
                    KnowledgeWorkbenchActions(store: widget.store),
                    if (topics.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(child: Text(t.noTopics)),
                      ),
                  ],
                  if (sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: LocalNoteCitationBody(
                        key: ValueKey(_query),
                        heading: t.assistantKnowledgeExcerpts,
                        text: sources.keys
                            .map((number) => '[$number]')
                            .join(' '),
                        sources: sources,
                      ),
                    ),
                  for (final topic in topics)
                    _TopicResult(
                      store: widget.store,
                      topic: topic,
                      parentPath: topicPaths[topic.id],
                    ),
                  for (final note in notes)
                    rows.build(
                      note,
                      via: hits.via[note.id],
                      hasTopics: links.containsKey(note.id),
                    ),
                ];
                return entries.isEmpty
                    ? Center(
                        child: Text(t.assistantKnowledgeNoMatches),
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (_, i) => entries[i],
                      );
              },
            ),
          ),
        ],
      ),
    );
  }
}

typedef _TopicMatch = ({Set<String> ids, String paths});

({List<DailyNote> notes, Map<String, _TopicMatch> via}) _searchNotes(
  LocalKnowledgeIndex index,
  String query,
  List<KnowledgeTopic> topics,
  Map<String, String> parentPaths,
) {
  final paths = {
    for (final topic in topics)
      topic.id: [?parentPaths[topic.id], topic.title].join(' / '),
  };
  final direct = <DailyNote>[];
  final related = <DailyNote>[];
  final via = <String, _TopicMatch>{};
  // Keep direct hits first, including their existing excerpt numbers.
  // Walking the notes once preserves recency and avoids duplicates.
  for (final hit in index.matches(query, matchingTopicIds: paths.keys.toSet())) {
    final note = hit.note;
    final ids = hit.via;
    if (ids.isEmpty) {
      direct.add(note);
    } else {
      related.add(note);
      via[note.id] = (ids: ids, paths: ids.map((id) => paths[id]!).join(' · '));
    }
  }
  return (notes: [...direct, ...related], via: via);
}

String _searchExcerpt(String body, String query) {
  const limit = 120;
  final characters = body.characters;
  final prefix = characters.take(limit).toString();
  if (prefix.length == body.length) return body;

  final match = body.toLowerCase().indexOf(query);
  if (match < 0 || prefix.toLowerCase().contains(query)) return '$prefix…';

  // Search offsets count UTF-16 units in the lowercase text. Slice the
  // original by grapheme instead, including when lowercase expands a letter.
  var offset = 0;
  var first = 0;
  var matched = 0;
  for (final character in characters) {
    final end = offset + character.toLowerCase().length;
    if (end <= match) {
      first++;
    } else {
      matched++;
    }
    offset = end;
    if (offset >= match + query.length) break;
  }
  final context = (limit - matched.clamp(0, limit)) ~/ 2;
  final start = (first - context).clamp(0, characters.length - limit);
  final window = characters.skip(start).take(limit).toString();
  return '${start > 0 ? '…' : ''}$window${start + limit < characters.length ? '…' : ''}';
}

Map<String, String> _duplicateTopicPaths(
  List<KnowledgeTopic> matches,
  Iterable<KnowledgeTopic> allTopics,
) {
  final seen = <String>{};
  final duplicate = <String>{};
  String label(KnowledgeTopic topic) => topic.title.trim().toLowerCase();
  for (final topic in matches) {
    if (!seen.add(label(topic))) duplicate.add(label(topic));
  }
  if (duplicate.isEmpty) return const {};
  final byId = {for (final topic in allTopics) topic.id: topic};
  final paths = <String, String>{};
  for (final topic in matches) {
    if (!duplicate.contains(label(topic))) continue;
    final ancestors = <String>[];
    final visited = <String>{topic.id};
    var parentId = topic.parentId;
    while (parentId != null && visited.add(parentId)) {
      final parent = byId[parentId];
      if (parent == null) break;
      final name = parent.title.trim();
      if (name.isNotEmpty) ancestors.add(name);
      parentId = parent.parentId;
    }
    if (ancestors.isNotEmpty) paths[topic.id] = ancestors.reversed.join(' / ');
  }
  return paths;
}

class _TopicResult extends StatelessWidget {
  const _TopicResult({required this.store, required this.topic, this.parentPath});

  final DailyNotesStore store;
  final KnowledgeTopic topic;
  final String? parentPath;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey(topic.id),
    leading: const Icon(LucideIcons.folderTree),
    title: Text(topic.title),
    subtitle: parentPath == null ? null : Text(parentPath!),
    trailing: const Icon(LucideIcons.chevronRight),
    onTap: () {
      if (!store.topics.any((current) => current.id == topic.id)) return;
      _openTopic(context, store, topic);
    },
  );
}

void _openTopic(
  BuildContext context,
  DailyNotesStore store,
  KnowledgeTopic topic,
) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _TopicNotesPage(
        store: store,
        topicId: topic.id,
        title: topic.title,
      ),
    ),
  );
}

class _TopicNotesPage extends StatelessWidget {
  const _TopicNotesPage({
    required this.store,
    required this.topicId,
    required this.title,
  });

  final DailyNotesStore store;
  final String topicId;
  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final children = store.topics
            .where((topic) => topic.parentId == topicId)
            .toList(growable: false);
        final notes = store.unarchivedNotesForTopic(topicId);
        final rows = _NoteRows(context, store, notes, crossFolderOnly: true);
        final labels = context.l10n.dailynotes;
        final scheme = context.theme.colors;
        Widget group(
          String title,
          String empty,
          int count,
          Widget Function(int) row,
        ) {
          return DecoratedSliver(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            sliver: SliverList.builder(
              itemCount: count == 0 ? 2 : count + 1,
              itemBuilder: (context, index) {
                if (index > 0 && count > 0) return row(index - 1);
                return Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, index == 0 ? 4 : 16),
                  child: index == 0
                      ? Semantics(
                          header: true,
                          child: Text(
                            title,
                            style:
                                context.theme.typography.titleMedium.onSurface,
                          ),
                        )
                      : Text(empty),
                );
              },
            ),
          );
        }

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(12),
              sliver: group(
                labels.subtopics,
                labels.noTopics,
                children.length,
                (i) => _TopicResult(store: store, topic: children[i]),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              sliver: group(
                labels.linkedNotes,
                labels.noLinkedNotes,
                notes.length,
                (i) => rows.build(notes[i], topicId: topicId),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _NoteRows {
  _NoteRows(
    BuildContext context,
    this.store,
    List<DailyNote> notes, {
    bool crossFolderOnly = false,
  }) : _untitled = context.l10n.dailynotes.untitledNote,
       _uncategorized = context.l10n.dailynotes.uncategorized {
    final firstFolder = <String, String?>{};
    for (final note in notes) {
      final label = title(note);
      if (!firstFolder.containsKey(label)) {
        firstFolder[label] = note.folderId;
      } else if (!crossFolderOnly || firstFolder[label] != note.folderId) {
        _duplicates.add(label);
      }
    }
  }

  final DailyNotesStore store;
  final String _untitled;
  final String _uncategorized;
  final _duplicates = <String>{};
  final _paths = <String?, String>{};

  String title(DailyNote note) =>
      note.title.trim().isEmpty ? _untitled : note.title;

  Widget build(
    DailyNote note, {
    String? topicId,
    _TopicMatch? via,
    bool hasTopics = false,
  }) {
    final label = title(note);
    final path = !_duplicates.contains(label)
        ? null
        : _paths.putIfAbsent(note.folderId, () {
            final value = store.folderPathSnapshot(note.folderId)?.path;
            return value == null || value.isEmpty ? _uncategorized : value;
          });
    return _NoteResult(
      key: ValueKey((topicId, note.id)),
      store: store,
      note: note,
      title: label,
      folderPath: path,
      topicId: topicId,
      via: via,
      hasTopics: hasTopics,
    );
  }
}

class _NoteResult extends StatelessWidget {
  const _NoteResult({
    super.key,
    this.topicId,
    required this.store,
    required this.note,
    required this.title,
    this.folderPath,
    this.via,
    required this.hasTopics,
  });

  final String title;
  final String? topicId;
  final String? folderPath;
  final _TopicMatch? via;
  final bool hasTopics;

  final DailyNotesStore store;
  final DailyNote note;

  // Resolve only the selected note's direct links. Ancestors label a path,
  // but are not implicitly linked. An indirect hit also needs its search link.
  Map<String, String> _linkedPaths() {
    final byId = {for (final topic in store.topics) topic.id: topic};
    final linked = store.unarchivedNoteTopicIds(byId.keys.toSet())[note.id];
    final match = via;
    if (linked == null || (match != null && !linked.any(match.ids.contains))) {
      return const {};
    }
    final paths = <String, String>{};
    for (final id in linked) {
      final branch = knowledgeTopicBranch(byId, id);
      if (branch.isNotEmpty) {
        paths[id] = branch.map((t) => t.title).join(' / ');
      }
    }
    return paths;
  }

  Future<void> _showTopics(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final choice = await showModalBottomSheet<({String id, String path})>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final paths = _linkedPaths();
          final codes = topicDisplayCodes(paths);
          final labels = context.l10n.dailynotes;
          return SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(labels.topicPath),
                  trailing: IconButton(
                    tooltip: context.l10n.common.close,
                    icon: const Icon(LucideIcons.x),
                    onPressed: () => Navigator.pop(sheet),
                  ),
                ),
                if (paths.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(labels.batchMoveNoteChanged),
                  ),
                for (final MapEntry(key: id, value: path) in paths.entries)
                  ListTile(
                    title: Text(path),
                    subtitle: codes[id] == null ? null : Text('#${codes[id]}'),
                    leading: const Icon(LucideIcons.network),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () {
                      if (ModalRoute.of(sheet)?.isCurrent == true &&
                          _linkedPaths()[id] == path) {
                        Navigator.pop(sheet, (id: id, path: path));
                      }
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (!context.mounted || choice == null) return;
    if (_linkedPaths()[choice.id] != choice.path) return;
    final topic = store.topics.firstWhere((t) => t.id == choice.id);
    _openTopic(context, store, topic);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(LucideIcons.notebookPen),
    title: Text(title),
    trailing: hasTopics
        ? IconButton(
            tooltip: context.l10n.dailynotes.topicPath,
            icon: const Icon(LucideIcons.listTree),
            onPressed: () => _showTopics(context),
          )
        : null,
    subtitle: folderPath == null && via == null
        ? (note.body.trim().isEmpty
            ? null
            : Text(note.body, maxLines: 2, overflow: TextOverflow.ellipsis))
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (folderPath != null) Text(folderPath!),
              if (via case final match?)
                Text(
                  context.l10n.dailynotes.assistantKnowledgeLinkedVia(
                    topics: match.paths,
                  ),
                  style: context.theme.typography.labelMedium.onSurface,
                ),
              if (note.body.trim().isNotEmpty)
                Text(note.body, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
    onTap: () {
      if (!context.mounted) return;
      final topic = topicId;
      final current = topic == null
          ? store.unarchivedNotes.where((n) => n.id == note.id).firstOrNull
          : store
                .unarchivedNotesForTopic(topic)
                .where((n) => n.id == note.id)
                .firstOrNull;
      // A removed link can invalidate a result before the next rebuild.
      final match = via;
      if (current == null ||
          (match != null &&
              !store.unarchivedNoteTopicIds(match.ids).containsKey(note.id))) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.batchMoveNoteChanged)),
        );
        return;
      }
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => RichNoteEditorPage(
            store: store,
            note: current,
            browseLocations: true,
          ),
        ),
      );
    },
  );
}
