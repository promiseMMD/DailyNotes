import 'package:appflowy_editor/appflowy_editor.dart' as af;

import 'document_limits.dart';
import 'document_text_safety.dart';
import 'document_toggle_model.dart';

/// Notes support basic axis operations. Whole-table deletion, clipboard
/// export and header changes stay in the disposable preview.
enum DocumentTableMode {
  disabled,
  note,
  preview;

  bool get enabled => this != disabled;
}

/// Node and attribute names used by AppFlowy 0.15.1's simple table.
abstract final class DocumentSimpleTableKeys {
  static const type = 'simple_table';
  static const row = 'simple_table_row';
  static const cell = 'simple_table_cell';
  static const headerRow = 'enable_header_row';
  static const headerColumn = 'enable_header_column';
  static const rowColors = 'row_colors';
  static const columnColors = 'column_colors';
  static const rowAligns = 'row_aligns';
  static const columnAligns = 'column_aligns';
  static const rowBold = 'row_bold_attributes';
  static const columnBold = 'column_bold_attributes';
  static const rowTextColors = 'row_text_colors';
  static const columnTextColors = 'column_text_colors';
  static const columnWidths = 'column_widths';
  static const distributeWidths = 'distribute_column_widths_evenly';
}

const _rowMaps = {
  DocumentSimpleTableKeys.rowColors,
  DocumentSimpleTableKeys.rowAligns,
  DocumentSimpleTableKeys.rowBold,
  DocumentSimpleTableKeys.rowTextColors,
};
const _columnMaps = {
  DocumentSimpleTableKeys.columnColors,
  DocumentSimpleTableKeys.columnAligns,
  DocumentSimpleTableKeys.columnBold,
  DocumentSimpleTableKeys.columnTextColors,
  DocumentSimpleTableKeys.columnWidths,
};
const _boolKeys = {
  DocumentSimpleTableKeys.headerRow,
  DocumentSimpleTableKeys.headerColumn,
  DocumentSimpleTableKeys.distributeWidths,
};
const _focusableTextTypes = {
  af.ParagraphBlockKeys.type,
  af.HeadingBlockKeys.type,
  af.TodoListBlockKeys.type,
  af.BulletedListBlockKeys.type,
  af.NumberedListBlockKeys.type,
  af.QuoteBlockKeys.type,
  DocumentToggleKeys.type,
};

bool _fitsTableBudget(int rows, int columns) {
  const limit = DocumentLimits.maxNodes;
  if (rows < 1 || columns < 1 || rows > limit || columns > limit) return false;
  // Check before multiplying so pathological dimensions cannot overflow.
  return rows <= (limit - 1) ~/ (1 + 2 * columns);
}

af.Node _cell() =>
    af.Node(type: DocumentSimpleTableKeys.cell, children: [af.paragraphNode()]);

af.Node _row(int columns) => af.Node(
  type: DocumentSimpleTableKeys.row,
  children: List.generate(columns, (_) => _cell()),
);

/// Creates the same basic 2 x 2 table as AppFlowy's mobile insert menu.
/// The ordinary note editor and the disposable preview share this shape.
af.Node createDocumentSimpleTable({int rows = 2, int columns = 2}) {
  if (!_fitsTableBudget(rows, columns)) {
    throw ArgumentError('invalid_table_size');
  }
  return af.Node(
    type: DocumentSimpleTableKeys.type,
    attributes: {
      DocumentSimpleTableKeys.headerRow: false,
      DocumentSimpleTableKeys.headerColumn: false,
      DocumentSimpleTableKeys.columnColors: null,
      DocumentSimpleTableKeys.rowColors: null,
      DocumentSimpleTableKeys.columnAligns: null,
      DocumentSimpleTableKeys.rowAligns: null,
      DocumentSimpleTableKeys.columnWidths: null,
    },
    children: List.generate(rows, (_) => _row(columns)),
  );
}

typedef DocumentSimpleTableShape = ({int rows, int columns});

/// Inspects the complete grid and indexed metadata without changing nodes.
/// Unknown metadata is rejected for structural edits so that its meaning
/// cannot silently become attached to the wrong row or column.
DocumentSimpleTableShape? inspectDocumentSimpleTable(af.Node table) {
  if (table.type != DocumentSimpleTableKeys.type || table.children.isEmpty) {
    return null;
  }
  final rows = table.children;
  final columns = rows.first.children.length;
  if (columns == 0 ||
      rows.any(
        (row) =>
            row.type != DocumentSimpleTableKeys.row ||
            row.children.length != columns ||
            row.children.any(
              (cell) =>
                  cell.type != DocumentSimpleTableKeys.cell ||
                  cell.children.isEmpty,
            ),
      )) {
    return null;
  }
  final attrs = table.attributes;
  if (attrs.keys.any(
    (key) =>
        !_rowMaps.contains(key) &&
        !_columnMaps.contains(key) &&
        !_boolKeys.contains(key),
  )) {
    return null;
  }
  for (final key in _boolKeys) {
    if (attrs[key] != null && attrs[key] is! bool) return null;
  }
  for (final key in {..._rowMaps, ..._columnMaps}) {
    final value = attrs[key];
    if (value == null) continue;
    if (value is! Map) return null;
    final limit = _rowMaps.contains(key) ? rows.length : columns;
    for (final entry in value.entries) {
      final name = entry.key;
      if (name is! String) return null;
      final index = int.tryParse(name);
      if (index == null || index < 0 || index >= limit || '$index' != name) {
        return null;
      }
      final item = entry.value;
      if (key == DocumentSimpleTableKeys.rowBold ||
          key == DocumentSimpleTableKeys.columnBold) {
        if (item is! bool) return null;
      } else if (key == DocumentSimpleTableKeys.columnWidths) {
        if (item is! num || !item.isFinite || item <= 0) return null;
      } else if (key == DocumentSimpleTableKeys.rowAligns) {
        if (item is! String || !{'top', 'center', 'bottom'}.contains(item)) {
          return null;
        }
      } else if (key == DocumentSimpleTableKeys.columnAligns) {
        if (item is! String || !{'left', 'center', 'right'}.contains(item)) {
          return null;
        }
      } else if (item is! String) {
        return null;
      }
    }
  }
  return (rows: rows.length, columns: columns);
}

enum DocumentSimpleTableEditResult {
  applied,
  staleContext,
  invalidTable,
  invalidIndex,
  minimumSize,
  tooLarge,
  unsupportedContent,
  unsupportedSelection,
  confirmationRequired,
  clipboardFailed,
  commitUncertain,
}

/// Internal, synchronous-preflight table edits; not a user-facing entry.
/// Callers must verify route, focus, fold visibility and business-page state
/// through [canEdit]. Platform input not yet delivered is not covered by the
/// editor's IME state, so the UI must establish that safety before calling.
/// Notes also preflight the entire serialized document before a grid grows.
class DocumentSimpleTableEditor {
  const DocumentSimpleTableEditor({this.mode = DocumentTableMode.preview});

  final DocumentTableMode mode;

  Future<DocumentSimpleTableEditResult> insertRow(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _edit(editor, table, index, row: true, insert: true, canEdit: canEdit);

  Future<DocumentSimpleTableEditResult> deleteRow(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _edit(editor, table, index, row: true, insert: false, canEdit: canEdit);

  Future<DocumentSimpleTableEditResult> insertColumn(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _edit(editor, table, index, row: false, insert: true, canEdit: canEdit);

  Future<DocumentSimpleTableEditResult> deleteColumn(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) =>
      _edit(editor, table, index, row: false, insert: false, canEdit: canEdit);

  /// Duplicate the selected axis immediately after its source. Only the
  /// currently supported single-paragraph cells can be duplicated.
  Future<DocumentSimpleTableEditResult> duplicateRow(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _edit(
    editor,
    table,
    index + 1,
    row: true,
    insert: true,
    duplicateIndex: index,
    canEdit: canEdit,
  );

  Future<DocumentSimpleTableEditResult> duplicateColumn(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _edit(
    editor,
    table,
    index + 1,
    row: false,
    insert: true,
    duplicateIndex: index,
    canEdit: canEdit,
  );

  /// Copy the selected axis as plain text. This never clears or edits cells;
  /// AppFlowy's richer table clipboard format is not implemented yet.
  Future<DocumentSimpleTableEditResult> copyAxisText(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool row,
    required bool Function() canEdit,
    required Future<void> Function(String text) writeText,
  }) async {
    String text;
    try {
      if (editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table) ||
          !(editor.service.keyboardService?.isInputSettled ?? true) ||
          !canEdit() ||
          editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table)) {
        return DocumentSimpleTableEditResult.staleContext;
      }
      final shape = inspectDocumentSimpleTable(table);
      if (shape == null) return DocumentSimpleTableEditResult.invalidTable;
      final length = row ? shape.rows : shape.columns;
      if (index < 0 || index >= length) {
        return DocumentSimpleTableEditResult.invalidIndex;
      }
      if (!_canEditPlainAxis(table, index, row: row)) {
        return DocumentSimpleTableEditResult.unsupportedContent;
      }
      if (_selectionAfterEdit(
            editor,
            table,
            shape,
            shape.rows,
            row: true,
            insert: true,
          ) ==
          null) {
        return DocumentSimpleTableEditResult.unsupportedSelection;
      }
      final cells = row
          ? table.children[index].children
          : table.children.map((tableRow) => tableRow.children[index]);
      // AppFlowy 0.15.1's plain-text fallback joins cells with newlines.
      // Snapshot before the asynchronous platform call; there is no later
      // document mutation if the page, selection or table changes.
      text = cells
          .map((cell) => cell.children.single.delta!.toPlainText())
          .join('\n');
    } catch (_) {
      return DocumentSimpleTableEditResult.staleContext;
    }
    try {
      await writeText(text).timeout(const Duration(seconds: 10));
      return DocumentSimpleTableEditResult.applied;
    } catch (_) {
      return DocumentSimpleTableEditResult.clipboardFailed;
    }
  }

  /// Clear text without removing cells or their paragraph and table metadata.
  /// Only one ordinary paragraph per cell is supported; complex content
  /// must remain untouched until it can be restored completely by undo.
  Future<DocumentSimpleTableEditResult> clearRow(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _clearAxis(editor, table, index, row: true, canEdit: canEdit);

  Future<DocumentSimpleTableEditResult> clearColumn(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool Function() canEdit,
  }) => _clearAxis(editor, table, index, row: false, canEdit: canEdit);

  Future<DocumentSimpleTableEditResult> _clearAxis(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool row,
    required bool Function() canEdit,
  }) async {
    try {
      if (editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table) ||
          !(editor.service.keyboardService?.isInputSettled ?? true) ||
          !canEdit() ||
          editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table)) {
        return DocumentSimpleTableEditResult.staleContext;
      }
      final shape = inspectDocumentSimpleTable(table);
      if (shape == null) return DocumentSimpleTableEditResult.invalidTable;
      final length = row ? shape.rows : shape.columns;
      if (index < 0 || index >= length) {
        return DocumentSimpleTableEditResult.invalidIndex;
      }
      if (!_canEditPlainAxis(table, index, row: row)) {
        return DocumentSimpleTableEditResult.unsupportedContent;
      }
      // Validate the selection using the same strict checks as other table
      // actions. An insertion after the final row does not change its path.
      final selectedPosition = _selectionAfterEdit(
        editor,
        table,
        shape,
        shape.rows,
        row: true,
        insert: true,
      );
      if (selectedPosition == null) {
        return DocumentSimpleTableEditResult.unsupportedSelection;
      }
      final cells = row
          ? table.children[index].children
          : table.children.map((tableRow) => tableRow.children[index]);
      final transaction = editor.transaction;
      var changed = false;
      for (final cell in cells) {
        final paragraph = cell.children.single;
        final size = paragraph.delta!.length;
        if (size == 0) continue;
        transaction.deleteText(paragraph, 0, size);
        changed = true;
      }
      if (!changed) return DocumentSimpleTableEditResult.applied;
      final selectedIndex =
          selectedPosition.path[table.path.length + (row ? 0 : 1)];
      transaction.afterSelection = af.Selection.collapsed(
        selectedIndex == index
            ? selectedPosition.copyWith(offset: 0)
            : selectedPosition,
      );
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      try {
        await editor.apply(transaction, skipHistoryDebounce: true);
      } catch (_) {
        return DocumentSimpleTableEditResult.commitUncertain;
      }
      return DocumentSimpleTableEditResult.applied;
    } catch (_) {
      return DocumentSimpleTableEditResult.staleContext;
    }
  }

  /// Remove a complete preview table after the caller obtained explicit user
  /// confirmation. Keep the full node in the undo transaction and land on a
  /// visible neighboring text block, creating an empty paragraph if needed.
  Future<DocumentSimpleTableEditResult> deleteTable(
    af.EditorState editor,
    af.Node table, {
    required bool confirmed,
    required bool Function() canEdit,
  }) async {
    if (mode != DocumentTableMode.preview) {
      return DocumentSimpleTableEditResult.unsupportedContent;
    }
    if (!confirmed) return DocumentSimpleTableEditResult.confirmationRequired;
    try {
      if (editor.isDisposed ||
          !editor.editable ||
          !identical(table.parent, editor.document.root) ||
          !identical(editor.document.nodeAtPath(table.path), table) ||
          !(editor.service.keyboardService?.isInputSettled ?? true) ||
          !canEdit() ||
          editor.isDisposed ||
          !editor.editable ||
          !identical(table.parent, editor.document.root) ||
          !identical(editor.document.nodeAtPath(table.path), table)) {
        return DocumentSimpleTableEditResult.staleContext;
      }
      final shape = inspectDocumentSimpleTable(table);
      if (shape == null) return DocumentSimpleTableEditResult.invalidTable;
      final current = _selectionAfterEdit(
        editor,
        table,
        shape,
        shape.rows,
        row: true,
        insert: true,
      );
      if (current == null) {
        return DocumentSimpleTableEditResult.unsupportedSelection;
      }
      for (var index = 0; index < shape.rows; index++) {
        if (!_canEditPlainAxis(table, index, row: true)) {
          return DocumentSimpleTableEditResult.unsupportedContent;
        }
      }
      final siblings = editor.document.root.children;
      final index = table.path.last;
      af.Position? textPosition(af.Node node, int index, {required bool end}) {
        if (!_focusableTextTypes.contains(node.type)) return null;
        final delta = node.delta;
        if (delta == null || !isSafeDocumentTextRange(node, 0, delta.length)) {
          return null;
        }
        return af.Position(path: [index], offset: end ? delta.length : 0);
      }

      final following = index + 1 < siblings.length
          ? textPosition(siblings[index + 1], index, end: false)
          : null;
      final previous = index > 0
          ? textPosition(siblings[index - 1], index - 1, end: true)
          : null;
      final destination = following ?? previous;
      final transaction = editor.transaction;
      if (destination == null) {
        transaction.insertNode(table.path, af.paragraphNode(), deepCopy: false);
      }
      transaction
        ..deleteNode(table)
        ..afterSelection = af.Selection.collapsed(
          destination ?? af.Position(path: List.of(table.path)),
        );
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      try {
        await editor.apply(transaction, skipHistoryDebounce: true);
      } catch (_) {
        return DocumentSimpleTableEditResult.commitUncertain;
      }
      return DocumentSimpleTableEditResult.applied;
    } catch (_) {
      return DocumentSimpleTableEditResult.staleContext;
    }
  }

  /// Toggle the first row or column as a header. Like AppFlowy, enabling a
  /// header removes that axis's explicit first background color, so the
  /// standard header color becomes visible. Undo restores the old metadata.
  Future<DocumentSimpleTableEditResult> setHeader(
    af.EditorState editor,
    af.Node table, {
    required bool row,
    required bool enabled,
    required bool Function() canEdit,
  }) async {
    try {
      if (editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table) ||
          !(editor.service.keyboardService?.isInputSettled ?? true) ||
          !canEdit() ||
          editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table)) {
        return DocumentSimpleTableEditResult.staleContext;
      }
      final shape = inspectDocumentSimpleTable(table);
      if (shape == null) return DocumentSimpleTableEditResult.invalidTable;
      // An insertion at the end leaves the selected cell unchanged and uses
      // the same strict text/selection validation as structural table edits.
      final position = _selectionAfterEdit(
        editor,
        table,
        shape,
        shape.rows,
        row: true,
        insert: true,
      );
      if (position == null) {
        return DocumentSimpleTableEditResult.unsupportedSelection;
      }
      final attributes = table.attributes;
      final headerKey = row
          ? DocumentSimpleTableKeys.headerRow
          : DocumentSimpleTableKeys.headerColumn;
      final colorKey = row
          ? DocumentSimpleTableKeys.rowColors
          : DocumentSimpleTableKeys.columnColors;
      final colors = attributes[colorKey];
      final clearFirstColor =
          enabled && colors is Map && colors.containsKey('0');
      if ((attributes[headerKey] == true) == enabled && !clearFirstColor) {
        return DocumentSimpleTableEditResult.applied;
      }
      final changes = <String, dynamic>{headerKey: enabled};
      if (clearFirstColor) {
        changes[colorKey] = Map<String, dynamic>.from(colors)..remove('0');
      }
      final transaction = editor.transaction
        ..updateNode(table, changes)
        ..afterSelection = editor.selection;
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      try {
        await editor.apply(transaction, skipHistoryDebounce: true);
      } catch (_) {
        return DocumentSimpleTableEditResult.commitUncertain;
      }
      return DocumentSimpleTableEditResult.applied;
    } catch (_) {
      return DocumentSimpleTableEditResult.staleContext;
    }
  }

  // Only change the detached JSON tree. Check the same byte, node and
  // complexity bounds as persistence before touching live cells or undo.
  void _checkNoteExpansion(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool row,
    required int columns,
    required int? duplicateIndex,
  }) {
    final document = editor.document.toJson();
    final blocks = (document['document'] as Map)['children'] as List;
    final grid = blocks[table.path.single] as Map;
    final rows = grid['children'] as List;
    if (row) {
      // Count the real text and inline attributes of a duplicate. A blank
      // row of the same shape can fit when the actual copy cannot.
      final added = duplicateIndex == null
          ? _row(columns).toJson()
          : rows[duplicateIndex];
      grid['children'] = List.of(rows)..insert(index, added);
    } else {
      final blank = _cell().toJson();
      for (final entry in rows) {
        final cells = entry['children'] as List;
        entry['children'] = List.of(cells)
          ..insert(
            index,
            duplicateIndex == null ? blank : cells[duplicateIndex],
          );
      }
    }
    DocumentLimits.checkStructuredNote(document);
  }

  Future<DocumentSimpleTableEditResult> _edit(
    af.EditorState editor,
    af.Node table,
    int index, {
    required bool row,
    required bool insert,
    int? duplicateIndex,
    required bool Function() canEdit,
  }) async {
    try {
      if (editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table) ||
          !(editor.service.keyboardService?.isInputSettled ?? true) ||
          !canEdit() ||
          editor.isDisposed ||
          !editor.editable ||
          table.parent == null ||
          !identical(editor.document.nodeAtPath(table.path), table)) {
        return DocumentSimpleTableEditResult.staleContext;
      }
      final shape = inspectDocumentSimpleTable(table);
      if (shape == null) return DocumentSimpleTableEditResult.invalidTable;
      final length = row ? shape.rows : shape.columns;
      if (index < 0 || index > length || (!insert && index == length)) {
        return DocumentSimpleTableEditResult.invalidIndex;
      }
      if (duplicateIndex != null &&
          (!insert ||
              duplicateIndex < 0 ||
              duplicateIndex >= length ||
              index != duplicateIndex + 1)) {
        return DocumentSimpleTableEditResult.invalidIndex;
      }
      if (!insert && length == 1) {
        return DocumentSimpleTableEditResult.minimumSize;
      }
      if (insert) {
        final additionalNodes = row ? 1 + 2 * shape.columns : 2 * shape.rows;
        if (!_fitsTableBudget(
              shape.rows + (row ? 1 : 0),
              shape.columns + (row ? 0 : 1),
            ) ||
            !_fitsDocumentNodeBudget(editor.document.root, additionalNodes)) {
          return DocumentSimpleTableEditResult.tooLarge;
        }
      }
      if (duplicateIndex != null &&
          !_canEditPlainAxis(table, duplicateIndex, row: row)) {
        return DocumentSimpleTableEditResult.unsupportedContent;
      }
      final position = _selectionAfterEdit(
        editor,
        table,
        shape,
        index,
        row: row,
        insert: insert,
      );
      if (position == null) {
        return DocumentSimpleTableEditResult.unsupportedSelection;
      }
      if (mode == DocumentTableMode.note) {
        if (table.path.length != 1 ||
            (!insert && !_canEditPlainAxis(table, index, row: row))) {
          return DocumentSimpleTableEditResult.unsupportedContent;
        }
        try {
          if (insert) {
            _checkNoteExpansion(
              editor,
              table,
              index,
              row: row,
              columns: shape.columns,
              duplicateIndex: duplicateIndex,
            );
          }
        } on FormatException {
          return DocumentSimpleTableEditResult.tooLarge;
        }
      }
      final transaction = editor.transaction;
      if (row) {
        if (insert) {
          transaction.insertNode(
            [...table.path, index],
            duplicateIndex == null
                ? _row(shape.columns)
                : table.children[duplicateIndex].copyWith(),
            deepCopy: false,
          );
        } else {
          transaction.deleteNode(table.children[index]);
        }
      } else {
        for (final tableRow in table.children) {
          if (insert) {
            transaction.insertNode(
              [...tableRow.path, index],
              duplicateIndex == null
                  ? _cell()
                  : tableRow.children[duplicateIndex].copyWith(),
              deepCopy: false,
            );
          } else {
            transaction.deleteNode(tableRow.children[index]);
          }
        }
      }
      final changes = _reindexMetadata(table, index, row: row, insert: insert);
      if (duplicateIndex != null) {
        final original = table.attributes;
        for (final key in row ? _rowMaps : _columnMaps) {
          final source = original[key];
          final target = changes[key];
          if (source is Map &&
              target is Map<String, dynamic> &&
              source.containsKey('$duplicateIndex')) {
            target['$index'] = source['$duplicateIndex'];
          }
        }
      }
      if (changes.isNotEmpty) transaction.updateNode(table, changes);
      transaction.afterSelection = af.Selection.collapsed(position);
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      try {
        await editor.apply(transaction, skipHistoryDebounce: true);
      } catch (_) {
        return DocumentSimpleTableEditResult.commitUncertain;
      }
      return DocumentSimpleTableEditResult.applied;
    } catch (_) {
      return DocumentSimpleTableEditResult.staleContext;
    }
  }

  bool _canEditPlainAxis(af.Node table, int index, {required bool row}) {
    if (row && table.children[index].attributes.isNotEmpty) return false;
    final cells = row
        ? table.children[index].children
        : table.children.map((tableRow) => tableRow.children[index]);
    for (final cell in cells) {
      if (cell.attributes.isNotEmpty || cell.children.length != 1) return false;
      final paragraph = cell.children.single;
      if (paragraph.type != af.ParagraphBlockKeys.type ||
          paragraph.children.isNotEmpty ||
          paragraph.attributes.keys.any(
            (key) => !const {
              af.blockComponentDelta,
              af.blockComponentAlign,
              af.blockComponentBackgroundColor,
              af.blockComponentTextDirection,
            }.contains(key),
          )) {
        return false;
      }
      final delta = paragraph.delta;
      if (delta == null ||
          !isSafeDocumentTextRange(paragraph, 0, delta.length)) {
        return false;
      }
    }
    return true;
  }

  Map<String, dynamic> _reindexMetadata(
    af.Node table,
    int index, {
    required bool row,
    required bool insert,
  }) {
    final attrs = table.attributes;
    final changes = <String, dynamic>{};
    for (final key in row ? _rowMaps : _columnMaps) {
      final map = attrs[key];
      if (map is! Map) continue;
      final shifted = <String, dynamic>{};
      for (final entry in map.entries) {
        final oldIndex = int.parse(entry.key as String);
        if (!insert && oldIndex == index) continue;
        final next = insert
            ? (oldIndex >= index ? oldIndex + 1 : oldIndex)
            : (oldIndex > index ? oldIndex - 1 : oldIndex);
        shifted['$next'] = entry.value;
      }
      changes[key] = shifted;
    }
    return changes;
  }

  af.Position? _selectionAfterEdit(
    af.EditorState editor,
    af.Node table,
    DocumentSimpleTableShape shape,
    int index, {
    required bool row,
    required bool insert,
  }) {
    final selection = editor.selection;
    if (selection == null ||
        !selection.isCollapsed ||
        editor.selectionType == af.SelectionType.block) {
      return null;
    }
    final path = selection.start.path;
    final prefix = table.path;
    if (path.length < prefix.length + 3) return null;
    for (var i = 0; i < prefix.length; i++) {
      if (path[i] != prefix[i]) return null;
    }
    final oldRow = path[prefix.length];
    final oldColumn = path[prefix.length + 1];
    if (oldRow < 0 ||
        oldRow >= shape.rows ||
        oldColumn < 0 ||
        oldColumn >= shape.columns) {
      return null;
    }
    final selectedNode = editor.document.nodeAtPath(path);
    if (selectedNode == null ||
        !_focusableTextTypes.contains(selectedNode.type) ||
        !isSafeDocumentTextRange(
          selectedNode,
          selection.start.offset,
          selection.start.offset,
        )) {
      return null;
    }
    int adjusted(int old) =>
        insert ? (old >= index ? old + 1 : old) : (old > index ? old - 1 : old);
    final selectedIndex = row ? oldRow : oldColumn;
    if (!insert && selectedIndex == index) {
      final length = row ? shape.rows : shape.columns;
      final neighbor = index + 1 < length ? index + 1 : index - 1;
      final targetRow = row ? neighbor : oldRow;
      final targetColumn = row ? oldColumn : neighbor;
      af.Node? firstVisibleText(af.Node cell) {
        // A descendant of a nested toggle could be hidden. Only select a
        // direct text child, which is visible when the cell itself is visible.
        for (final child in cell.children) {
          if (_focusableTextTypes.contains(child.type) &&
              child.delta != null &&
              isSafeDocumentTextRange(child, 0, 0)) {
            return child;
          }
        }
        return null;
      }

      final target = firstVisibleText(
        table.children[targetRow].children[targetColumn],
      );
      if (target == null) return null;
      final nextPath = [...target.path];
      nextPath[prefix.length] = row ? adjusted(targetRow) : targetRow;
      nextPath[prefix.length + 1] = row ? targetColumn : adjusted(targetColumn);
      return af.Position(path: nextPath);
    }
    final nextPath = [...path];
    nextPath[prefix.length + (row ? 0 : 1)] = adjusted(selectedIndex);
    return selection.start.copyWith(path: nextPath);
  }
}

bool _fitsDocumentNodeBudget(af.Node root, int additionalNodes) {
  var remaining = DocumentLimits.maxNodes - additionalNodes;
  if (remaining < 1) return false;
  final pending = <af.Node>[root];
  while (pending.isNotEmpty) {
    final node = pending.removeLast();
    if (--remaining < 0) return false;
    pending.addAll(node.children);
  }
  return true;
}
