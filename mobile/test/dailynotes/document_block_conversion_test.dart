import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
// Exercise the software keyboard's actual block-boundary behavior.
// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/ime/delta_input_on_delete_impl.dart';
// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/ime/delta_input_on_insert_impl.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_block_conversion.dart';
import 'package:mui/mui.dart';

af.Node _block(String type, {String text = '正文'}) => af.Node(
  type: type,
  attributes: {
    af.blockComponentDelta: (af.Delta()..insert(text)).toJson(),
    af.blockComponentTextDirection: af.blockComponentTextDirectionRTL,
    af.blockComponentAlign: 'center',
    af.blockComponentBackgroundColor: '#FFF5E2',
    'future_setting': {'value': 'preserve'},
    if (type == af.HeadingBlockKeys.type) af.HeadingBlockKeys.level: 2,
    if (type == af.TodoListBlockKeys.type) af.TodoListBlockKeys.checked: true,
    if (type == af.NumberedListBlockKeys.type)
      af.NumberedListBlockKeys.number: 1,
  },
  children: [af.paragraphNode(text: 'nested')],
);

void _expectParagraph(af.Node result, String text) {
  expect(result.type, af.ParagraphBlockKeys.type);
  expect(result.delta!.toPlainText(), text);
  expect(
    result.attributes[af.blockComponentTextDirection],
    af.blockComponentTextDirectionRTL,
  );
  expect(result.attributes[af.blockComponentAlign], 'center');
  expect(result.attributes[af.blockComponentBackgroundColor], '#FFF5E2');
  expect(result.attributes['future_setting'], {'value': 'preserve'});
  expect(result.children.single.delta!.toPlainText(), 'nested');
}

void main() {
  testWidgets('backspace at block start keeps formatting and nested content', (
    tester,
  ) async {
    for (final type in [
      af.HeadingBlockKeys.type,
      af.QuoteBlockKeys.type,
      af.BulletedListBlockKeys.type,
      af.NumberedListBlockKeys.type,
      af.TodoListBlockKeys.type,
    ]) {
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [_block(type)])),
      );
      final before = jsonEncode(editor.document.toJson());
      editor.selection = af.Selection.single(path: [0], startOffset: 0);
      await onDelete(
        const TextEditingDeltaDeletion(
          oldText: '正文',
          deletedRange: TextRange.collapsed(0),
          selection: TextSelection.collapsed(offset: 0),
          composing: TextRange.empty,
        ),
        editor,
        commandShortcutEvents: [
          documentSafeConvertToParagraph,
          ...af.standardCommandShortcutEvents,
        ],
      );
      await tester.pump(const Duration(milliseconds: 100));
      final converted = editor.document.root.children.single;
      _expectParagraph(converted, '正文');
      if (type == af.HeadingBlockKeys.type) {
        expect(
          converted.attributes.containsKey(af.HeadingBlockKeys.level),
          isFalse,
        );
      } else if (type == af.TodoListBlockKeys.type) {
        expect(
          converted.attributes.containsKey(af.TodoListBlockKeys.checked),
          isFalse,
        );
      } else if (type == af.NumberedListBlockKeys.type) {
        expect(
          converted.attributes.containsKey(af.NumberedListBlockKeys.number),
          isFalse,
        );
      }
      editor.undoManager.undo();
      await tester.pump(const Duration(milliseconds: 100));
      expect(jsonEncode(editor.document.toJson()), before, reason: type);
      editor.undoManager.redo();
      await tester.pump(const Duration(milliseconds: 100));
      _expectParagraph(editor.document.root.children.single, '正文');
      editor.dispose();
    }
  });

  testWidgets('enter on an empty list preserves its paragraph properties', (
    tester,
  ) async {
    for (final type in [
      af.BulletedListBlockKeys.type,
      af.NumberedListBlockKeys.type,
      af.TodoListBlockKeys.type,
    ]) {
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(children: [_block(type, text: '')]),
        ),
      );
      final before = jsonEncode(editor.document.toJson());
      editor.selection = af.Selection.single(path: [0], startOffset: 0);
      await onInsert(
        const TextEditingDeltaInsertion(
          oldText: '',
          textInserted: '\n',
          insertionOffset: 0,
          selection: TextSelection.collapsed(offset: 1),
          composing: TextRange.empty,
        ),
        editor,
        safeDocumentListNewlineShortcuts(af.standardCharacterShortcutEvents),
      );
      await tester.pump(const Duration(milliseconds: 100));
      _expectParagraph(editor.document.root.children.single, '');
      editor.undoManager.undo();
      await tester.pump(const Duration(milliseconds: 100));
      expect(jsonEncode(editor.document.toJson()), before, reason: type);
      editor.dispose();
    }
  });

  testWidgets('ordinary backspace edits text instead of converting the block', (
    tester,
  ) async {
    final source = _block(af.HeadingBlockKeys.type);
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [source])),
    );
    addTearDown(editor.dispose);
    editor.selection = af.Selection.single(path: [0], startOffset: 2);
    await onDelete(
      const TextEditingDeltaDeletion(
        oldText: '正文',
        deletedRange: TextRange(start: 1, end: 2),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
      editor,
      commandShortcutEvents: [
        documentSafeConvertToParagraph,
        ...af.standardCommandShortcutEvents,
      ],
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(editor.document.root.children.single, same(source));
    expect(source.type, af.HeadingBlockKeys.type);
    expect(source.delta!.toPlainText(), '正');
    expect(source.attributes[af.blockComponentAlign], 'center');
    expect(source.children.single.delta!.toPlainText(), 'nested');
  });

  testWidgets('enter on a nested empty list still outdents the list', (
    tester,
  ) async {
    final parent = af.paragraphNode(
      text: 'parent',
      children: [_block(af.BulletedListBlockKeys.type, text: '')],
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [parent])),
    );
    addTearDown(editor.dispose);
    final before = jsonEncode(editor.document.toJson());
    editor.selection = af.Selection.single(path: [0, 0], startOffset: 0);
    await onInsert(
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: '\n',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
      editor,
      safeDocumentListNewlineShortcuts(af.standardCharacterShortcutEvents),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(editor.document.root.children, hasLength(2));
    expect(editor.document.root.children.first.children, isEmpty);
    final result = editor.document.root.children.last;
    expect(result.type, af.BulletedListBlockKeys.type);
    expect(result.attributes[af.blockComponentAlign], 'center');
    expect(result.children.single.delta!.toPlainText(), 'nested');
    editor.undoManager.undo();
    await tester.pump(const Duration(milliseconds: 100));
    expect(jsonEncode(editor.document.toJson()), before);
  });

  testWidgets('unknown delta fields block a lossy backspace conversion', (
    tester,
  ) async {
    final node = af.Node(
      type: af.HeadingBlockKeys.type,
      attributes: {
        af.HeadingBlockKeys.level: 2,
        af.blockComponentDelta: [
          {'insert': '正文', 'future_field': 'preserve'},
        ],
      },
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [node])),
    );
    addTearDown(editor.dispose);
    final before = jsonEncode(editor.document.toJson());
    editor.selection = af.Selection.single(path: [0], startOffset: 0);
    await onDelete(
      const TextEditingDeltaDeletion(
        oldText: '正文',
        deletedRange: TextRange.collapsed(0),
        selection: TextSelection.collapsed(offset: 0),
        composing: TextRange.empty,
      ),
      editor,
      commandShortcutEvents: [
        documentSafeConvertToParagraph,
        ...af.standardCommandShortcutEvents,
      ],
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack, isEmpty);
  });

  testWidgets('unrecognized type-specific values survive conversion', (
    tester,
  ) async {
    final cases = <({String type, String key})>[
      (type: af.HeadingBlockKeys.type, key: af.HeadingBlockKeys.level),
      (type: af.TodoListBlockKeys.type, key: af.TodoListBlockKeys.checked),
      (
        type: af.NumberedListBlockKeys.type,
        key: af.NumberedListBlockKeys.number,
      ),
    ];
    for (final item in cases) {
      final node = af.Node(
        type: item.type,
        attributes: {
          af.blockComponentDelta: (af.Delta()..insert('正文')).toJson(),
          item.key: {'future': 'value'},
        },
      );
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [node])),
      );
      editor.selection = af.Selection.single(path: [0], startOffset: 0);
      expect(
        documentSafeConvertToParagraph.execute(editor),
        KeyEventResult.handled,
      );
      await tester.pump(const Duration(milliseconds: 100));
      final result = editor.document.root.children.single;
      expect(result.type, af.ParagraphBlockKeys.type);
      expect(result.attributes[item.key], {'future': 'value'});
      editor.dispose();
    }
  });
}
