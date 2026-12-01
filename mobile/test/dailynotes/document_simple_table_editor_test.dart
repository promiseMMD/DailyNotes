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
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table_preview_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_visible_text.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/appflowy_preview_page.dart';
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
          enableSimpleTablePreview: preview,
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
