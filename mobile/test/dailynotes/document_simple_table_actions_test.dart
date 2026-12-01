import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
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

  Future<({af.EditorState editor, af.Node table, FocusNode focus})> mount(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final table = createDocumentSimpleTable();
    for (final (row, values) in [
      ['A', 'B'],
      ['C', 'D'],
    ].indexed) {
      for (final (column, value) in values.indexed) {
        table.children[row].children[column].children.single.updateAttributes({
          af.blockComponentDelta: (af.Delta()..insert(value)).toJson(),
        });
      }
    }
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(
          children: [
            table,
            af.paragraphNode(text: 'outside'),
          ],
        ),
      ),
    );
    final focus = FocusNode();
    final scroll = af.EditorScrollController(editorState: editor);
    addTearDown(() {
      scroll.dispose();
      editor.dispose();
      focus.dispose();
    });
    await tester.pumpWidget(
      app(
        Scaffold(
          body: DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
            autoFocus: true,
            enableSimpleTablePreview: true,
          ),
        ),
      ),
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 0, 0, 0], offset: 1),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    return (editor: editor, table: table, focus: focus);
  }

  String cell(af.Node table, int row, int column) =>
      table.children[row].children[column].children.single.delta!.toPlainText();

  Future<void> openAxis(
    WidgetTester tester, {
    required bool row,
    required int index,
  }) async {
    final handle = find.byKey(
      ValueKey('simple-table-preview-${row ? 'row' : 'column'}-menu-$index'),
    );
    expect(handle, findsOneWidget);
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-axis-delete')),
      findsOneWidget,
    );
  }

  Future<void> choose(WidgetTester tester, String action) async {
    await tester.tap(find.byKey(ValueKey('simple-table-axis-$action')));
    await tester.pumpAndSettle();
  }

  testWidgets('row and column actions preserve other cells and undo', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'before');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 2, 1), 'D');
    expect(editor.selection!.start.path, [0, 1, 0, 0]);

    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'after');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 1, 1), '');
    expect(cell(table, 1, 2), 'B');
    expect(cell(table, 2, 2), 'D');

    await openAxis(tester, row: true, index: 1);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 3));
    expect(cell(table, 1, 0), 'C');
    expect(editor.selection!.start.path, [0, 1, 0, 0]);
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(cell(table, 1, 0), 'A');
    editor.undoManager.redo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 3));
    editor.undoManager.undo();
    await tester.pumpAndSettle();

    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(cell(table, 1, 1), 'B');
    expect(cell(table, 2, 1), 'D');
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 2, 0), 'C');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the last row and column cannot be deleted', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 2));
    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 1));
    expect(cell(table, 0, 0), 'D');
    final before = jsonEncode(editor.document.toJson());
    for (final row in [true, false]) {
      await openAxis(tester, row: row, index: 0);
      final delete = tester.widget<ListTile>(
        find.byKey(const ValueKey('simple-table-axis-delete')),
      );
      expect(delete.enabled, isFalse);
      expect(delete.onTap, isNull);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('simple-table-axis-delete'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a menu cannot delete after selection changes away and back', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 1, 0], offset: 1),
    );
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a stale row handle cannot open actions for another row', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final original = jsonEncode(editor.document.toJson());
    final oldAction = tester
        .widget<IconButton>(
          find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
        )
        .onPressed!;
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 0, 0], offset: 1),
    );
    await tester.pumpAndSettle();
    oldAction();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-axis-delete')),
      findsNothing,
    );
    expect(jsonEncode(editor.document.toJson()), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('backgrounding invalidates an open row menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('focus loss and return invalidate an open row menu', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final original = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    mounted.focus.unfocus();
    await tester.pump();
    mounted.focus.requestFocus();
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a remote edit invalidates an open column menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: false, index: 0);
    final changed = table.children[1].children[1].children.single;
    final transaction = editor.transaction..insertText(changed, 1, '!');
    await editor.apply(transaction, isRemote: true);
    final afterRemote = jsonEncode(editor.document.toJson());
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), afterRemote);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(cell(table, 1, 1), 'D!');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing the table while its menu is open is harmless', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    await openAxis(tester, row: true, index: 0);
    final transaction = editor.transaction
      ..deleteNode(mounted.table)
      ..afterSelection = af.Selection.collapsed(af.Position(path: [0]));
    await editor.apply(transaction);
    await tester.pump();
    await choose(tester, 'delete');
    expect(editor.document.root.children, hasLength(1));
    expect(
      editor.document.root.children.single.delta!.toPlainText(),
      'outside',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('IME composition invalidates an open row menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    final current = tester.testTextInput.editingState!;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: current['text'] as String,
        selection: TextSelection(
          baseOffset: current['selectionBase'] as int,
          extentOffset: current['selectionExtent'] as int,
        ),
        composing: const TextRange(start: 1, end: 2),
      ),
    );
    expect(editor.service.keyboardService!.isInputSettled, isFalse);
    await choose(tester, 'after');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('row and column handles follow the selected cell', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
      findsOneWidget,
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 1, 0], offset: 1),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-column-menu-1')),
      findsOneWidget,
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [1], offset: 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-column-menu-1')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('simulated Android can insert a row below and column left', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final mounted = await mount(tester);
      final editor = mounted.editor;
      final table = mounted.table;
      await openAxis(tester, row: true, index: 0);
      await choose(tester, 'after');
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
      expect(cell(table, 0, 0), 'A');
      expect(cell(table, 2, 1), 'D');
      await openAxis(tester, row: false, index: 0);
      await choose(tester, 'before');
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
      expect(cell(table, 0, 1), 'A');
      expect(cell(table, 2, 2), 'D');
      expect(editor.selection!.start.path, [0, 0, 1, 0]);
    } finally {
      try {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    }
  });
}
