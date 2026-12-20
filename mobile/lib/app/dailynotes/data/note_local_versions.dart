import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/drift.dart' show Variable;

import '../editor/document_equation_model.dart';
import 'daily_notes_store.dart';
import 'rich_document_guard.dart';

typedef LocalNoteVersion = ({int revision, String eventId, DateTime savedAt});

/// Only locally retained note upserts carry the original committed payload.
/// The queue is not a complete archive. Never infer a parent, backfill a gap,
/// or treat the event as evidence of a successful remote sync.
extension LocalNoteVersions on DailyNotesStore {
  Future<List<LocalNoteVersion>> savedVersions(DailyNote note) async {
    final rows = await database
        .customSelect(
          'SELECT event_id, revision, changed_at FROM dn_outbox '
          "WHERE entity_id = ? AND kind = 'note' AND operation = 'upsert' "
          'AND revision BETWEEN 1 AND ? ORDER BY revision DESC',
          variables: [
            Variable.withString(note.id),
            Variable.withInt(note.storageRevision!),
          ],
        )
        .get();
    final versions = <LocalNoteVersion>[];
    for (final row in rows) {
      final revision = row.read<int>('revision');
      if (versions.isNotEmpty && versions.last.revision == revision) {
        throw const FormatException('ambiguous_note_revision');
      }
      versions.add((
        revision: revision,
        eventId: row.read<String>('event_id'),
        savedAt: DateTime.parse(row.read<String>('changed_at')),
      ));
    }
    return versions;
  }

  /// Read only the requested one or two revisions. A missing or inconsistent
  /// payload must never fall back to the editor buffer or a namesake.
  Future<List<DailyNote>> readSavedVersions(
    DailyNote note,
    List<LocalNoteVersion> versions,
  ) => database.transaction(() async {
    final current = await database
        .customSelect(
          "SELECT payload, revision FROM dn_records WHERE id = ? AND kind = 'note'",
          variables: [Variable.withString(note.id)],
        )
        .getSingle();
    final active = DailyNote.fromJson(
      jsonDecode(current.read<String>('payload')),
    );
    void verifyIdentity(DailyNote value) {
      if (value.id != note.id ||
          value.deletedAt != null ||
          !value.createdAt.isAtSameMomentAs(note.createdAt)) {
        throw const FormatException('unavailable_note');
      }
    }

    verifyIdentity(active);
    final result = <DailyNote>[];
    for (final version in versions) {
      final row = await database
          .customSelect(
            'SELECT event_id, changed_at, payload, operation FROM dn_outbox '
            "WHERE entity_id = ? AND kind = 'note' AND revision = ?",
            variables: [
              Variable.withString(note.id),
              Variable.withInt(version.revision),
            ],
          )
          .getSingle();
      final raw = row.read<String>('payload');
      final head = current.read<int>('revision');
      if (row.read<String>('event_id') != version.eventId ||
          row.read<String>('operation') != 'upsert' ||
          !DateTime.parse(row.read<String>('changed_at'))
              .isAtSameMomentAs(version.savedAt) ||
          version.revision > head ||
          (version.revision == head &&
              raw != current.read<String>('payload'))) {
        throw const FormatException('inconsistent_note_revision');
      }
      final saved = DailyNote.fromJson(
        jsonDecode(raw),
        storageRevision: version.revision,
      );
      verifyIdentity(saved);
      final json = saved.documentJson;
      if (json == null
          ? saved.documentVersion != null
          : saved.documentVersion != 1) {
        throw const FormatException('unknown_document_version');
      }
      if (json != null) {
        final doc = Document.fromJson(
          validateRichNoteDocument(json, saved.body),
        );
        final text = NodeIterator(document: doc, startNode: doc.root)
            .toList()
            .map(DocumentEquation.noteText)
            .whereType<String>()
            .join('\n');
        if (text != saved.body) {
          throw const FormatException('inconsistent_note_text');
        }
      }
      result.add(saved);
    }
    return result;
  });
}
