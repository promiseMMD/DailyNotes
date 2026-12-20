import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';

import '../editor/document_callout_model.dart';
import '../editor/document_code_model.dart';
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

/// Reject structures the current editor would ignore or cannot render.
/// The caller keeps the original serialized bytes for recovery.
Map<String, dynamic> validateRichDocument(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> ||
      decoded.length != 1 ||
      decoded['document'] is! Map<String, dynamic>) {
    throw const FormatException('unsupported_document');
  }
  void validateNode(Object? value, {String? parentType}) {
    if (value is! Map<String, dynamic> ||
        value.keys.any(
          (key) => !const {'type', 'data', 'children'}.contains(key),
        )) {
      throw const FormatException('unsupported_node_fields');
    }
    final type = value['type'];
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
        validateNode(child, parentType: type);
      }
    }
  }

  validateNode(decoded['document']);
  return decoded;
}
