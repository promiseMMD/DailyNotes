import 'dart:typed_data';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../data/note_local_versions.dart';
import '../data/rich_document_guard.dart';
import '../editor/read_only_document.dart';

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

  Widget _versionRow(List<LocalNoteVersion> versions, int index, double width) {
    final t = context.l10n.dailynotes;
    final colors = context.theme.colors;
    final version = versions[index - 1];
    final compare = versions.length > 1;
    final checked = _selected.contains(version);
    final name = t.noteVersionName(revision: version.revision);
    // Keep the timeline gutter, but let the date use the space below
    // the selector when larger text leaves too little room beside it.
    const tileInsets = 16 + 24 + 16 + 48 + 16 + 24;
    final compact =
        width - tileInsets < MediaQuery.textScalerOf(context).scale(14) * 10;
    final control = compare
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
        : const Icon(LucideIcons.chevronRight);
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
          horizontalTitleGap: compact ? 8 : null,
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
          title: compact
              ? Row(
                  children: [
                    Expanded(child: Text(name)),
                    control,
                  ],
                )
              : Text(name),
          subtitle: Text(
            [
              TimeFormat.listDateTime(version.savedAt),
              if (version.revision == widget.note.storageRevision)
                t.noteVersionBase,
            ].join(compact ? '\n' : ' · '),
            style: compact
                ? context.theme.typography.bodySmall.onSurfaceVariant
                : null,
          ),
          selected: checked,
          onTap: () => _inspect([version]),
          trailing: compact ? null : control,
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
                      return LayoutBuilder(
                        builder: (_, constraints) =>
                            _versionRow(versions, index, constraints.maxWidth),
                      );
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
    final rich =
        notes.length == 1 && old.documentJson != null && old.body.isNotEmpty;
    final current = notes.last;
    final changes = [
      if (old.title != current.title) t.noteVersionFieldTitle,
      if (old.body != current.body) t.noteVersionFieldBody,
      if (!listEquals(old.tags, current.tags)) t.noteVersionFieldTags,
      if (old.folderId != current.folderId) t.noteVersionFieldFolder,
      if (old.body == current.body && old.documentJson != current.documentJson)
        t.noteVersionFieldDoc,
    ];
    final diff = old.body == current.body
        ? null
        : _BodyDiff(old.body, current.body);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (notes.length == 2)
          Text(
            changes.isEmpty ? t.noteVersionSame : changes.join('\n'),
            style: context.theme.typography.titleSmall.primary,
          ),
        if (diff != null) ...[
          OutlinedButton(
            key: const ValueKey('note-review-changes'),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _ChangeReader(diff: diff, versions: versions),
              ),
            ),
            child: Text(t.noteReviewChanges),
          ),
          if (diff.grouped) Text(t.noteLargeDifference),
        ],
        Text(
          !rich
              ? context.l10n.month.revisionPreviewScope
              : LocaleSettings.currentLocale == AppLocale.zh
              ? '只读预览，显示支持的正文格式，不加载附件。'
              : 'Read-only preview of supported formatting. Attachments are not loaded.',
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
                  else if (rich)
                    ReadOnlyDocument(
                      key: ValueKey((note.id, versions.single.eventId)),
                      raw: note.documentJson!,
                      // readSavedVersions verified this payload and its text.
                      // Use the text-only block subset here. In particular a
                      // formula has no delta and must not silently disappear.
                      decode: (raw) =>
                          af.Document.fromJson(validateRichDocument(raw)),
                      selectable: false,
                      fallback: () => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.l10n.month.revisionPreviewScope),
                          Text(note.body),
                        ],
                      ),
                    )
                  else if (diff == null)
                    Text(note.body)
                  else
                    ...diff.preview(context, index),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

typedef _Lines = ({int start, int end});

/// Exact line matches separate edits. Keep memory and work bounded even for
/// unrelated documents. We never split a line into character-level edits.
class _BodyDiff {
  final List<List<String>> sides;
  final changes = <List<_Lines>>[];
  bool grouped = false;

  _BodyDiff(String before, String after)
    : sides = [
        for (final body in [before, after])
          body.isEmpty ? <String>[] : body.split('\n'),
      ] {
    final a = sides.first;
    final b = sides.last;
    var first = 0;
    var m = a.length, n = b.length;
    while (first < m && first < n && a[first] == b[first]) {
      first++;
    }
    while (m > first && n > first && a[m - 1] == b[n - 1]) {
      m--;
      n--;
    }
    var i = first, j = first;
    void flush(int x, int y) {
      if (x != i || y != j) {
        changes.add([(start: i, end: x), (start: j, end: y)]);
      }
    }

    if (m == first || n == first || (m - first) * (n - first) > 250000) {
      grouped = m > first && n > first;
      flush(m, n);
      return;
    }

    // Intern once so comparisons inside the bounded LCS never scan long text.
    final ids = <String, int>{};
    List<int> encode(List<String> lines, int end) => [
      for (var k = first; k < end; k++)
        ids.putIfAbsent(lines[k], () => ids.length),
    ];
    final left = encode(a, m), right = encode(b, n);
    final stride = right.length + 1;
    final lengths = Uint32List((left.length + 1) * stride);
    for (var x = left.length - 1; x >= 0; x--) {
      for (var y = right.length - 1; y >= 0; y--) {
        final pos = x * stride + y;
        final down = lengths[pos + stride], across = lengths[pos + 1];
        lengths[pos] = left[x] == right[y]
            ? 1 + lengths[pos + stride + 1]
            : down >= across
            ? down
            : across;
      }
    }
    var x = 0, y = 0;
    while (x < left.length && y < right.length) {
      final pos = x * stride + y;
      if (left[x] == right[y]) {
        flush(first + x, first + y);
        x++;
        y++;
        i = first + x;
        j = first + y;
      } else if (lengths[pos + stride] >= lengths[pos + 1]) {
        x++;
      } else {
        y++;
      }
    }
    flush(m, n);
  }

  Iterable<Widget> preview(BuildContext context, int side) sync* {
    final lines = sides[side];
    var offset = 0;
    for (final pair in changes) {
      final range = pair[side];
      if (offset < range.start) {
        yield Text(lines.sublist(offset, range.start).join('\n'));
      }
      if (range.start < range.end) {
        yield ColoredBox(
          color: context.theme.colors.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              lines.sublist(range.start, range.end).join('\n'),
              style: TextStyle(
                color: context.theme.colors.onSecondaryContainer,
              ),
            ),
          ),
        );
      }
      offset = range.end;
    }
    if (offset < lines.length) yield Text(lines.skip(offset).join('\n'));
  }
}

class _ChangeReader extends StatefulWidget {
  const _ChangeReader({required this.diff, required this.versions});
  final _BodyDiff diff;
  final List<LocalNoteVersion> versions;
  @override
  State<_ChangeReader> createState() => _ChangeReaderState();
}

class _ChangeReaderState extends State<_ChangeReader> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final labels = MaterialLocalizations.of(context);
    final diff = widget.diff;
    final ranges = diff.changes[index];
    return Scaffold(
      appBar: AppBar(title: Text(t.noteReviewChanges)),
      body: SafeArea(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  key: const ValueKey('note-previous-change'),
                  tooltip: labels.previousPageTooltip,
                  icon: const Icon(LucideIcons.chevronLeft),
                  onPressed: index == 0 ? null : () => setState(() => index--),
                ),
                Text('${index + 1} / ${diff.changes.length}'),
                IconButton(
                  key: const ValueKey('note-next-change'),
                  tooltip: labels.nextPageTooltip,
                  icon: const Icon(LucideIcons.chevronRight),
                  onPressed: index + 1 == diff.changes.length
                      ? null
                      : () => setState(() => index++),
                ),
              ],
            ),
            Expanded(
              child: ListView(
                key: ValueKey(index),
                padding: const EdgeInsets.all(16),
                children: [
                  if (diff.grouped) Text(t.noteLargeDifference),
                  for (final (side, range) in ranges.indexed)
                    Card.filled(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              t.noteVersionName(
                                revision: widget.versions[side].revision,
                              ),
                              style: context
                                  .theme
                                  .typography
                                  .titleMedium
                                  .onSurface,
                            ),
                            const Divider(),
                            if (range.start == range.end)
                              Text(t.noteMissingLines)
                            else ...[
                              Text(
                                t.noteLineNumber(number: range.start + 1),
                                style:
                                    context.theme.typography.labelLarge.primary,
                              ),
                              if (range.end == range.start + 1 &&
                                  diff.sides[side][range.start].isEmpty)
                                Text(t.noteBlankLine)
                              else
                                SelectableText(
                                  diff.sides[side]
                                      .sublist(range.start, range.end)
                                      .join('\n'),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
