import 'dart:convert';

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
  late DailyNotesStore other;
  late DailyFolder ancestor, parent, target;
  late DailyFolderPathSnapshot destination;
  late DailyNote note;
  var failOutbox = false;

  setUpAll(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDownAll(() => getIt.reset());
  setUp(() async {
    failOutbox = false;
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (failOutbox) throw StateError('synthetic outbox failure');
      },
    );
    await store.open();
    ancestor = await store.createFolder('Top');
    parent = await store.createFolder('Middle', parentId: ancestor.id);
    target = await store.createFolder('Leaf', parentId: parent.id);
    destination = store.folderPathSnapshot(target.id)!;
    note = await store.saveNote(title: 'Title', body: 'Plain', tags: ['tag']);
    other = DailyNotesStore(db);
    await other.open();
  });
  tearDown(() async {
    store.dispose();
    other.dispose();
    await db.close();
  });

  Future<List<Map<String, Object?>>> rows(String query) async =>
      (await db.customSelect(query).get()).map((r) => r.data).toList();
  Future<List<Object>> snapshot() async => [
    await rows('SELECT * FROM dn_records ORDER BY id'),
    await rows('SELECT * FROM dn_outbox ORDER BY sequence'),
  ];
  Future<DailyNote> move() => store.moveNoteIfUnchanged(
    note.id,
    expectedRevision: note.storageRevision!,
    expectedSourceFolderId: note.folderId,
    destination: destination,
  );

  for (final rich in [false, true]) {
    test(
      'moves ${rich ? "rich" : "plain"} metadata with one new revision',
      () async {
        if (rich) {
          note = await store.saveRichNote(
            title: 'Rich',
            plainText: 'Body',
            tags: ['tag'],
            documentVersion: 1,
            documentJson: '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"Body"}]}}]}}',
          );
        }
        const events = 'SELECT * FROM dn_outbox ORDER BY sequence';
        final before = await rows(events);
        final moved = await move();
        await other.refresh();
        final saved = other.notes.singleWhere((n) => n.id == note.id);
        expect(saved.toJson(), {
          ...note.toJson(),
          'folderId': target.id,
          'updatedAt': moved.updatedAt.toIso8601String(),
        });
        expect(saved.storageRevision, note.storageRevision! + 1);
        final after = await rows(events);
        expect(after.take(before.length), before);
        expect(after.length, before.length + 1);
        expect(after.last['entity_id'], note.id);
        expect(after.last['revision'], saved.storageRevision);
        expect(jsonDecode(after.last['payload'] as String), saved.toJson());
        note = moved;
        await move();
        expect(await rows(events), after);
        destination = store.folderPathSnapshot(null)!;
        expect((await move()).folderId, isNull);
      },
    );
  }

  test('two callers using the same revision produce one move', () async {
    final pending = store.pendingOperationCount;
    Future<bool> attempt(
      DailyNotesStore writer,
      DailyFolderPathSnapshot path,
    ) async {
      try {
        await writer.moveNoteIfUnchanged(
          note.id,
          expectedRevision: note.storageRevision!,
          expectedSourceFolderId: null,
          destination: path,
        );
        return true;
      } on DailyNoteRevisionConflict {
        return false;
      }
    }

    final outcomes = await Future.wait([
      attempt(store, destination),
      attempt(other, other.folderPathSnapshot(parent.id)!),
    ]);
    expect(outcomes, unorderedEquals([true, false]));
    await store.refresh();
    expect(store.notes.single.folderId, outcomes.first ? target.id : parent.id);
    expect(store.notes.single.storageRevision, note.storageRevision! + 1);
    expect(store.pendingOperationCount, pending + 1);
  });

  for (final change in [
    'source',
    'revision',
    'archive',
    'delete',
    'missing',
    'rename ancestor',
    'move ancestor',
    'remove target',
    'outbox',
  ]) {
    test('rejects $change without a partial write', () async {
      switch (change) {
        case 'source':
          note = await other.saveNote(
            id: note.id,
            title: note.title,
            body: note.body,
            folderId: parent.id,
          );
          break;
        case 'revision':
          await other.saveNote(id: note.id, title: 'Changed', body: note.body);
          break;
        case 'archive':
          await other.setNoteArchived(note.id, archived: true);
          break;
        case 'delete':
          await other.deleteNote(note.id);
          note = other.deletedNotes.single;
          break;
        case 'rename ancestor':
          await other.renameFolder(ancestor.id, 'Renamed');
          break;
        case 'move ancestor':
          await other.removeFolder(await other.planFolderRemoval(ancestor.id));
          break;
        case 'remove target':
          await other.removeFolder(await other.planFolderRemoval(target.id));
          break;
        case 'outbox':
          failOutbox = true;
          break;
      }
      final before = await snapshot();
      final pathChanged = [
        'rename ancestor',
        'move ancestor',
        'remove target',
      ].contains(change);
      final error = pathChanged
          ? isA<DailyFolderPathConflict>()
          : change == 'outbox'
          ? isA<StateError>()
          : isA<DailyNoteRevisionConflict>();
      await expectLater(
        store.moveNoteIfUnchanged(
          change == 'missing' ? 'missing' : note.id,
          expectedSourceFolderId: null,
          expectedRevision: note.storageRevision!,
          destination: destination,
        ),
        throwsA(error),
      );
      expect(await snapshot(), before);
    });
  }
}
