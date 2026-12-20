import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';

import '../editor/document_callout_model.dart';
import '../editor/document_code_model.dart';
import '../editor/document_equation_model.dart';
import '../editor/document_limits.dart';
import '../editor/document_simple_table.dart';
import '../editor/document_text_safety.dart';
import '../editor/document_toggle_model.dart';

// The editor's legacy table renderer assumes a rectangular grid, exactly one
// rendered child per cell and usable dimensions. Reject malformed tables
// before building or editing them; the caller retains the original bytes.
void _validateLegacyTable(Object? rawData, Object? rawChildren) {
  if (rawData is! Map || rawChildren is! List) {
    throw const FormatException('unsupported_table');
  }
  final rows = rawData[TableBlockKeys.rowsLen];
  final columns = rawData[TableBlockKeys.colsLen];
  if (rows is! int ||
      columns is! int ||
      rows < 1 ||
      columns < 1 ||
      rawChildren.length != rows * columns) {
    throw const FormatException('unsupported_table_shape');
  }
  bool validDimension(Object? value, {bool allowZero = false}) {
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    return number != null &&
        number.isFinite &&
        (allowZero ? number >= 0 : number > 0);
  }

  // The renderer uses these defaults while materializing and adding cells.
  if (!validDimension(rawData[TableBlockKeys.colDefaultWidth]) ||
      !validDimension(rawData[TableBlockKeys.rowDefaultHeight])) {
    throw const FormatException('unsupported_table_dimension');
  }
  for (final (key, allowZero) in [
    (TableBlockKeys.colDefaultWidth, false),
    (TableBlockKeys.rowDefaultHeight, false),
    (TableBlockKeys.colMinimumWidth, true),
    (TableBlockKeys.borderWidth, true),
    (TableBlockKeys.colsHeight, true),
  ]) {
    if (rawData.containsKey(key) &&
        !validDimension(rawData[key], allowZero: allowZero)) {
      throw const FormatException('unsupported_table_dimension');
    }
  }
  final seen = <int>{};
  for (final cell in rawChildren) {
    if (cell is! Map ||
        cell['type'] != TableCellBlockKeys.type ||
        cell['data'] is! Map ||
        cell['children'] is! List ||
        (cell['children'] as List).length != 1) {
      throw const FormatException('unsupported_table_cell');
    }
    final data = cell['data'] as Map;
    final row = data[TableCellBlockKeys.rowPosition];
    final column = data[TableCellBlockKeys.colPosition];
    if (row is! int ||
        column is! int ||
        row < 0 ||
        row >= rows ||
        column < 0 ||
        column >= columns ||
        !seen.add(row * columns + column)) {
      throw const FormatException('unsupported_table_position');
    }
    for (final (key, fallback) in [
      (TableCellBlockKeys.height, TableBlockKeys.rowDefaultHeight),
      (TableCellBlockKeys.width, TableBlockKeys.colDefaultWidth),
    ]) {
      if (!validDimension(
        data.containsKey(key) ? data[key] : rawData[fallback],
      )) {
        throw const FormatException('unsupported_table_dimension');
      }
    }
    for (final key in [
      TableCellBlockKeys.colBackgroundColor,
      TableCellBlockKeys.rowBackgroundColor,
    ]) {
      if (data[key] != null && data[key] is! String) {
        throw const FormatException('unsupported_table_color');
      }
    }
  }
}

/// Accept only the top-level 2 x 2 note grid and its rectangular expansions.
/// Never rebuild a table from preview text or from legacy coordinates.
/// Check raw fields before the SDK has a chance to drop them.
void _validateNoteTable(Map<String, dynamic> table) {
  Never invalid() => throw const FormatException('unsupported_note_table');

  List children(Object? node, String type, int count) {
    if (node is! Map ||
        node['type'] != type ||
        node.length != 2 ||
        node['children'] is! List ||
        (node['children'] as List).length != count) {
      invalid();
    }
    return node['children'] as List;
  }

  final data = table['data'];
  final rows = table['children'];
  if (data is! Map ||
      data.length != 2 ||
      data[DocumentSimpleTableKeys.headerRow] != false ||
      data[DocumentSimpleTableKeys.headerColumn] != false ||
      rows is! List ||
      rows.length < 2 ||
      rows.first is! Map ||
      rows.first['children'] is! List) {
    invalid();
  }
  final columns = (rows.first['children'] as List).length;
  if (columns < 2) invalid();
  for (final row in rows) {
    for (final cell in children(row, DocumentSimpleTableKeys.row, columns)) {
      final paragraph = children(cell, DocumentSimpleTableKeys.cell, 1).single;
      if (paragraph is! Map ||
          paragraph.length != 2 ||
          paragraph['type'] != ParagraphBlockKeys.type ||
          paragraph['data'] is! Map ||
          (paragraph['data'] as Map).length != 1) {
        invalid();
      }
      final delta = paragraph['data'][blockComponentDelta];
      if (delta is! List) invalid();
      for (final op in delta) {
        if (op is! Map ||
            op.keys.any((k) => k != 'insert' && k != 'attributes')) {
          invalid();
        }
        final text = op['insert'];
        if (text is! String ||
            !isWellFormedDocumentText(text) ||
            text.contains(RegExp(r'[\r\n\u2028\u2029]'))) {
          invalid();
        }
        if (!op.containsKey('attributes')) continue;
        final styles = op['attributes'];
        if (styles is! Map) invalid();
        for (final style in styles.entries) {
          if (style.key == AppFlowyRichTextKeys.backgroundColor) {
            if (style.value != '0x60ffce00') invalid();
          } else if (style.value is! bool ||
              !const {
                'bold',
                'italic',
                'underline',
                'strikethrough',
                'code',
              }.contains(style.key)) {
            invalid();
          }
        }
      }
    }
  }
}

/// Reject structures the current editor would ignore or cannot render.
/// The caller keeps the original serialized bytes for recovery.
Map<String, dynamic> validateRichDocument(String raw) =>
    _validateRichDocument(raw, null);

/// Only ordinary notes have renderers and save paths for grids and equations.
/// The stored text is checked against the entire native document, never
/// used to reconstruct it.
Map<String, dynamic> validateRichNoteDocument(String raw, String plainText) =>
    _validateRichDocument(raw, plainText);

Map<String, dynamic> _validateRichDocument(String raw, String? noteText) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> ||
      decoded.length != 1 ||
      decoded['document'] is! Map<String, dynamic>) {
    throw const FormatException('unsupported_document');
  }
  final root = decoded['document'] as Map<String, dynamic>;
  final children = root['children'];
  final structuredNote =
      noteText != null &&
      root['type'] == PageBlockKeys.type &&
      children is List &&
      children.any(
        (child) =>
            child is Map &&
            (child['type'] == DocumentSimpleTableKeys.type ||
                child['type'] == DocumentEquation.type),
      );
  if (structuredNote) {
    DocumentLimits.checkStructuredNote(decoded, serialized: raw);
  }

  void validateNode(
    Object? value, {
    String? parentType,
    bool topLevel = false,
  }) {
    if (value is! Map<String, dynamic> ||
        value.keys.any(
          (key) => !const {'type', 'data', 'children'}.contains(key),
        )) {
      throw const FormatException('unsupported_node_fields');
    }
    final type = value['type'];
    if (structuredNote && topLevel && type == DocumentEquation.type) {
      if (value.length != 2 || !DocumentEquation.supports(value['data'])) {
        throw const FormatException('unsupported_note_equation');
      }
      return;
    }
    if (structuredNote && topLevel && type == DocumentSimpleTableKeys.type) {
      _validateNoteTable(value);
      return;
    }
    if (type is! String ||
        (!standardBlockComponentBuilderMap.containsKey(type) &&
            type != DocumentToggleKeys.type &&
            type != DocumentCalloutKeys.type &&
            type != DocumentCodeKeys.type)) {
      throw const FormatException('unsupported_node_type');
    }
    if (value.containsKey('data') && value['data'] is! Map) {
      throw const FormatException('unsupported_node_data');
    }
    // Delta.fromJson silently ignores unknown operations and unknown fields
    // in otherwise valid operations. Editing that node serializes the parsed
    // delta again, permanently dropping them. Keep unsupported data outside
    // the editable path instead of letting an unrelated edit overwrite it.
    final data = value['data'];
    if (type == DocumentCalloutKeys.type &&
        (parentType == null ||
            !isSupportedCalloutData(data) ||
            (value['children'] is List &&
                (value['children'] as List).isNotEmpty))) {
      throw const FormatException('unsupported_callout_block');
    }
    if (type == DocumentCodeKeys.type &&
        (data is! Map ||
            data[DocumentCodeKeys.delta] is! List ||
            data.keys.any(
              (key) =>
                  key != DocumentCodeKeys.delta &&
                  key != DocumentCodeKeys.language,
            ) ||
            (data[DocumentCodeKeys.language] != null &&
                data[DocumentCodeKeys.language] is! String) ||
            (value['children'] is List &&
                (value['children'] as List).isNotEmpty))) {
      throw const FormatException('unsupported_code_block');
    }
    if (type == TableBlockKeys.type) {
      _validateLegacyTable(data, value['children']);
    } else if (type == TableCellBlockKeys.type &&
        parentType != TableBlockKeys.type) {
      throw const FormatException('unsupported_table_cell_parent');
    }
    if (type == DocumentToggleKeys.type &&
        (data is! Map ||
            data['delta'] is! List ||
            (data.containsKey(DocumentToggleKeys.collapsed) &&
                data[DocumentToggleKeys.collapsed] is! bool) ||
            (data.containsKey(DocumentToggleKeys.level) &&
                (data[DocumentToggleKeys.level] is! int ||
                    data[DocumentToggleKeys.level] < 1 ||
                    data[DocumentToggleKeys.level] > 6)))) {
      throw const FormatException('unsupported_toggle');
    }
    if (data is Map && data.containsKey('delta')) {
      final delta = data['delta'];
      if (delta is! List) {
        throw const FormatException('unsupported_delta');
      }
      for (final operation in delta) {
        if (operation is! Map ||
            operation['insert'] is! String ||
            operation.keys.any(
              (key) => key != 'insert' && key != 'attributes',
            ) ||
            (operation['attributes'] != null &&
                operation['attributes'] is! Map)) {
          throw const FormatException('unsupported_delta_operation');
        }
        if ((type == DocumentCodeKeys.type ||
                type == DocumentCalloutKeys.type) &&
            !isWellFormedDocumentText(operation['insert'] as String)) {
          throw FormatException('unsupported_${type}_text');
        }
      }
    }
    if (value.containsKey('children')) {
      final children = value['children'];
      if (children is! List) {
        throw const FormatException('unsupported_children');
      }
      for (final child in children) {
        validateNode(child, parentType: type, topLevel: identical(value, root));
      }
    }
  }

  validateNode(root);
  if (structuredNote) {
    // Match the editor's pre-order text projection, including empty cells,
    // without constructing a second live editor document on every save.
    final lines = <String>[];
    void collect(Map node) {
      if (node['type'] == DocumentEquation.type) {
        lines.add(node['data'][DocumentEquation.formula] as String);
        return;
      }
      final delta = node['data']?[blockComponentDelta];
      if (delta is List) {
        lines.add(delta.map((op) => op['insert'] as String).join());
      }
      for (final child in node['children'] ?? const []) {
        collect(child as Map);
      }
    }

    collect(root);
    if (lines.join('\n') != noteText) {
      throw const FormatException('invalid_note_projection');
    }
  }
  return decoded;
}
