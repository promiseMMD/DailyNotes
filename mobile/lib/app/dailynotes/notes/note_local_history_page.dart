import 'package:flutter/foundation.dart' show listEquals;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../data/note_local_versions.dart';

class NoteLocalHistoryPage extends StatefulWidget {
  const NoteLocalHistoryPage({
    super.key,
    required this.store,
    required this.note,
  });

  final DailyNotesStore store;
  final DailyNote note;

  @override
  State<NoteLocalHistoryPage> createState() => _NoteLocalHistoryPageState();
}

class _NoteLocalHistoryPageState extends State<NoteLocalHistoryPage> {
  late Future<List<LocalNoteVersion>> _versions = widget.store.savedVersions(
    widget.note,
  );
  final _selected = <LocalNoteVersion>{};

  void _inspect(List<LocalNoteVersion> versions) {
    late final loaded = widget.store.readSavedVersions(widget.note, versions);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(
              versions.length == 1
                  ? context.l10n.dailynotes.noteLocalHistory
                  : context.l10n.dailynotes.noteVersionCompare,
            ),
          ),
          body: SafeArea(
            child: FutureBuilder<List<DailyNote>>(
              future: loaded,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text(context.l10n.dailynotes.noteVersionUnavailable),
                  );
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                return _VersionPreview(
                  versions: versions,
                  notes: snapshot.requireData,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _versionRow(List<LocalNoteVersion> versions, int index) {
    final t = context.l10n.dailynotes;
    final colors = context.theme.colors;
    final version = versions[index - 1];
    final compare = versions.length > 1;
    final checked = _selected.contains(version);
    final name = t.noteVersionName(revision: version.revision);
    return Stack(
      children: [
        if (compare)
          PositionedDirectional(
            start: 27,
            top: index == 1 ? 36 : 0,
            bottom: index == versions.length ? 36 : 0,
            width: 2,
            child: ColoredBox(color: colors.outlineVariant),
          ),
        ListTile(
          key: ValueKey('note-version-${version.revision}'),
          leading: SizedBox.square(
            dimension: 24,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: checked ? colors.primary : colors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.primary, width: 2),
                ),
                child: const SizedBox.square(dimension: 12),
              ),
            ),
          ),
          title: Text(name),
          subtitle: Text(
            [
              TimeFormat.listDateTime(version.savedAt),
              if (version.revision == widget.note.storageRevision)
                t.noteVersionBase,
            ].join(' · '),
          ),
          selected: checked,
          onTap: () => _inspect([version]),
          trailing: compare
              ? Checkbox(
                  key: ValueKey('note-select-version-${version.revision}'),
                  semanticLabel: name,
                  value: checked,
                  onChanged: !checked && _selected.length == 2
                      ? null
                      : (value) => setState(() {
                          if (value == true) {
                            _selected.add(version);
                          } else {
                            _selected.remove(version);
                          }
                        }),
                )
              : const Icon(LucideIcons.chevronRight),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final chosen = _selected.toList()
      ..sort((a, b) => a.revision.compareTo(b.revision));
    return Scaffold(
      appBar: AppBar(title: Text(t.noteLocalHistory)),
      body: SafeArea(
        child: FutureBuilder<List<LocalNoteVersion>>(
          future: _versions,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(t.storeOpenFailed),
                    TextButton(
                      onPressed: () => setState(() {
                        _selected.clear();
                        _versions = widget.store.savedVersions(widget.note);
                      }),
                      child: Text(context.l10n.common.retry),
                    ),
                  ],
                ),
              );
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final versions = snapshot.requireData;
            if (versions.isEmpty) {
              return Center(child: Text(t.noteVersionEmpty));
            }
            final compare = versions.length > 1;
            return Column(
              children: [
                Expanded(
                  child: ListView.builder(
                    itemCount: versions.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.note.title.trim().isEmpty
                                    ? t.untitledNote
                                    : widget.note.title,
                                style: context
                                    .theme
                                    .typography
                                    .titleMedium
                                    .onSurface,
                              ),
                              const SizedBox(height: 6),
                              Text(t.noteVersionScope),
                              if (compare)
                                Text(
                                  t.noteVersionGuide,
                                  style: context
                                      .theme
                                      .typography
                                      .bodyMedium
                                      .primary,
                                ),
                            ],
                          ),
                        );
                      }
                      return _versionRow(versions, index);
                    },
                  ),
                ),
                if (compare)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('note-compare'),
                        onPressed: chosen.length == 2
                            ? () => _inspect(chosen)
                            : null,
                        child: Text(
                          '${t.noteVersionCompare}  ${chosen.isEmpty ? "0/2" : chosen.map((v) => "#${v.revision}").join(" ↔ ")}',
                        ),
                      ),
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

class _VersionPreview extends StatelessWidget {
  const _VersionPreview({required this.versions, required this.notes});

  final List<LocalNoteVersion> versions;
  final List<DailyNote> notes;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final old = notes.first;
    final current = notes.last;
    final changes = [
      if (old.title != current.title) t.noteVersionFieldTitle,
      if (old.body != current.body) t.noteVersionFieldBody,
      if (!listEquals(old.tags, current.tags)) t.noteVersionFieldTags,
      if (old.folderId != current.folderId) t.noteVersionFieldFolder,
      if (old.body == current.body && old.documentJson != current.documentJson)
        t.noteVersionFieldDoc,
    ];
    // Highlight a contiguous changed span without pairing unrelated paragraphs
    // or splitting a grapheme. Each side still shows the complete saved text.
    final lines = [for (final note in notes) note.body.split('\n')];
    final left = lines.first;
    final right = lines.last;
    var prefix = 0, suffix = 0;
    while (prefix < left.length &&
        prefix < right.length &&
        left[prefix] == right[prefix]) {
      prefix++;
    }
    while (suffix + prefix < left.length &&
        suffix + prefix < right.length &&
        left[left.length - suffix - 1] == right[right.length - suffix - 1]) {
      suffix++;
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (notes.length == 2)
          Text(
            changes.isEmpty ? t.noteVersionSame : changes.join('\n'),
            style: context.theme.typography.titleSmall.primary,
          ),
        Text(
          context.l10n.month.revisionPreviewScope,
          style: context.theme.typography.bodySmall.onSurfaceVariant,
        ),
        for (final (index, note) in notes.indexed) ...[
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    t.noteVersionName(revision: versions[index].revision),
                    style: context.theme.typography.labelLarge.primary,
                  ),
                  Text(
                    TimeFormat.listDateTime(versions[index].savedAt),
                    style: context.theme.typography.bodySmall.onSurfaceVariant,
                  ),
                  const Divider(),
                  Text(
                    note.title.trim().isEmpty ? t.untitledNote : note.title,
                    style: context.theme.typography.titleMedium.onSurface,
                  ),
                  if (note.tags.isNotEmpty)
                    Text(note.tags.map((tag) => '#$tag').join('  ')),
                  const SizedBox(height: 8),
                  if (note.body.isEmpty)
                    Text(t.noteVersionNoText)
                  else ...[
                    if (prefix > 0) Text(lines[index].take(prefix).join('\n')),
                    if (prefix + suffix < lines[index].length)
                      ColoredBox(
                        color: context.theme.colors.secondaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            lines[index]
                                .sublist(prefix, lines[index].length - suffix)
                                .join('\n'),
                            style: TextStyle(
                              color: context.theme.colors.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ),
                    if (suffix > 0)
                      Text(
                        lines[index]
                            .skip(lines[index].length - suffix)
                            .join('\n'),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
