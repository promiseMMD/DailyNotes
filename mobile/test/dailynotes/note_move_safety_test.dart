import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Widget _app(DailyNotesStore store, [DailyNote? note]) => TranslationProvider(
  child: MaterialApp(
    theme: buildMuiTheme(brightness: Brightness.light),
    localizationsDelegates: const [
      AppFlowyEditorLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
      GlobalMuiLocalizations.delegate,
    ],
    builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
    home: note == null
        ? DailyNotesNotesPage(store: store)
        : RichNoteEditorPage(store: store, note: note),
  ),
);

Future<void> _chooseFolder(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('note-document-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('note-document-folder')));
  await tester.pumpAndSettle();
}

class _FailingRefreshStore extends DailyNotesStore {
  _FailingRefreshStore(super.database);
  bool failRefresh = false;

  @override
  Future<void> refresh() => failRefresh
      ? Future<void>.error(StateError('read_failed'))
      : super.refresh();
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  testWidgets('DN-041 moving a plain note from its editor keeps it plain', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await store.open();
    final source = await store.createFolder('收件箱');
    final target = await store.createFolder('项目');
    final original = await store.saveNote(
      title: '会议记录',
      body: '第一行\n\n第三行',
      folderId: source.id,
      tags: ['工作'],
    );
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(_app(store));
    await tester.pumpAndSettle();
    await tester.tap(find.text(original.title).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    await _chooseFolder(tester);
    await tester.tap(find.byKey(ValueKey('note-folder-${target.id}')));
    await tester.pumpAndSettle();
    expect(store.pendingOperationCount, pending);
    await tester.tap(find.text(l10n.dailynotes.confirm).last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    await store.refresh();
    final moved = store.notes.single;
    expect(moved.folderId, target.id);
    expect(moved.storageRevision, original.storageRevision! + 1);
    expect(store.pendingOperationCount, pending + 1);
    expect(moved.toJson(), {
      ...original.toJson(),
      'folderId': target.id,
      'updatedAt': moved.updatedAt.toIso8601String(),
    });

    // Editing before the next move flushes must still save both changes.
    await _chooseFolder(tester);
    await tester.tap(find.byKey(ValueKey('note-folder-${source.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.dailynotes.confirm).last);
    await tester.pumpAndSettle();
    expect(store.notes.single.folderId, target.id);
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    await editor.editorState.insertText(3, '补充', path: [2]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    await store.refresh();
    final edited = store.notes.single;
    expect(edited.id, original.id);
    expect(edited.folderId, source.id);
    expect(edited.body, '${original.body}补充');
    expect(edited.documentJson, contains('补充'));
    expect(edited.storageRevision, moved.storageRevision! + 1);
    expect(store.pendingOperationCount, pending + 2);
  });

  testWidgets(
    'folder selection shows full paths and moves only after confirmation',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final alpha = await store.createFolder('Alpha');
      final beta = await store.createFolder('Beta');
      final first = await store.createFolder('Shared', parentId: alpha.id);
      final second = await store.createFolder('Shared', parentId: beta.id);
      final topic = await store.createTopic('Knowledge');
      final secondTopic = await store.createTopic('Related');
      final editor = EditorState(
        document: Document(
          root: pageNode(children: [paragraphNode(text: '保留正文')]),
        ),
      );
      final document = jsonEncode(editor.document.toJson());
      editor.dispose();
      final note = await store.saveRichNote(
        title: 'Original',
        plainText: '保留正文',
        documentJson: document,
        documentVersion: 1,
        tags: ['tag', 'second'],
      );
      await store.linkNote(note.id, topic.id);
      await store.linkNote(note.id, secondTopic.id);
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(_app(store, note));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await _chooseFolder(tester);
      expect(find.text('Alpha / Shared'), findsOneWidget);
      expect(find.text('Beta / Shared'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('note-folder-${first.id}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Alpha / Shared'), findsOneWidget);
      expect(store.notes.single.folderId, isNull);
      await tester.tap(find.text(l10n.dailynotes.cancel).last);
      await tester.pumpAndSettle();
      expect(store.notes.single.folderId, isNull);
      await _chooseFolder(tester);
      await tester.tap(find.byKey(ValueKey('note-folder-${second.id}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Beta / Shared'), findsOneWidget);
      await tester.tap(find.text(l10n.dailynotes.confirm).last);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(store.notes.single.folderId, second.id);
      expect(store.notes.single.documentJson, document);
      expect(store.notes.single.tags, ['tag', 'second']);
      expect(store.topicsForNote(note.id).map((topic) => topic.id).toSet(), {
        topic.id,
        secondTopic.id,
      });
    },
  );

  for (final batch in [false, true]) {
    testWidgets(
      'DN-078/083 distinguish literal slashes on move and reopen (batch=$batch)',
      (tester) async {
        final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
        final store = DailyNotesStore(db);
        final reopened = DailyNotesStore(db);
        await tester.binding.setSurfaceSize(const Size(360, 900));
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          reopened.dispose();
          store.dispose();
          await db.close();
          await tester.binding.setSurfaceSize(null);
        });
        await store.open();
        final source = await store.createFolder('收件箱');
        final root = await store.createFolder('华南');
        final city = await store.createFolder('广州', parentId: root.id);
        final nested = await store.createFolder('工程', parentId: city.id);
        final first = await store.createFolder('档案', parentId: nested.id);
        final literal = await store.createFolder('广州 / 工程', parentId: root.id);
        final second = await store.createFolder('档案', parentId: literal.id);
        const nestedPath = '华南 / 广州 / 工程 / 档案';
        const literalPath = '华南 / 「广州 / 工程」 / 档案';
        final target = batch ? first : second;
        final label = batch ? nestedPath : literalPath;
        final notes = [
          for (final title in ['勘察笔记', '施工记录'])
            await store.saveNote(
              title: title,
              body: '$title 原文',
              folderId: source.id,
            ),
        ];
        final pending = store.pendingOperationCount;
        final t = l10n.dailynotes;
        await tester.pumpWidget(_app(store));
        await tester.pumpAndSettle();
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder.hitTestable());
          await tester.pumpAndSettle();
        }

        if (batch) {
          await tap(find.widgetWithText(ActionChip, source.name));
          await tap(find.widgetWithText(TextButton, t.manage));
          for (final note in notes) {
            await tap(find.widgetWithText(CheckboxListTile, note.title));
          }
          await tap(find.widgetWithText(TextButton, t.moveNote));
        } else {
          await tap(find.widgetWithText(DailyNoteCard, notes.first.title));
          await tester.tap(find.byTooltip(t.unlockEditing));
          await tester.pumpAndSettle();
          await _chooseFolder(tester);
        }
        expect(find.text(nestedPath), findsOneWidget);
        expect(find.text(literalPath), findsOneWidget);
        await tap(find.text(label));
        expect(find.text(t.moveConfirmTarget(target: label)), findsOneWidget);
        expect(store.pendingOperationCount, pending);
        expect(store.notes.every((note) => note.folderId == source.id), isTrue);
        await tap(find.widgetWithText(TextButton, t.confirm));
        if (batch) {
          expect(
            find.text(t.batchMoveResult(moved: 2, failed: 0)),
            findsOneWidget,
          );
          await tap(find.widgetWithText(TextButton, t.confirm));
        } else {
          await tester.pump(const Duration(milliseconds: 700));
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(const SizedBox());
        await reopened.open();
        expect(reopened.notes, hasLength(notes.length));
        for (final original in notes) {
          final saved = reopened.notes.singleWhere((n) => n.id == original.id);
          final moved = batch || original == notes.first;
          expect(saved.folderId, moved ? target.id : source.id);
          expect(saved.body, original.body);
          expect(saved.documentJson, original.documentJson);
        }
        await tester.pumpWidget(_app(reopened));
        await tester.pumpAndSettle();
        await tap(find.widgetWithText(DailyNoteCard, notes.first.title));
        final editor = tester.widget<RichNoteEditorPage>(
          find.byType(RichNoteEditorPage),
        );
        expect(editor.note!.id, notes.first.id);
        expect(editor.note!.folderId, target.id);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('note-document-header')),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
        expect(reopened.pendingOperationCount, pending + (batch ? 2 : 1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final change in [
    'rename',
    'remove',
    'external_rename',
    'picker_rename',
  ]) {
    testWidgets('changed $change destination is rejected before moving', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final parent = await store.createFolder('Parent');
      final target = await store.createFolder('Target', parentId: parent.id);
      final original = await store.saveNote(title: 'Keep', body: 'Body');
      DailyNotesStore? other;
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        other?.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(_app(store, original));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await _chooseFolder(tester);
      if (change == 'picker_rename') {
        await store.renameFolder(parent.id, 'Renamed');
        final pending = store.pendingOperationCount;
        await tester.tap(find.text('Parent / Target'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.dailynotes.moveTargetChanged), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(store.notes.single.folderId, isNull);
        expect(store.pendingOperationCount, pending);
        return;
      }
      await tester.tap(find.byKey(ValueKey('note-folder-${target.id}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Parent / Target'), findsOneWidget);
      if (change == 'rename') {
        await store.renameFolder(parent.id, 'Renamed');
      } else if (change == 'external_rename') {
        other = DailyNotesStore(db);
        await other.open();
        await other.renameFolder(parent.id, 'Renamed elsewhere');
      } else {
        final plan = await store.planFolderRemoval(target.id);
        await store.removeFolder(plan);
      }
      final events = (other ?? store).pendingOperationCount;
      await tester.tap(find.text(l10n.dailynotes.confirm).last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.dailynotes.moveTargetChanged), findsOneWidget);
      expect(store.notes.single.id, original.id);
      expect(store.notes.single.folderId, isNull);
      expect(store.notes.single.body, 'Body');
      expect(store.pendingOperationCount, events);
    });
  }

  testWidgets(
    'failed destination refresh keeps the note in its original folder',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = _FailingRefreshStore(db);
      await store.open();
      final target = await store.createFolder('Target');
      final original = await store.saveNote(title: 'Keep', body: 'Body');
      final events = store.pendingOperationCount;
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(_app(store, original));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await _chooseFolder(tester);
      await tester.tap(find.byKey(ValueKey('note-folder-${target.id}')));
      await tester.pumpAndSettle();
      store.failRefresh = true;
      await tester.tap(find.text(l10n.dailynotes.confirm).last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.dailynotes.moveTargetCheckFailed), findsOneWidget);
      expect(store.notes.single.folderId, isNull);
      expect(store.notes.single.body, 'Body');
      expect(store.pendingOperationCount, events);
    },
  );
}
