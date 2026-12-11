import 'package:moodiary_assistant/moodiary_assistant.dart'
    show AssistantNoteSource, LocalNoteCitationBody;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../notes/rich_note_editor_page.dart';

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
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return Scaffold(
      appBar: AppBar(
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
                decoration: InputDecoration(
                  labelText: t.assistantKnowledgeSearch,
                  prefixIcon: const Icon(LucideIcons.search),
                ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
            ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.store,
              builder: (context, _) {
                if (widget.search && _query.isEmpty) {
                  return Center(child: Text(t.assistantKnowledgeSearchHint));
                }
                final topics = widget.store.topics.where(
                  (topic) => topic.title.toLowerCase().contains(_query),
                );
                final notes = widget.search
                    ? widget.store.unarchivedNotes.where(
                        (note) =>
                            note.title.toLowerCase().contains(_query) ||
                            note.body.toLowerCase().contains(_query) ||
                            note.tags.any(
                              (tag) => tag.toLowerCase().contains(_query),
                            ),
                      )
                    : const <DailyNote>[];
                final sources = <int, AssistantNoteSource>{
                  for (final (index, note) in notes.take(5).indexed)
                    index + 1: (
                      id: note.id,
                      title: note.title,
                      excerpt:
                          note.body.characters.take(120).toString() +
                          (note.body.characters.skip(120).isEmpty ? '' : '…'),
                    ),
                };
                final entries = [
                  if (sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: LocalNoteCitationBody(
                        key: ValueKey(_query),
                        heading: '本地摘录',
                        text: sources.keys
                            .map((number) => '[$number]')
                            .join(' '),
                        sources: sources,
                      ),
                    ),
                  for (final topic in topics)
                    ListTile(
                      leading: const Icon(LucideIcons.folderTree),
                      title: Text(topic.title),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => _TopicNotesPage(
                            store: widget.store,
                            topicId: topic.id,
                            title: topic.title,
                          ),
                        ),
                      ),
                    ),
                  for (final note in notes)
                    _NoteResult(store: widget.store, note: note),
                ];
                return entries.isEmpty
                    ? Center(
                        child: Text(
                          widget.search
                              ? t.assistantKnowledgeNoMatches
                              : t.noTopics,
                        ),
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
        final notes = store.unarchivedNotesForTopic(topicId);
        return notes.isEmpty
            ? Center(child: Text(context.l10n.dailynotes.noLinkedNotes))
            : ListView.builder(
                itemCount: notes.length,
                itemBuilder: (_, i) =>
                    _NoteResult(store: store, note: notes[i]),
              );
      },
    ),
  );
}

class _NoteResult extends StatelessWidget {
  const _NoteResult({required this.store, required this.note});

  final DailyNotesStore store;
  final DailyNote note;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(LucideIcons.notebookPen),
    title: Text(note.title),
    subtitle: note.body.trim().isEmpty
        ? null
        : Text(note.body, maxLines: 2, overflow: TextOverflow.ellipsis),
    onTap: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RichNoteEditorPage(store: store, note: note),
      ),
    ),
  );
}
