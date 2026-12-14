import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';

void main() {
  late MoodiaryDatabase db;
  late DailyNotesStore store;
  setUpAll(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDownAll(() => getIt.reset());
  setUp(() async {
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    store = DailyNotesStore(db, clock: () => DateTime.utc(2026, 11, 15));
    await store.open();
  });
  tearDown(() async {
    store.dispose();
    await db.close();
  });

  test('DN-109 only final guarded retry starts the UTC clock', () async {
    final topic = await store.createTopic('T');
    final a = await store.saveNote(title: 'A', body: 'a');
    final b = await store.saveNote(title: 'B', body: 'b');
    final snapshots = store.linkCandidates(topic.id, [a, b]);
    Future<void> retry(String id) => store.linkNoteToTopics(
      id, [topic.id], expected: snapshots[id]!, retryBatchId: 'batch',
    );
    Future<Map<String, String>> times() async => {
      for (final row in await db.customSelect(
        "SELECT key, value FROM dn_metadata WHERE key LIKE 'settled:%'",
      ).get()) row.read<String>('key'): row.read<String>('value'),
    };
    for (final id in [a.id, b.id]) {
      await store.recordLinkFailure(topic.id, 'batch', id, conflict: false);
    }
    await store.registerLinkBatch(topic.id, 'batch', [a.id, b.id]);
    await retry(a.id);
    expect(await times(), isEmpty);
    final rejecting = DailyNotesStore(db, beforeOutboxWrite: () async {
      throw StateError('reject');
    });
    addTearDown(rejecting.dispose);
    await rejecting.open();
    await expectLater(rejecting.linkNoteToTopics(
      b.id, [topic.id], expected: snapshots[b.id]!, retryBatchId: 'batch',
    ), throwsStateError);
    expect(await times(), isEmpty);
    expect((await store.pendingLinkBatches(topic.id))['batch'], {b.id: false});
    await retry(b.id);
    final saved = await times();
    expect(saved, {'settled:link-add:${topic.id}:batch:': '2026-11-15T00:00:00.000Z'});
    await expectLater(retry(b.id), throwsA(isA<NoteLinkConflict>()));
    expect(await times(), saved);

    await store.recordLinkFailure(topic.id, 'batch', b.id, conflict: false, unlink: true);
    await store.registerLinkBatch(topic.id, 'batch', [b.id], unlink: true);
    final original = store.topicUnlinkSnapshot(b.id, topic.id)!;
    expect(await store.retryTopicUnlink(original, batchId: 'batch'), isTrue);
    expect(await times(), {
      ...saved,
      'settled:link-remove:${topic.id}:batch:': '2026-11-15T00:00:00.000Z',
    });
  });

  test('DN-109 legacy, incomplete and conflicting batches stay undated', () async {
    final topic = await store.createTopic('T');
    for (final batch in ['legacy', 'incomplete', 'conflict']) {
      final n = await store.saveNote(title: batch, body: 'x');
      await store.recordLinkFailure(topic.id, batch, n.id, conflict: false);
      if (batch == 'incomplete') {
        await expectLater(store.registerLinkBatch(topic.id, batch, [n.id, 'missing']),
            throwsStateError);
      } else if (batch == 'conflict') {
        await store.recordLinkFailure(topic.id, batch, 'other', conflict: false);
        await store.registerLinkBatch(topic.id, batch, [n.id, 'other']);
        await store.recordLinkFailure(topic.id, batch, 'other', conflict: true);
      }
      await store.linkNoteToTopics(n.id, [topic.id],
          expected: store.linkCandidates(topic.id, [n])[n.id]!, retryBatchId: batch);
    }
    expect(await db.customSelect(
      "SELECT key FROM dn_metadata WHERE key LIKE 'settled:%'",
    ).get(), isEmpty);
  });

  test('R142 additive topic selection rejects a stale choice atomically', () async {
    final note = await store.saveNote(title: 'Original', body: 'original');
    final parent = await store.createTopic('Parent');
    final child = await store.createTopic('Child', parentId: parent.id);
    final prior = await store.createTopic('Prior');
    await store.linkNote(note.id, prior.id);
    final before = store.pendingOperationCount;
    await expectLater(
      store.linkNoteToTopics(note.id, [parent.id, 'missing-topic']),
      throwsStateError,
    );
    expect(store.pendingOperationCount, before);
    expect(store.topicsForNote(note.id).map((topic) => topic.id), [prior.id]);
    await store.linkNoteToTopics(note.id, [child.id, child.id, prior.id]);
    expect(store.topicsForNote(note.id).map((topic) => topic.id),
        unorderedEquals([prior.id, child.id]));
    expect(store.pendingOperationCount, before + 1);
    expect(store.notes.single.toJson(), note.toJson());
  });

  test(
    'reopening retains entities, references, task completion and outbox',
    () async {
      final folder = await store.createFolder('Engineering');
      final note = await store.saveNote(
        title: 'Pump',
        body: 'Inspection',
        folderId: folder.id,
        tags: ['maintenance', 'maintenance'],
      );
      final topic = await store.createTopic('Equipment');
      await store.linkNote(note.id, topic.id);
      final task = await store.saveTask(
        title: 'Check pump',
        dueAt: DateTime(2026, 11, 16),
      );
      await store.toggleTask(task.id);
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(reopened.notes.single.id, note.id);
      expect(reopened.notes.single.tags, ['maintenance']);
      expect(reopened.notesForTopic(topic.id).single.id, note.id);
      expect(reopened.tasks.single.completed, isTrue);
      expect(reopened.tasks.single.dueAt, DateTime(2026, 11, 16));
      expect(reopened.pendingOperationCount, 6);
      expect(reopened.notes.length, 1);
      reopened.dispose();
    },
  );

  test(
    'conditional restore refuses a note re-deleted since selection',
    () async {
      final note = await store.saveNote(title: 'Original', body: 'Body');
      await store.deleteNote(note.id);
      final selectedRevision = store.deletedNotes.single.storageRevision!;
      await store.restoreNote(note.id);
      await store.deleteNote(note.id);
      final pending = store.pendingOperationCount;

      await expectLater(
        store.restoreNote(note.id, expectedRevision: selectedRevision),
        throwsA(isA<DailyNoteRevisionConflict>()),
      );
      expect(store.deletedNotes.single.id, note.id);
      expect(store.pendingOperationCount, pending);
    },
  );

  test(
    'conditional restore preserves a note whose old folder is gone',
    () async {
      final folder = await store.createFolder('Old folder');
      final note = await store.saveNote(
        title: 'Old note',
        body: 'Body',
        folderId: folder.id,
      );
      await store.deleteNote(note.id);
      final selectedRevision = store.deletedNotes.single.storageRevision!;
      // Simulate an older import retaining a reference to a removed folder.
      await db.customStatement('DELETE FROM dn_records WHERE id = ?', [
        folder.id,
      ]);
      final pending = store.pendingOperationCount;

      await expectLater(
        store.restoreNote(note.id, expectedRevision: selectedRevision),
        throwsA(isA<DailyNoteRestoreFolderConflict>()),
      );
      expect(store.deletedNotes.single.id, note.id);
      expect(store.pendingOperationCount, pending);

      await store.restoreNote(note.id);
      expect(store.notes.single.folderId, isNull);
    },
  );

  test(
    'folder removal moves notes and promotes children without merging names',
    () async {
      final parent = await store.createFolder('Projects');
      final removed = await store.createFolder('Old', parentId: parent.id);
      final existing = await store.createFolder('Plans', parentId: parent.id);
      final child = await store.createFolder('Plans', parentId: removed.id);
      final grandchild = await store.createFolder('2026', parentId: child.id);
      final note = await store.saveNote(
        title: 'Keep',
        body: 'Body',
        folderId: removed.id,
      );
      final trashed = await store.saveNote(
        title: 'Trash',
        body: 'Recover',
        folderId: removed.id,
      );
      await store.deleteNote(trashed.id);
      final plan = await store.planFolderRemoval(removed.id);
      expect(plan.noteCount, 1);
      expect(plan.trashedNoteCount, 1);
      expect(plan.childFolderCount, 1);
      await store.removeFolder(plan);
      expect(store.folders.any((f) => f.id == removed.id), isFalse);
      final promoted = store.folders.singleWhere((f) => f.id == child.id);
      expect(promoted.parentId, parent.id);
      expect(promoted.name, isNot(existing.name));
      expect(
        store.folders.singleWhere((f) => f.id == grandchild.id).parentId,
        child.id,
      );
      expect(
        store.notes.singleWhere((n) => n.id == note.id).folderId,
        parent.id,
      );
      expect(store.deletedNotes.single.folderId, parent.id);
      await store.restoreNote(trashed.id);
      expect(
        store.notes.singleWhere((n) => n.id == trashed.id).body,
        'Recover',
      );
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(
        reopened.folders.singleWhere((f) => f.id == child.id).parentId,
        parent.id,
      );
      expect(reopened.notes.singleWhere((n) => n.id == note.id).body, 'Body');
      reopened.dispose();
    },
  );

  test(
    'a stale folder impact preview cannot move newly added records',
    () async {
      final folder = await store.createFolder('Work');
      final plan = await store.planFolderRemoval(folder.id);
      final added = await store.saveNote(
        title: 'New',
        body: '',
        folderId: folder.id,
      );
      await expectLater(store.removeFolder(plan), throwsStateError);
      expect(store.folders.any((f) => f.id == folder.id), isTrue);
      expect(
        store.notes.singleWhere((n) => n.id == added.id).folderId,
        folder.id,
      );
    },
  );

  test(
    'failure during folder transfer rolls back every change and event',
    () async {
      final folder = await store.createFolder('Work');
      final child = await store.createFolder('Child', parentId: folder.id);
      final note = await store.saveNote(
        title: 'Note',
        body: '',
        folderId: folder.id,
      );
      final oldOutbox = store.pendingOperationCount;
      var attempts = 0;
      final failing = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (++attempts == 2) throw StateError('disk');
        },
      );
      await failing.open();
      final plan = await failing.planFolderRemoval(folder.id);
      await expectLater(failing.removeFolder(plan), throwsStateError);
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(reopened.folders.any((f) => f.id == folder.id), isTrue);
      expect(
        reopened.folders.singleWhere((f) => f.id == child.id).parentId,
        folder.id,
      );
      expect(
        reopened.notes.singleWhere((n) => n.id == note.id).folderId,
        folder.id,
      );
      expect(reopened.pendingOperationCount, oldOutbox);
      failing.dispose();
      reopened.dispose();
    },
  );

  test(
    'renaming a folder preserves identity and avoids sibling name collisions',
    () async {
      final a = await store.createFolder('A');
      final b = await store.createFolder('B');
      final renamed = await store.renameFolder(b.id, ' A ');
      expect(renamed.id, b.id);
      expect(renamed.name, isNot(a.name));
      expect(store.folders.length, 2);
    },
  );

  test(
    'outbox failure rolls back business row and never publishes success',
    () async {
      final failing = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          throw StateError('simulated_storage_failure');
        },
      );
      await failing.open();
      var notices = 0;
      failing.addListener(() => notices++);
      await expectLater(
        failing.saveNote(title: 'Important', body: 'Unsaved'),
        throwsStateError,
      );
      expect(failing.notes, isEmpty);
      expect(failing.pendingOperationCount, 0);
      expect(notices, 0);
      final rows = await db
          .customSelect('SELECT COUNT(*) AS n FROM dn_records')
          .getSingle();
      final events = await db
          .customSelect('SELECT COUNT(*) AS n FROM dn_outbox')
          .getSingle();
      expect(rows.read<int>('n'), 0);
      expect(events.read<int>('n'), 0);
      failing.dispose();
    },
  );

  test('concurrent creates do not overwrite records or queue events', () async {
    await Future.wait(
      List.generate(
        12,
        (i) => store.saveNote(title: 'Note $i', body: 'Body $i'),
      ),
    );
    expect(store.notes.length, 12);
    expect(store.notes.map((n) => n.id).toSet().length, 12);
    expect(store.pendingOperationCount, 12);
  });

  test(
    'unlink does not delete original and relink uses one relation',
    () async {
      final note = await store.saveNote(title: 'Original', body: 'One body');
      final a = await store.createTopic('A');
      final b = await store.createTopic('B');
      await store.linkNote(note.id, a.id);
      await store.linkNote(note.id, a.id);
      await store.linkNote(note.id, b.id);
      await store.unlinkNote(note.id, a.id);
      expect(store.notes.single.body, 'One body');
      expect(store.notesForTopic(a.id), isEmpty);
      expect(store.notesForTopic(b.id).single.id, note.id);
      await store.linkNote(note.id, a.id);
      final links = await db
          .customSelect('SELECT COUNT(*) AS n FROM dn_links')
          .getSingle();
      expect(links.read<int>('n'), 2);
      expect(store.notesForTopic(a.id).length, 1);
    },
  );

  test(
    'soft delete and restore preserve note body, folder, tags and valid links',
    () async {
      final folder = await store.createFolder('Records');
      final topic = await store.createTopic('References');
      final note = await store.saveNote(
        title: '',
        body: 'Complete original',
        folderId: folder.id,
        tags: ['one', 'two'],
      );
      await store.linkNote(note.id, topic.id);
      await store.deleteNote(note.id);
      expect(store.notes, isEmpty);
      expect(store.deletedNotes.single.body, 'Complete original');
      expect(store.notesForTopic(topic.id), isEmpty);
      await store.restoreNote(note.id);
      await store.restoreNote(note.id);
      expect(store.notes.single.folderId, folder.id);
      expect(store.notes.single.tags, ['one', 'two']);
      expect(store.notesForTopic(topic.id).single.id, note.id);
      expect(store.deletedNotes, isEmpty);
    },
  );

  test(
    'tree restoration preserves structure without restoring trashed notes',
    () async {
      final root = await store.createTopic('Parent');
      final child = await store.createTopic('Child', parentId: root.id);
      final note = await store.saveNote(
        title: 'Source',
        body: 'Still recoverable',
      );
      await store.linkNote(note.id, child.id);
      await store.deleteNote(note.id);
      await store.deleteTopic(root.id);
      expect(store.topics, isEmpty);
      await store.restoreTopic(root.id);
      expect(store.topics.length, 2);
      expect(
        store.topics.singleWhere((t) => t.id == child.id).parentId,
        root.id,
      );
      expect(store.notesForTopic(child.id), isEmpty);
      expect(store.deletedNotes.single.id, note.id);
      await store.restoreNote(note.id);
      expect(store.notesForTopic(child.id).single.id, note.id);
    },
  );

  test(
    'single-node deletion promotes children and safe restore returns them',
    () async {
      final root = await store.createTopic('Parent');
      final child = await store.createTopic('Child', parentId: root.id);
      await store.deleteTopic(root.id, includeChildren: false);
      expect(store.topics.single.parentId, isNull);
      expect(store.topics.single.id, child.id);
      await store.restoreTopic(root.id);
      expect(
        store.topics.singleWhere((t) => t.id == child.id).parentId,
        root.id,
      );
    },
  );

  test(
    'restoring descendant alone falls back to root when parent stays deleted',
    () async {
      final root = await store.createTopic('Parent');
      final child = await store.createTopic('Child', parentId: root.id);
      await store.deleteTopic(root.id);
      await store.restoreTopic(child.id);
      expect(store.topics.single.id, child.id);
      expect(store.topics.single.parentId, isNull);
      expect(store.deletedTopics.single.id, root.id);
    },
  );

  test(
    'draft survives reopening, does not become formal note or sync event',
    () async {
      await store.saveDraft('append:parent', {
        'text': 'Unsubmitted draft',
        'day': '2026-11-15',
      });
      expect(store.notes, isEmpty);
      expect(store.pendingOperationCount, 0);
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(reopened.draft('append:parent')?['text'], 'Unsubmitted draft');
      await reopened.removeDraft('append:parent');
      expect(reopened.draft('append:parent'), isNull);
      reopened.dispose();
    },
  );

  test(
    'explicit reset clears extension entities, drafts, relations and queue',
    () async {
      final note = await store.saveNote(
        title: 'Private',
        body: 'Clear with consent',
      );
      final topic = await store.createTopic('Knowledge');
      await store.createFolder('Folder');
      await store.saveTask(title: 'Task');
      await store.linkNote(note.id, topic.id);
      await store.saveDraft('append:private', {'text': 'Private draft'});
      await db.clearAll();
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(reopened.notes, isEmpty);
      expect(reopened.tasks, isEmpty);
      expect(reopened.topics, isEmpty);
      expect(reopened.folders, isEmpty);
      expect(reopened.pendingOperationCount, 0);
      expect(reopened.draft('append:private'), isNull);
      final links = await db
          .customSelect('SELECT COUNT(*) AS n FROM dn_links')
          .getSingle();
      expect(links.read<int>('n'), 0);
      reopened.dispose();
    },
  );

  test(
    'invalid parent and empty content cannot create rows or events',
    () async {
      await expectLater(
        store.saveNote(title: ' ', body: '\n'),
        throwsStateError,
      );
      await expectLater(
        store.createTopic('Child', parentId: 'missing'),
        throwsStateError,
      );
      await expectLater(store.saveTask(title: ''), throwsStateError);
      expect(store.pendingOperationCount, 0);
      expect(store.notes, isEmpty);
      expect(store.tasks, isEmpty);
      expect(store.topics, isEmpty);
    },
  );
  test('rich documents persist with their outbox and plain editors cannot overwrite them', () async {
    const doc =
        '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"hello"}]}}]}}';
    final note = await store.saveRichNote(
      title: 'Rich',
      plainText: 'hello',
      documentJson: doc,
      documentVersion: 1,
    );
    final reopened = DailyNotesStore(db);
    await reopened.open();
    expect(reopened.notes.single.documentJson, doc);
    expect(reopened.notes.single.documentVersion, 1);
    expect(reopened.pendingOperationCount, 1);
    await expectLater(
      reopened.saveNote(id: note.id, title: 'Rich', body: 'flattened'),
      throwsStateError,
    );
    expect(reopened.notes.single.documentJson, doc);
    expect(reopened.pendingOperationCount, 1);
    reopened.dispose();
  });

  test('invalid rich data or unknown version never commits', () async {
    await expectLater(
      store.saveRichNote(
        title: 'x',
        plainText: 'x',
        documentJson: '{}',
        documentVersion: 1,
      ),
      throwsFormatException,
    );
    await expectLater(
      store.saveRichNote(
        title: 'x',
        plainText: 'x',
        documentJson: '{"document":{}}',
        documentVersion: 2,
      ),
      throwsStateError,
    );
    expect(store.notes, isEmpty);
    expect(store.pendingOperationCount, 0);
  });
  test('unsupported rich update cannot overwrite a saved revision or create an event', () async {
    const valid =
        '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"safe"}]}}]}}';
    const unsupported =
        '{"document":{"type":"page","children":[{"type":"future-block","data":{"secret":"preserve"}}]}}';
    final note = await store.saveRichNote(
      title: 'Safe',
      plainText: 'safe',
      documentJson: valid,
      documentVersion: 1,
    );
    await expectLater(
      store.saveRichNote(
        id: note.id,
        title: 'Safe',
        plainText: 'changed',
        documentJson: unsupported,
        documentVersion: 1,
      ),
      throwsFormatException,
    );
    expect(store.notes.single.documentJson, valid);
    expect(store.notes.single.body, 'safe');
    expect(store.pendingOperationCount, 1);
    final events = await db
        .customSelect('SELECT COUNT(*) AS n FROM dn_outbox')
        .getSingle();
    expect(events.read<int>('n'), 1);
  });
  test(
    'unknown existing document cannot be replaced via the data API',
    () async {
      const valid =
          '{"document":{"type":"page","children":[{"type":"paragraph"}]}}';
      const unknown = '{"document":{"type":"page","future_data":"retain"}}';
      final note = await store.saveRichNote(
        title: 'Safe',
        plainText: 'safe',
        documentJson: valid,
        documentVersion: 1,
      );
      final rows = await db
          .customSelect(
            'SELECT payload FROM dn_records WHERE id = ?',
            variables: [Variable.withString(note.id)],
          )
          .getSingle();
      final payload =
          jsonDecode(rows.read<String>('payload')) as Map<String, dynamic>;
      payload['documentJson'] = unknown;
      await db.customStatement(
        'UPDATE dn_records SET payload = ? WHERE id = ?',
        [jsonEncode(payload), note.id],
      );
      final reopened = DailyNotesStore(db);
      await reopened.open();
      await expectLater(
        reopened.saveRichNote(
          id: note.id,
          title: 'Replacement',
          plainText: 'new',
          documentJson: valid,
          documentVersion: 1,
        ),
        throwsFormatException,
      );
      expect(reopened.notes.single.documentJson, unknown);
      expect(reopened.pendingOperationCount, 1);
      reopened.dispose();
    },
  );

  test('archive preserves note, folder, links, drafts, revision and events', () async {
    const doc =
        '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"original"}]}}]}}';
    final rootFolder = await store.createFolder('root');
    final folder = await store.createFolder('child', parentId: rootFolder.id);
    final otherFolder = await store.createFolder('unrelated');
    final rootTopic = await store.createTopic('root topic');
    final topic = await store.createTopic(
      'child topic',
      parentId: rootTopic.id,
    );
    final otherTopic = await store.createTopic('unrelated topic');
    final note = await store.saveRichNote(
      title: 'Keep',
      plainText: 'original',
      documentJson: doc,
      documentVersion: 1,
      folderId: folder.id,
      tags: ['one'],
    );
    final visible = await store.saveNote(title: 'Visible', body: 'visible');
    await store.linkNote(note.id, topic.id);
    await store.linkNote(note.id, otherTopic.id);
    await store.saveDraft('note:${note.id}', {'body': 'unsaved'});
    final rowBefore =
        (await db
                .customSelect(
                  'SELECT revision, payload FROM dn_records WHERE id = ?',
                  variables: [Variable.withString(note.id)],
                )
                .getSingle())
            .data;
    final linksBefore =
        (await db.customSelect('SELECT * FROM dn_links ORDER BY id').get())
            .map((row) => row.data)
            .toList();
    final events = store.pendingOperationCount;

    await Future.wait([
      store.setNoteArchived(note.id, archived: true),
      store.setNoteArchived(note.id, archived: true),
    ]);
    expect(store.unarchivedNotes.map((n) => n.id), [visible.id]);
    expect(store.archivedNotes.single.id, note.id);
    expect(store.notes.map((n) => n.id).toSet(), {note.id, visible.id});
    expect(store.unarchivedNotesForTopic(topic.id), isEmpty);
    expect(store.notesForTopic(topic.id).single.id, note.id);
    expect(store.archivedNotesForTopic(topic.id).single.id, note.id);
    expect(store.topicsForNote(note.id).map((t) => t.id).toSet(), {
      topic.id,
      otherTopic.id,
    });
    expect(store.topicsWithArchivedNotes.map((t) => t.id).toSet(), {
      rootTopic.id,
      topic.id,
      otherTopic.id,
    });
    expect(store.foldersWithArchivedNotes.map((f) => f.id).toSet(), {
      rootFolder.id,
      folder.id,
    });
    expect(
      store.foldersWithArchivedNotes.any((f) => f.id == otherFolder.id),
      isFalse,
    );
    expect(store.draft('note:${note.id}')!['body'], 'unsaved');
    expect(store.pendingOperationCount, events);
    expect(
      (await db
              .customSelect(
                'SELECT revision, payload FROM dn_records WHERE id = ?',
                variables: [Variable.withString(note.id)],
              )
              .getSingle())
          .data,
      rowBefore,
    );
    expect(
      (await db.customSelect('SELECT * FROM dn_links ORDER BY id').get())
          .map((row) => row.data)
          .toList(),
      linksBefore,
    );

    final reopened = DailyNotesStore(db);
    await reopened.open();
    expect(reopened.isNoteArchived(note.id), isTrue);
    expect(reopened.archivedNotes.single.documentJson, doc);
    await reopened.saveRichNote(
      id: note.id,
      title: 'Keep edited',
      plainText: 'original',
      documentJson: doc,
      documentVersion: 1,
      folderId: folder.id,
      tags: ['one'],
    );
    expect(reopened.isNoteArchived(note.id), isTrue);
    expect(reopened.archivedNotes.single.title, 'Keep edited');
    await reopened.setNoteArchived(note.id, archived: false);
    await store.refresh();
    expect(store.isNoteArchived(note.id), isFalse);
    expect(store.notesForTopic(topic.id).single.id, note.id);
    expect(store.foldersWithArchivedNotes, isEmpty);
    expect(store.topicsWithArchivedNotes, isEmpty);
    expect(store.topicsForNote(note.id).map((t) => t.id).toSet(), {
      topic.id,
      otherTopic.id,
    });
    reopened.dispose();
  });

  test(
    'archive rolls back on metadata failure and rejects trashed notes',
    () async {
      final note = await store.saveNote(title: 'Keep', body: 'body');
      final pending = store.pendingOperationCount;
      await db.customStatement(
        "CREATE TRIGGER fail_archive BEFORE INSERT ON dn_metadata "
        "WHEN NEW.key LIKE 'archive:note:%' BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      await expectLater(
        store.setNoteArchived(note.id, archived: true),
        throwsA(isA<Object>()),
      );
      expect(store.isNoteArchived(note.id), isFalse);
      expect(store.notes.single.id, note.id);
      expect(store.pendingOperationCount, pending);
      await db.customStatement('DROP TRIGGER fail_archive');
      await store.setNoteArchived(note.id, archived: true);
      await db.customStatement(
        "CREATE TRIGGER fail_unarchive BEFORE DELETE ON dn_metadata "
        "WHEN OLD.key LIKE 'archive:note:%' BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      await expectLater(
        store.setNoteArchived(note.id, archived: false),
        throwsA(isA<Object>()),
      );
      expect(store.isNoteArchived(note.id), isTrue);
      expect(store.archivedNotes.single.id, note.id);
      await db.customStatement('DROP TRIGGER fail_unarchive');
      await store.deleteNote(note.id);
      expect(store.archivedNotes, isEmpty);
      expect(store.deletedNotes.single.id, note.id);
      await expectLater(
        store.setNoteArchived(note.id, archived: false),
        throwsStateError,
      );
      await store.restoreNote(note.id);
      expect(store.archivedNotes.single.id, note.id);
    },
  );
}
