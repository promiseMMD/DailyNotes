// The app still uses this bridge during its Material migration.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
// Exercise the actual mobile keyboard and its input buffer.
// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/ime/non_delta_input_service.dart';
// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/keyboard_service_widget.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_block.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_edit_guard.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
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
    home: Scaffold(body: child),
  ),
);

class _DelayedInputInterceptor extends af.AppFlowyKeyboardServiceInterceptor {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> interceptInsert(
    TextEditingDeltaInsertion insertion,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async {
    entered.complete();
    await release.future;
    return false;
  }
}

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDown(() => getIt.reset());

  test('guards hidden boundaries and cross-toggle selection only', () async {
    final before = af.paragraphNode(text: '前文');
    final hidden = af.paragraphNode(text: '隐藏内容');
    final toggle = documentToggleNode(
      collapsed: true,
      delta: af.Delta()..insert('折叠标题'),
      children: [hidden],
    );
    final after = af.paragraphNode(text: '后文');
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(children: [before, toggle, after]),
      ),
    );
    final folds = DocumentToggleController();
    var blocked = 0;
    final guard = DocumentToggleEditGuard(
      folds: folds,
      onBlocked: () => blocked++,
    );
    final shortcuts = guard.shortcuts();
    final original = jsonEncode(editor.document.toJson());

    editor.selection = af.Selection.single(path: [2], startOffset: 0);
    expect(shortcuts[0].execute(editor), KeyEventResult.handled);
    editor.selection = af.Selection.single(path: [0], startOffset: 2);
    expect(shortcuts[1].execute(editor), KeyEventResult.handled);
    editor.selection = af.Selection.single(path: [1], startOffset: 0);
    expect(shortcuts[0].execute(editor), KeyEventResult.handled);
    editor.selection = af.Selection(
      start: af.Position(path: [0], offset: 1),
      end: af.Position(path: [2], offset: 1),
    );
    expect(shortcuts[0].execute(editor), KeyEventResult.handled);
    expect(shortcuts[1].execute(editor), KeyEventResult.handled);
    expect(shortcuts[2].execute(editor), KeyEventResult.handled);
    expect(
      await guard.interceptReplace(
        const TextEditingDeltaReplacement(
          oldText: '前文后文',
          replacedRange: TextRange(start: 0, end: 2),
          replacementText: '新',
          selection: TextSelection.collapsed(offset: 1),
          composing: TextRange(start: 0, end: 1),
        ),
        editor,
        [],
      ),
      isTrue,
    );
    expect(jsonEncode(editor.document.toJson()), original);
    expect(blocked, 7);

    folds.setCollapsed(toggle, false);
    editor.selection = af.Selection.single(path: [2], startOffset: 0);
    expect(shortcuts[0].execute(editor), KeyEventResult.ignored);
    editor.selection = af.Selection.single(path: [0], startOffset: 1);
    expect(shortcuts[0].execute(editor), KeyEventResult.ignored);
    expect(shortcuts[1].execute(editor), KeyEventResult.ignored);
    editor.editable = false;
    expect(shortcuts[0].execute(editor), KeyEventResult.ignored);
    expect(jsonEncode(editor.document.toJson()), original);
    folds.dispose();
    editor.dispose();
  });

  test('IME boundary leaves toggle heading backspace available', () async {
    final heading = documentToggleNode(
      level: 1,
      collapsed: true,
      delta: af.Delta()..insert('标题'),
      children: [af.paragraphNode(text: '子内容')],
    );
    final editor = af.EditorState(
      document: af.Document(root: af.pageNode(children: [heading])),
    );
    final folds = DocumentToggleController();
    final guard = DocumentToggleEditGuard(folds: folds, onBlocked: () {});
    editor.selection = af.Selection.single(path: [0], startOffset: 0);
    expect(
      await guard.interceptDelete(
        const TextEditingDeltaDeletion(
          oldText: '标题',
          deletedRange: TextRange.collapsed(0),
          selection: TextSelection.collapsed(offset: 0),
          composing: TextRange.empty,
        ),
        editor,
      ),
      isFalse,
    );
    folds.dispose();
    editor.dispose();
  });

  for (final operation in ['insert', 'delete', 'compose']) {
    testWidgets('IME $operation across a toggle restores the input buffer', (
      tester,
    ) async {
      final first = af.paragraphNode(text: '前文');
      final toggle = documentToggleNode(
        collapsed: true,
        delta: af.Delta()..insert('折叠标题'),
        children: [af.paragraphNode(text: '隐藏内容')],
      );
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(
            children: [
              first,
              toggle,
              af.paragraphNode(text: '后文'),
            ],
          ),
        ),
      );
      final focus = FocusNode();
      final scroll = af.EditorScrollController(editorState: editor);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
        editor.dispose();
        focus.dispose();
      });
      await tester.pumpWidget(
        _app(
          DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final keyboard =
          editor.service.keyboardServiceKey.currentState!
              as KeyboardServiceWidgetState;
      expect(
        keyboard.interceptors.whereType<DocumentToggleEditGuard>(),
        hasLength(1),
      );
      final input = keyboard.textInputService as NonDeltaTextInputService;
      focus.requestFocus();
      editor.selection = af.Selection(
        start: af.Position(path: [0], offset: 1),
        end: af.Position(path: [2], offset: 1),
      );
      await tester.pumpAndSettle();
      final original = jsonEncode(editor.document.toJson());
      final originalSelection = editor.selection;
      final oldValue = input.currentTextEditingValue!;
      expect(input.isInputSettled, isTrue);
      final index = oldValue.text.indexOf(RegExp(r'[^\s]'));
      expect(index, greaterThan(0));
      final end = operation == 'insert' ? index : index + 1;
      final replacement = operation == 'delete' ? '' : '你';
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: oldValue.text.replaceRange(index, end, replacement),
          selection: TextSelection.collapsed(
            offset: index + replacement.length,
          ),
          composing: operation == 'compose'
              ? TextRange(start: index, end: index + 1)
              : TextRange.empty,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), original);
      expect(editor.selection, originalSelection);
      expect(input.currentTextEditingValue?.text, oldValue.text);
      expect(input.currentTextEditingValue?.selection, oldValue.selection);
      expect(input.isInputSettled, isTrue);
      expect(find.text(l10n.dailynotes.toggleComplexSelection), findsOneWidget);

      editor.selection = af.Selection.single(path: [0], startOffset: 1);
      await tester.pumpAndSettle();
      final current = input.currentTextEditingValue!;
      final cursor = current.selection.extentOffset;
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: current.text.replaceRange(cursor, cursor, '新'),
          selection: TextSelection.collapsed(offset: cursor + 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(first.delta!.toPlainText(), '前新文');
      expect(toggle.children.single.delta!.toPlainText(), '隐藏内容');
      if (operation == 'insert') {
        editor.selection = af.Selection.single(path: [2], startOffset: 1);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(toggle.children, hasLength(2));
        expect(toggle.children.last.delta!.toPlainText(), '后文');
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'hardware deletion and clipboard shortcuts preserve hidden blocks',
    (tester) async {
      final first = af.paragraphNode(text: '前文');
      final toggle = documentToggleNode(
        collapsed: true,
        delta: af.Delta()..insert('折叠标题'),
        children: [af.paragraphNode(text: '隐藏内容')],
      );
      final after = af.paragraphNode(text: '后文');
      final editor = af.EditorState(
        document: af.Document(
          root: af.pageNode(children: [first, toggle, after]),
        ),
      );
      final focus = FocusNode();
      final scroll = af.EditorScrollController(editorState: editor);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
        editor.dispose();
        focus.dispose();
      });
      await tester.pumpWidget(
        _app(
          DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final original = jsonEncode(editor.document.toJson());
      focus.requestFocus();
      editor.selection = af.Selection.single(path: [2], startOffset: 0);
      await tester.pumpAndSettle();
      final keyboard =
          editor.service.keyboardServiceKey.currentState!
              as KeyboardServiceWidgetState;
      expect(
        await keyboard.textInputService.onDelete(
          const TextEditingDeltaDeletion(
            oldText: '后文',
            deletedRange: TextRange.collapsed(0),
            selection: TextSelection.collapsed(offset: 0),
            composing: TextRange.empty,
          ),
        ),
        isFalse,
      );
      expect(jsonEncode(editor.document.toJson()), original);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), original);
      editor.selection = af.Selection.single(path: [0], startOffset: 2);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), original);

      editor.selection = af.Selection(
        start: af.Position(path: [0], offset: 1),
        end: af.Position(path: [2], offset: 1),
      );
      await tester.pumpAndSettle();
      for (final key in [LogicalKeyboardKey.keyX, LogicalKeyboardKey.keyV]) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(jsonEncode(editor.document.toJson()), original);
      }
      editor.selection = af.Selection.single(path: [2], startOffset: 1);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(after.delta!.toPlainText(), '文');
      expect(toggle.children.single.delta!.toPlainText(), '隐藏内容');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keyboard interceptor follows an editor swap and detaches', (
    tester,
  ) async {
    final first = af.EditorState.blank(withInitialText: true);
    final second = af.EditorState.blank(withInitialText: true);
    final firstFocus = FocusNode();
    final secondFocus = FocusNode();
    final firstScroll = af.EditorScrollController(editorState: first);
    final secondScroll = af.EditorScrollController(editorState: second);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      firstScroll.dispose();
      secondScroll.dispose();
      first.dispose();
      second.dispose();
      firstFocus.dispose();
      secondFocus.dispose();
    });
    Widget canvas(
      af.EditorState editor,
      FocusNode focus,
      af.EditorScrollController scroll,
    ) => _app(
      DailyNotesDocumentCanvas(
        editor: editor,
        focusNode: focus,
        scrollController: scroll,
        editable: true,
      ),
    );
    await tester.pumpWidget(canvas(first, firstFocus, firstScroll));
    await tester.pumpAndSettle();
    final firstKeyboard =
        first.service.keyboardServiceKey.currentState!
            as KeyboardServiceWidgetState;
    expect(
      firstKeyboard.interceptors.whereType<DocumentToggleEditGuard>(),
      hasLength(1),
    );
    await tester.pumpWidget(canvas(second, secondFocus, secondScroll));
    await tester.pumpAndSettle();
    final secondKeyboard =
        second.service.keyboardServiceKey.currentState!
            as KeyboardServiceWidgetState;
    expect(
      firstKeyboard.interceptors.whereType<DocumentToggleEditGuard>(),
      isEmpty,
    );
    expect(
      secondKeyboard.interceptors.whereType<DocumentToggleEditGuard>(),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
    expect(
      secondKeyboard.interceptors.whereType<DocumentToggleEditGuard>(),
      isEmpty,
    );
  });

  for (final disposeWhileWaiting in [false, true]) {
    testWidgets(
      disposeWhileWaiting
          ? 'pending input stops when the keyboard is disposed'
          : 'changing interceptors rejects stale input and keeps editing usable',
      (tester) async {
        final node = af.paragraphNode(text: '前文');
        final editor = af.EditorState(
          document: af.Document(root: af.pageNode(children: [node])),
        );
        final focus = FocusNode();
        final scroll = af.EditorScrollController(editorState: editor);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          scroll.dispose();
          editor.dispose();
          focus.dispose();
        });
        await tester.pumpWidget(
          _app(
            DailyNotesDocumentCanvas(
              editor: editor,
              focusNode: focus,
              scrollController: scroll,
              editable: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        editor.selection = af.Selection.single(path: [0], startOffset: 1);
        await tester.pumpAndSettle();
        final keyboard =
            editor.service.keyboardServiceKey.currentState!
                as KeyboardServiceWidgetState;
        final guard = keyboard.interceptors
            .whereType<DocumentToggleEditGuard>()
            .single;
        final delayed = _DelayedInputInterceptor();
        keyboard.registerInterceptor(delayed);
        const insertion = TextEditingDeltaInsertion(
          oldText: '前文',
          textInserted: '新',
          insertionOffset: 1,
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        );
        final pending = keyboard.textInputService.onInsert(insertion);
        await tester.pump();
        expect(delayed.entered.isCompleted, isTrue);
        if (disposeWhileWaiting) {
          await tester.pumpWidget(const SizedBox());
        } else {
          keyboard.unregisterInterceptor(guard);
        }
        delayed.release.complete();
        await tester.pump();
        expect(await pending, isFalse);
        expect(node.delta!.toPlainText(), '前文');
        if (!disposeWhileWaiting) {
          keyboard.unregisterInterceptor(delayed);
          keyboard.registerInterceptor(guard);
          expect(await keyboard.textInputService.onInsert(insertion), isTrue);
          await tester.pump(const Duration(milliseconds: 100));
          expect(node.delta!.toPlainText(), '前新文');
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
