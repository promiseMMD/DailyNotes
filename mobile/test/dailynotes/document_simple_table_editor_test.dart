import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/data/note_local_versions.dart';
import 'package:moodiary_mobile/app/dailynotes/data/rich_document_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_recovery_view.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table_preview_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_visible_text.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/appflowy_preview_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  Widget app(Widget home) => TranslationProvider(
    child: MaterialApp(
      theme: buildMuiTheme(brightness: Brightness.light),
      localizationsDelegates: const [
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      // ignore: deprecated_member_use
      builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
      home: home,
    ),
  );

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
  }

  Future<void> openInsert(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -650));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'DN-259 expand a saved note grid, undo and edit again after locking',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var store = DailyNotesStore(db);
      await store.open();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
      });
      final grid = createDocumentSimpleTable();
      final originalCell = grid.children.last.children.last;
      originalCell.children.single.updateAttributes({
        af.blockComponentDelta:
            (af.Delta()..insert(
                  '原价🍎',
                  attributes: {af.AppFlowyRichTextKeys.bold: true},
                ))
                .toJson(),
      });
      final originalJson = originalCell.toJson();
      final doc = af.Document(
        root: af.pageNode(
          children: [
            af.paragraphNode(text: '采购单'),
            grid,
            af.paragraphNode(text: '备注'),
          ],
        ),
      );
      final original = await store.saveRichNote(
        title: '计划',
        plainText: '采购单\n\n\n\n原价🍎\n备注',
        documentJson: jsonEncode(doc.toJson()),
        documentVersion: 1,
      );
      doc.dispose();

      final rowButton = find.byKey(const ValueKey('note-table-row-actions'));
      final columnButton = find.byKey(
        const ValueKey('note-table-column-actions'),
      );
      af.EditorState editor() => tester
          .widget<DailyNotesDocumentCanvas>(
            find.byType(DailyNotesDocumentCanvas),
          )
          .editor;
      af.Node table() => editor().document.root.children[1];
      af.Node cell(int r, int c) => table().children[r].children[c];
      Future<void> tap(Finder target) async {
        expect(target, findsOneWidget);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> select(int r, int c) async {
        await tap(find.byKey(cell(r, c).key));
        expect(editor().selection!.start.path, [1, r, c, 0]);
      }

      Future<void> typeIn(int r, int c, String text) async {
        await select(r, c);
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: ' $text',
            selection: TextSelection.collapsed(offset: text.length + 1),
          ),
        );
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pumpAndSettle();
        expect(cell(r, c).children.single.delta!.toPlainText(), text);
      }

      Future<void> insert(Finder button, String where) async {
        await tap(button);
        for (final blocked in ['delete-table', 'copy-text', 'header']) {
          expect(
            find.byKey(ValueKey('simple-table-axis-$blocked')),
            findsNothing,
          );
        }
        await tap(find.byKey(ValueKey('simple-table-axis-$where')));
      }

      Future<void> reopen(int size) async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        store = DailyNotesStore(db);
        await store.open();
        final note = store.notes.single;
        expect(note.id, original.id);
        expect(note.documentVersion, 1);
        expect(note.body, startsWith('采购单\n'));
        expect(note.body, endsWith('\n备注'));
        await tester.pumpWidget(
          app(RichNoteEditorPage(store: store, note: note)),
        );
        await tester.pumpAndSettle();
        expect(editor().editable, isFalse);
        expect(inspectDocumentSimpleTable(table()), (
          rows: size,
          columns: size,
        ));
        expect(
          cell(size == 2 ? 1 : 2, size == 2 ? 1 : 2).toJson(),
          originalJson,
        );
        await tap(find.byKey(cell(0, 0).key));
        expect(rowButton, findsNothing);
        expect(columnButton, findsNothing);
        expect(store.notes.single.storageRevision, note.storageRevision);
      }

      await reopen(2);
      await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await select(0, 1);
      await insert(rowButton, 'after');
      expect(inspectDocumentSimpleTable(table()), (rows: 3, columns: 2));
      await tap(find.byKey(const ValueKey('document-top-undo')));
      expect(inspectDocumentSimpleTable(table()), (rows: 2, columns: 2));
      expect(cell(1, 1).toJson(), originalJson);
      await tap(find.byKey(const ValueKey('document-top-redo')));
      expect(inspectDocumentSimpleTable(table()), (rows: 3, columns: 2));
      await select(0, 1);
      await insert(columnButton, 'before');
      expect(inspectDocumentSimpleTable(table()), (rows: 3, columns: 3));
      expect(editor().selection!.start.path, [1, 0, 2, 0]);
      await typeIn(1, 0, '新增行');
      await typeIn(0, 1, '新增列');
      await reopen(3);
      expect(cell(1, 0).children.single.delta!.toPlainText(), '新增行');
      expect(cell(0, 1).children.single.delta!.toPlainText(), '新增列');
      final revision = store.notes.single.storageRevision!;
      await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await select(0, 0);
      await insert(columnButton, 'append');
      await insert(rowButton, 'append');
      expect(inspectDocumentSimpleTable(table()), (rows: 4, columns: 4));
      // Blank insertions must reach storage before any subsequent text edit.
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(
        jsonDecode(store.notes.single.documentJson!),
        editor().document.toJson(),
      );
      await typeIn(3, 3, '总计');
      await reopen(4);
      expect(store.notes.single.storageRevision, greaterThan(revision));
      expect(cell(3, 3).children.single.delta!.toPlainText(), '总计');
      expect(cell(1, 0).children.single.delta!.toPlainText(), '新增行');
      expect(cell(0, 1).children.single.delta!.toPlainText(), '新增列');

      // A menu opened in a previous edit session must not be usable even
      // if the editor becomes writable again before the sheet is closed.
      final saved = store.notes.single;
      await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await select(0, 0);
      await tap(rowButton);
      editor()
        ..editable = false
        ..editable = true;
      await tap(find.byKey(const ValueKey('simple-table-axis-before')));
      await tester.pump(const Duration(milliseconds: 800));
      expect(inspectDocumentSimpleTable(table()), (rows: 4, columns: 4));
      expect(editor().undoManager.undoStack, isEmpty);
      expect(store.notes.single.storageRevision, saved.storageRevision);
      expect(store.notes.single.documentJson, saved.documentJson);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('DN-257 note axis edits preserve rich history down to 1x1', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var store = DailyNotesStore(db);
    await store.open();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    final grid = createDocumentSimpleTable();
    grid.children.first.children.first.children.single.updateAttributes({
      af.blockComponentDelta:
          (af.Delta()..insert('苹果🍎', attributes: {'bold': true})).toJson(),
    });
    final doc = af.Document(root: af.pageNode(children: [grid]));
    final original = await store.saveRichNote(
      title: '',
      plainText: '苹果🍎\n\n\n',
      documentJson: jsonEncode(doc.toJson()),
      documentVersion: 1,
    );
    doc.dispose();
    af.EditorState editor() => tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    af.Node table() => editor().document.root.children.first;
    af.Node cell(int r, int c) => table().children[r].children[c];
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> open(String axis, int r, int c) async {
      await tap(find.byKey(cell(r, c).key));
      await tap(find.byKey(ValueKey('note-table-$axis-actions')));
      expect(
        find.byKey(const ValueKey('simple-table-axis-delete-table')),
        findsNothing,
      );
    }

    Finder action(String name) =>
        find.byKey(ValueKey('simple-table-axis-$name'));
    Future<void> saved() async {
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(store.notes.single.id, original.id);
      expect(
        jsonDecode(store.notes.single.documentJson!),
        editor().document.toJson(),
      );
    }

    var before = jsonDecode(original.documentJson!);
    Future<void> checkUndo() async {
      final edited = editor().document.toJson();
      await saved();
      final revision = store.notes.single.storageRevision!;
      await tap(find.byKey(const ValueKey('document-top-undo')));
      await saved();
      expect(editor().document.toJson(), before);
      expect(store.notes.single.storageRevision!, greaterThan(revision));
      await tap(find.byKey(const ValueKey('document-top-redo')));
      await saved();
      expect(editor().document.toJson(), edited);
      before = edited;
    }

    Future<void> showNote() async {
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, note: store.notes.single)),
      );
      await tester.pumpAndSettle();
      expect(editor().editable, isFalse);
      expect(
        find.byKey(const ValueKey('note-table-row-actions')),
        findsNothing,
      );
    }

    await showNote();
    await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    final rich = cell(0, 0).toJson();
    await open('row', 0, 0);
    // Removing the only text in an untitled note would fail the normal save.
    for (final name in ['delete', 'clear']) {
      expect(tester.widget<ListTile>(action(name)).enabled, isFalse);
    }
    await tap(action('duplicate'));
    expect(cell(1, 0).toJson(), rich);
    await checkUndo();
    await open('column', 0, 0);
    await tap(action('duplicate'));
    expect(cell(1, 1).toJson(), rich);
    await checkUndo();
    for (final axis in ['row', 'column']) {
      await open(axis, 0, 0);
      await tap(action('clear'));
      // The first pass removes row zero before column zero is cleared.
      expect(inspectDocumentSimpleTable(table()), (
        rows: axis == 'row' ? 3 : 2,
        columns: 3,
      ));
      expect(cell(0, 0).children.single.delta!.toPlainText(), isEmpty);
      expect(cell(axis == 'row' ? 1 : 0, 1).toJson(), rich);
      await checkUndo();
      await open(axis, 0, 0);
      await tap(action('delete'));
      await checkUndo();
    }
    expect(inspectDocumentSimpleTable(table()), (rows: 2, columns: 2));
    expect(cell(0, 0).toJson(), rich);
    await open('column', 0, 1);
    await tap(action('delete'));
    await saved();
    expect(inspectDocumentSimpleTable(table()), (rows: 2, columns: 1));
    await open('row', 1, 0);
    await tap(action('delete'));
    await saved();
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    store = DailyNotesStore(db);
    await store.open();
    await showNote();
    expect(inspectDocumentSimpleTable(table()), (rows: 1, columns: 1));
    expect(cell(0, 0).toJson(), rich);
    final note = store.notes.single;
    final versions = await store.savedVersions(note);
    final first = (await store.readSavedVersions(note, [versions.last])).single;
    expect(first.documentJson, original.documentJson);
    await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    for (final axis in ['row', 'column']) {
      await open(axis, 0, 0);
      expect(tester.widget<ListTile>(action('delete')).enabled, isFalse);
      expect(
        find.text(l10n.dailynotes.editorTablePreviewMinimum),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await open('row', 0, 0);
    await tap(action('after'));
    await saved();
    expect(inspectDocumentSimpleTable(table()), (rows: 2, columns: 1));
    expect(tester.takeException(), isNull);
  });

  test(
    'DN-259 note expansion respects remaining UTF-8 storage before undo',
    () async {
      final table = createDocumentSimpleTable();
      final doc = af.Document(
        root: af.pageNode(
          children: [
            af.paragraphNode(text: '一'),
            table,
          ],
        ),
      );
      final editor = af.EditorState(document: doc);
      addTearDown(editor.dispose);
      final remaining =
          DailyNotesDocumentEnvelope.maxBytes -
          utf8.encode(jsonEncode(doc.toJson())).length;
      final text = '一' * (1 + remaining ~/ 3);
      doc.root.children.first.updateAttributes({
        af.blockComponentDelta: (af.Delta()..insert(text)).toJson(),
      });
      final before = jsonEncode(doc.toJson());
      validateRichNoteDocument(before, '$text\n\n\n\n');
      final selection = af.Selection.collapsed(af.Position(path: [1, 0, 0, 0]));
      editor.selection = selection;
      const commands = DocumentSimpleTableEditor(mode: DocumentTableMode.note);
      for (final add in [
        commands.insertRow,
        commands.insertColumn,
        commands.duplicateRow,
        commands.duplicateColumn,
      ]) {
        expect(
          await add(editor, table, 1, canEdit: () => true),
          DocumentSimpleTableEditResult.tooLarge,
        );
        expect(jsonEncode(doc.toJson()), before);
        expect(editor.selection, selection);
        expect(editor.undoManager.undoStack, isEmpty);
      }
    },
  );

  testWidgets('DN-200 note table cells survive two saves and locked reopens', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var store = DailyNotesStore(db);
    await store.open();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    DailyNotesDocumentCanvas canvas() =>
        tester.widget(find.byType(DailyNotesDocumentCanvas));
    af.Node table() => canvas().editor.document.root.children.first;
    af.Node cell(int row, int column) => table().children[row].children[column];
    String text(int row, int column) =>
        cell(row, column).children.single.delta!.toPlainText();

    Future<void> enter(int row, int column, String message) async {
      await tester.tap(find.byKey(cell(row, column).key));
      await tester.pumpAndSettle();
      expect(canvas().editor.selection!.start.path, [0, row, column, 0]);
      expect(tester.testTextInput.isRegistered, isTrue);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: ' $message',
          selection: TextSelection.collapsed(offset: message.length + 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(text(row, column), message);
    }

    Future<void> reopen(String id) async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
      final note = store.notes.single;
      expect(note.id, id);
      expect(note.body, contains('早餐'));
      expect(note.body, contains('苹果🍎'));
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, note: note)),
      );
      await tester.pumpAndSettle();
      expect(canvas().editable, isFalse);
      expect(find.byKey(const ValueKey('rich-toolbar-insert')), findsNothing);
      expect(
        find.byKey(const ValueKey('simple-table-preview-add-row')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('simple-table-preview-add-column')),
        findsNothing,
      );
      expect(inspectDocumentSimpleTable(table()), (rows: 2, columns: 2));
      expect(text(0, 0), '早餐');
      expect(text(0, 1), '苹果🍎');
      expect(find.byKey(cell(0, 1).key), findsOneWidget);
      expect(
        canvas().editor.document.root.children.last.type,
        af.ParagraphBlockKeys.type,
      );
      final revision = note.storageRevision;
      await tester.tap(find.byKey(cell(0, 0).key));
      await tester.pumpAndSettle();
      expect(canvas().editor.editable, isFalse);
      expect(store.notes.single.storageRevision, revision);
    }

    await tester.pumpWidget(app(RichNoteEditorPage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
    await tester.pumpAndSettle();
    final item = find.byKey(const ValueKey('rich-insert-simpleTable'));
    expect(item, findsOneWidget);
    expect(
      find.descendant(of: item, matching: find.text('表格')),
      findsOneWidget,
    );
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(canvas().editor.selection!.start.path, [0, 0, 0, 0]);
    await enter(0, 0, '早餐');
    await enter(0, 1, '苹果🍎');
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-add-row')),
      findsNothing,
    );
    final saved = store.notes.single;
    await reopen(saved.id);
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    await enter(1, 1, '茶');
    expect(
      store.notes.single.storageRevision,
      greaterThan(saved.storageRevision!),
    );
    await reopen(saved.id);
    expect(text(1, 0), '');
    expect(text(1, 1), '茶');
  });

  test(
    'only native note grids with intact text and supported cells can be saved',
    () {
      final table = createDocumentSimpleTable();
      table.children.first.children.first.children.single.updateAttributes({
        af.blockComponentDelta:
            (af.Delta()..insert(
                  '甲',
                  attributes: {af.AppFlowyRichTextKeys.bold: true},
                ))
                .toJson(),
      });
      final document = af.Document(
        root: af.pageNode(
          children: [
            af.paragraphNode(text: '前文'),
            table,
            af.paragraphNode(text: '后文'),
          ],
        ),
      );
      addTearDown(document.dispose);
      final raw = jsonEncode(document.toJson());
      const text = '前文\n甲\n\n\n\n后文';
      expect(validateRichNoteDocument(raw, text), jsonDecode(raw));
      expect(() => validateRichNoteDocument(raw, '旧摘要'), throwsFormatException);
      expect(() => validateRichDocument(raw), throwsFormatException);
      expect(
        () => DailyNotesDocumentEnvelope.encode(document),
        throwsFormatException,
      );

      void rejected(void Function(Map grid) change) {
        final copy = jsonDecode(raw);
        change(copy['document']['children'][1] as Map);
        expect(
          () => validateRichNoteDocument(jsonEncode(copy), text),
          throwsFormatException,
        );
      }

      rejected((grid) => grid['children'].removeLast());
      // Redistribute the same four cells without changing their flattened
      // text. The projection alone cannot detect a ragged grid.
      rejected((grid) {
        final rows = grid['children'];
        rows[1]['children'].insert(0, rows[0]['children'].removeLast());
      });
      rejected(
        (grid) => grid['data'][DocumentSimpleTableKeys.headerColumn] = true,
      );
      rejected((grid) => grid['children'][0]['future'] = true);
      rejected(
        (grid) => grid['children'][0]['children'][1]['children'].clear(),
      );
      rejected((grid) {
        final cell = grid['children'][0]['children'][0];
        cell['children'][0]['data']['delta'][0]['attributes']['future'] = true;
      });
      final huge = jsonDecode(raw);
      huge['document']['children'].addAll(
        List.filled(DailyNotesDocumentEnvelope.maxNodes, {'type': 'divider'}),
      );
      expect(
        () => validateRichNoteDocument(jsonEncode(huge), text),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'unsupported table metadata stays in note recovery with the original bytes',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
      });
      final grid = createDocumentSimpleTable();
      grid.updateAttributes({'future': '保留原文'});
      final document = af.Document(
        root: af.pageNode(
          children: [
            grid,
            af.paragraphNode(text: '后文'),
          ],
        ),
      );
      addTearDown(document.dispose);
      final raw = jsonEncode(document.toJson());
      final note = DailyNote(
        id: 'unsupported',
        title: '原笔记',
        body: DailyNotesDocumentEnvelope.plainText(document),
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        documentVersion: 1,
        documentJson: raw,
        storageRevision: 1,
      );
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, note: note)),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<UnsupportedDocumentRecoveryView>(
              find.byType(UnsupportedDocumentRecoveryView),
            )
            .raw,
        raw,
      );
      expect(find.byType(DailyNotesDocumentCanvas), findsNothing);
      expect(find.byKey(const ValueKey('rich-toolbar-insert')), findsNothing);
      expect(store.pendingOperationCount, 0);
    },
  );

  testWidgets('preview inserts a document table with tappable cells', (
    tester,
  ) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await openInsert(tester);
    final option = find.byKey(const ValueKey('rich-insert-simpleTable'));
    expect(option, findsOneWidget);
    await tester.tap(option);
    await tester.pumpAndSettle();
    final table = editor.document.root.children.first;
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(editor.document.root.children.last.type, af.ParagraphBlockKeys.type);
    expect(editor.selection!.start.path, [0, 0, 0, 0]);
    expect(
      find.byKey(const ValueKey('simple-table-document-scroll')),
      findsOneWidget,
    );
    for (final row in table.children) {
      expect(row.key.currentContext, isNotNull);
      for (final cell in row.children) {
        expect(cell.key.currentContext, isNotNull);
        expect(cell.children.single.key.currentContext, isNotNull);
      }
    }
    // The preview must never enter any business persistence path yet.
    expect(
      () => DailyNotesDocumentEnvelope.encode(editor.document),
      throwsFormatException,
    );

    final secondCell = table.children[1].children[0];
    await tester.tap(find.byKey(secondCell.key));
    await tester.pumpAndSettle();
    expect(editor.selection!.start.path, [0, 1, 0, 0]);
    expect(tester.testTextInput.isRegistered, isTrue);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: ' 你好',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(secondCell.children.single.delta!.toPlainText(), '你好');
    expect(
      table.children[0].children[0].children.single.delta!.toPlainText(),
      isEmpty,
    );

    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(secondCell.children.single.delta!.toPlainText(), isEmpty);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect(secondCell.children.single.delta!.toPlainText(), '你好');

    await tester.tap(
      find.byKey(const ValueKey('simple-table-preview-add-row')),
    );
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(secondCell.children.single.delta!.toPlainText(), '你好');
    await tester.tap(
      find.byKey(const ValueKey('simple-table-preview-add-column')),
    );
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(secondCell.children.single.delta!.toPlainText(), '你好');
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(secondCell.children.single.delta!.toPlainText(), '你好');
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(secondCell.children.single.delta!.toPlainText(), '你好');
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));

    editor.selection = af.Selection.collapsed(af.Position(path: [0, 1, 0, 0]));
    await tester.pump();
    final before = jsonEncode(editor.document.toJson());
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('table entry remains unavailable on the normal canvas', (
    tester,
  ) async {
    await phone(tester);
    final editor = af.EditorState.blank(withInitialText: true);
    final focus = FocusNode();
    final scroll = af.EditorScrollController(editorState: editor);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
            autoFocus: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openInsert(tester);
    expect(find.byKey(const ValueKey('rich-insert-simpleTable')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
    editor.dispose();
    focus.dispose();
  });

  testWidgets('preview cell supports inline formatting and plain-text copy', (
    tester,
  ) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await openInsert(tester);
    await tester.tap(find.byKey(const ValueKey('rich-insert-simpleTable')));
    await tester.pumpAndSettle();
    final table = editor.document.root.children.first;
    await editor.insertText(0, 'a😀b', path: [0, 0, 0, 0]);
    await editor.insertText(0, 'neighbor', path: [0, 0, 1, 0]);
    final node = table.children[0].children[0].children.single;
    final neighbor = table.children[0].children[1].children.single;
    final selection = af.Selection.single(
      path: [0, 0, 0, 0],
      startOffset: 1,
      endOffset: 3,
    );
    editor.selection = selection;
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-floating-format')), findsNothing);
    expect(find.byKey(const ValueKey('rich-floating-copy')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('rich-floating-cut-preview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('rich-floating-paste-preview')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('rich-toolbar-bold')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('rich-toolbar-insert')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('rich-toolbar-format')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
    await tester.pumpAndSettle();
    expect(
      node.delta!.slice(1, 3).first.attributes?[af.AppFlowyRichTextKeys.bold],
      isTrue,
    );
    expect(node.delta!.toPlainText(), 'a😀b');
    expect(neighbor.delta!.toPlainText(), 'neighbor');
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('rich-toolbar-bold')))
          .isSelected,
      isTrue,
    );

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('rich-floating-copy')));
    await tester.pumpAndSettle();
    expect(copied, '😀');
    expect(node.delta!.toPlainText(), 'a😀b');
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(
      node.delta!.slice(1, 3).first.attributes?[af.AppFlowyRichTextKeys.bold],
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect(
      node.delta!.slice(1, 3).first.attributes?[af.AppFlowyRichTextKeys.bold],
      isTrue,
    );
    expect(neighbor.delta!.toPlainText(), 'neighbor');
    expect(
      () => DailyNotesDocumentEnvelope.encode(editor.document),
      throwsFormatException,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('table formatting requires one safe top-level cell', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    table.children[0].children[0].children.single.updateAttributes({
      af.blockComponentDelta: (af.Delta()..insert('a😀b')).toJson(),
    });
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [table])),
    );
    final valid = af.Selection.single(
      path: [0, 0, 0, 0],
      startOffset: 1,
      endOffset: 3,
    );
    editor.selection = valid;
    expect(visibleDocumentTextSpans(editor, valid), isNull);
    expect(
      visibleDocumentTextSpans(editor, valid, allowSimpleTableCell: true),
      isNotNull,
    );
    final invalid = [
      af.Selection.single(path: [0, 0, 0, 0], startOffset: 1, endOffset: 2),
      af.Selection(
        start: af.Position(path: [0, 0, 0, 0]),
        end: af.Position(path: [0, 0, 1, 0]),
      ),
    ];
    final before = jsonEncode(editor.document.toJson());
    for (final selection in invalid) {
      editor.selection = selection;
      expect(
        visibleDocumentTextSpans(editor, selection, allowSimpleTableCell: true),
        isNull,
      );
      await expectLater(
        toggleVisibleDocumentStyle(
          editor,
          selection,
          af.AppFlowyRichTextKeys.bold,
          allowSimpleTableCell: true,
        ),
        throwsStateError,
      );
      expect(jsonEncode(editor.document.toJson()), before);
    }
    editor.dispose();
  });

  testWidgets('changing preview mode rebuilds the table renderer', (
    tester,
  ) async {
    await phone(tester);
    final table = createDocumentSimpleTable();
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(children: [table, af.paragraphNode()]),
      ),
    );
    final focus = FocusNode();
    final scroll = af.EditorScrollController(editorState: editor);
    Widget canvas(bool preview) => app(
      Scaffold(
        body: DailyNotesDocumentCanvas(
          editor: editor,
          focusNode: focus,
          scrollController: scroll,
          editable: true,
          tableMode: preview
              ? DocumentTableMode.preview
              : DocumentTableMode.disabled,
        ),
      ),
    );
    await tester.pumpWidget(canvas(true));
    await tester.pumpAndSettle();
    expect(
      editor.renderer.blockComponentBuilder(DocumentSimpleTableKeys.type),
      isNotNull,
    );
    expect(table.children.first.key.currentContext, isNotNull);
    await tester.pumpWidget(canvas(false));
    await tester.pumpAndSettle();
    expect(
      editor.renderer.blockComponentBuilder(DocumentSimpleTableKeys.type),
      isNull,
    );
    await tester.pumpWidget(canvas(true));
    await tester.pumpAndSettle();
    expect(
      editor.renderer.blockComponentBuilder(DocumentSimpleTableKeys.type),
      isNotNull,
    );
    expect(table.children.first.key.currentContext, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
    editor.dispose();
    focus.dispose();
  });

  testWidgets('mobile selection service can focus and edit a table cell', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await phone(tester);
      await tester.pumpWidget(app(const AppFlowyPreviewPage()));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await openInsert(tester);
      await tester.tap(find.byKey(const ValueKey('rich-insert-simpleTable')));
      await tester.pumpAndSettle();
      final table = editor.document.root.children.first;
      final cell = table.children[1].children[1];
      await tester.tap(find.byKey(cell.key));
      await tester.pumpAndSettle();
      expect(editor.selection!.start.path, [0, 1, 1, 0]);
      expect(tester.testTextInput.isRegistered, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: ' 手机',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(cell.children.single.delta!.toPlainText(), '手机');

      await tester.tap(
        find.byKey(const ValueKey('simple-table-preview-add-row')),
      );
      await tester.pumpAndSettle();
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
      await tester.tap(
        find.byKey(const ValueKey('simple-table-preview-add-column')),
      );
      await tester.pumpAndSettle();
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
      await tester.drag(
        find.byKey(const ValueKey('simple-table-document-scroll')),
        const Offset(-180, 0),
      );
      await tester.pumpAndSettle();
      final newCell = table.children[2].children[2];
      await tester.tap(find.byKey(newCell.key));
      await tester.pumpAndSettle();
      expect(editor.selection!.start.path, [0, 2, 2, 0]);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: ' 新',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(newCell.children.single.delta!.toPlainText(), '新');
      expect(cell.children.single.delta!.toPlainText(), '手机');
      editor.selection = af.Selection.single(
        path: [0, 2, 2, 0],
        startOffset: 0,
        endOffset: 1,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
      await tester.pumpAndSettle();
      expect(
        newCell.children.single.delta!.first.attributes?[af
            .AppFlowyRichTextKeys
            .bold],
        isTrue,
      );
      expect(cell.children.single.delta!.toPlainText(), '手机');
      expect(tester.takeException(), isNull);
    } finally {
      try {
        await tester.pumpWidget(const SizedBox());
        // The mobile editor schedules a short keyboard/scroll adjustment.
        // Drain it after unmount to verify it cannot act on the old view.
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    }
  });

  testWidgets(
    'table insertion keeps existing text and is independently undoable',
    (tester) async {
      await phone(tester);
      await tester.pumpWidget(app(const AppFlowyPreviewPage()));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor.insertText(0, '已有文字', path: [0]);
      editor.selection = af.Selection.collapsed(
        af.Position(path: [0], offset: 4),
      );
      await tester.pumpAndSettle();
      await openInsert(tester);
      await tester.tap(find.byKey(const ValueKey('rich-insert-simpleTable')));
      await tester.pumpAndSettle();
      expect(editor.document.root.children.first.delta!.toPlainText(), '已有文字');
      expect(inspectDocumentSimpleTable(editor.document.root.children[1]), (
        rows: 2,
        columns: 2,
      ));
      expect(editor.selection!.start.path, [1, 0, 0, 0]);
      await tester.tap(find.byKey(const ValueKey('document-top-undo')));
      await tester.pumpAndSettle();
      expect(editor.document.root.children.single.delta!.toPlainText(), '已有文字');
      await tester.tap(find.byKey(const ValueKey('document-top-redo')));
      await tester.pumpAndSettle();
      expect(editor.document.root.children.first.delta!.toPlainText(), '已有文字');
      expect(inspectDocumentSimpleTable(editor.document.root.children[1]), (
        rows: 2,
        columns: 2,
      ));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('rejected cell newline keeps later input usable', (tester) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await openInsert(tester);
    await tester.tap(find.byKey(const ValueKey('rich-insert-simpleTable')));
    await tester.pumpAndSettle();
    final cell = editor.document.root.children.first.children[0].children[0];
    await tester.tap(find.byKey(cell.key));
    await tester.pumpAndSettle();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: ' 字',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(cell.children.single.delta!.toPlainText(), '字');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: ' 字\n',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(cell.children.single.delta!.toPlainText(), '字');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: ' 字符',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(cell.children.single.delta!.toPlainText(), '字符');
    expect(inspectDocumentSimpleTable(editor.document.root.children.first), (
      rows: 2,
      columns: 2,
    ));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('preview cell keeps markdown markers as text on $platform', (
      tester,
    ) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = platform;
      try {
        await phone(tester);
        await tester.pumpWidget(app(const AppFlowyPreviewPage()));
        await tester.pumpAndSettle();
        final editor = tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState;
        await openInsert(tester);
        await tester.tap(find.byKey(const ValueKey('rich-insert-simpleTable')));
        await tester.pumpAndSettle();
        final table = editor.document.root.children.first;
        for (final (index, marker) in [(0, '>'), (1, '#')]) {
          final cell = table.children[0].children[index];
          await tester.tap(find.byKey(cell.key));
          await tester.pumpAndSettle();
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: ' $marker',
              selection: const TextSelection.collapsed(offset: 2),
            ),
          );
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: ' $marker ',
              selection: const TextSelection.collapsed(offset: 3),
            ),
          );
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
          expect(cell.children.single.type, af.ParagraphBlockKeys.type);
          expect(cell.children.single.delta!.toPlainText(), '$marker ');
          expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
        }
      } finally {
        try {
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 300));
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      }
    });
  }

  testWidgets('preview guard rejects cross-cell and boundary edits', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(
          children: [
            af.paragraphNode(text: 'before'),
            table,
            af.paragraphNode(text: 'after'),
          ],
        ),
      ),
    );
    final guard = DocumentSimpleTablePreviewGuard(onBlocked: () {});
    const insertion = TextEditingDeltaInsertion(
      oldText: '',
      textInserted: 'x',
      insertionOffset: 0,
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange.empty,
    );
    const lineBreak = TextEditingDeltaInsertion(
      oldText: '',
      textInserted: '\n',
      insertionOffset: 0,
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange.empty,
    );
    const boundaryDelete = TextEditingDeltaDeletion(
      oldText: '',
      deletedRange: TextRange.collapsed(0),
      selection: TextSelection.collapsed(offset: 0),
      composing: TextRange.empty,
    );
    editor.selection = af.Selection.collapsed(af.Position(path: [1, 0, 0, 0]));
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isFalse);
    expect(guard.shouldRejectNonDeltaInput(lineBreak, editor), isTrue);
    expect(guard.shouldRejectNonDeltaInput(boundaryDelete, editor), isTrue);
    editor.selection = af.Selection.collapsed(af.Position(path: [1]));
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isTrue);
    editor.selection = af.Selection.collapsed(af.Position(path: [1, 0, 0]));
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isTrue);
    editor.selection = af.Selection(
      start: af.Position(path: [1, 0, 0, 0]),
      end: af.Position(path: [1, 0, 1, 0]),
    );
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isTrue);
    editor.selection = af.Selection(
      start: af.Position(path: [0], offset: 1),
      end: af.Position(path: [2], offset: 1),
    );
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isTrue);
    editor.selection = af.Selection(
      start: af.Position(path: [2], offset: 1),
      end: af.Position(path: [0], offset: 1),
    );
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isTrue);
    editor.selection = af.Selection.collapsed(af.Position(path: [2]));
    expect(guard.shouldRejectNonDeltaInput(boundaryDelete, editor), isTrue);
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0], offset: 3),
    );
    expect(guard.shouldRejectNonDeltaInput(insertion, editor), isFalse);
    editor.dispose();
  });

  test('preview character shortcuts are blocked only in tables', () async {
    final table = createDocumentSimpleTable();
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(children: [af.paragraphNode(), table]),
      ),
    );
    var plainCalls = 0;
    var characterCalls = 0;
    final shortcut = DocumentSimpleTablePreviewGuard(onBlocked: () {})
        .protectCharacterShortcut(
          af.CharacterShortcutEvent(
            key: 'test shortcut',
            character: '',
            regExp: RegExp(' '),
            handler: (_) async {
              plainCalls++;
              return true;
            },
            handlerWithCharacter: (_, character) async {
              expect(character, ' ');
              characterCalls++;
              return true;
            },
          ),
        );
    editor.selection = af.Selection.collapsed(af.Position(path: [1, 0, 0, 0]));
    expect(await shortcut.execute(editor), isFalse);
    expect(await shortcut.executeWithCharacter(editor, ' '), isFalse);
    expect(plainCalls, 0);
    expect(characterCalls, 0);
    editor.selection = af.Selection.collapsed(af.Position(path: [0]));
    expect(await shortcut.execute(editor), isTrue);
    expect(await shortcut.executeWithCharacter(editor, ' '), isTrue);
    expect(plainCalls, 1);
    expect(characterCalls, 1);
    editor.dispose();
  });

  test(
    'preview tables cannot overwrite a saved note or enqueue an event',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final existing = await store.saveNote(title: '原笔记', body: '保留的正文');
      final beforeEvents = store.pendingOperationCount;
      final document = af.Document(
        root: af.pageNode(children: [createDocumentSimpleTable()]),
      );
      await expectLater(
        store.saveRichNote(
          id: existing.id,
          title: '不应写入',
          plainText: '表格',
          documentJson: jsonEncode(document.toJson()),
          documentVersion: 1,
        ),
        throwsFormatException,
      );
      expect(store.notes.single.title, '原笔记');
      expect(store.notes.single.body, '保留的正文');
      expect(store.notes.single.storageRevision, existing.storageRevision);
      expect(store.pendingOperationCount, beforeEvents);
      final reopened = DailyNotesStore(db);
      await reopened.open();
      expect(reopened.notes.single.title, '原笔记');
      expect(reopened.notes.single.body, '保留的正文');
      expect(reopened.pendingOperationCount, beforeEvents);
      reopened.dispose();
      document.dispose();
      store.dispose();
      await db.close();
    },
  );
}
