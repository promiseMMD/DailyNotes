import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';

void main() {
  setUpAll(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDownAll(() => getIt.reset());

  test(
    'DN-108 reopened unlink rejects legacy rows and changed relations',
    () async {
      final dir = Directory.systemTemp.createTempSync('dn-link-');
      final file = File('${dir.path}/links.sqlite');
      var disk = MoodiaryDatabase.forTesting(NativeDatabase(file));
      var writer = DailyNotesStore(disk);
      addTearDown(() async {
        writer.dispose();
        await disk.close();
        await dir.delete(recursive: true);
      });
      Future<void> reopen() async {
        writer.dispose();
        await disk.close();
        disk = MoodiaryDatabase.forTesting(NativeDatabase(file));
        writer = DailyNotesStore(disk);
        await writer.open();
      }

      await writer.open();
      final topic = (await writer.createTopic('T')).id;
      final a = await writer.saveNote(title: 'same', body: 'a');
      final b = await writer.saveNote(title: 'same', body: 'b');
      await writer.linkNote(a.id, topic);
      await writer.linkNote(b.id, topic);
      final proof = writer.topicUnlinkSnapshot(a.id, topic)!;
      await writer.recordLinkFailure(
        topic,
        'old',
        a.id,
        conflict: false,
        unlink: true,
      );
      await writer.registerLinkBatch(topic, 'old', [a.id], unlink: true);
      await writer.recordLinkFailure(
        topic,
        'old',
        a.id,
        conflict: false,
        unlink: true,
        originalUnlink: proof,
      );
      for (final id in [a.id, b.id]) {
        await writer.recordLinkFailure(
          topic,
          'new',
          id,
          conflict: false,
          unlink: true,
          originalUnlink: writer.topicUnlinkSnapshot(id, topic),
        );
      }
      await writer.registerLinkBatch(
        topic,
        'new',
        [a.id, b.id],
        unlink: true,
        initiallyUnlinked: [],
      );
      await reopen();
      expect(await writer.linkReviewIds(topic, unlink: true), {'new'});
      expect(await writer.reviewUnlinkBatch(topic, 'old'), isNull);
      expect(
        await writer.retryTopicUnlink(proof, batchId: 'old', fromPending: true),
        isFalse,
      );
      final batch = (await writer.reviewUnlinkBatch(topic, 'new'))!;
      expect(batch.eligible.keys, unorderedEquals([a.id, b.id]));
      await writer.unlinkNote(a.id, topic);
      await writer.linkNote(a.id, topic);
      final pending = writer.pendingOperationCount;
      for (final snapshot in [
        proof,
        writer.topicUnlinkSnapshot(a.id, topic)!,
      ]) {
        expect(
          await writer.retryTopicUnlink(
            snapshot,
            batchId: 'new',
            fromPending: true,
          ),
          isFalse,
        );
      }
      expect(
        await writer.retryTopicUnlink(
          batch.eligible[b.id]!,
          batchId: 'new',
          fromPending: true,
        ),
        isTrue,
      );
      await reopen();
      final remaining = (await writer.reviewUnlinkBatch(topic, 'new'))!;
      expect(remaining.failed, [a.id]);
      expect((await writer.pendingLinkBatches(topic, unlink: true))['new'], {
        a.id: true,
      });
      expect(remaining.linked, [b.id]);
      expect(remaining.eligible, isEmpty);
      expect(writer.notesForTopic(topic).single.id, a.id);
      expect(writer.pendingOperationCount, pending + 1);
    },
  );

  test(
    'DN-108 reopened add eligibility uses only first failure evidence',
    () async {
      final dir = Directory.systemTemp.createTempSync('dn-link-');
      final file = File('${dir.path}/links.sqlite');
      var disk = MoodiaryDatabase.forTesting(NativeDatabase(file));
      var writer = DailyNotesStore(disk);
      addTearDown(() async {
        writer.dispose();
        await disk.close();
        await dir.delete(recursive: true);
      });
      Future<void> reopen() async {
        writer.dispose();
        await disk.close();
        disk = MoodiaryDatabase.forTesting(NativeDatabase(file));
        writer = DailyNotesStore(disk);
        await writer.open();
      }

      await writer.open();
      final topic = (await writer.createTopic('T')).id;
      final a = await writer.saveNote(title: 'same', body: 'a');
      final b = await writer.saveNote(title: 'same', body: 'b');
      final original = writer.linkCandidates(topic, [a, b]);
      final rejecting = DailyNotesStore(
        disk,
        beforeOutboxWrite: () async {
          throw StateError('reject');
        },
      );
      await rejecting.open();
      for (final id in [a.id, b.id]) {
        await expectLater(
          rejecting.linkNoteToTopics(id, [topic], expected: original[id]!),
          throwsStateError,
        );
        await rejecting.recordLinkFailure(
          topic,
          'first',
          id,
          conflict: false,
          original: original[id],
        );
      }
      rejecting.dispose();
      await writer.registerLinkBatch(topic, 'first', [
        a.id,
        b.id,
      ], initiallyLinked: []);
      await writer.recordLinkFailure(topic, 'legacy', b.id, conflict: false);
      await writer.recordLinkFailure(
        topic,
        'first',
        a.id,
        conflict: false,
        unlink: true,
      );
      await reopen();
      await writer.linkNoteToTopics(a.id, [topic]);
      expect(
        await writer.retryTopicUnlink(writer.topicUnlinkSnapshot(a.id, topic)!),
        isTrue,
      );
      final later = writer.linkCandidates(topic, [a, b]);
      expect(later[a.id]!.removedLink, isNotNull);
      for (final batch in ['first', 'other']) {
        await writer.recordLinkFailure(
          topic,
          batch,
          a.id,
          conflict: false,
          original: later[a.id],
        );
      }
      await writer.recordLinkFailure(
        topic,
        'legacy',
        b.id,
        conflict: false,
        original: later[b.id],
      );
      await writer.registerLinkBatch(topic, 'other', [
        a.id,
      ], initiallyLinked: []);
      await reopen();
      Future<int> changes() async =>
          (await disk.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      final before = await changes();
      expect(await writer.linkReviewIds(topic), {'first', 'other'});
      expect((await writer.reviewLinkBatch(topic, 'first'))!.eligible, {
        b.id: original[b.id],
      });
      expect((await writer.reviewLinkBatch(topic, 'other'))!.eligible, {
        a.id: later[a.id],
      });
      expect(await writer.reviewLinkBatch(topic, 'legacy'), isNull);
      await expectLater(
        writer.linkNoteToTopics(
          b.id,
          [topic],
          expected: original[b.id],
          retryBatchId: 'legacy',
          fromPending: true,
        ),
        throwsA(isA<NoteLinkConflict>()),
      );
      await expectLater(
        writer.linkNoteToTopics(
          a.id,
          [topic],
          expected: later[a.id],
          retryBatchId: 'first',
          fromPending: true,
        ),
        throwsA(isA<NoteLinkConflict>()),
      );
      expect(await writer.pendingLinkBatches(topic), {
        'first': {a.id: false, b.id: false},
        'other': {a.id: false},
        'legacy': {b.id: false},
      });
      expect(await writer.pendingLinkBatches(topic, unlink: true), {
        'first': {a.id: false},
      });
      expect(await changes(), before);
      // Removing the saved evidence while the confirmation is on screen
      // must also invalidate a formerly eligible item.
      await disk.customStatement('DELETE FROM dn_metadata WHERE key = ?', [
        'snapshot-v1:link-add:$topic:first:${b.id}',
      ]);
      await expectLater(
        writer.linkNoteToTopics(
          b.id,
          [topic],
          expected: original[b.id],
          retryBatchId: 'first',
          fromPending: true,
        ),
        throwsA(isA<NoteLinkConflict>()),
      );
      expect(writer.notesForTopic(topic), isEmpty);
      expect((await writer.reviewLinkBatch(topic, 'first'))!.eligible, isEmpty);
    },
  );
}
