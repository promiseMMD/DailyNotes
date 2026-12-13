import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';

void main() {
  late MoodiaryDatabase db;
  late DailyNotesStore store;
  late DateTime now;

  setUp(() async {
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    now = DateTime.utc(2026, 1, 1);
    store = DailyNotesStore(db, clock: () => now);
    await store.open();
  });

  tearDown(() async {
    store.dispose();
    await db.close();
  });

  Future<DailyNotesStore> reopen() async {
    final other = DailyNotesStore(db, clock: () => now);
    addTearDown(other.dispose);
    await other.open();
    return other;
  }

  final conflict = throwsA(isA<DailyNoteRevisionConflict>());

  test('one append preserves rich content and links across retries', () async {
    final folder = await store.createFolder('Work');
    final topic = await store.createTopic('Plan');
    final doc = af.Document(root: af.pageNode(children: [
      af.headingNode(level: 2, text: 'Original'),
    ]));
    final note = await store.saveRichNote(
      title: 'Title',
      plainText: 'Original',
      documentJson: jsonEncode(doc.toJson()),
      documentVersion: 1,
      folderId: folder.id,
      tags: ['East', '#West'],
    );
    await store.linkNote(note.id, topic.id);
    final stale = await reopen();
    final revision = note.storageRevision!;
    final pending = store.pendingOperationCount;
    Future<bool> append(String tag) =>
        store.appendNoteTag(note.id, tag, expectedRevision: revision);

    now = DateTime.utc(2026, 1, 2);
    for (final input in ['  ', 'a,b', 'a，b']) {
      await expectLater(append(input), throwsArgumentError);
    }
    expect(await append(' East '), isFalse);
    expect(store.notes.single.updatedAt, note.updatedAt);
    expect(store.notes.single.storageRevision, revision);
    expect(store.pendingOperationCount, pending);
    expect(await append('  east  '), isTrue);
    final changedAt = now;
    now = DateTime.utc(2026, 1, 3);
    await expectLater(append('east'), conflict);
    await expectLater(
      stale.appendNoteTag(note.id, 'Other', expectedRevision: revision),
      conflict,
    );
    expect(
      await store.appendNoteTag(note.id, 'east', expectedRevision: revision + 1),
      isFalse,
    );
    final fresh = await reopen();
    final saved = fresh.notes.single;
    expect(saved.toJson(), {
      ...note.toJson(),
      'tags': ['East', '#West', 'east'],
      'updatedAt': changedAt.toIso8601String(),
    });
    expect(saved.storageRevision, revision + 1);
    expect(fresh.notesForTopic(topic.id).single.id, note.id);
    expect(fresh.pendingOperationCount, pending + 1);
  });

  test('visibility is rechecked against SQLite before appending', () async {
    final a = await store.saveNote(title: 'Same', body: 'A');
    final b = await store.saveNote(title: 'Same', body: 'B');
    final stale = await reopen();
    await store.setNoteArchived(a.id, archived: true);
    await store.deleteNote(b.id);
    final pending = store.pendingOperationCount;
    for (final id in ['missing', a.id, b.id]) {
      await expectLater(
        stale.appendNoteTag(id, 'New', expectedRevision: a.storageRevision!),
        conflict,
      );
    }
    final fresh = await reopen();
    expect(fresh.archivedNotes.single.toJson(), a.toJson());
    expect(fresh.deletedNotes.single.tags, isEmpty);
    expect(fresh.pendingOperationCount, pending);
  });
}
