// The app still uses this bridge during its Material migration.
// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/rich_document_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_edit_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Widget _app(Widget child) => TranslationProvider(
  child: MaterialApp(
    theme: buildMuiTheme(brightness: Brightness.light),
    localizationsDelegates: const [
      af.AppFlowyEditorLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
      GlobalMuiLocalizations.delegate,
    ],
    builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
    home: child,
  ),
);

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDown(() => getIt.reset());

  test(
    'code representation round-trips while unsupported structures fail closed',
    () {
      final document = af.Document(
        root: af.pageNode(
          children: [
            documentCodeNode(
              language: 'dart',
              delta: af.Delta()..insert('你好 😀\n  print(1);'),
            ),
          ],
        ),
      );
      final json = jsonEncode(document.toJson());
      expect(validateRichDocument(json), jsonDecode(json));
      final reopened = DailyNotesDocumentEnvelope.decode(
        DailyNotesDocumentEnvelope.encode(document),
      );
      expect(jsonEncode(reopened.toJson()), json);
      expect(
        DailyNotesDocumentEnvelope.plainText(reopened),
        '你好 😀\n  print(1);',
      );
      reopened.dispose();
      document.dispose();

      for (final bad in <Map<String, Object?>>[
        {
          'type': 'code',
          'data': {'language': 'dart'},
        },
        {
          'type': 'code',
          'data': {'delta': [], 'language': 1},
        },
        {
          'type': 'code',
          'data': {'delta': [], 'future': true},
        },
        {
          'type': 'code',
          'data': {'delta': []},
          'children': [
            {'type': 'paragraph'},
          ],
        },
        {
          'type': 'code',
          'data': {
            'delta': [
              {
                'insert': {'image': 'id'},
              },
            ],
          },
        },
        {
          'type': 'code',
          'data': {
            'delta': [
              {'insert': '\uD800'},
            ],
          },
        },
      ]) {
        expect(
          () => validateRichDocument(
            jsonEncode({
              'document': {
                'type': 'page',
                'children': [bad],
              },
            }),
          ),
          throwsFormatException,
        );
      }
    },
  );

  testWidgets(
    'formal canvas inserts and edits a code block with undo and copy',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final editor = af.EditorState.blank(withInitialText: true);
      final focus = FocusNode();
      final scroll = af.EditorScrollController(editorState: editor);
      addTearDown(() {
        scroll.dispose();
        editor.dispose();
        focus.dispose();
      });
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: DailyNotesDocumentCanvas(
              editor: editor,
              focusNode: focus,
              scrollController: scroll,
              editable: true,
              autoFocus: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -650));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-insert-code')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(
        editor.document.root.children.first.type,
        af.ParagraphBlockKeys.type,
      );
      editor.undoManager.undo();
      await tester.pumpAndSettle();
      final code = editor.document.root.children.first;
      expect(code.type, DocumentCodeKeys.type);
      expect(
        editor.document.root.children.last.type,
        af.ParagraphBlockKeys.type,
      );
      expect(editor.selection!.start.path, [0]);
      expect(find.byKey(ValueKey('code-copy-${code.id}')), findsOneWidget);
      expect(tester.testTextInput.isRegistered, isTrue);

      for (final value in ['#', '# ']) {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: ' $value',
            selection: TextSelection.collapsed(offset: value.length + 1),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
      }
      expect(code.type, DocumentCodeKeys.type);
      expect(code.delta!.toPlainText(), '# ');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: ' # \n',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(code.delta!.toPlainText(), '# \n');
      expect(editor.document.root.children.first, same(code));
      editor.undoManager.undo();
      await tester.pumpAndSettle();
      expect(code.delta!.toPlainText(), '# ');
      editor.undoManager.redo();
      await tester.pumpAndSettle();
      expect(code.delta!.toPlainText(), '# \n');
      editor.selection = af.Selection.single(
        path: [0],
        startOffset: 0,
        endOffset: 1,
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-floating-copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('rich-floating-format')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('rich-floating-copy')));
      await tester.pumpAndSettle();
      expect(af.AppFlowyClipboard.lastText, '#');
      await tester.tap(find.byKey(ValueKey('code-copy-${code.id}')));
      await tester.pumpAndSettle();
      expect(af.AppFlowyClipboard.lastText, '# \n');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'code newline preserves indentation and selected text boundaries',
    (tester) async {
      final code = documentCodeNode(delta: af.Delta()..insert('  foo😀'));
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [code])),
      );
      editor.selection = af.Selection.single(
        path: [0],
        startOffset: 2,
        endOffset: 5,
      );
      expect(await documentCodeEnter.execute(editor), isTrue);
      expect(code.delta!.toPlainText(), '  \n  😀');
      expect(editor.selection!.start.offset, 5);
      editor.undoManager.undo();
      await tester.pump();
      expect(code.delta!.toPlainText(), '  foo😀');
      editor.selection = af.Selection.collapsed(
        af.Position(path: [0], offset: 6),
      );
      expect(await documentCodeEnter.execute(editor), isTrue);
      expect(code.delta!.toPlainText(), '  foo😀');
      editor.dispose();
    },
  );

  testWidgets(
    'empty code can be removed by IME and hardware backspace with undo',
    (tester) async {
      final code = documentCodeNode(language: 'dart');
      final after = af.paragraphNode(text: '保留');
      final editor = af.EditorState(
        document: af.Document(root: af.pageNode(children: [code, after])),
      );
      final guard = DocumentCodeEditGuard(
        onBlocked: () => fail('unexpected blocked action'),
      );
      const backspace = TextEditingDeltaDeletion(
        oldText: '',
        deletedRange: TextRange(start: 0, end: 0),
        selection: TextSelection.collapsed(offset: 0),
        composing: TextRange.empty,
      );
      editor.selection = af.Selection.collapsed(af.Position(path: [0]));
      expect(guard.shouldRejectNonDeltaInput(backspace, editor), isFalse);
      expect(await guard.interceptDelete(backspace, editor), isTrue);
      expect(
        editor.document.root.children.first.type,
        af.ParagraphBlockKeys.type,
      );
      expect(editor.document.root.children.last, same(after));
      editor.undoManager.undo();
      await tester.pump();
      expect(editor.document.root.children.first.type, DocumentCodeKeys.type);
      expect(
        editor.document.root.children.first.attributes[DocumentCodeKeys
            .language],
        'dart',
      );
      editor.selection = af.Selection.collapsed(af.Position(path: [0]));
      expect(guard.shortcuts().first.execute(editor), KeyEventResult.handled);
      await tester.pump();
      expect(
        editor.document.root.children.first.type,
        af.ParagraphBlockKeys.type,
      );
      editor.undoManager.undo();
      await tester.pump();
      expect(editor.document.root.children.first.type, DocumentCodeKeys.type);
      expect(editor.document.root.children.last.delta!.toPlainText(), '保留');
      editor.dispose();
    },
  );

  testWidgets(
    'code guard blocks unsafe cross-block edits and boundary merges',
    (tester) async {
      final code = documentCodeNode(delta: af.Delta()..insert('code'));
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(
            children: [
              af.paragraphNode(text: 'before'),
              code,
              af.paragraphNode(text: 'after'),
            ],
          ),
        ),
      );
      var blocked = 0;
      final guard = DocumentCodeEditGuard(onBlocked: () => blocked++);
      editor.selection = af.Selection(
        start: af.Position(path: [0], offset: 2),
        end: af.Position(path: [2], offset: 2),
      );
      const replacement = TextEditingDeltaReplacement(
        oldText: 'before',
        replacedRange: TextRange(start: 2, end: 4),
        replacementText: 'x',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange.empty,
      );
      expect(guard.shouldRejectNonDeltaInput(replacement, editor), isTrue);
      expect(await guard.interceptReplace(replacement, editor, []), isTrue);
      editor.selection = af.Selection.collapsed(af.Position(path: [2]));
      final backspace = guard.shortcuts().first;
      expect(backspace.execute(editor), KeyEventResult.handled);
      editor.selection = af.Selection.collapsed(
        af.Position(path: [1], offset: 2),
      );
      expect(guard.shortcuts().last.execute(editor), KeyEventResult.handled);
      expect(blocked, 3);
      expect(code.delta!.toPlainText(), 'code');
      expect(editor.document.root.children, hasLength(3));
      editor.dispose();

      final unknown = documentCodeNode()..updateAttributes({'future': 'keep'});
      final other = af.EditorState(
        document: af.Document(root: af.pageNode(children: [unknown])),
      );
      other.selection = af.Selection.collapsed(af.Position(path: [0]));
      const emptyBackspace = TextEditingDeltaDeletion(
        oldText: '',
        deletedRange: TextRange(start: 0, end: 0),
        selection: TextSelection.collapsed(offset: 0),
        composing: TextRange.empty,
      );
      expect(guard.shouldRejectNonDeltaInput(emptyBackspace, other), isTrue);
      expect(await guard.interceptDelete(emptyBackspace, other), isTrue);
      expect(unknown.attributes['future'], 'keep');
      expect(other.document.root.children.single, same(unknown));
      other.dispose();
    },
  );
}
