import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_health_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recycle_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

class _RestoreLogStore extends DailyNotesStore {
  _RestoreLogStore(super.database, {super.beforeOutboxWrite});

  final attempts = <(String, int?)>[];

  @override
  Future<NoteRestoreNotice?> restoreNote(String id, {int? expectedRevision}) {
    attempts.add((id, expectedRevision));
    return super.restoreNote(id, expectedRevision: expectedRevision);
  }
}

void main() {
  setUpAll(() => LocaleSettings.setLocale(AppLocale.zh));

  Future<void> showPage(WidgetTester tester, Widget page) async {
    await tester.binding.setSurfaceSize(const Size(392, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: page,
        ),
      ),
    );
  }

  for (final stale in [false, true]) {
    testWidgets('DN-049 restored note opens current topic by link stale=$stale',
        (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(db.close);
      addTearDown(store.dispose);
      late KnowledgeTopic target, twin, paused;
      late DailyNote original;
      await tester.runAsync(() async {
        await store.open();
        final north = await store.createTopic('北线');
        final south = await store.createTopic('南线');
        target = await store.createTopic('车站', parentId: north.id);
        twin = await store.createTopic('车站', parentId: south.id);
        paused = await store.createTopic('旧站', parentId: north.id);
        final removed = await store.createTopic('已解除');
        original = await store.saveNote(title: '路线卡', body: '站内图');
        await store.linkNoteToTopics(original.id, [
          target.id, twin.id, paused.id, removed.id,
        ]);
        await store.unlinkNote(original.id, removed.id);
        await store.deleteTopic(paused.id);
        await store.deleteNote(original.id);
      });
      final pending = store.pendingOperationCount;
      await showPage(tester, DailyNotesRecyclePage(store: store));
      final nav = l10n.dailynotesNavigation;
      await tester.tap(find.widgetWithText(ChoiceChip, nav.archiveNotes));
      await tester.pumpAndSettle();
      Future<void> tapAndRead(Finder item) async {
        await tester.runAsync(() async {
          await tester.tap(item.hitTestable());
          await store.open();
        });
        await tester.pumpAndSettle();
      }

      await tapAndRead(find.text(nav.restore));
      await tapAndRead(find.byKey(const Key('restored-note-topics')));
      expect(find.text('已关联 (2)'), findsOneWidget);
      expect(find.text('北线 / 车站'), findsOneWidget);
      expect(find.text('南线 / 车站'), findsOneWidget);
      expect(find.textContaining('已解除'), findsNothing);
      expect(tester.widget<ListTile>(
        find.widgetWithText(ListTile, '北线 / 旧站'),
      ).onTap, isNull);
      expect(store.pendingOperationCount, pending + 1);

      if (stale) {
        await tester.runAsync(() async {
          final writer = DailyNotesStore(db);
          addTearDown(writer.dispose);
          await writer.open();
          await writer.unlinkNote(original.id, target.id);
        });
      }
      await tapAndRead(find.text('北线 / 车站'));
      if (stale) {
        expect(find.byType(DailyNotesNotesPage), findsNothing);
        expect(find.text(nav.recycleRevisionConflict), findsOneWidget);
        expect(find.text('北线 / 车站'), findsNothing);
        expect(find.text('南线 / 车站'), findsOneWidget);
      } else {
        expect(
          tester.state<DailyNotesNotesPageState>(find.byType(DailyNotesNotesPage)).currentTopicId,
          target.id,
        );
        expect(find.text(original.title), findsOneWidget);
        for (var i = 0; i < 3 && find.byType(DailyNotesNotesPage).evaluate().isNotEmpty; i++) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
        expect(find.text('北线 / 车站'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesRecyclePage), findsOneWidget);
      expect(store.pendingOperationCount, pending + (stale ? 2 : 1));
      expect(store.notesForTopic(twin.id).single.id, original.id);
      expect(store.deletedTopics.single.id, paused.id);
      expect(store.notes.single.body, original.body);
    });
  }

  testWidgets('recycle filters keep single note restore scoped to that note', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    await tester.runAsync(() async {
      await store.open();
      final note = await store.saveNote(
        title: 'Deleted note',
        body: 'Original',
      );
      final task = await store.saveTask(title: 'Deleted task');
      await store.deleteNote(note.id);
      await store.deleteTask(task.id);
    });
    await showPage(tester, DailyNotesRecyclePage(store: store));
    final text = l10n.dailynotesNavigation;
    expect(find.text(text.diaryRecycle), findsOneWidget);
    expect(find.text('Deleted note'), findsOneWidget);
    expect(find.text('Deleted task'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, text.archiveDiary));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryRecycle), findsOneWidget);
    expect(find.text('Deleted note'), findsNothing);
    expect(find.text('Deleted task'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, text.archiveNotes));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryRecycle), findsNothing);
    expect(find.text('Deleted task'), findsNothing);
    expect(find.text('Deleted note'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text(text.restore));
      await store.open();
    });
    await tester.pumpAndSettle();
    expect(find.text(text.recycleNotesEmpty), findsOneWidget);
    expect(find.text(text.longRecycleRestored), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, l10n.editor.toolbar.open),
      findsOneWidget,
    );
    expect(store.notes.single.body, 'Original');
    expect(store.deletedTasks.single.title, 'Deleted task');
  });

  testWidgets(
    'single recycle restore failure hides raw details and keeps the item',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var armed = false;
      var attempts = 0;
      const marker = 'synthetic restore diagnostic /test-only/private/path';
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (armed && ++attempts == 1) throw StateError(marker);
        },
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await tester.runAsync(() async {
        await store.open();
        final task = await store.saveTask(title: 'Still in recycle');
        await store.deleteTask(task.id);
      });
      final pending = store.pendingOperationCount;
      armed = true;
      await showPage(tester, DailyNotesRecyclePage(store: store));
      await tester.pumpAndSettle();
      final t = l10n.dailynotesNavigation;
      await tester.runAsync(() async {
        await tester.tap(find.text(t.restore));
        await store.refresh();
      });
      await tester.pumpAndSettle();
      expect(find.text(t.restoreFailed), findsOneWidget);
      expect(find.textContaining(marker), findsNothing);
      expect(store.deletedTasks.single.title, 'Still in recycle');
      expect(store.pendingOperationCount, pending);
      expect(attempts, 1);
      await tester.tap(find.widgetWithText(TextButton, l10n.common.cancel));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text(t.restore));
        await store.refresh();
      });
      await tester.pumpAndSettle();
      expect(store.deletedTasks, isEmpty);
      expect(store.tasks.single.title, 'Still in recycle');
      expect(store.pendingOperationCount, pending + 1);
      expect(attempts, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('rapid single restore taps do not retry a failed attempt', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final release = Completer<void>();
    var armed = false;
    var attempts = 0;
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (armed && ++attempts == 1) {
          await release.future;
          throw StateError('non-user-facing synthetic restore error');
        }
      },
    );
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      store.dispose();
      await db.close();
    });
    await store.open();
    final original = await store.saveNote(title: 'Only this note', body: 'Original body');
    await store.deleteNote(original.id);
    final pending = store.pendingOperationCount;
    armed = true;
    await showPage(tester, DailyNotesRecyclePage(store: store));
    await tester.pumpAndSettle();
    final text = l10n.dailynotesNavigation;
    final button = find.widgetWithText(TextButton, text.restore);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final disabledWhilePending = tester.widget<TextButton>(button).onPressed == null;
    if (!disabledWhilePending) await tester.tap(button);
    release.complete();
    await tester.pumpAndSettle();
    expect(attempts, 1, reason: 'A second tap cannot retry a failed restore automatically');
    expect(disabledWhilePending, isTrue);
    expect(find.text(text.restoreFailed), findsOneWidget);
    expect(find.textContaining('non-user-facing synthetic restore error'), findsNothing);
    expect(store.deletedNotes.single.id, original.id);
    expect(store.deletedNotes.single.body, original.body);
    expect(store.pendingOperationCount, pending);
    await tester.tap(find.widgetWithText(TextButton, l10n.common.cancel));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(store.deletedNotes, isEmpty);
    expect(store.notes.single.id, original.id);
    expect(store.notes.single.body, original.body);
    expect(store.pendingOperationCount, pending + 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'DN-022 single restore shows the actual fallback and rechecks before opening',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final writer = DailyNotesStore(db);
      addTearDown(db.close);
      addTearDown(store.dispose);
      addTearDown(writer.dispose);
      late DailyNote note, twin;
      await tester.runAsync(() async {
        await store.open();
        final folder = await store.createFolder('旧目录');
        note = await store.saveNote(
          title: '清单',
          body: '第一项\n第二项',
          folderId: folder.id,
        );
        twin = await store.saveNote(title: '清单', body: '另一条');
        final missing = await store.createTopic('缺失的主题');
        await store.linkNote(note.id, missing.id);
        await store.deleteNote(note.id);
        await store.deleteNote(twin.id);
        // Synthetic legacy snapshot with dangling folder and topic references.
        await db.customStatement(
          'DELETE FROM dn_records WHERE id IN (?, ?)',
          [folder.id, missing.id],
        );
        await store.refresh();
      });
      final pending = store.pendingOperationCount;
      final t = l10n.dailynotesNavigation;
      await showPage(tester, DailyNotesRecyclePage(store: store));
      await tester.tap(find.widgetWithText(ChoiceChip, t.archiveNotes));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.recycleManage));
      await tester.pumpAndSettle();
      const summary = '第一项 第二项';
      final choice = find.widgetWithText(CheckboxListTile, summary);
      expect(
        find.descendant(
          of: choice,
          matching: find.textContaining(t.recycleFolderConflict),
        ),
        findsOneWidget,
      );
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(choice).value, isTrue);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, '另一条'),
            )
            .value,
        isFalse,
      );
      await tester.tap(find.text(t.recycleDone));
      await tester.pumpAndSettle();
      final row = find.widgetWithText(ListTile, summary);
      await tester.runAsync(() async {
        await tester.tap(
          find.descendant(of: row, matching: find.text(t.restore)),
        );
        await store.open();
      });
      await tester.pumpAndSettle();
      expect(find.text(t.longRecycleRestored), findsOneWidget);
      expect(find.text(t.recycleRestoreResult), findsNothing);
      expect(
        find.textContaining(t.recycleRestoreMissingTopicLinks(count: 1)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining(l10n.dailynotes.uncategorized),
        ),
        findsOneWidget,
      );
      expect(store.notes.single.id, note.id);
      expect(store.notes.single.folderId, isNull);
      expect(store.notes.single.body, note.body);
      expect(store.deletedNotes.single.id, twin.id);
      expect(store.pendingOperationCount, pending + 1);

      // The result dialog is still visible when another view deletes the original.
      await tester.runAsync(() async {
        await writer.open();
        await writer.deleteNote(note.id);
        await writer.restoreNote(twin.id);
        await tester.tap(
          find.widgetWithText(TextButton, l10n.editor.toolbar.open),
        );
        await store.open();
      });
      await tester.pumpAndSettle();
      expect(find.text(t.recycleRevisionConflict), findsOneWidget);
      expect(find.text(t.restoreFailed), findsNothing);
      expect(find.widgetWithText(ListTile, summary), findsOneWidget);
      expect(store.notes.single.id, twin.id);
      expect(store.deletedNotes.single.id, note.id);
      expect(store.pendingOperationCount, pending + 3);
    },
  );

  testWidgets(
    'DN-052 keep reorganized children and warn on missing references',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final other = DailyNotesStore(db);
      addTearDown(db.close);
      addTearDown(store.dispose);
      addTearDown(other.dispose);
      late KnowledgeTopic root, child, destination, twin;
      await tester.runAsync(() async {
        await store.open();
        root = await store.createTopic('行程');
        child = await store.createTopic('换乘', parentId: root.id);
        destination = await store.createTopic('新安排');
        twin = await store.createTopic(root.title, parentId: destination.id);
        final lost = await store.saveNote(title: '旧笔记', body: '模拟历史快照');
        await store.linkNote(lost.id, root.id);
        await store.deleteTopic(root.id, includeChildren: false);
        // Synthetic persisted snapshot: the promoted child was subsequently
        // moved, and an old link outlived the original note.
        final promoted = store.topics.singleWhere((t) => t.id == child.id);
        await db.customStatement(
          'UPDATE dn_records SET payload = ?, revision = revision + 1 WHERE id = ?',
          [
            jsonEncode({
              ...promoted.toJson(),
              'parentId': destination.id,
              'updatedAt': promoted.updatedAt
                  .add(const Duration(days: 1))
                  .toIso8601String(),
            }),
            child.id,
          ],
        );
        await db.customStatement('DELETE FROM dn_records WHERE id = ?', [
          lost.id,
        ]);
        await store.refresh();
      });
      final pending = store.pendingOperationCount;
      await showPage(tester, DailyNotesRecyclePage(store: store));
      final text = l10n.dailynotesNavigation;
      await tester.tap(find.widgetWithText(ChoiceChip, text.topics));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, root.title));
      await tester.pumpAndSettle();
      expect(find.text('新安排 / 换乘'), findsOneWidget);
      await tester.tap(find.text(l10n.common.cancel));
      await tester.pumpAndSettle();
      expect(store.pendingOperationCount, pending);
      await tester.runAsync(() async {
        await tester.tap(find.text(text.restore));
        await store.refresh();
      });
      await tester.pumpAndSettle();
      expect(find.text(text.recycleTopicSkipped(count: 1)), findsOneWidget);
      expect(
        find.text(text.recycleTopicMissingNotes(count: 1)),
        findsOneWidget,
      );
      expect(store.pendingOperationCount, pending + 1);
      expect(
        store.topics.singleWhere((t) => t.id == child.id).parentId,
        destination.id,
      );
      expect(store.notes, isEmpty);
      expect(store.deletedNotes, isEmpty);

      // A second reader deletes the restored topic before the user opens it.
      await tester.runAsync(() async {
        await other.open();
        await other.deleteTopic(root.id);
        await tester.tap(find.text(l10n.editor.toolbar.open));
        await store.refresh();
      });
      await tester.pumpAndSettle();
      expect(find.text(text.recycleRevisionConflict), findsOneWidget);
      expect(find.byKey(const Key('topic-restore-result')), findsNothing);
      expect(find.byType(DailyNotesRecyclePage), findsOneWidget);
      expect(store.deletedTopics.single.id, root.id);
      expect(
        store.topics.singleWhere((t) => t.title == root.title).id,
        twin.id,
      );
      expect(store.pendingOperationCount, pending + 2);
    },
  );

  testWidgets('long-record and topic recycle filters isolate visible rows', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final note = await store.saveNote(title: 'Deleted filter note', body: 'Original filter body');
    final todo = await store.saveTask(title: 'Deleted filter task');
    final topic = await store.createTopic('Deleted filter topic');
    await store.deleteNote(note.id);
    await store.deleteTask(todo.id);
    await store.deleteTopic(topic.id);
    final pending = store.pendingOperationCount;
    await showPage(tester, DailyNotesRecyclePage(store: store));
    await tester.binding.setSurfaceSize(const Size(320, 750));
    await tester.pumpAndSettle();
    final t = l10n.dailynotesNavigation;
    Future<void> tap(Finder item) async {
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    await tap(find.text(t.recycleManage));
    await tap(find.text(t.recycleSelectAll));
    expect(find.text(t.recycleRestoreSelected(count: 1)), findsOneWidget);
    final long = find.widgetWithText(ChoiceChip, t.archiveLongRecords);
    expect(long, findsOneWidget);
    await tap(long);
    expect(find.text(t.longRecycle), findsOneWidget);
    expect(find.text(t.diaryRecycle), findsNothing);
    expect(find.text(note.title), findsNothing);
    expect(find.text(todo.title), findsNothing);
    expect(find.text(topic.title), findsNothing);
    expect(find.text(t.recycleManage), findsNothing);

    final topics = find.widgetWithText(ChoiceChip, t.topics);
    await tap(topics);
    expect(find.text(topic.title), findsOneWidget);
    expect(find.text(t.longRecycle), findsNothing);
    expect(find.text(t.diaryRecycle), findsNothing);
    expect(find.text(note.title), findsNothing);
    expect(find.text(todo.title), findsNothing);
    expect(find.text(t.recycleManage), findsNothing);
    await tap(find.widgetWithText(ChoiceChip, t.archiveNotes));
    await tap(find.text(t.recycleManage));
    expect(find.text(t.recycleRestoreSelected(count: 0)), findsOneWidget);
    expect(store.pendingOperationCount, pending);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final batch in [false, true]) {
    testWidgets('restore reports only suspended topic links batch=$batch', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(db.close);
      addTearDown(store.dispose);
      late DailyNote note, sibling;
      late KnowledgeTopic active, paused;
      await tester.runAsync(() async {
        await store.open();
        active = await store.createTopic('Active');
        paused = await store.createTopic('Paused');
        note = await store.saveNote(title: 'Twin', body: 'A', tags: ['tag']);
        sibling = await store.saveNote(title: 'Twin', body: 'B');
        await store.linkNoteToTopics(note.id, [active.id, paused.id]);
        await store.linkNoteToTopics(sibling.id, [active.id]);
        await store.deleteNote(note.id);
        if (batch) {
          await store.deleteNote(sibling.id);
          final refused = await store.saveNote(title: 'Refused', body: 'C');
          await store.linkNoteToTopics(refused.id, [paused.id]);
          await store.deleteNote(refused.id);
          await db.customStatement(
            'CREATE TEMP TRIGGER reject_one BEFORE UPDATE ON dn_records '
            "WHEN OLD.payload LIKE '%Refused%' "
            "BEGIN SELECT RAISE(ABORT, 'test'); END",
          );
        }
        await store.deleteTopic(paused.id);
      });
      final pending = store.pendingOperationCount;
      final position =
          store.deletedNotes.indexWhere((n) => n.id == note.id) + 1;
      await showPage(tester, DailyNotesRecyclePage(store: store));
      final t = l10n.dailynotesNavigation;
      await tester.tap(find.widgetWithText(ChoiceChip, t.archiveNotes));
      await tester.pumpAndSettle();
      if (batch) {
        await tester.tap(find.text(t.recycleManage));
        await tester.pumpAndSettle();
        await tester.tap(find.text(t.recycleSelectAll));
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        await tester.tap(
          find.text(batch ? t.recycleRestoreSelected(count: 3) : t.restore),
        );
        for (var i = 0; i < (batch ? 3 : 1); i++) {
          await store.open();
        }
      });
      await tester.pumpAndSettle();
      final warning = find.textContaining('关联暂不显示');
      expect(warning, findsOneWidget);
      final message = tester.widget<Text>(warning).data!;
      expect(message, contains(batch ? '第 $position 篇：Twin' : 'Twin'));
      expect(message, contains('Paused'));
      expect(message, isNot(contains('Active')));
      if (batch) {
        expect(
          find.text(t.recycleRestoreCounts(restored: 2, failed: 1)),
          findsOneWidget,
        );
        expect(store.deletedNotes.single.title, 'Refused');
      }
      expect(store.pendingOperationCount, pending + (batch ? 2 : 1));
      await tester.runAsync(() async {
        final fresh = DailyNotesStore(db);
        addTearDown(fresh.dispose);
        await fresh.open();
        expect(fresh.topicsForNote(note.id).single.id, active.id);
        expect(fresh.notesForTopic(paused.id), isEmpty);
        await fresh.restoreTopic(paused.id);
        final reopened = DailyNotesStore(db);
        addTearDown(reopened.dispose);
        await reopened.open();
        expect(reopened.notes, hasLength(2));
        final original = reopened.notesForTopic(paused.id).single;
        expect(original.id, note.id);
        expect(original.body, note.body);
        expect(original.tags, note.tags);
        expect(reopened.notes.singleWhere((n) => n.id == sibling.id).body, 'B');
        expect(reopened.topicsForNote(sibling.id).single.id, active.id);
      });
    });
  }

  for (final scenario in [
    'selected only',
    'changed revision',
    'restored elsewhere',
    'second failure',
  ]) {
    testWidgets(
      'DN-029 retry same-title notes from the restore result: $scenario',
      (tester) async {
        final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
        var reject = 0;
        final store = _RestoreLogStore(
          db,
          beforeOutboxWrite: () async {
            if (reject > 0) {
              reject--;
              throw StateError('synthetic transaction detail');
            }
          },
        );
        final other = DailyNotesStore(db);
        addTearDown(db.close);
        addTearDown(store.dispose);
        addTearDown(other.dispose);
        await store.open();
        for (final name in ['春', '夏', '秋']) {
          final folder = await store.createFolder(name);
          final note = await store.saveNote(
            title: '手记',
            body: '$name 季原文',
            folderId: folder.id,
          );
          await store.deleteNote(note.id);
        }
        final task = await store.saveTask(title: '手记');
        await store.deleteTask(task.id);
        final original = store.deletedNotes;
        final [first, second, success] = original;
        final pending = store.pendingOperationCount;
        final text = l10n.dailynotesNavigation;
        final dialog = find.byType(AlertDialog);
        Finder inside(Finder target) =>
            find.descendant(of: dialog, matching: target);
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        await showPage(tester, DailyNotesRecyclePage(store: store));
        await tap(find.widgetWithText(ChoiceChip, text.archiveNotes));
        await tap(find.text(text.recycleManage));
        await tap(find.text(text.recycleSelectAll));
        reject = 2;
        await tap(find.text(text.recycleRestoreSelected(count: 3)));
        expect(
          inside(find.text(text.recycleRestoreCounts(restored: 1, failed: 2))),
          findsOneWidget,
        );
        expect(inside(find.text(success.body)), findsNothing);
        final retry = inside(
          find.widgetWithText(
            TextButton,
            l10n.dailynotes.batchMoveRetrySelected,
          ),
        );
        for (final failed in [first, second]) {
          final row = inside(
            find.widgetWithText(CheckboxListTile, failed.body),
          );
          expect(row, findsOneWidget);
          final path = store.folderPathSnapshot(failed.folderId)!.path;
          expect(
            find.descendant(of: row, matching: find.textContaining('· $path')),
            findsOneWidget,
          );
          expect(tester.widget<CheckboxListTile>(row).value, isFalse);
        }
        expect(tester.widget<TextButton>(retry).onPressed, isNull);
        expect(
          find.textContaining('synthetic transaction detail'),
          findsNothing,
        );
        await tap(inside(find.text(first.body)));
        final stale = scenario == 'changed revision';
        final elsewhere = scenario == 'restored elsewhere';
        if (stale || elsewhere) {
          await other.open();
          await other.restoreNote(first.id);
        }
        if (stale) {
          await tap(inside(find.text(second.body)));
          await other.deleteNote(first.id);
        }
        final repeat = scenario == 'second failure';
        if (repeat) reject = 1;
        expect(store.attempts, hasLength(3));
        expect(store.pendingOperationCount, pending + 1);
        await tap(retry);
        expect(store.attempts, [
          for (final note in original) (note.id, note.storageRevision),
          (first.id, first.storageRevision),
          if (stale) (second.id, second.storageRevision),
        ]);
        final unfinished = repeat || elsewhere;
        expect(
          inside(
            find.text(
              text.recycleRestoreCounts(
                restored: unfinished ? 1 : 2,
                failed: unfinished ? 2 : 1,
              ),
            ),
          ),
          findsOneWidget,
        );
        expect(retry, findsNothing);
        if (stale || elsewhere) {
          expect(
            inside(find.textContaining(text.recycleRevisionConflict)),
            findsOneWidget,
          );
        }
        expect(
          inside(find.text((stale ? first : second).body)),
          findsOneWidget,
        );
        await tap(inside(find.text(text.recycleDone)));
        if (elsewhere) {
          expect(find.text(first.body), findsNothing);
          expect(find.text(second.body), findsOneWidget);
        }
        if (stale || elsewhere) {
          await other.refresh();
        } else {
          await other.open();
        }
        expect(other.notes.map((n) => n.id).toSet(), {
          success.id,
          if (!repeat) stale ? second.id : first.id,
        });
        expect(other.deletedNotes.map((n) => n.id).toSet(), {
          if (stale || repeat) first.id,
          if (!stale) second.id,
        });
        expect(other.deletedTasks.single.id, task.id);
        expect(
          other.pendingOperationCount,
          pending +
              (stale
                  ? 4
                  : repeat
                  ? 1
                  : 2),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('batch restore is scoped and keeps individual failed notes', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var failNextWrite = false;
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (!failNextWrite) return;
        failNextWrite = false;
        throw StateError('injected write failure');
      },
    );
    addTearDown(store.dispose);
    addTearDown(db.close);
    await tester.runAsync(() async {
      await store.open();
      for (final title in ['Note one', 'Note two']) {
        final note = await store.saveNote(title: title, body: 'Saved content');
        await store.deleteNote(note.id);
      }
      final task = await store.saveTask(title: 'Keep in recycle bin');
      await store.deleteTask(task.id);
    });
    final outboxBefore = store.pendingOperationCount;
    final failedTitle = store.deletedNotes.first.title;
    final restoredTitle = store.deletedNotes.last.title;
    await showPage(tester, DailyNotesRecyclePage(store: store));
    final text = l10n.dailynotesNavigation;

    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(find.text(text.recycleManage));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(find.text('Keep in recycle bin'), findsNothing);

    await tester.tap(find.text(text.recycleSelectAll));
    await tester.pumpAndSettle();
    expect(find.text(text.recycleRestoreSelected(count: 2)), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, text.archiveNotes));
    await tester.pumpAndSettle();
    expect(find.text(text.recycleRestoreSelected(count: 0)), findsOneWidget);
    await tester.tap(find.text(text.recycleSelectAll));
    await tester.pumpAndSettle();

    failNextWrite = true;
    await tester.runAsync(() async {
      await tester.tap(find.text(text.recycleRestoreSelected(count: 2)));
      await store.open();
      await store.open();
      await tester.pumpAndSettle();
    });
    await tester.pumpAndSettle();

    expect(find.text(text.recycleRestoreResult), findsOneWidget);
    expect(
      find.text(text.recycleRestoreCounts(restored: 1, failed: 1)),
      findsOneWidget,
    );
    expect(find.textContaining('$failedTitle\n'), findsOneWidget);
    expect(store.notes.single.title, restoredTitle);
    expect(store.deletedNotes.single.title, failedTitle);
    expect(store.deletedTasks.single.title, 'Keep in recycle bin');
    expect(store.pendingOperationCount, outboxBefore + 1);
  });

  testWidgets('database check updates only its own verification status', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    await tester.runAsync(store.open);
    await showPage(tester, DailyNotesHealthPage(store: store));
    final text = l10n.dailynotesNavigation;
    expect(find.text(text.healthPending(count: 4)), findsOneWidget);
    expect(
      find.text(text.healthLastCheck(time: text.notChecked)),
      findsOneWidget,
    );
    expect(find.text(text.healthIssues(count: 0)), findsNothing);

    await tester.tap(find.text(text.localDatabase));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(text.runLocalCheck));
      await tester.pump();
      final rows = await db.customSelect('PRAGMA quick_check').get();
      expect(rows.map((row) => row.data.values.single), ['ok']);
      await tester.pumpAndSettle();
    });
    await tester.pumpAndSettle();

    final displayed = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data);
    expect(
      find.text(text.quickCheckPassed),
      findsOneWidget,
      reason: displayed.join(' | '),
    );
    expect(find.text(text.healthPending(count: 3)), findsOneWidget);
    expect(find.text(text.deepCheckPending), findsOneWidget);
    expect(find.text(text.unverified), findsNWidgets(3));
    expect(
      find.text(text.healthLastCheck(time: text.notChecked)),
      findsNothing,
    );
    await tester.tap(find.text(text.localDatabase));
    await tester.pumpAndSettle();
    final details = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(details.data, contains(text.databaseScope));
    expect(store.pendingOperationCount, 0);
  });

  testWidgets(
    'DN-220 incomplete database checks stay unknown until a manual retry',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(store.dispose);
      addTearDown(db.close);
      await tester.runAsync(store.open);
      await showPage(tester, DailyNotesHealthPage(store: store));
      final text = l10n.dailynotesNavigation;

      Future<void> check() async {
        await tester.tap(find.text(text.localDatabase));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.text(text.runDeepCheck));
          await tester.pump();
          await db.customSelect('SELECT 1').get();
          await tester.pumpAndSettle();
        });
        await tester.pumpAndSettle();
      }

      expect(find.text(text.notChecked), findsOneWidget);
      await check();
      expect(find.text(text.deepCheckPassed), findsOneWidget);

      // A missing unique key makes SQLite unable to evaluate the constraint.
      // This is an incomplete inspection, not a zero count or a verdict.
      await tester.runAsync(() async {
        await db.customStatement('CREATE TABLE test_parent (key TEXT)');
        await db.customStatement(
          'CREATE TABLE test_child (ref TEXT REFERENCES test_parent(key))',
        );
      });
      await check();
      expect(find.text(text.deepCheckFailed), findsOneWidget);
      expect(find.text(text.deepCheckPassed), findsNothing);
      expect(find.text(text.healthIssues(count: 0)), findsNothing);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);

      // Restore the fixture externally. Merely opening details cannot rescan.
      await tester.runAsync(() async {
        await db.customStatement(
          'CREATE UNIQUE INDEX test_key ON test_parent(key)',
        );
        await db.customStatement('PRAGMA query_only = ON');
      });
      await tester.tap(find.text(text.localDatabase));
      await tester.pumpAndSettle();
      final details = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      expect(details.data, contains(text.deepCheckFailed));
      expect(details.data, contains(text.deepCheckPrevious));
      await tester.tap(find.text(l10n.common.close));
      await tester.pumpAndSettle();
      expect(find.text(text.deepCheckFailed), findsOneWidget);
      await check();
      expect(find.text(text.deepCheckFailed), findsNothing);
      expect(find.text(text.deepCheckPassed), findsOneWidget);
      expect(find.text(text.healthIssues(count: 0)), findsOneWidget);
      expect(find.text(text.healthPending(count: 3)), findsOneWidget);
      expect(find.text(text.unverified), findsNWidgets(3));
      expect(store.pendingOperationCount, 0);
    },
  );

  testWidgets(
    'attachment inspection reports missing originals without writes',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(store.dispose);
      addTearDown(db.close);
      final directory = Directory.systemTemp.createTempSync('diary-health-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final existing = File('${directory.path}/image/present.png')
        ..createSync(recursive: true)
        ..writeAsStringSync('original contents');
      Directory('${directory.path}/image/not-a-file.png').createSync();
      await tester.runAsync(() async {
        await store.open();
        await db.batch((batch) {
          batch.insertAll(db.diaries, [
            for (final (id, show) in [('visible', 1), ('trashed', 0)])
              DiariesCompanion.insert(
                id: id,
                title: '',
                content: '',
                contentText: '',
                time: 0,
                lastModified: 0,
                show: show,
                type: 'tiptap',
              ),
          ]);
          batch.insertAll(db.diaryMedia, [
            for (final (id, kind, seq, name) in [
              ('visible', 'image', 0, 'present.png'),
              ('visible', 'image', 1, 'missing.png'),
              ('visible', 'image', 2, 'not-a-file.png'),
              ('visible', 'image', 3, '../outside.png'),
              ('visible', 'video', 0, 'video-clip.mp4'),
              for (var i = 1; i <= 10; i++)
                ('visible', 'video', i, 'z-${i.toString().padLeft(2, '0')}.mp4'),
              ('visible', 'audio', 0, 'unreadable.mp3'),
              ('trashed', 'image', 0, 'present.png'),
            ])
              DiaryMediaCompanion.insert(
                diaryId: id,
                kind: kind,
                seq: seq,
                fileName: name,
              ),
          ]);
        });
      });

      final resolved = <String>[];
      await showPage(
        tester,
        DailyNotesHealthPage(
          store: store,
          attachmentPath: (kind, name) {
            resolved.add('$kind/$name');
            if (kind == 'audio') throw const FileSystemException('private error');
            return '${directory.path}/$kind/$name';
          },
        ),
      );
      final text = l10n.dailynotesNavigation;
      final counts = text.attachmentFileCounts(
        present: 1,
        missing: 12,
        unverified: 3,
      );
      final run = find.text(text.runAttachmentFileCheck);
      await tester.tap(find.text(text.attachments));
      await tester.pumpAndSettle();
      expect(resolved, isEmpty);
      await tester.runAsync(() async {
        await tester.tap(run);
        for (var i = 0; i < 100; i++) {
          await tester.pump();
          if (find.textContaining(counts).evaluate().isNotEmpty) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();

      expect(find.textContaining(counts), findsOneWidget);
      expect(
        find.textContaining(text.attachmentIntegrityPending),
        findsOneWidget,
      );
      expect(find.text(text.healthIssues(count: 1)), findsOneWidget);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);
      expect(find.text(text.notChecked), findsOneWidget);
      expect(
        resolved,
        unorderedEquals([
          'image/missing.png',
          'image/not-a-file.png',
          'image/present.png',
          'video/video-clip.mp4',
          'audio/unreadable.mp3',
          for (var i = 1; i <= 10; i++)
            'video/z-${i.toString().padLeft(2, '0')}.mp4',
        ]),
      );
      await tester.tap(find.text(text.attachments));
      await tester.pumpAndSettle();
      final details = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      expect(details.data, contains(text.attachmentFileScope));
      expect(details.data, contains('missing.png\nvideo-clip.mp4'));
      expect(details.data, isNot(contains('z-10.mp4')));
      final calls = resolved.length;
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(text.attachmentIssues);
      expect(find.text(text.attachmentAllIssues(count: 15)), findsOneWidget);
      expect(find.text(counts), findsOneWidget);
      await tap(text.attachmentUnverified(count: 3));
      expect(find.text('missing.png'), findsNothing);
      expect(find.text('unreadable.mp3'), findsOneWidget);
      expect(find.text('not-a-file.png'), findsOneWidget);
      expect(find.textContaining(text.attachmentAccessFailed), findsOneWidget);
      expect(find.textContaining(text.attachmentNotFile), findsOneWidget);
      expect(find.textContaining(text.attachmentInvalidName), findsOneWidget);
      expect(find.textContaining('private error'), findsNothing);
      expect(find.textContaining('outside.png'), findsNothing);
      expect(find.textContaining(directory.path), findsNothing);

      await tap(text.attachmentMissing(count: 12));
      expect(find.text('unreadable.mp3'), findsNothing);
      expect(find.text('missing.png'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('z-10.mp4'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('z-10.mp4').hitTestable(), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tap(l10n.common.close);
      expect(find.textContaining(counts), findsOneWidget);
      expect(resolved, hasLength(calls));
      expect(existing.readAsStringSync(), 'original contents');
      expect(store.pendingOperationCount, 0);
      await tester.runAsync(() async {
        expect(await db.select(db.diaryMedia).get(), hasLength(17));
      });
    },
  );

  testWidgets('DN-175 backup details show only verified routing markers',
      (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    final dir = Directory.systemTemp.createTempSync('dn-structure-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final picker = _BackupPicker([]);
    getIt.registerSingleton<IFilePicker>(picker);
    getIt.registerSingleton<IBackupArchive>(const SyncBackupArchive());
    addTearDown(getIt.reset);
    await showPage(tester, DailyNotesHealthPage(store: store));
    final text = l10n.dailynotesNavigation;
    const base = 'manifest.json';
    const history = 'verified-day-bundle-v2.json';
    const graph = 'structured/month-day-graph-v2.json';
    for (final (entries, scope, found, missing, unknown) in [
      ([base], text.backupOrdinaryScope, 1, 0, 0),
      ([base, history], text.backupHistoryScope, 2, 1, 0),
      ([graph], text.backupHistoryScope, 1, 2, 0),
      ([base, history, graph], text.backupHistoryScope, 3, 0, 0),
      (['structured/month-graph.json'], text.backupUnknownScope, 0, 0, 3),
    ]) {
      final file = File('${dir.path}/sample.zip');
      final created = Process.runSync('python3', [
        '-c',
        r"""
import sys,zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    for name in sys.argv[2:]:
        z.writestr(name, 'not a real manifest')
""",
        file.path,
        'diary/private-name.json',
        ...entries,
      ]);
      expect(created.exitCode, 0);
      picker.files.add(XFile(file.path));
      await tester.tap(find.text(text.backups));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text(text.chooseBackupZip));
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
          if (find.textContaining(text.checking).evaluate().isEmpty) break;
        }
      });
      await tester.pumpAndSettle();
      file.deleteSync();
      await tester.tap(find.text(text.backups));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text.backupDetails));
      await tester.pumpAndSettle();
      expect(find.text(scope), findsOneWidget, reason: entries.join(', '));
      if (scope != text.backupOrdinaryScope) {
        expect(find.text(graph), findsOneWidget);
      }
      expect(find.text(text.backupMarkerFound), findsNWidgets(found));
      expect(find.text(text.backupMarkerMissing), findsNWidgets(missing));
      expect(find.text(text.backupMarkerUnknown), findsNWidgets(unknown));
      expect(find.textContaining('private-name'), findsNothing);
      expect(find.textContaining('not a real manifest'), findsNothing);
      expect(find.text(text.backupRestorePending), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(l10n.common.close));
      await tester.pumpAndSettle();
    }
    expect(store.pendingOperationCount, 0);
  });

  testWidgets(
    'backup card inspects a selected ZIP without treating it as restorable',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(store.dispose);
      addTearDown(db.close);
      final picker = _BackupPicker([
        XFile('/files/backup.zip'),
        XFile('/files/incomplete.zip'),
        null,
      ]);
      final archive = _BackupInspector();
      getIt.registerSingleton<IFilePicker>(picker);
      getIt.registerSingleton<IBackupArchive>(archive);
      addTearDown(getIt.reset);

      await showPage(tester, DailyNotesHealthPage(store: store));
      final text = l10n.dailynotesNavigation;
      expect(archive.inspected, isEmpty);

      Future<void> showBackupDetails() async {
        await tester.tap(find.text(text.backups));
        await tester.pumpAndSettle();
      }

      Future<void> chooseBackup() async {
        await showBackupDetails();
        await tester.tap(find.text(text.chooseBackupZip));
        await tester.pumpAndSettle();
      }

      await chooseBackup();
      expect(find.textContaining(text.backupDirectoryChecked), findsOneWidget);
      expect(find.textContaining(text.backupRestorePending), findsOneWidget);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);
      expect(archive.inspected, ['/files/backup.zip']);

      await showBackupDetails();
      final detail = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(detail.data, contains(text.backupCheckedFile(name: 'backup.zip')));
      expect(detail.data, contains(text.backupStructureScope));
      expect(detail.data, contains(text.backupZipEntryCount(count: 4)));
      await tester.tap(find.text(l10n.common.close));
      await tester.pumpAndSettle();

      await chooseBackup();
      expect(find.textContaining(text.backupEntriesMissing), findsOneWidget);
      expect(find.text(text.healthIssues(count: 1)), findsOneWidget);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);
      await chooseBackup();
      expect(find.textContaining(text.backupEntriesMissing), findsOneWidget);
      expect(picker.extensions, ['zip']);
      expect(archive.inspected, ['/files/backup.zip', '/files/incomplete.zip']);
      expect(store.pendingOperationCount, 0);
    },
  );

  testWidgets(
    'backup inspection showing unverified leaves saved diary unchanged and never imports',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(store.dispose);
      addTearDown(db.close);
      await tester.runAsync(() async {
        await store.open();
        await db
            .into(db.diaries)
            .insert(
              DiariesCompanion.insert(
                id: 'diary-1',
                title: 'Existing diary',
                content: 'Saved diary body',
                contentText: 'Saved diary body',
                time: 0,
                lastModified: 0,
                show: 1,
                type: 'tiptap',
              ),
            );
      });
      final pendingBefore = store.pendingOperationCount;
      final picker = _BackupPicker([XFile('/files/unverified.zip')]);
      final archive = _BackupInspector();
      getIt.registerSingleton<IFilePicker>(picker);
      getIt.registerSingleton<IBackupArchive>(archive);
      addTearDown(getIt.reset);

      await showPage(tester, DailyNotesHealthPage(store: store));
      final text = l10n.dailynotesNavigation;
      await tester.tap(find.text(text.backups));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text.chooseBackupZip));
      await tester.pumpAndSettle();

      expect(
        find.textContaining(text.backupStructureUnverified),
        findsOneWidget,
      );
      expect(archive.inspected, ['/files/unverified.zip']);
      expect(archive.unexpectedCalls, isEmpty);
      expect(store.pendingOperationCount, pendingBefore);
      await tester.runAsync(() async {
        final diaries = await db.select(db.diaries).get();
        expect(diaries, hasLength(1));
        expect(diaries.single.id, 'diary-1');
        expect(diaries.single.content, 'Saved diary body');
        expect(diaries.single.contentText, 'Saved diary body');
      });
    },
  );

  testWidgets('sync health separates metadata checks from sync history', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    final probe = _ManifestProbe([
      () async => true,
      () async => false,
      () async => throw const SyncException('401', kind: .auth),
    ]);
    getIt.registerSingleton<SyncRunner>(probe);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    addTearDown(getIt.reset);
    final lastSuccess = DateTime(2025, 1, 1).millisecondsSinceEpoch;
    MoodiaryKVs.lastSyncTime.set(lastSuccess);

    await showPage(tester, DailyNotesHealthPage(store: store));
    final text = l10n.dailynotesNavigation;
    expect(probe.calls, 0);
    Future<void> showSyncDetails() async {
      await tester.tap(find.text(text.syncConsistency));
      await tester.pumpAndSettle();
    }

    await showSyncDetails();
    final details = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(details.data, contains(text.syncManifestScope));
    expect(
      details.data,
      contains(l10n.sync.overviewDeviceLastSuccess(time: '')),
    );
    expect(probe.calls, 0);
    await tester.tap(find.text(l10n.common.close));
    await tester.pumpAndSettle();

    for (final status in [
      text.syncManifestMetadataReceived,
      text.syncManifestMetadataUnknown,
      text.syncManifestAuthFailed,
    ]) {
      await showSyncDetails();
      await tester.tap(find.text(text.runSyncManifestCheck));
      await tester.pumpAndSettle();
      expect(find.textContaining(status), findsOneWidget);
      expect(find.textContaining(text.syncConsistencyPending), findsOneWidget);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);
    }
    expect(probe.calls, 3);
    expect(
      find.text(text.healthLastCheck(time: text.notChecked)),
      findsNothing,
    );
    expect(MoodiaryKVs.lastSyncTime.get(), lastSuccess);
    expect(store.pendingOperationCount, 0);
  });
}

class _BackupPicker implements IFilePicker {
  _BackupPicker(this.files);

  final List<XFile?> files;
  List<String>? extensions;

  @override
  Future<XFile?> pickFile({List<String>? allowedExtensions}) async {
    extensions = allowedExtensions;
    return files.removeAt(0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BackupInspector implements IBackupArchive {
  final inspected = <String>[];
  final unexpectedCalls = <Symbol>[];

  @override
  Future<BackupStructureInspection> inspectStructure(String zipPath) async {
    inspected.add(zipPath);
    if (zipPath.endsWith('/unverified.zip')) {
      return (status: BackupStructureStatus.unverified, markers: null, entryCount: null);
    }
    return zipPath.endsWith('/incomplete.zip')
        ? (status: BackupStructureStatus.requiredEntriesMissing, markers: null, entryCount: 2)
        : (status: BackupStructureStatus.directoryChecked, markers: null, entryCount: 4);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

class _ManifestProbe implements SyncRunner {
  _ManifestProbe(this.responses);

  final List<Future<bool> Function()> responses;
  int calls = 0;

  @override
  Future<bool> inspectWebDavManifest() => responses[calls++]();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
