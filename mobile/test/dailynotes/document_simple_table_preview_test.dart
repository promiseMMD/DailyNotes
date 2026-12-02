import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table_preview.dart';
import 'package:mui/mui.dart';

void main() {
  Map<String, dynamic> rawTable() {
    final node = createDocumentSimpleTable();
    for (var row = 0; row < 2; row++) {
      for (var column = 0; column < 2; column++) {
        node.children[row].children[column].children.single.updateAttributes({
          af.blockComponentDelta: (af.Delta()..insert('$row,$column')).toJson(),
        });
      }
    }
    return jsonDecode(jsonEncode(node.toJson())) as Map<String, dynamic>;
  }

  Map<String, dynamic> paragraph(Map<String, dynamic> table) =>
      table['children'][0]['children'][0]['children'][0]
          as Map<String, dynamic>;

  test('reads a plain rectangular table without modifying its source', () {
    final raw = rawTable();
    final before = jsonEncode(raw);
    final view = readPlainSimpleTablePreview(raw)!;
    expect(view.cells, [
      ['0,0', '0,1'],
      ['1,0', '1,1'],
    ]);
    expect(jsonEncode(raw), before);
    paragraph(raw)['data']['delta'][0]['insert'] = 'changed';
    expect(view.cells.first.first, '0,0');
    expect(() => view.cells.add(['new']), throwsUnsupportedError);
    expect(() => view.cells.first[0] = 'new', throwsUnsupportedError);
  });

  test('accepts empty cells and unstyled split operations', () {
    final raw = rawTable();
    paragraph(raw)['data']['delta'] = [
      {'insert': 'A'},
      {'insert': '😀', 'attributes': <String, dynamic>{}},
      {'insert': 'B', 'attributes': null},
    ];
    raw['children'][1]['children'][1]['children'][0]['data']['delta'] = [];
    final view = readPlainSimpleTablePreview(raw)!;
    expect(view.cells.first.first, 'A😀B');
    expect(view.cells.last.last, isEmpty);
  });

  test('reads supported header flags without changing cell text', () {
    final raw = rawTable();
    raw['data']['enable_header_row'] = true;
    raw['data']['enable_header_column'] = true;
    final before = jsonEncode(raw);
    final table = readPlainSimpleTablePreview(raw)!;
    expect(table.headerRow, isTrue);
    expect(table.headerColumn, isTrue);
    expect(table.cells.first.first, '0,0');
    expect(jsonEncode(raw), before);
  });

  test('rejects unknown, styled and non-rectangular table structures', () {
    final cases = <void Function(Map<String, dynamic>)>[
      (raw) => raw['unknown'] = true,
      (raw) => raw['data']['future'] = true,
      (raw) => raw['data']['enable_header_row'] = 'true',
      (raw) => raw['data']['distribute_column_widths_evenly'] = true,
      (raw) => raw['data']['column_widths'] = {'0': 160},
      (raw) => raw['children'][0]['data'] = {'future': true},
      (raw) => raw['children'][0]['children'][0]['data'] = {'future': true},
      (raw) => (raw['children'][0]['children'] as List).removeLast(),
      (raw) => raw['children'][0]['type'] = 'other',
      (raw) => raw['children'][0]['children'][0]['children'] = [],
      (raw) => paragraph(raw)['children'] = [
        {
          'type': 'paragraph',
          'data': {'delta': []},
        },
      ],
      (raw) => paragraph(raw)['data']['background_color'] = 'red',
      (raw) =>
          paragraph(raw)['data']['delta'][0]['attributes'] = {'bold': true},
      (raw) => paragraph(raw)['data']['delta'][0]['future'] = true,
      (raw) => paragraph(raw)['data']['delta'][0]['insert'] = {'image': 'x'},
      (raw) => paragraph(raw)['data']['delta'][0]['insert'] = '\uD800',
    ];
    for (final mutate in cases) {
      final raw = rawTable();
      mutate(raw);
      final before = jsonEncode(raw);
      expect(readPlainSimpleTablePreview(raw), isNull);
      expect(jsonEncode(raw), before);
    }
    expect(readPlainSimpleTablePreview(null), isNull);
    expect(readPlainSimpleTablePreview({'type': 'simple_table'}), isNull);
  });

  test('rejects oversized cell text and excessive operations', () {
    final tooMuchText = rawTable();
    paragraph(tooMuchText)['data']['delta'][0]['insert'] =
        'a' * (DailyNotesDocumentEnvelope.maxBytes + 1);
    expect(readPlainSimpleTablePreview(tooMuchText), isNull);
    final tooManyOperations = rawTable();
    paragraph(tooManyOperations)['data']['delta'] = List.generate(
      DailyNotesDocumentEnvelope.maxNodes * 12 + 1,
      (_) => {'insert': ''},
    );
    expect(readPlainSimpleTablePreview(tooManyOperations), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('plain table is scrollable with $brightness theme', (
      tester,
    ) async {
      final view = readPlainSimpleTablePreview(rawTable())!;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildMuiTheme(brightness: brightness),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 180,
                child: DocumentSimpleTablePreview(table: view),
              ),
            ),
          ),
        ),
      );
      final scroll = find.byKey(const ValueKey('simple-table-preview-scroll'));
      expect(find.text('0,0'), findsOneWidget);
      expect(find.text('1,1'), findsOneWidget);
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children, hasLength(2));
      expect(
        table.border!.top.color,
        brightness == Brightness.light
            ? const Color(0xFFE4E5E5)
            : const Color(0xFF3A3F49),
      );
      final before = tester.getTopLeft(find.text('0,1')).dx;
      await tester.drag(scroll, const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('0,1')).dx, lessThan(before));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('headers render with the reference background and bold text', (
    tester,
  ) async {
    final raw = rawTable();
    raw['data']['enable_header_row'] = true;
    raw['data']['enable_header_column'] = true;
    final table = readPlainSimpleTablePreview(raw)!;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        home: Scaffold(body: DocumentSimpleTablePreview(table: table)),
      ),
    );
    final header = tester.widget<Text>(find.text('0,1'));
    final normal = tester.widget<Text>(find.text('1,1'));
    expect(header.style!.fontWeight, FontWeight.bold);
    expect(normal.style!.fontWeight, isNot(FontWeight.bold));
    final headerContainer = tester.widget<Container>(
      find
          .ancestor(of: find.text('0,1'), matching: find.byType(Container))
          .first,
    );
    expect(headerContainer.color, const Color(0xFFF2F2F2));
    expect(tester.takeException(), isNull);
  });
}
