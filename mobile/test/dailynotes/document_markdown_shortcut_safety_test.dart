import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
// Exercise the software keyboard's real insertion path.
// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/ime/delta_input_on_insert_impl.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_markdown_shortcuts.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';

Future<void> _type(
  af.EditorState editor, {
  required String oldText,
  required String character,
  required int offset,
  List<int> path = const [0],
}) async {
  editor.selection = af.Selection.single(path: path, startOffset: offset);
  await onInsert(
    TextEditingDeltaInsertion(
      oldText: oldText,
      textInserted: character,
      insertionOffset: offset,
      selection: TextSelection.collapsed(offset: offset + character.length),
      composing: TextRange.empty,
    ),
    editor,
    safeDocumentCharacterShortcuts(af.standardCharacterShortcutEvents),
  );
}

void main() {
  testWidgets('a divider marker does not delete a nested subtree', (
    tester,
  ) async {
    final child = af.paragraphNode(text: 'nested text');
    final parent = af.paragraphNode(text: '--', children: [child]);
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [parent])),
    );
    addTearDown(editor.dispose);

    await _type(editor, oldText: '--', character: '-', offset: 2);
    await tester.pump(const Duration(milliseconds: 100));

    expect(editor.document.root.children.single, same(parent));
    expect(parent.delta!.toPlainText(), '---');
    expect(parent.children.single, same(child));
    expect(child.delta!.toPlainText(), 'nested text');
  });

  testWidgets('a heading marker does not move nested content', (tester) async {
    final child = af.paragraphNode(text: 'nested text');
    final parent = af.paragraphNode(text: '# body', children: [child]);
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [parent])),
    );
    addTearDown(editor.dispose);

    await _type(editor, oldText: '# body', character: ' ', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));

    expect(editor.document.root.children.single, same(parent));
    expect(parent.delta!.toPlainText(), '#  body');
    expect(parent.children.single, same(child));
  });

  testWidgets('a list marker keeps paragraph metadata', (tester) async {
    final parent = af.paragraphNode(
      text: '-',
      attributes: {
        af.blockComponentTextDirection: af.blockComponentTextDirectionRTL,
      },
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [parent])),
    );
    addTearDown(editor.dispose);

    await _type(editor, oldText: '-', character: ' ', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));

    final result = editor.document.root.children.single;
    expect(result.type, af.BulletedListBlockKeys.type);
    expect(result.delta!.toPlainText(), '');
    expect(
      result.attributes[af.blockComponentTextDirection],
      af.blockComponentTextDirectionRTL,
    );
  });

  testWidgets('a divider is not created when typing inside its marker', (
    tester,
  ) async {
    final paragraph = af.paragraphNode(text: '--');
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [paragraph])),
    );
    addTearDown(editor.dispose);

    await _type(editor, oldText: '--', character: '-', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));

    expect(editor.document.root.children.single, same(paragraph));
    expect(paragraph.delta!.toPlainText(), '---');
  });

  testWidgets('all supported block markers still work in a plain paragraph', (
    tester,
  ) async {
    final cases = <({String marker, String type})>[
      (marker: '*', type: af.BulletedListBlockKeys.type),
      (marker: '-', type: af.BulletedListBlockKeys.type),
      (marker: '1.', type: af.NumberedListBlockKeys.type),
      (marker: '"', type: af.QuoteBlockKeys.type),
      (marker: '##', type: af.HeadingBlockKeys.type),
      (marker: '[]', type: af.TodoListBlockKeys.type),
      (marker: '-[]', type: af.TodoListBlockKeys.type),
      (marker: '[x]', type: af.TodoListBlockKeys.type),
      (marker: '-[x]', type: af.TodoListBlockKeys.type),
    ];
    for (final item in cases) {
      for (final withMetadata in [false, true]) {
        final metadata = withMetadata
            ? <String, dynamic>{
                af.blockComponentTextDirection:
                    af.blockComponentTextDirectionRTL,
                af.blockComponentBackgroundColor: '#FFF5E2',
                af.blockComponentAlign: 'center',
              }
            : <String, dynamic>{};
        final paragraph = af.paragraphNode(
          delta: af.Delta()
            ..insert(item.marker)
            ..insert('正文😀', attributes: {'bold': true}),
          attributes: metadata,
        );
        final editor = af.EditorState(
          document: af.Document(root: af.pageNode(children: [paragraph])),
        );
        final before = jsonEncode(editor.document.toJson());
        await _type(
          editor,
          oldText: '${item.marker}正文😀',
          character: ' ',
          offset: item.marker.length,
        );
        await tester.pump(const Duration(milliseconds: 100));
        final result = editor.document.root.children.single;
        expect(result.type, item.type, reason: item.marker);
        expect(result.delta!.toPlainText(), '正文😀', reason: item.marker);
        expect(
          result.delta!.first.attributes?['bold'],
          isTrue,
          reason: item.marker,
        );
        for (final entry in metadata.entries) {
          expect(
            result.attributes[entry.key],
            entry.value,
            reason: item.marker,
          );
        }
        if (item.type == af.HeadingBlockKeys.type) {
          expect(result.attributes[af.HeadingBlockKeys.level], 2);
        }
        if (item.type == af.TodoListBlockKeys.type) {
          expect(
            result.attributes[af.TodoListBlockKeys.checked],
            item.marker.contains('x'),
          );
        }
        if (item.type == af.NumberedListBlockKeys.type) {
          expect(result.attributes[af.NumberedListBlockKeys.number], 1);
        }
        editor.undoManager.undo();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          jsonEncode(editor.document.toJson()),
          before,
          reason: item.marker,
        );
        editor.undoManager.redo();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          editor.document.root.children.single.type,
          item.type,
          reason: item.marker,
        );
        editor.dispose();
      }
    }
  });

  testWidgets('numbered markers respect the existing list sequence', (
    tester,
  ) async {
    for (final marker in ['2.', '3.']) {
      final paragraph = af.paragraphNode(
        text: marker,
        attributes: {af.blockComponentAlign: 'center'},
      );
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(
            children: [af.numberedListNode(number: 1), paragraph],
          ),
        ),
      );
      await _type(
        editor,
        oldText: marker,
        character: ' ',
        offset: marker.length,
        path: [1],
      );
      await tester.pump(const Duration(milliseconds: 100));
      final result = editor.document.root.children[1];
      if (marker == '2.') {
        expect(result.type, af.NumberedListBlockKeys.type);
        expect(result.attributes[af.NumberedListBlockKeys.number], 2);
        expect(result.attributes[af.blockComponentAlign], 'center');
      } else {
        expect(result, same(paragraph));
        expect(result.delta!.toPlainText(), '3. ');
      }
      editor.dispose();
    }
  });

  testWidgets('unknown metadata is kept instead of guessing a conversion', (
    tester,
  ) async {
    final paragraph = af.paragraphNode(
      text: '#',
      attributes: {'future_block_setting': 'preserve'},
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [paragraph])),
    );
    addTearDown(editor.dispose);
    await _type(editor, oldText: '#', character: ' ', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(editor.document.root.children.single, same(paragraph));
    expect(paragraph.delta!.toPlainText(), '# ');
    expect(paragraph.attributes['future_block_setting'], 'preserve');
  });

  testWidgets('normal double dash replacement still works in a complex block', (
    tester,
  ) async {
    final child = af.paragraphNode(text: 'child');
    final paragraph = af.paragraphNode(text: '-', children: [child]);
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [paragraph])),
    );
    addTearDown(editor.dispose);
    await _type(editor, oldText: '-', character: '-', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(editor.document.root.children.single, same(paragraph));
    expect(paragraph.delta!.toPlainText(), '—');
    expect(paragraph.children.single, same(child));
  });

  testWidgets('every block marker preserves a nested paragraph subtree', (
    tester,
  ) async {
    for (final marker in [
      '*',
      '-',
      '1.',
      '"',
      '##',
      '[]',
      '-[]',
      '[x]',
      '-[x]',
    ]) {
      final child = af.paragraphNode(text: 'child');
      final parent = af.paragraphNode(text: marker, children: [child]);
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [parent])),
      );
      final before = jsonEncode(editor.document.toJson());
      await _type(
        editor,
        oldText: marker,
        character: ' ',
        offset: marker.length,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        editor.document.root.children.single,
        same(parent),
        reason: marker,
      );
      expect(parent.delta!.toPlainText(), '$marker ', reason: marker);
      expect(parent.children.single, same(child), reason: marker);
      editor.undoManager.undo();
      await tester.pump(const Duration(milliseconds: 100));
      expect(jsonEncode(editor.document.toJson()), before, reason: marker);
      editor.undoManager.redo();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        editor.document.root.children.single.children.single.delta!
            .toPlainText(),
        'child',
      );
      expect(
        editor.document.root.children.single.delta!.toPlainText(),
        '$marker ',
      );
      editor.dispose();
    }
  });

  testWidgets('divider markers convert only safe paragraphs', (tester) async {
    final cases = <({String text, String character})>[
      (text: '--', character: '-'),
      (text: '—', character: '-'),
      (text: '**', character: '*'),
      (text: '__', character: '_'),
    ];
    for (final item in cases) {
      for (final nested in [false, true]) {
        final parent = af.paragraphNode(
          text: item.text,
          children: nested ? [af.paragraphNode(text: 'child')] : [],
        );
        final editor = af.EditorState(
          document: af.Document(root: af.pageNode(children: [parent])),
        );
        final before = jsonEncode(editor.document.toJson());
        await _type(
          editor,
          oldText: item.text,
          character: item.character,
          offset: item.text.length,
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (nested) {
          expect(
            editor.document.root.children.single,
            same(parent),
            reason: item.text,
          );
          expect(parent.delta!.toPlainText(), '${item.text}${item.character}');
          expect(parent.children.single.delta!.toPlainText(), 'child');
        } else {
          expect(
            editor.document.root.children.first.type,
            af.DividerBlockKeys.type,
            reason: item.text,
          );
          expect(
            editor.document.root.children.last.type,
            af.ParagraphBlockKeys.type,
          );
        }
        editor.undoManager.undo();
        await tester.pump(const Duration(milliseconds: 100));
        expect(jsonEncode(editor.document.toJson()), before, reason: item.text);
        editor.dispose();
      }
    }
  });

  testWidgets('a toggle retains its identity and folded children', (
    tester,
  ) async {
    final child = af.paragraphNode(text: 'hidden');
    final toggle = documentToggleNode(
      collapsed: true,
      level: 2,
      delta: af.Delta()..insert('#'),
      children: [child],
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [toggle])),
    );
    addTearDown(editor.dispose);
    await _type(editor, oldText: '#', character: ' ', offset: 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(editor.document.root.children.single, same(toggle));
    expect(toggle.delta!.toPlainText(), '# ');
    expect(toggle.attributes[DocumentToggleKeys.collapsed], isTrue);
    expect(toggle.attributes[DocumentToggleKeys.level], 2);
    expect(toggle.children.single, same(child));
  });

  test(
    'invalid selections and unknown delta fields never reach conversion',
    () async {
      for (final paragraph in [
        af.paragraphNode(text: '#😀'),
        af.Node(
          type: af.ParagraphBlockKeys.type,
          attributes: {
            af.blockComponentDelta: [
              {'insert': '#', 'future_field': true},
            ],
          },
        ),
      ]) {
        final editor = af.EditorState(
          document: af.Document(root: af.pageNode(children: [paragraph])),
        );
        final before = jsonEncode(editor.document.toJson());
        editor.selection = af.Selection.single(
          path: [0],
          startOffset: paragraph.delta!.toPlainText() == '#😀' ? 2 : 1,
        );
        final heading = safeDocumentCharacterShortcuts([af.formatSignToHeading])
            .single;
        expect(await heading.execute(editor), isFalse);
        expect(jsonEncode(editor.document.toJson()), before);
        editor.dispose();
      }
    },
  );
}
