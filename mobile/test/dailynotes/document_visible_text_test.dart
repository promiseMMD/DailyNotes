import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_block.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_visible_text.dart';

void main() {
  for (final reversed in [false, true]) {
    testWidgets(
      'formatting ${reversed ? 'reverse' : 'forward'} selection skips folded text and undoes',
      (tester) async {
        final hidden = af.paragraphNode(
          delta: af.Delta()..insert('secret', attributes: {'italic': true}),
        );
        final toggle = documentToggleNode(
          collapsed: true,
          delta: af.Delta()..insert('title'),
          children: [hidden],
        );
        final editor = af.EditorState(
          document: af.Document(
            root: af.pageNode(
              children: [
                af.paragraphNode(text: 'before'),
                toggle,
                af.paragraphNode(text: 'after'),
              ],
            ),
          ),
        );
        final folds = DocumentToggleController();
        final before = jsonEncode(editor.document.toJson());
        final forward = af.Selection(
          start: af.Position(path: [0], offset: 2),
          end: af.Position(path: [2], offset: 3),
        );
        final selection = reversed ? forward.reversed : forward;
        editor.selection = selection;
        final spans = visibleDocumentTextSpans(
          editor,
          selection,
          folds: folds,
        )!;
        expect(spans.map((span) => span.node.delta!.toPlainText()), [
          'before',
          'title',
          'after',
        ]);
        await toggleVisibleDocumentStyle(
          editor,
          selection,
          'bold',
          folds: folds,
        );
        expect(editor.selection, selection);
        expect(hidden.delta!.toJson(), [
          {
            'insert': 'secret',
            'attributes': {'italic': true},
          },
        ]);
        expect(
          editor.document.root.children[0].delta!
              .slice(0, 2)
              .first
              .attributes?['bold'],
          isNull,
        );
        expect(
          editor.document.root.children[0].delta!
              .slice(2, 6)
              .first
              .attributes?['bold'],
          isTrue,
        );
        expect(toggle.delta!.first.attributes?['bold'], isTrue);
        expect(
          editor.document.root.children[2].delta!
              .slice(0, 3)
              .first
              .attributes?['bold'],
          isTrue,
        );
        expect(
          editor.document.root.children[2].delta!
              .slice(3, 5)
              .first
              .attributes?['bold'],
          isNull,
        );
        final after = jsonEncode(editor.document.toJson());
        editor.undoManager.undo();
        await tester.pump();
        expect(jsonEncode(editor.document.toJson()), before);
        editor.undoManager.redo();
        await tester.pump();
        expect(jsonEncode(editor.document.toJson()), after);
        folds.dispose();
        editor.dispose();
      },
    );
  }

  testWidgets(
    'expanded descendants are formatted and hidden nested descendants are skipped',
    (tester) async {
      final hidden = af.paragraphNode(text: 'hidden');
      final inner = documentToggleNode(
        collapsed: true,
        delta: af.Delta()..insert('inner'),
        children: [hidden],
      );
      final outer = documentToggleNode(
        delta: af.Delta()..insert('outer'),
        children: [
          af.paragraphNode(text: 'visible'),
          inner,
        ],
      );
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(
            children: [
              outer,
              af.paragraphNode(text: 'end'),
            ],
          ),
        ),
      );
      final folds = DocumentToggleController();
      final selection = af.Selection(
        start: af.Position(path: [0], offset: 0),
        end: af.Position(path: [1], offset: 3),
      );
      editor.selection = selection;
      await formatVisibleDocumentText(editor, selection, {
        'text_color': 'red',
      }, folds: folds);
      expect(outer.delta!.first.attributes?['text_color'], 'red');
      expect(
        outer.children.first.delta!.first.attributes?['text_color'],
        'red',
      );
      expect(inner.delta!.first.attributes?['text_color'], 'red');
      expect(hidden.delta!.first.attributes?['text_color'], isNull);
      expect(
        editor
            .document
            .root
            .children
            .last
            .delta!
            .first
            .attributes?['text_color'],
        'red',
      );
      folds.dispose();
      editor.dispose();
    },
  );

  testWidgets(
    'unsafe raw delta and hidden endpoints reject formatting without writes',
    (tester) async {
      final hidden = af.paragraphNode(text: 'hidden');
      final toggle = documentToggleNode(collapsed: true, children: [hidden]);
      final unsafe = af.Node(
        type: af.ParagraphBlockKeys.type,
        attributes: {
          af.blockComponentDelta: [
            {'insert': 'unsafe', 'unknown': 'preserve'},
          ],
        },
      );
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [toggle, unsafe])),
      );
      final folds = DocumentToggleController();
      final before = jsonEncode(editor.document.toJson());
      for (final selection in [
        af.Selection(
          start: af.Position(path: [0, 0], offset: 0),
          end: af.Position(path: [1], offset: 2),
        ),
        af.Selection.single(path: [1], startOffset: 0, endOffset: 3),
      ]) {
        editor.selection = selection;
        expect(
          visibleDocumentTextSpans(editor, selection, folds: folds),
          isNull,
        );
        await expectLater(
          toggleVisibleDocumentStyle(editor, selection, 'bold', folds: folds),
          throwsStateError,
        );
        expect(jsonEncode(editor.document.toJson()), before);
        expect(editor.undoManager.undoStack, isEmpty);
      }
      folds.dispose();
      editor.dispose();
    },
  );

  testWidgets('selection cannot split a surrogate pair', (tester) async {
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: 'a😀b')]),
      ),
    );
    final selection = af.Selection.single(
      path: [0],
      startOffset: 2,
      endOffset: 3,
    );
    editor.selection = selection;
    final before = jsonEncode(editor.document.toJson());
    expect(visibleDocumentTextSpans(editor, selection), isNull);
    await expectLater(
      toggleVisibleDocumentStyle(editor, selection, 'bold'),
      throwsStateError,
    );
    expect(jsonEncode(editor.document.toJson()), before);
    editor.dispose();
  });

  testWidgets('copy skips folded text in read-only mode', (tester) async {
    final hidden = af.paragraphNode(text: 'private hidden text');
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(
          children: [
            af.paragraphNode(text: 'before'),
            documentToggleNode(
              collapsed: true,
              delta: af.Delta()..insert('title'),
              children: [hidden],
            ),
            af.paragraphNode(text: 'after'),
          ],
        ),
      ),
    );
    final folds = DocumentToggleController();
    editor.editable = false;
    final selection = af.Selection(
      start: af.Position(path: [2], offset: 3),
      end: af.Position(path: [0], offset: 2),
    );
    editor.selection = selection;
    final before = jsonEncode(editor.document.toJson());
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    af.AppFlowyClipboard.lastText = null;
    final copying = copyVisibleDocumentText(editor, selection, folds: folds);
    await tester.pump();
    await copying;
    expect(af.AppFlowyClipboard.lastText, 'fore\ntitle\naft');
    editor.selectionType = af.SelectionType.block;
    expect(visibleDocumentTextSpans(editor, selection, folds: folds), isNull);
    af.AppFlowyClipboard.lastText = null;
    final copyingBlocks = copyVisibleDocumentText(
      editor,
      selection,
      folds: folds,
    );
    await tester.pump();
    await copyingBlocks;
    expect(af.AppFlowyClipboard.lastText, 'fore\ntitle\naft');
    expect(jsonEncode(editor.document.toJson()), before);
    expect(editor.undoManager.undoStack, isEmpty);
    folds.dispose();
    editor.dispose();
  });
}
