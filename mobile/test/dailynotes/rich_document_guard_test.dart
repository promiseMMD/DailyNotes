import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/data/rich_document_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';

void main() {
  test('supported document is accepted without discarding text attributes', () {
    const raw =
        '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"hello","attributes":{"bold":true}}]}}]}}';
    expect(validateRichDocument(raw)['document'], isA<Map>());
  });
  test('unsupported block type and unrecognised fields fail closed', () {
    expect(
      () => validateRichDocument(
        '{"document":{"type":"page","children":[{"type":"future-block"}]}}',
      ),
      throwsFormatException,
    );
    expect(
      () =>
          validateRichDocument('{"document":{"type":"page","future":"data"}}'),
      throwsFormatException,
    );
    expect(
      () => validateRichDocument('{"document":{"type":"page"},"extra":"data"}'),
      throwsFormatException,
    );
  });
  test('malformed node data and children fail closed', () {
    expect(
      () => validateRichDocument('{"document":{"type":"page","data":42}}'),
      throwsFormatException,
    );
    expect(
      () => validateRichDocument('{"document":{"type":"page","children":{}}}'),
      throwsFormatException,
    );
  });
  test(
    'unknown delta operation fields would be discarded by a text edit',
    () async {
      const raw =
          '{"document":{"type":"page","children":['
          '{"type":"paragraph","data":{"delta":['
          '{"insert":"hello","future_metadata":{"id":"keep"}}]}}]}}';
      expect(() => validateRichDocument(raw), throwsFormatException);
      // Demonstrates the SDK behavior that makes the guard necessary.
      final editor = af.EditorState(
        document: af.Document.fromJson(jsonDecode(raw)),
      );
      final selection = af.Selection.single(
        path: [0],
        startOffset: 0,
        endOffset: 2,
      );
      editor.selection = selection;
      await editor.formatDelta(selection, {af.AppFlowyRichTextKeys.bold: true});
      expect(
        jsonEncode(editor.document.toJson()),
        isNot(contains('future_metadata')),
      );
      editor.dispose();
    },
  );

  test('unknown delta operations and embedded inserts fail closed', () {
    for (final operation in [
      {
        'future_operation': {'text': 'keep'},
      },
      {
        'insert': {'image': 'asset-id'},
      },
      {'retain': 3},
      {'delete': 2},
      {'insert': 'abc', 'attributes': 'invalid'},
    ]) {
      final raw = jsonEncode({
        'document': {
          'type': 'page',
          'children': [
            {
              'type': 'paragraph',
              'data': {
                'delta': [operation],
              },
            },
          ],
        },
      });
      expect(() => validateRichDocument(raw), throwsFormatException);
    }
  });

  test('rich attributes and nested block structure remain accepted', () {
    final raw = jsonEncode({
      'document': {
        'type': 'page',
        'children': [
          {
            'type': 'bulleted_list',
            'data': {
              'delta': [
                {
                  'insert': 'rich',
                  'attributes': {
                    'bold': true,
                    'italic': true,
                    'underline': true,
                    'strikethrough': true,
                    'font_color': '0xff123456',
                    'bg_color': '0xffabcdef',
                    'font_family': 'serif',
                    'href': 'https://example.com',
                    'custom_attribute': {'v': 1},
                  },
                },
                {
                  'insert': 'default',
                  'attributes': {'font_family': null},
                },
                {'insert': 'plain', 'attributes': null},
              ],
            },
            'children': [
              {
                'type': 'paragraph',
                'data': {
                  'delta': [
                    {'insert': 'nested'},
                  ],
                },
              },
            ],
          },
        ],
      },
    });
    expect(validateRichDocument(raw)['document'], isA<Map>());
  });

  test('a valid legacy table survives validation and document round trip', () {
    final table = af.TableNode.fromList([
      ['A1', 'A2'],
      ['B1', 'B2'],
    ]).node;
    final document = af.Document(root: af.pageNode(children: [table]));
    final original = jsonEncode(document.toJson());
    expect(jsonEncode(validateRichDocument(original)), original);
    final zeroBorders = jsonDecode(original) as Map<String, dynamic>;
    final tableData =
        ((((zeroBorders['document'] as Map)['children'] as List).single
                as Map)['data']
            as Map);
    tableData['borderWidth'] = 0;
    tableData['colMinimumWidth'] = 0;
    expect(
      () => validateRichDocument(jsonEncode(zeroBorders)),
      returnsNormally,
    );
    final reopened = DailyNotesDocumentEnvelope.decode(
      DailyNotesDocumentEnvelope.encode(document),
    );
    expect(jsonEncode(reopened.toJson()), original);
    final parsed = af.TableNode(node: reopened.root.children.single);
    expect(parsed.rowsLen, 2);
    expect(parsed.colsLen, 2);
    expect(parsed.getCell(1, 1).children.single.delta!.toPlainText(), 'B2');
    reopened.dispose();
    document.dispose();
  });

  test('malformed legacy tables are rejected before rendering or editing', () {
    final document = af.Document(
      root: af.pageNode(
        children: [
          af.TableNode.fromList([
            ['A1', 'A2'],
            ['B1', 'B2'],
          ]).node,
        ],
      ),
    );
    final original = jsonEncode(document.toJson());
    document.dispose();
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (table) => (table['data'] as Map)['rowsLen'] = 0,
      (table) => (table['data'] as Map)['colsLen'] = '2',
      (table) => (table['children'] as List).removeLast(),
      (table) =>
          ((table['children'] as List)[1]['data'] as Map)['rowPosition'] = 0,
      (table) =>
          ((table['children'] as List)[0]['data'] as Map)['colPosition'] = 3,
      (table) => ((table['children'] as List)[0] as Map)['type'] = 'paragraph',
      (table) => ((table['children'] as List)[0] as Map)['children'] = [],
      (table) => ((table['children'] as List)[0]['children'] as List).add({
        'type': 'paragraph',
      }),
      (table) => (table['data'] as Map)['borderWidth'] = 'NaN',
      (table) => ((table['children'] as List)[0]['data'] as Map)['width'] = -5,
      (table) =>
          ((table['children'] as List)[0]['data']
                  as Map)['rowBackgroundColor'] =
              true,
    ]) {
      final value = jsonDecode(original) as Map<String, dynamic>;
      final root = value['document'] as Map<String, dynamic>;
      mutate((root['children'] as List).single as Map<String, dynamic>);
      expect(
        () => validateRichDocument(jsonEncode(value)),
        throwsFormatException,
      );
    }
    final orphan = jsonEncode({
      'document': {
        'type': 'page',
        'children': [
          {
            'type': 'table/cell',
            'data': {'rowPosition': 0, 'colPosition': 0},
            'children': [
              {
                'type': 'paragraph',
                'data': {'delta': []},
              },
            ],
          },
        ],
      },
    });
    expect(() => validateRichDocument(orphan), throwsFormatException);
  });
}
