import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'knowledge_topic_path.dart';
import 'note_card.dart';

enum NoteLocation { folder, topics, tags }

/// Browse direct neighbours without changing the folder or knowledge tab
/// underneath the reader. Archive routes have separate membership rules.
class NoteLocationPage extends StatelessWidget {
  const NoteLocationPage({
    super.key,
    required this.store,
    required this.noteId,
    required this.location,
    required this.buildNote,
  });

  final DailyNotesStore store;
  final String noteId;
  final NoteLocation location;
  final Widget Function(DailyNote) buildNote;

  Map<String, String> _linkedPaths() {
    final tree = {for (final topic in store.topics) topic.id: topic};
    final result = <String, String>{};
    for (final topic in store.topicsForNote(noteId)) {
      final branch = knowledgeTopicBranch(tree, topic.id);
      if (branch.isNotEmpty) {
        result[topic.id] = branch.map((t) => t.title).join(' / ');
      }
    }
    return result;
  }

  void _open(
    BuildContext context,
    String id, {
    DailyFolderPathSnapshot? folder,
    MapEntry<String, String>? topic,
    String? tag,
  }) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    // Recheck both ends even when the old card is still on screen.
    final notes = store.unarchivedNotes;
    final source = notes.where((n) => n.id == noteId).firstOrNull;
    final target = notes.where((n) => n.id == id).firstOrNull;
    if (source == null || target == null) return;
    if (tag != null) {
      if (!source.tags.contains(tag) || !target.tags.contains(tag)) return;
    } else if (topic != null) {
      final links = store.unarchivedNoteTopicIds({topic.key});
      if (!links.containsKey(noteId) ||
          !links.containsKey(id) ||
          _linkedPaths()[topic.key] != topic.value) {
        return;
      }
    } else if (folder == null ||
        target.folderId != source.folderId ||
        !folder.matches(store.folderPathSnapshot(source.folderId))) {
      return;
    }
    if (id == noteId) {
      if (tag != null) {
        Navigator.of(context).pop(true);
      } else {
        Navigator.of(context).pop();
      }
    } else {
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => buildNote(target)));
    }
  }

  Widget _tags(BuildContext page, DailyNote source) {
    final tags = source.tags.where((tag) => tag.trim().isNotEmpty).toList();
    if (tags.isEmpty) {
      return Center(
        child: Text(page.l10n.dailynotes.diaryClassificationNoTags),
      );
    }
    return ListView.builder(
      itemCount: tags.length,
      itemBuilder: (context, index) {
        final tag = tags[index];
        return ListTile(
          title: Text('#$tag'),
          trailing: const Icon(LucideIcons.chevronRight),
          onTap: () async {
            if (ModalRoute.of(context)?.isCurrent != true ||
                !store.unarchivedNotes.any(
                  (note) => note.id == noteId && note.tags.contains(tag),
                )) {
              return;
            }
            final returnToSource = await Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (context) => _page(context, tag: tag)),
            );
            if (returnToSource == true &&
                page.mounted &&
                ModalRoute.of(page)?.isCurrent == true) {
              Navigator.of(page).pop();
            }
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => _page(context);

  Widget _page(BuildContext context, {String? tag}) {
    final t = context.l10n.dailynotes;
    final title = switch (location) {
      NoteLocation.folder => t.currentFolder,
      NoteLocation.topics => t.topicPath,
      NoteLocation.tags => tag == null ? t.noteTags : '#$tag',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final notes = store.unarchivedNotes;
            final source = notes.where((n) => n.id == noteId).firstOrNull;
            if (source == null) {
              return Center(child: Text(t.noteReferenceUnavailable));
            }
            if (location == NoteLocation.tags) {
              if (tag == null) return _tags(context, source);
              if (!source.tags.contains(tag)) {
                return Center(child: Text(t.noMatches));
              }
              // A chosen tag is an exact stored value. Free-text # queries
              // would also admit title, body and partial tag matches.
              return _peers(
                '#$tag',
                notes.where((note) => note.tags.contains(tag)).toList(),
                (context, peer) => _open(context, peer.id, tag: tag),
              );
            }
            if (location == NoteLocation.folder) {
              final folder = store.folderPathSnapshot(source.folderId);
              if (folder == null) {
                return Center(child: Text(t.promotedFolderUnavailable));
              }
              return _peers(
                folder.locationLabel(t.uncategorized),
                notes.where((n) => n.folderId == folder.folderId).toList(),
                (context, peer) => _open(context, peer.id, folder: folder),
              );
            }

            final paths = _linkedPaths();
            if (paths.isEmpty) {
              return Center(
                child: Text(
                  LocaleSettings.currentLocale == AppLocale.zh
                      ? '当前笔记没有可查看的关联主题'
                      : 'No linked topics available for this note',
                ),
              );
            }
            final codes = topicDisplayCodes(paths);
            final entries = paths.entries.toList();
            final links = store.unarchivedNoteTopicIds(paths.keys.toSet());
            final groups = <String, List<DailyNote>>{};
            for (final note in notes) {
              for (final id in links[note.id] ?? const <String>{}) {
                (groups[id] ??= []).add(note);
              }
            }
            return ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                final peers = groups[entry.key] ?? const <DailyNote>[];
                return ExpansionTile(
                  key: PageStorageKey(entry.key),
                  title: Text(entry.value),
                  subtitle: Text(
                    [
                      if (codes[entry.key] case final code?) '#$code',
                      '${t.linkedNotes} · ${peers.length}',
                    ].join(' · '),
                  ),
                  children: [
                    for (final peer in peers)
                      _card(
                        context,
                        peer,
                        () => _open(context, peer.id, topic: entry),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _peers(
    String label,
    List<DailyNote> peers,
    void Function(BuildContext, DailyNote) open,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: peers.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return Text(label);
        final peer = peers[i - 1];
        return _card(context, peer, () => open(context, peer));
      },
    );
  }

  Widget _card(BuildContext context, DailyNote note, VoidCallback open) {
    final t = context.l10n.dailynotes;
    return DailyNoteCard(
      key: ValueKey(note.id),
      note: note,
      folderPath: location != NoteLocation.folder
          ? store
                    .folderPathSnapshot(note.folderId)
                    ?.locationLabel(t.uncategorized) ??
                t.promotedFolderUnavailable
          : null,
      trailing: Icon(
        note.id == noteId ? LucideIcons.arrowLeft : LucideIcons.chevronRight,
      ),
      onTap: open,
    );
  }
}
