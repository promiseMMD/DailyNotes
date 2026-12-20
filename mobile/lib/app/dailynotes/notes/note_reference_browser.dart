import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'note_card.dart';

/// DN-237: the failed draft stays in its original route. Never start another
/// editor, including a locked one that could be unlocked from its toolbar.
class NoteReferenceBrowser extends StatefulWidget {
  const NoteReferenceBrowser({
    super.key,
    required this.store,
    required this.draftId,
  });

  final DailyNotesStore store;
  final String? draftId;

  @override
  State<NoteReferenceBrowser> createState() => _NoteReferenceBrowserState();
}

class _NoteReferenceBrowserState extends State<NoteReferenceBrowser> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _inspect(String id) async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final store = widget.store;
    FocusScope.of(context).unfocus();
    final backToDraft = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => _NoteReference(store: store, id: id),
      ),
    );
    if (backToDraft == true &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final matches = noteCardMatcher(
      _search.text.trim().toLowerCase(),
      t.untitledNote,
    );
    return Scaffold(
      appBar: AppBar(title: Text(t.noteReferencesTitle)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final notes = widget.store.unarchivedNotes
                .where((note) => note.id != widget.draftId && matches(note))
                .toList();
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: notes.isEmpty ? 3 : notes.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) return Text(t.noteReferencesHint);
                if (index == 1) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: t.searchNotesEverywhere,
                        prefixIcon: const Icon(LucideIcons.search),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: t.clearFolderSearch,
                                icon: const Icon(LucideIcons.x),
                                onPressed: () => setState(_search.clear),
                              ),
                      ),
                    ),
                  );
                }
                if (notes.isEmpty) {
                  return Text(
                    _search.text.trim().isEmpty
                        ? t.noteReferencesEmpty
                        : t.noMatches,
                  );
                }
                final note = notes[index - 2];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DailyNoteCard(
                    note: note,
                    folderPath: _location(context, widget.store, note),
                    onTap: () => _inspect(note.id),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

String? _location(
  BuildContext context,
  DailyNotesStore store,
  DailyNote note,
) => note.folderId == null
    ? context.l10n.dailynotes.uncategorized
    : store.folderPathSnapshot(note.folderId)?.path;

class _NoteReference extends StatelessWidget {
  const _NoteReference({required this.store, required this.id});

  final DailyNotesStore store;
  final String id;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return Scaffold(
      appBar: AppBar(
        title: Text(t.noteReferencesTitle),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(t.returnToNoteDraft),
          ),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final note = store.unarchivedNotes
                .where((n) => n.id == id)
                .firstOrNull;
            if (note == null) {
              return Center(child: Text(t.noteReferenceUnavailable));
            }
            final lines = note.body.split('\n');
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: lines.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_location(context, store, note) case final path?)
                        Text(
                          path,
                          style: context
                              .theme
                              .typography
                              .labelMedium
                              .onSurfaceVariant,
                        ),
                      Text(
                        noteCardTitle(note, t.untitledNote),
                        style: context.theme.typography.headlineSmall.onSurface,
                      ),
                      if (note.tags.isNotEmpty)
                        Text(note.tags.map((tag) => '#$tag').join('  ')),
                      const SizedBox(height: 16),
                    ],
                  );
                }
                return Text(
                  note.body.isEmpty ? t.noteVersionNoText : lines[index - 1],
                  style: context.theme.typography.bodyLarge.onSurface,
                );
              },
            );
          },
        ),
      ),
    );
  }
}
