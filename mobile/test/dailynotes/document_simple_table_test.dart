import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/data/rich_document_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const commands = DocumentSimpleTableEditor();

  af.Node textNode(af.Node table, int row, int column) =>
      table.children[row].children[column].children.single;

  void fill(af.Node table) {
    for (var row = 0; row < table.children.length; row++) {
      for (
        var column = 0;
        column < table.children[row].children.length;
        column++
      ) {
        textNode(table, row, column).updateAttributes({
          af.blockComponentDelta:
              (af.Delta()..insert('$row,$column', attributes: {'bold': true}))
                  .toJson(),
        });
      }
    }
  }

  af.EditorState editorFor(af.Node table) => af.EditorState(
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

  void selectCell(
    af.EditorState editor,
    List<int> tablePath,
    int row,
    int col,
  ) {
    editor.selection = af.Selection.collapsed(
      af.Position(path: [...tablePath, row, col, 0], offset: 1),
    );
  }

  test('default model matches AppFlowy simple table structure', () {
    final table = createDocumentSimpleTable();
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(table.type, 'simple_table');
    expect(table.attributes['enable_header_row'], false);
    expect(table.attributes['enable_header_column'], false);
    for (final row in table.children) {
      expect(row.type, 'simple_table_row');
      expect(row.children, hasLength(2));
      for (final cell in row.children) {
        expect(cell.type, 'simple_table_cell');
        expect(cell.children.single.type, af.ParagraphBlockKeys.type);
        expect(cell.children.single.delta!.toPlainText(), isEmpty);
      }
    }
    final document = af.Document(root: af.pageNode(children: [table]));
    final raw = jsonEncode(document.toJson());
    final reopened = af.Document.fromJson(jsonDecode(raw));
    expect(inspectDocumentSimpleTable(reopened.root.children.single), (
      rows: 2,
      columns: 2,
    ));
    expect(jsonEncode(reopened.toJson()), raw);
    // It must remain unavailable to saved documents until the renderer and
    // persistence support are integrated.
    expect(() => validateRichDocument(raw), throwsFormatException);
    expect(() => createDocumentSimpleTable(rows: 0), throwsArgumentError);
    expect(
      () => createDocumentSimpleTable(rows: 100, columns: 100),
      throwsArgumentError,
    );
    expect(
      () => createDocumentSimpleTable(rows: 1 << 62, columns: 4),
      throwsArgumentError,
    );
    expect(
      () => createDocumentSimpleTable(rows: 1, columns: 1 << 62),
      throwsArgumentError,
    );
    reopened.dispose();
    document.dispose();
  });

  testWidgets(
    'row and column insertions preserve selection and metadata with independent undo',
    (tester) async {
      final table = createDocumentSimpleTable();
      fill(table);
      table.updateAttributes({
        DocumentSimpleTableKeys.rowColors: {'0': 'red', '1': 'blue'},
        DocumentSimpleTableKeys.rowBold: {'1': true},
        DocumentSimpleTableKeys.columnWidths: {'0': 120.0, '1': 180.0},
        DocumentSimpleTableKeys.columnAligns: {'1': 'right'},
      });
      final editor = editorFor(table);
      selectCell(editor, [1], 1, 1);
      final original = jsonEncode(editor.document.toJson());
      final selected = textNode(table, 1, 1);
      expect(
        await commands.insertRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.applied,
      );
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
      expect(editor.selection!.start.path, [1, 2, 1, 0]);
      expect(editor.selection!.start.offset, 1);
      expect(textNode(table, 2, 1), same(selected));
      expect(table.attributes[DocumentSimpleTableKeys.rowColors], {
        '1': 'red',
        '2': 'blue',
      });
      expect(table.attributes[DocumentSimpleTableKeys.rowBold], {'2': true});
      final afterRow = jsonEncode(editor.document.toJson());
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), original);
      expect(editor.selection!.start.path, [1, 1, 1, 0]);
      editor.undoManager.redo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), afterRow);

      expect(
        await commands.insertColumn(editor, table, 1, canEdit: () => true),
        DocumentSimpleTableEditResult.applied,
      );
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
      expect(editor.selection!.start.path, [1, 2, 2, 0]);
      expect(textNode(table, 2, 2), same(selected));
      expect(table.attributes[DocumentSimpleTableKeys.columnWidths], {
        '0': 120.0,
        '2': 180.0,
      });
      expect(table.attributes[DocumentSimpleTableKeys.columnAligns], {
        '2': 'right',
      });
      final afterColumn = jsonEncode(editor.document.toJson());
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), afterRow);
      editor.undoManager.redo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), afterColumn);
      editor.dispose();
    },
  );

  testWidgets(
    'deleting the selected row or column keeps a valid neighboring caret and undo',
    (tester) async {
      final table = createDocumentSimpleTable(rows: 3, columns: 3);
      fill(table);
      table.updateAttributes({
        DocumentSimpleTableKeys.rowColors: {
          '0': 'red',
          '1': 'green',
          '2': 'blue',
        },
        DocumentSimpleTableKeys.columnWidths: {
          '0': 100.0,
          '1': 110.0,
          '2': 120.0,
        },
      });
      final editor = editorFor(table);
      selectCell(editor, [1], 1, 1);
      final before = jsonEncode(editor.document.toJson());
      final followingRow = textNode(table, 2, 1);
      expect(
        await commands.deleteRow(editor, table, 1, canEdit: () => true),
        DocumentSimpleTableEditResult.applied,
      );
      expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 3));
      expect(textNode(table, 1, 1), same(followingRow));
      expect(editor.selection!.start.path, [1, 1, 1, 0]);
      expect(editor.selection!.start.offset, 0);
      expect(table.attributes[DocumentSimpleTableKeys.rowColors], {
        '0': 'red',
        '1': 'blue',
      });
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), before);
      expect(editor.selection!.start.path, [1, 1, 1, 0]);

      final followingCell = textNode(table, 1, 2);
      expect(
        await commands.deleteColumn(editor, table, 1, canEdit: () => true),
        DocumentSimpleTableEditResult.applied,
      );
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
      expect(textNode(table, 1, 1), same(followingCell));
      expect(editor.selection!.start.path, [1, 1, 1, 0]);
      expect(editor.selection!.start.offset, 0);
      expect(table.attributes[DocumentSimpleTableKeys.columnWidths], {
        '0': 100.0,
        '1': 120.0,
      });
      final after = jsonEncode(editor.document.toJson());
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), before);
      editor.undoManager.redo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), after);
      expect(textNode(table, 1, 1).delta!.first.attributes?['bold'], true);
      editor.dispose();
    },
  );

  testWidgets('each row and column edit keeps the correct cells and caret', (
    tester,
  ) async {
    for (final (rows, columns) in [(1, 3), (3, 1), (2, 3), (3, 2)]) {
      for (final action in [
        'insertRow',
        'deleteRow',
        'insertColumn',
        'deleteColumn',
      ]) {
        final isRow = action.endsWith('Row');
        final inserting = action.startsWith('insert');
        final length = isRow ? rows : columns;
        if (!inserting && length == 1) continue;
        final positions = List.generate(length + (inserting ? 1 : 0), (i) => i);
        for (final index in positions) {
          for (final (selectedRow, selectedColumn) in [
            (0, 0),
            (rows - 1, columns - 1),
          ]) {
            final table = createDocumentSimpleTable(
              rows: rows,
              columns: columns,
            );
            fill(table);
            final editor = editorFor(table);
            selectCell(editor, [1], selectedRow, selectedColumn);
            final before = jsonEncode(editor.document.toJson());
            final expected = List.generate(
              rows,
              (r) => List.generate(columns, (c) => '$r,$c'),
            );
            final result = switch (action) {
              'insertRow' => await commands.insertRow(
                editor,
                table,
                index,
                canEdit: () => true,
              ),
              'deleteRow' => await commands.deleteRow(
                editor,
                table,
                index,
                canEdit: () => true,
              ),
              'insertColumn' => await commands.insertColumn(
                editor,
                table,
                index,
                canEdit: () => true,
              ),
              _ => await commands.deleteColumn(
                editor,
                table,
                index,
                canEdit: () => true,
              ),
            };
            expect(
              result,
              DocumentSimpleTableEditResult.applied,
              reason: '$rows x $columns $action $index',
            );
            if (isRow) {
              if (inserting) {
                expected.insert(index, List.filled(columns, ''));
              } else {
                expected.removeAt(index);
              }
            } else {
              for (final line in expected) {
                if (inserting) {
                  line.insert(index, '');
                } else {
                  line.removeAt(index);
                }
              }
            }
            expect(
              table.children
                  .map(
                    (line) => line.children
                        .map(
                          (cell) => cell.children.single.delta!.toPlainText(),
                        )
                        .toList(),
                  )
                  .toList(),
              expected,
            );
            final selectedAxis = isRow ? selectedRow : selectedColumn;
            final deletedSelected = !inserting && selectedAxis == index;
            final expectedAxis = inserting
                ? selectedAxis + (selectedAxis >= index ? 1 : 0)
                : deletedSelected
                ? (index < length - 1 ? index : index - 1)
                : selectedAxis - (selectedAxis > index ? 1 : 0);
            final nextRow = isRow ? expectedAxis : selectedRow;
            final nextColumn = isRow ? selectedColumn : expectedAxis;
            expect(editor.selection!.start.path, [1, nextRow, nextColumn, 0]);
            expect(editor.selection!.start.offset, deletedSelected ? 0 : 1);
            final after = jsonEncode(editor.document.toJson());
            editor.undoManager.undo();
            await tester.pump();
            expect(jsonEncode(editor.document.toJson()), before);
            editor.undoManager.redo();
            await tester.pump();
            expect(jsonEncode(editor.document.toJson()), after);
            editor.dispose();
          }
        }
      }
    }
  });

  test(
    'invalid, stale or minimum-size edits do not change the document',
    () async {
      final table = createDocumentSimpleTable(rows: 1, columns: 1);
      fill(table);
      final editor = editorFor(table);
      selectCell(editor, [1], 0, 0);
      final before = jsonEncode(editor.document.toJson());
      expect(
        await commands.deleteRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.minimumSize,
      );
      expect(
        await commands.deleteColumn(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.minimumSize,
      );
      expect(
        await commands.insertRow(editor, table, -1, canEdit: () => true),
        DocumentSimpleTableEditResult.invalidIndex,
      );
      expect(
        await commands.insertColumn(editor, table, 2, canEdit: () => true),
        DocumentSimpleTableEditResult.invalidIndex,
      );
      expect(
        await commands.insertRow(editor, table, 0, canEdit: () => false),
        DocumentSimpleTableEditResult.staleContext,
      );
      expect(
        await commands.insertRow(
          editor,
          table,
          0,
          canEdit: () {
            editor.editable = false;
            return true;
          },
        ),
        DocumentSimpleTableEditResult.staleContext,
      );
      editor.editable = true;
      editor.selection = af.Selection.single(
        path: [1, 0, 0, 0],
        startOffset: 0,
        endOffset: 1,
      );
      expect(
        await commands.insertRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.unsupportedSelection,
      );
      editor.selection = af.Selection.collapsed(
        af.Position(path: [0], offset: 1),
      );
      expect(
        await commands.insertRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.unsupportedSelection,
      );
      selectCell(editor, [1], 0, 0);
      editor.editable = false;
      expect(
        await commands.insertRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.staleContext,
      );
      expect(jsonEncode(editor.document.toJson()), before);
      expect(editor.undoManager.undoStack.isEmpty, isTrue);
      editor.dispose();
    },
  );

  test(
    'malformed grids and unknown indexed metadata never mutate the table',
    () async {
      final table = createDocumentSimpleTable();
      fill(table);
      table.updateAttributes({
        'future_row_rules': {'0': 'keep'},
      });
      final editor = editorFor(table);
      selectCell(editor, [1], 0, 0);
      final before = jsonEncode(editor.document.toJson());
      expect(inspectDocumentSimpleTable(table), isNull);
      expect(
        await commands.insertRow(editor, table, 1, canEdit: () => true),
        DocumentSimpleTableEditResult.invalidTable,
      );
      expect(jsonEncode(editor.document.toJson()), before);
      editor.dispose();

      final broken = createDocumentSimpleTable();
      broken.children.last.children.last.unlink();
      expect(inspectDocumentSimpleTable(broken), isNull);
      broken.dispose();
      final wrongIndex = createDocumentSimpleTable();
      wrongIndex.updateAttributes({
        DocumentSimpleTableKeys.columnWidths: {'2': 100},
      });
      expect(inspectDocumentSimpleTable(wrongIndex), isNull);
      wrongIndex.dispose();
    },
  );

  testWidgets('deletion never selects a potentially hidden descendant', (
    tester,
  ) async {
    final table = createDocumentSimpleTable(rows: 2, columns: 1);
    fill(table);
    final destination = table.children[1].children.single;
    destination.children.single.unlink();
    destination.insert(
      af.Node(
        type: 'future_container',
        children: [
          documentToggleNode(
            collapsed: true,
            delta: af.Delta()..insert('标题'),
            children: [af.paragraphNode(text: '隐藏内容')],
          ),
        ],
      ),
    );
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.unsupportedSelection,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
    editor.dispose();
  });

  test('unknown text block types cannot become the active cell', () async {
    final table = createDocumentSimpleTable(rows: 2, columns: 1);
    fill(table);
    final destination = table.children[1].children.single;
    destination.children.single.unlink();
    destination.insert(
      af.Node(
        type: 'future_text',
        attributes: {
          af.blockComponentDelta: (af.Delta()..insert('future')).toJson(),
        },
      ),
    );
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.unsupportedSelection,
    );
    selectCell(editor, [1], 1, 0);
    expect(
      await commands.insertRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.unsupportedSelection,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
    editor.dispose();
  });

  testWidgets('deletion may select the visible title of a collapsed toggle', (
    tester,
  ) async {
    final table = createDocumentSimpleTable(rows: 2, columns: 1);
    fill(table);
    final destination = table.children[1].children.single;
    destination.children.single.unlink();
    final collapsed = documentToggleNode(
      collapsed: true,
      delta: af.Delta()..insert('标题'),
      children: [af.paragraphNode(text: '隐藏内容')],
    );
    destination.insert(collapsed);
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(editor.selection!.start.path, [1, 0, 0, 0]);
    expect(editor.selection!.start.offset, 0);
    expect(collapsed.children.single.delta!.toPlainText(), '隐藏内容');
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), before);
    editor.dispose();
  });

  testWidgets('a table inside a toggle preserves its parent and siblings', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    final toggle = documentToggleNode(
      delta: af.Delta()..insert('group'),
      children: [
        af.paragraphNode(text: 'first'),
        table,
        af.paragraphNode(text: 'last'),
      ],
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [toggle])),
    );
    selectCell(editor, [0, 1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.insertColumn(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(toggle.children[1], same(table));
    expect(toggle.children.first.delta!.toPlainText(), 'first');
    expect(toggle.children.last.delta!.toPlainText(), 'last');
    expect(editor.selection!.start.path, [0, 1, 0, 1, 0]);
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), before);
    editor.dispose();
  });
}
