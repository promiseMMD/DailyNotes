import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:mui/mui.dart';

import 'document_envelope.dart';
import 'document_simple_table.dart';
import 'document_simple_table_palette.dart';
import 'document_text_safety.dart';

/// An immutable, plain-text view of a narrowly supported simple table.
///
/// This is a preview only: parsing it does not authorize saving, importing or
/// editing the source document. In particular, it never removes unsupported
/// content to make a table appear valid.
class DocumentSimpleTablePreviewData {
  DocumentSimpleTablePreviewData._(
    List<List<String>> cells, {
    required this.headerRow,
    required this.headerColumn,
  }) : cells = List.unmodifiable(cells.map(List<String>.unmodifiable));

  final List<List<String>> cells;
  final bool headerRow;
  final bool headerColumn;
}

/// Reads the raw node before the SDK can discard unknown fields. Header rows
/// and columns are supported; other styles or complex cells are rejected
/// instead of being shown incompletely.
DocumentSimpleTablePreviewData? readPlainSimpleTablePreview(Object? value) {
  const headerKeys = {
    DocumentSimpleTableKeys.headerRow,
    DocumentSimpleTableKeys.headerColumn,
  };
  const mapKeys = {
    DocumentSimpleTableKeys.rowColors,
    DocumentSimpleTableKeys.columnColors,
    DocumentSimpleTableKeys.rowAligns,
    DocumentSimpleTableKeys.columnAligns,
    DocumentSimpleTableKeys.rowBold,
    DocumentSimpleTableKeys.columnBold,
    DocumentSimpleTableKeys.rowTextColors,
    DocumentSimpleTableKeys.columnTextColors,
    DocumentSimpleTableKeys.columnWidths,
  };

  bool validNode(Object? node, String type) =>
      node is Map &&
      node['type'] == type &&
      node.keys.every(
        (key) => const {'type', 'data', 'children'}.contains(key),
      ) &&
      (!node.containsKey('data') || node['data'] is Map) &&
      (!node.containsKey('children') || node['children'] is List);

  if (!validNode(value, DocumentSimpleTableKeys.type)) return null;
  final table = value! as Map;
  final data = table['data'] as Map? ?? const {};
  if (data.keys.any(
    (key) =>
        !headerKeys.contains(key) &&
        key != DocumentSimpleTableKeys.distributeWidths &&
        !mapKeys.contains(key),
  )) {
    return null;
  }
  for (final key in headerKeys) {
    if (data[key] != null && data[key] is! bool) return null;
  }
  if (data[DocumentSimpleTableKeys.distributeWidths] != null &&
      data[DocumentSimpleTableKeys.distributeWidths] != false) {
    return null;
  }
  for (final key in mapKeys) {
    final item = data[key];
    if (item != null && (item is! Map || item.isNotEmpty)) return null;
  }
  final rows = table['children'];
  if (rows is! List || rows.isEmpty) return null;
  final first = rows.first;
  if (!validNode(first, DocumentSimpleTableKeys.row)) return null;
  final firstCells = (first as Map)['children'];
  if (firstCells is! List || firstCells.isEmpty) return null;
  final columns = firstCells.length;
  const maxNodes = DailyNotesDocumentEnvelope.maxNodes;
  // Each cell contains one paragraph. Reject oversized grids before creating
  // widget or text copies, including pathological dimensions.
  if (rows.length > maxNodes ||
      columns > maxNodes ||
      rows.length > (maxNodes - 1) ~/ (1 + 2 * columns)) {
    return null;
  }

  final result = <List<String>>[];
  var operationCount = 0;
  var textBytes = 0;
  for (final row in rows) {
    if (!validNode(row, DocumentSimpleTableKeys.row)) return null;
    final rowMap = row as Map;
    if ((rowMap['data'] as Map? ?? const {}).isNotEmpty) return null;
    final cells = rowMap['children'];
    if (cells is! List || cells.length != columns) return null;
    final rowText = <String>[];
    for (final cell in cells) {
      if (!validNode(cell, DocumentSimpleTableKeys.cell)) return null;
      final cellMap = cell as Map;
      if ((cellMap['data'] as Map? ?? const {}).isNotEmpty) return null;
      final children = cellMap['children'];
      if (children is! List || children.length != 1) return null;
      final paragraph = children.single;
      if (!validNode(paragraph, af.ParagraphBlockKeys.type)) return null;
      final paragraphMap = paragraph as Map;
      if ((paragraphMap['children'] as List? ?? const []).isNotEmpty) {
        return null;
      }
      final attributes = paragraphMap['data'];
      if (attributes is! Map ||
          attributes.length != 1 ||
          attributes[af.blockComponentDelta] is! List) {
        return null;
      }
      final text = StringBuffer();
      for (final operation in attributes[af.blockComponentDelta] as List) {
        if (++operationCount > maxNodes * 12) return null;
        if (operation is! Map ||
            operation.keys.any(
              (key) => key != 'insert' && key != 'attributes',
            ) ||
            operation['insert'] is! String ||
            (operation['attributes'] != null &&
                (operation['attributes'] is! Map ||
                    (operation['attributes'] as Map).isNotEmpty))) {
          return null;
        }
        final inserted = operation['insert'] as String;
        if (inserted.length > DailyNotesDocumentEnvelope.maxBytes) return null;
        textBytes += utf8.encode(inserted).length;
        if (textBytes > DailyNotesDocumentEnvelope.maxBytes) return null;
        text.write(inserted);
      }
      final plainText = text.toString();
      if (!isWellFormedDocumentText(plainText)) return null;
      rowText.add(plainText);
    }
    result.add(rowText);
  }
  return DocumentSimpleTablePreviewData._(
    result,
    headerRow: data[DocumentSimpleTableKeys.headerRow] == true,
    headerColumn: data[DocumentSimpleTableKeys.headerColumn] == true,
  );
}

/// Static sample for the isolated editor preview, not an editable block.
class DocumentSimpleTablePreview extends StatelessWidget {
  const DocumentSimpleTablePreview({super.key, required this.table});

  final DocumentSimpleTablePreviewData table;

  @override
  Widget build(BuildContext context) {
    // Dimensions and border colors follow AppFlowy 0.15.1's mobile defaults.
    const columnWidth = 160.0;
    const rowHeight = 36.0;
    final border = documentSimpleTableBorderColor(Theme.of(context).brightness);
    return SingleChildScrollView(
      key: const ValueKey('simple-table-preview-scroll'),
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: columnWidth * table.cells.first.length,
        child: Table(
          border: TableBorder.all(color: border),
          defaultColumnWidth: const FixedColumnWidth(columnWidth),
          children: [
            for (final (rowIndex, row) in table.cells.indexed)
              TableRow(
                children: [
                  for (final (columnIndex, cell) in row.indexed)
                    Container(
                      constraints: const BoxConstraints(minHeight: rowHeight),
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                      alignment: Alignment.centerLeft,
                      color:
                          (table.headerRow && rowIndex == 0) ||
                              (table.headerColumn && columnIndex == 0)
                          ? documentSimpleTableHeaderColor(
                              Theme.of(context).brightness,
                            )
                          : null,
                      child: Text(
                        cell,
                        style: context.theme.typography.bodyLarge.onSurface
                            .merge(
                              (table.headerRow && rowIndex == 0) ||
                                      (table.headerColumn && columnIndex == 0)
                                  ? documentSimpleTableHeaderTextStyle(
                                      context.theme.typography.font,
                                    )
                                  : null,
                            ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
