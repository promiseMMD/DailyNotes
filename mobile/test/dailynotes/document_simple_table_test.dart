import 'dart:async';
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

  test(
    'copy an axis captures plain text without changing the document',
    () async {
      final table = createDocumentSimpleTable();
      fill(table);
      final editor = editorFor(table);
      selectCell(editor, [1], 0, 0);
      final before = jsonEncode(editor.document.toJson());
      final written = <String>[];
      Future<void> write(String text) async => written.add(text);
      expect(
        await commands.copyAxisText(
          editor,
          table,
          0,
          row: true,
          canEdit: () => true,
          writeText: write,
        ),
        DocumentSimpleTableEditResult.applied,
      );
      expect(
        await commands.copyAxisText(
          editor,
          table,
          1,
          row: false,
          canEdit: () => true,
          writeText: write,
        ),
        DocumentSimpleTableEditResult.applied,
      );
      expect(written, ['0,0\n0,1', '0,1\n1,1']);
      expect(jsonEncode(editor.document.toJson()), before);
      expect(editor.undoManager.undoStack.isEmpty, isTrue);
      expect(
        await commands.copyAxisText(
          editor,
          table,
          0,
          row: true,
          canEdit: () => true,
          writeText: (_) async => throw StateError('clipboard unavailable'),
        ),
        DocumentSimpleTableEditResult.clipboardFailed,
      );
      expect(jsonEncode(editor.document.toJson()), before);
      expect(editor.undoManager.undoStack.isEmpty, isTrue);
      editor.dispose();
    },
  );

  testWidgets('an in-flight plain text copy cannot rewrite a later edit', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final waiting = Completer<void>();
    String? copied;
    final result = commands.copyAxisText(
      editor,
      table,
      0,
      row: true,
      canEdit: () => true,
      writeText: (text) {
        copied = text;
        return waiting.future;
      },
    );
    await editor.insertText(0, 'new ', path: [1, 0, 0, 0]);
    waiting.complete();
    expect(await result, DocumentSimpleTableEditResult.applied);
    expect(copied, '0,0\n0,1');
    expect(textNode(table, 0, 0).delta!.toPlainText(), 'new 0,0');
    editor.undoManager.undo();
    await tester.pump();
    expect(textNode(table, 0, 0).delta!.toPlainText(), '0,0');
    editor.dispose();
  });

  testWidgets('clear row and column preserve the grid and undo rich text', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    table.updateAttributes({
      DocumentSimpleTableKeys.headerRow: true,
      DocumentSimpleTableKeys.rowColors: {'0': 'red'},
      DocumentSimpleTableKeys.columnWidths: {'1': 180},
    });
    textNode(table, 0, 0).updateAttributes({af.blockComponentAlign: 'center'});
    textNode(table, 0, 1).updateAttributes({
      af.blockComponentDelta:
          (af.Delta()
                ..insert('中文😀', attributes: {'bold': true})
                ..insert('链接', attributes: {'href': 'https://example.com'}))
              .toJson(),
    });
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final original = jsonEncode(editor.document.toJson());

    expect(
      await commands.clearRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(textNode(table, 0, 0).delta!.toPlainText(), isEmpty);
    expect(textNode(table, 0, 1).delta!.toPlainText(), isEmpty);
    expect(textNode(table, 1, 0).delta!.toPlainText(), '1,0');
    expect(textNode(table, 0, 0).attributes[af.blockComponentAlign], 'center');
    expect(table.attributes[DocumentSimpleTableKeys.headerRow], isTrue);
    expect(table.attributes[DocumentSimpleTableKeys.rowColors], {'0': 'red'});
    expect(editor.selection!.start.path, [1, 0, 0, 0]);
    expect(editor.selection!.start.offset, 0);
    final cleared = jsonEncode(editor.document.toJson());
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), original);
    expect(editor.selection!.start.offset, 1);
    editor.undoManager.redo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), cleared);
    editor.undoManager.undo();
    await tester.pump();

    selectCell(editor, [1], 1, 1);
    expect(
      await commands.clearColumn(editor, table, 1, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(textNode(table, 0, 1).delta!.toPlainText(), isEmpty);
    expect(textNode(table, 1, 1).delta!.toPlainText(), isEmpty);
    expect(textNode(table, 1, 0).delta!.toPlainText(), '1,0');
    expect(table.attributes[DocumentSimpleTableKeys.columnWidths], {'1': 180});
    expect(editor.selection!.start.offset, 0);
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), original);
    expect(textNode(table, 1, 1).delta!.first.attributes?['bold'], true);
    editor.dispose();
  });

  testWidgets('clearing an axis is separate from preceding text input', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final original = jsonEncode(editor.document.toJson());
    await editor.insertText(1, 'new', path: [1, 0, 0, 0]);
    final afterTyping = jsonEncode(editor.document.toJson());
    expect(
      await commands.clearRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), afterTyping);
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), original);
    editor.dispose();
  });

  testWidgets('clear works on a 1 x 1 table and an empty clear adds no undo', (
    tester,
  ) async {
    final table = createDocumentSimpleTable(rows: 1, columns: 1);
    fill(table);
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final original = jsonEncode(editor.document.toJson());
    expect(
      await commands.clearColumn(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 1));
    expect(textNode(table, 0, 0).delta!.toPlainText(), isEmpty);
    final undoItem = editor.undoManager.undoStack.last;
    expect(
      await commands.clearRow(editor, table, 0, canEdit: () => true),
      DocumentSimpleTableEditResult.applied,
    );
    expect(editor.undoManager.undoStack.last, same(undoItem));
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), original);
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
    editor.dispose();
  });

  test(
    'clear rejects complex cells, stale state and unsupported selections',
    () async {
      final table = createDocumentSimpleTable();
      fill(table);
      table.children[0].children[1].insert(af.paragraphNode(text: 'extra'));
      final editor = editorFor(table);
      selectCell(editor, [1], 0, 0);
      final original = jsonEncode(editor.document.toJson());
      expect(
        await commands.clearRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.unsupportedContent,
      );
      expect(
        await commands.copyAxisText(
          editor,
          table,
          0,
          row: true,
          canEdit: () => true,
          writeText: (_) async => fail('complex data must not be copied'),
        ),
        DocumentSimpleTableEditResult.unsupportedContent,
      );
      expect(
        await commands.clearColumn(editor, table, 0, canEdit: () => false),
        DocumentSimpleTableEditResult.staleContext,
      );
      expect(
        await commands.clearRow(editor, table, 2, canEdit: () => true),
        DocumentSimpleTableEditResult.invalidIndex,
      );
      editor.selection = af.Selection.single(
        path: [1, 0, 0, 0],
        startOffset: 0,
        endOffset: 1,
      );
      expect(
        await commands.clearColumn(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.unsupportedSelection,
      );
      expect(jsonEncode(editor.document.toJson()), original);
      expect(editor.undoManager.undoStack, isEmpty);
      editor.dispose();
    },
  );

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

  testWidgets('headers preserve cell content and can be undone and redone', (
    tester,
  ) async {
    for (final row in [true, false]) {
      final table = createDocumentSimpleTable();
      fill(table);
      table.updateAttributes({
        DocumentSimpleTableKeys.rowColors: {'0': 'red', '1': 'blue'},
        DocumentSimpleTableKeys.columnColors: {'0': 'green', '1': 'yellow'},
        DocumentSimpleTableKeys.columnWidths: {'1': 180.0},
      });
      final editor = editorFor(table);
      selectCell(editor, [1], 0, 0);
      final before = jsonEncode(editor.document.toJson());
      final selection = editor.selection;
      final originalCell = textNode(table, 0, 0);
      final headerKey = row
          ? DocumentSimpleTableKeys.headerRow
          : DocumentSimpleTableKeys.headerColumn;
      final colorKey = row
          ? DocumentSimpleTableKeys.rowColors
          : DocumentSimpleTableKeys.columnColors;
      final otherColorKey = row
          ? DocumentSimpleTableKeys.columnColors
          : DocumentSimpleTableKeys.rowColors;
      final otherColors = table.attributes[otherColorKey];
      expect(
        await commands.setHeader(
          editor,
          table,
          row: row,
          enabled: true,
          canEdit: () => true,
        ),
        DocumentSimpleTableEditResult.applied,
      );
      expect(table.attributes[headerKey], isTrue);
      expect((table.attributes[colorKey] as Map).containsKey('0'), isFalse);
      expect((table.attributes[colorKey] as Map).containsKey('1'), isTrue);
      expect(table.attributes[otherColorKey], otherColors);
      expect(textNode(table, 0, 0), same(originalCell));
      expect(originalCell.delta!.first.attributes?['bold'], isTrue);
      expect(editor.selection, selection);
      final enabledDocument = jsonEncode(editor.document.toJson());
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), before);
      editor.undoManager.redo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), enabledDocument);

      expect(
        await commands.setHeader(
          editor,
          table,
          row: row,
          enabled: false,
          canEdit: () => true,
        ),
        DocumentSimpleTableEditResult.applied,
      );
      expect(table.attributes[headerKey], isFalse);
      editor.undoManager.undo();
      await tester.pump();
      expect(jsonEncode(editor.document.toJson()), enabledDocument);
      editor.dispose();
    }
  });

  test('header changes reject stale or unsupported contexts', () async {
    final table = createDocumentSimpleTable();
    fill(table);
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.setHeader(
        editor,
        table,
        row: true,
        enabled: true,
        canEdit: () => false,
      ),
      DocumentSimpleTableEditResult.staleContext,
    );
    editor.selection = af.Selection.single(
      path: [1, 0, 0, 0],
      startOffset: 0,
      endOffset: 1,
    );
    expect(
      await commands.setHeader(
        editor,
        table,
        row: true,
        enabled: true,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.unsupportedSelection,
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0], offset: 0),
    );
    expect(
      await commands.setHeader(
        editor,
        table,
        row: false,
        enabled: true,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.unsupportedSelection,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack, isEmpty);
    editor.dispose();
  });

  testWidgets(
    'duplicating an axis copies text and indexed styles independently',
    (tester) async {
      for (final row in [true, false]) {
        final table = createDocumentSimpleTable(rows: 2, columns: 3);
        fill(table);
        textNode(table, 0, 0).updateAttributes({
          af.blockComponentDelta:
              (af.Delta()..insert(
                    '0,0',
                    attributes: {
                      'bold': true,
                      'italic': true,
                      'href': 'https://example.com',
                    },
                  ))
                  .toJson(),
          af.blockComponentAlign: 'center',
          af.blockComponentTextDirection: af.blockComponentTextDirectionRTL,
        });
        table.updateAttributes({
          DocumentSimpleTableKeys.rowColors: {'0': 'red', '1': 'blue'},
          DocumentSimpleTableKeys.rowBold: {'0': true},
          DocumentSimpleTableKeys.columnColors: {'0': 'green', '1': 'yellow'},
          DocumentSimpleTableKeys.columnWidths: {'0': 120.0, '1': 180.0},
        });
        final editor = editorFor(table);
        selectCell(editor, [1], 0, 0);
        final selection = editor.selection;
        final before = jsonEncode(editor.document.toJson());
        final source = textNode(table, 0, 0);
        final result = row
            ? await commands.duplicateRow(editor, table, 0, canEdit: () => true)
            : await commands.duplicateColumn(
                editor,
                table,
                0,
                canEdit: () => true,
              );
        expect(result, DocumentSimpleTableEditResult.applied);
        final copy = textNode(table, row ? 1 : 0, row ? 0 : 1);
        expect(copy, isNot(same(source)));
        expect(jsonEncode(copy.toJson()), jsonEncode(source.toJson()));
        expect(editor.selection, selection);
        if (row) {
          expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
          expect(table.attributes[DocumentSimpleTableKeys.rowColors], {
            '0': 'red',
            '1': 'red',
            '2': 'blue',
          });
          expect(table.attributes[DocumentSimpleTableKeys.rowBold], {
            '0': true,
            '1': true,
          });
        } else {
          expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 4));
          expect(table.attributes[DocumentSimpleTableKeys.columnColors], {
            '0': 'green',
            '1': 'green',
            '2': 'yellow',
          });
          expect(table.attributes[DocumentSimpleTableKeys.columnWidths], {
            '0': 120.0,
            '1': 120.0,
            '2': 180.0,
          });
        }
        final duplicated = jsonEncode(editor.document.toJson());
        final transaction = editor.transaction..insertText(copy, 0, 'new ');
        await editor.apply(transaction, skipHistoryDebounce: true);
        expect(copy.delta!.toPlainText(), 'new 0,0');
        expect(source.delta!.toPlainText(), '0,0');
        editor.undoManager.undo();
        await tester.pump();
        expect(jsonEncode(editor.document.toJson()), duplicated);
        editor.undoManager.undo();
        await tester.pump();
        expect(jsonEncode(editor.document.toJson()), before);
        editor.undoManager.redo();
        await tester.pump();
        expect(jsonEncode(editor.document.toJson()), duplicated);
        editor.dispose();
      }
    },
  );

  testWidgets('duplicating before the caret keeps it on the same cell', (
    tester,
  ) async {
    for (final row in [true, false]) {
      final table = createDocumentSimpleTable(rows: 2, columns: 3);
      fill(table);
      final editor = editorFor(table);
      selectCell(editor, [1], 1, 2);
      final selected = textNode(table, 1, 2);
      final result = row
          ? await commands.duplicateRow(editor, table, 0, canEdit: () => true)
          : await commands.duplicateColumn(
              editor,
              table,
              0,
              canEdit: () => true,
            );
      expect(result, DocumentSimpleTableEditResult.applied);
      expect(editor.selection!.start.path, row ? [1, 2, 2, 0] : [1, 1, 3, 0]);
      expect(editor.selection!.start.offset, 1);
      expect(
        editor.document.nodeAtPath(editor.selection!.start.path),
        same(selected),
      );
      editor.undoManager.undo();
      await tester.pump();
      expect(editor.selection!.start.path, [1, 1, 2, 0]);
      editor.dispose();
    }
  });

  test(
    'duplicating rejects unsupported content, stale targets and bad indexes',
    () async {
      for (final row in [true, false]) {
        final table = createDocumentSimpleTable();
        fill(table);
        final cell = table.children[1].children[1];
        cell.insert(af.paragraphNode(text: 'extra block'));
        final editor = editorFor(table);
        selectCell(editor, [1], 0, 0);
        final before = jsonEncode(editor.document.toJson());
        final duplicate = row
            ? commands.duplicateRow
            : commands.duplicateColumn;
        expect(
          await duplicate(editor, table, 1, canEdit: () => true),
          DocumentSimpleTableEditResult.unsupportedContent,
        );
        expect(
          await duplicate(editor, table, -1, canEdit: () => true),
          DocumentSimpleTableEditResult.invalidIndex,
        );
        expect(
          await duplicate(editor, table, 0, canEdit: () => false),
          DocumentSimpleTableEditResult.staleContext,
        );
        expect(jsonEncode(editor.document.toJson()), before);
        expect(editor.undoManager.undoStack, isEmpty);
        editor.dispose();
      }
    },
  );

  test('duplicating never rewrites unknown cell data', () async {
    for (final kind in ['cell', 'paragraph', 'delta']) {
      for (final row in [true, false]) {
        final table = createDocumentSimpleTable();
        fill(table);
        final cell = table.children[1].children[1];
        final paragraph = cell.children.single;
        switch (kind) {
          case 'cell':
            cell.updateAttributes({'future_cell_setting': true});
          case 'paragraph':
            paragraph.updateAttributes({'future_block_setting': true});
          case 'delta':
            paragraph.updateAttributes({
              af.blockComponentDelta: [
                {'insert': '1,1', 'future_field': true},
              ],
            });
        }
        final editor = editorFor(table);
        selectCell(editor, [1], 0, 0);
        final before = jsonEncode(editor.document.toJson());
        final result = row
            ? await commands.duplicateRow(editor, table, 1, canEdit: () => true)
            : await commands.duplicateColumn(
                editor,
                table,
                1,
                canEdit: () => true,
              );
        expect(
          result,
          DocumentSimpleTableEditResult.unsupportedContent,
          reason: kind,
        );
        expect(jsonEncode(editor.document.toJson()), before, reason: kind);
        expect(editor.undoManager.undoStack, isEmpty);
        editor.dispose();
      }
    }
  });

  test(
    'table insertion and duplication respect the whole document node limit',
    () async {
      final table = createDocumentSimpleTable();
      const count = 3987;
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(
            children: [
              ...List.generate(count, (_) => af.paragraphNode()),
              table,
            ],
          ),
        ),
      );
      editor.selection = af.Selection.collapsed(
        af.Position(path: [count, 0, 0, 0]),
      );
      expect(
        await commands.duplicateRow(editor, table, 0, canEdit: () => true),
        DocumentSimpleTableEditResult.tooLarge,
      );
      expect(
        await commands.insertColumn(editor, table, 2, canEdit: () => true),
        DocumentSimpleTableEditResult.tooLarge,
      );
      expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
      expect(editor.undoManager.undoStack, isEmpty);
      editor.dispose();
    },
  );

  testWidgets('whole-table deletion requires confirmation and restores data', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    table.updateAttributes({
      DocumentSimpleTableKeys.headerRow: true,
      DocumentSimpleTableKeys.rowColors: {'1': 'blue'},
      DocumentSimpleTableKeys.columnWidths: {'0': 120.0},
    });
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteTable(
        editor,
        table,
        confirmed: false,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.confirmationRequired,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack, isEmpty);
    expect(
      await commands.deleteTable(
        editor,
        table,
        confirmed: true,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.applied,
    );
    expect(editor.document.root.children, hasLength(2));
    expect(editor.document.root.children[0].delta!.toPlainText(), 'before');
    expect(editor.document.root.children[1].delta!.toPlainText(), 'after');
    expect(editor.selection!.start.path, [1]);
    expect(editor.selection!.start.offset, 0);
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.selection!.start.path, [1, 0, 0, 0]);
    editor.undoManager.redo();
    await tester.pump();
    expect(editor.document.root.children, hasLength(2));
    expect(editor.document.root.children[1].delta!.toPlainText(), 'after');
    editor.dispose();
  });

  testWidgets('deleting the only table leaves an editable empty paragraph', (
    tester,
  ) async {
    final table = createDocumentSimpleTable();
    fill(table);
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [table])),
    );
    selectCell(editor, [0], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteTable(
        editor,
        table,
        confirmed: true,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.applied,
    );
    final remaining = editor.document.root.children.single;
    expect(remaining.type, af.ParagraphBlockKeys.type);
    expect(remaining.delta!.toPlainText(), isEmpty);
    expect(editor.selection!.start.path, [0]);
    editor.undoManager.undo();
    await tester.pump();
    expect(jsonEncode(editor.document.toJson()), before);
    editor.undoManager.redo();
    await tester.pump();
    expect(
      editor.document.root.children.single.type,
      af.ParagraphBlockKeys.type,
    );
    editor.dispose();
  });

  test('whole-table deletion rejects stale or complex content', () async {
    final table = createDocumentSimpleTable();
    fill(table);
    table.children[1].children[1].insert(af.paragraphNode(text: 'extra'));
    final editor = editorFor(table);
    selectCell(editor, [1], 0, 0);
    final before = jsonEncode(editor.document.toJson());
    expect(
      await commands.deleteTable(
        editor,
        table,
        confirmed: true,
        canEdit: () => false,
      ),
      DocumentSimpleTableEditResult.staleContext,
    );
    expect(
      await commands.deleteTable(
        editor,
        table,
        confirmed: true,
        canEdit: () => true,
      ),
      DocumentSimpleTableEditResult.unsupportedContent,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack, isEmpty);
    editor.dispose();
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
