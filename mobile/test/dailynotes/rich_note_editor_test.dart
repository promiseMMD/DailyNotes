import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show PlatformException, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_block.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  Widget app(Widget home) => TranslationProvider(
    child: MaterialApp(
      theme: buildMuiTheme(brightness: Brightness.light),
      localizationsDelegates: const [
        AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      builder: (context, child) =>
          // The application still uses this bridge during migration.
          // ignore: deprecated_member_use
          MaterialUiCompatibilityBridge(child: child!),
      home: home,
    ),
  );

  testWidgets(
    'DN-320 narrow note Aa keeps mixed links distinct until explicit replacement',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final href = AppFlowyRichTextKeys.href;
      final bold = AppFlowyRichTextKeys.bold;
      const left = 'https://example.test/left';
      const right = 'https://example.test/right';
      const replacement = 'https://example.test/both';
      final editor = EditorState(
        document: Document(
          root: pageNode(
            children: [
              paragraphNode(
                delta: Delta()
                  ..insert('前')
                  ..insert('甲', attributes: {href: left, bold: true})
                  ..insert('乙', attributes: {href: right})
                  ..insert('后'),
              ),
            ],
          ),
        ),
      );
      tester.view.physicalSize = const Size(320, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, testEditor: editor)),
      );
      await tester.pumpAndSettle();
      final selection = Selection.single(
        path: [0],
        startOffset: 1,
        endOffset: 3,
      );
      editor.selection = selection;
      await tester.pumpAndSettle();
      final original = jsonEncode(editor.document.toJson());
      Finder key(String name) => find.byKey(ValueKey(name));
      Future<void> tap(String name) async {
        final button = key(name);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button.hitTestable());
        await tester.pumpAndSettle();
      }

      final address = key('rich-link-address');
      String input(Finder field) =>
          tester.widget<TextField>(field).controller!.text;

      await tap('rich-floating-format');
      expect(key('rich-format-link'), findsNothing);
      await tap('rich-format-expand');
      final link = key('rich-format-link');
      expect(tester.widget<IconButton>(link).isSelected, isFalse);
      await tap('rich-format-link');
      expect(input(key('rich-link-text')), '甲乙');
      expect(input(address), isEmpty);
      expect(find.text(l10n.dailynotes.editorLinkMixedHint), findsOneWidget);
      expect(key('rich-link-remove'), findsOneWidget);
      await tap('rich-link-save');
      expect(find.text(l10n.dailynotes.editorLinkInvalid), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('rich-format-extra'), findsOneWidget);
      expect(editor.selection, selection);
      expect(jsonEncode(editor.document.toJson()), original);
      expect(store.notes, isEmpty);

      await tap('rich-format-link');
      await tester.enterText(address, replacement);
      await tap('rich-link-save');
      expect(key('rich-format-extra'), findsOneWidget);
      expect(editor.selection, selection);
      expect(tester.widget<IconButton>(link).isSelected, isTrue);
      await tap('rich-format-link');
      expect(input(address), replacement);
      expect(find.text(l10n.dailynotes.editorLinkMixedHint), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap('rich-format-${l10n.editor.toolbar.italic}');
      await tap('rich-format-done');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final saved = store.notes.single;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, note: saved)),
      );
      await tester.pumpAndSettle();
      final reopened = tester.widget<AppFlowyEditor>(
        find.byType(AppFlowyEditor),
      );
      expect(reopened.editorState.editable, isFalse);
      final delta = reopened.editorState.document.root.children.single.delta!;
      expect(delta.toPlainText(), '前甲乙后');
      expect(delta.slice(0, 1).first.attributes?[href], isNull);
      expect(delta.slice(3, 4).first.attributes?[href], isNull);
      for (final i in [1, 2]) {
        final attributes = delta.slice(i, i + 1).first.attributes!;
        expect(attributes[href], replacement);
        expect(attributes[AppFlowyRichTextKeys.italic], isTrue);
        expect(attributes[bold], i == 1 ? isTrue : isNull);
      }
      expect(store.notes.single.id, saved.id);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final visible in [true, false]) {
    testWidgets('note Aa link preserves keyboard on cancel (visible=$visible)', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final editor = EditorState(
        document: Document(
          root: pageNode(children: [paragraphNode(text: 'alpha beta')]),
        ),
      );
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = visible
          ? const FakeViewPadding(bottom: 300)
          : FakeViewPadding.zero;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, testEditor: editor)),
      );
      await tester.pumpAndSettle();
      final selection = Selection.single(path: [0], startOffset: 0, endOffset: 5);
      editor.selection = selection;
      await tester.pumpAndSettle();
      final original = jsonEncode(editor.document.toJson());
      final canvas = find.byType(AppFlowyEditor);
      final element = tester.element(canvas);
      final aa = visible ? 'rich-toolbar-format' : 'rich-floating-format';
      await tester.tap(find.byKey(ValueKey(aa)));
      await tester.pumpAndSettle();
      final link = find.byKey(const ValueKey('rich-format-link'));
      final address = find.byKey(const ValueKey('rich-link-address'));
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      tester.testTextInput.log.clear();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(address, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.log.map((c) => c.method), isNot(anyOf(
        contains('TextInput.show'), contains('TextInput.hide'),
        contains('TextInput.clearClient'),
      )));
      expect(address, findsNothing);
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      expect(tester.element(canvas), same(element));
      expect(tester.widget<AppFlowyEditor>(canvas).editorState, same(editor));
      expect(editor.selection, selection);
      expect(jsonEncode(editor.document.toJson()), original);
      expect(store.pendingOperationCount, 0);

      Future<void> typeUrl() async {
        await tester.ensureVisible(link);
        await tester.tap(link);
        await tester.pumpAndSettle();
        await tester.tap(address);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        tester.testTextInput.enterText('example.com');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(address).controller!.text, 'example.com');
      }

      await typeUrl();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(editor.selection, selection);
      expect(jsonEncode(editor.document.toJson()), original);
      expect(store.pendingOperationCount, 0);
      await typeUrl();
      await tester.tap(find.byKey(const ValueKey('rich-link-save')));
      await tester.pumpAndSettle();
      expect(tester.element(canvas), same(element));
      expect(editor.selection, selection);
      expect(jsonEncode(editor.document.toJson()), contains('"href":"https://example.com"'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
  }

  testWidgets(
    'toolbar formatting is saved as rich content and reopens read-only',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final editor = EditorState(
        document: Document(
          root: pageNode(children: [paragraphNode(text: 'alpha beta')]),
        ),
      );
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, testEditor: editor)),
      );
      await tester.pumpAndSettle();
      editor.selection = Selection.single(
        path: [0],
        startOffset: 0,
        endOffset: 5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('rich-format-panel')),
          matching: find.byTooltip(l10n.editor.toolbar.bold),
        ),
      );
      await tester.pumpAndSettle();
      final inlineCode = find.byKey(
        ValueKey('rich-format-${l10n.editor.toolbar.inlineCode}'),
      );
      final arrow = find.byKey(const ValueKey('rich-format-code-more'));
      await tester.ensureVisible(arrow);
      await tester.tap(arrow);
      await tester.pumpAndSettle();
      await tester.tap(inlineCode);
      await tester.pumpAndSettle();
      final link = find.byKey(const ValueKey('rich-format-link'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-text')),
        'alpha!',
      );
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-address')),
        'example.com',
      );
      await tester.tap(find.byKey(const ValueKey('rich-link-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rich-format-font')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-font-serif')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-format-font')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('rich-format-font')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsNothing);
      expect(find.byType(RichNoteEditorPage), findsOneWidget);
      await editor.apply(
        editor.transaction..insertNode([1], paragraphNode(text: 'second')),
      );
      tester
          .widget<DailyNotesDocumentCanvas>(
            find.byType(DailyNotesDocumentCanvas),
          )
          .focusNode
          .requestFocus();
      editor.selection = Selection(
        start: Position(path: [0], offset: 1),
        end: Position(path: [1], offset: 3),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      final multiLink = find.byKey(const ValueKey('rich-format-link'));
      await tester.ensureVisible(multiLink);
      await tester.tap(multiLink);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-link-text')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-address')),
        'example.com',
      );
      await tester.tap(find.byKey(const ValueKey('rich-link-save')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await editor.apply(
        editor.transaction..insertNode(
          [2],
          documentToggleNode(
            delta: Delta()..insert('group'),
            children: [
              paragraphNode(
                text: 'first nested',
                children: [paragraphNode(text: 'deeper nested')],
              ),
              paragraphNode(text: 'second nested'),
            ],
          ),
        ),
      );
      tester
          .widget<DailyNotesDocumentCanvas>(
            find.byType(DailyNotesDocumentCanvas),
          )
          .focusNode
          .requestFocus();
      editor.selection = Selection(
        start: Position(path: [2, 0], offset: 1),
        end: Position(path: [2, 1], offset: 3),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(multiLink);
      await tester.tap(multiLink);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-address')),
        'nested.example',
      );
      await tester.tap(find.byKey(const ValueKey('rich-link-save')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final toggle = editor.document.root.children[2];
      final hiddenBefore = jsonEncode(
        toggle.children.map((node) => node.toJson()).toList(),
      );
      await editor.apply(
        editor.transaction..insertNode([3], paragraphNode(text: 'tail')),
      );
      final canvasEditor = tester.widget<AppFlowyEditor>(
        find.byType(AppFlowyEditor),
      );
      final toggleBuilder =
          canvasEditor.blockComponentBuilders[DocumentToggleKeys.type]!
              as DocumentToggleBuilder;
      toggleBuilder.folds.setCollapsed(toggle, true);
      tester
          .widget<DailyNotesDocumentCanvas>(
            find.byType(DailyNotesDocumentCanvas),
          )
          .focusNode
          .requestFocus();
      editor.selection = Selection(
        start: Position(path: [0], offset: 1),
        end: Position(path: [3], offset: 3),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
      await tester.pumpAndSettle();
      expect(
        jsonEncode(toggle.children.map((node) => node.toJson()).toList()),
        hiddenBefore,
      );
      expect(
        toggle.delta!.first.attributes?[AppFlowyRichTextKeys.bold],
        isTrue,
      );
      editor.selection = Selection(
        start: Position(path: [2], offset: 1),
        end: Position(path: [3], offset: 3),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(multiLink);
      await tester.tap(multiLink);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-address')),
        'visible.example',
      );
      await tester.tap(find.byKey(const ValueKey('rich-link-save')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(toggleBuilder.folds.isCollapsed(toggle), isTrue);
      expect(
        jsonEncode(toggle.children.map((node) => node.toJson()).toList()),
        hiddenBefore,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.notes, hasLength(1));
      expect(store.notes.single.documentJson, contains('"bold":true'));
      expect(store.notes.single.documentJson, contains('"code":true'));
      expect(
        store.notes.single.documentJson,
        contains('"href":"https://example.com"'),
      );
      expect(
        store.notes.single.documentJson,
        contains('"font_family":"serif"'),
      );
      expect(store.notes.single.body, contains('alpha! beta'));
      expect(store.notes.single.body, contains('second'));
      final savedDocument = Document.fromJson(
        jsonDecode(store.notes.single.documentJson!),
      );
      expect(
        savedDocument.root.children
            .elementAt(1)
            .delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://example.com',
      );
      final savedToggle = savedDocument.root.children.elementAt(2);
      expect(savedToggle.type, DocumentToggleKeys.type);
      expect(
        savedToggle.delta!.first.attributes?[AppFlowyRichTextKeys.bold],
        isTrue,
      );
      expect(
        savedToggle.delta!
            .slice(1, 2)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://visible.example',
      );
      expect(
        savedDocument.root.children.last.delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://visible.example',
      );
      for (final child in savedToggle.children) {
        for (final operation in child.delta!) {
          expect(operation.attributes?[AppFlowyRichTextKeys.bold], isNull);
        }
      }
      expect(
        savedToggle.children[0].delta!
            .slice(1, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://nested.example',
      );
      expect(
        savedToggle.children[1].delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://nested.example',
      );
      expect(
        savedToggle
            .children[0]
            .children
            .single
            .delta!
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://nested.example',
      );
      final saved = store.notes.single;
      await tester.pumpWidget(const SizedBox());
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpWidget(
        app(RichNoteEditorPage(store: store, note: saved)),
      );
      await tester.pumpAndSettle();
      final reopened = tester.widget<AppFlowyEditor>(
        find.byType(AppFlowyEditor),
      );
      expect(reopened.editorState.editable, isFalse);
      expect(
        jsonEncode(reopened.editorState.document.toJson()),
        contains('"bold":true'),
      );
      expect(
        jsonEncode(reopened.editorState.document.toJson()),
        contains('"code":true'),
      );
      expect(
        jsonEncode(reopened.editorState.document.toJson()),
        contains('"font_family":"serif"'),
      );
      expect(
        reopened.editorState.document.root.children
            .elementAt(1)
            .delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://example.com',
      );
      final reopenedToggle = reopened.editorState.document.root.children
          .elementAt(2);
      expect(reopenedToggle.type, DocumentToggleKeys.type);
      expect(
        reopenedToggle.delta!.first.attributes?[AppFlowyRichTextKeys.bold],
        isTrue,
      );
      expect(
        reopenedToggle.delta!
            .slice(1, 2)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://visible.example',
      );
      expect(
        reopened.editorState.document.root.children.last.delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://visible.example',
      );
      for (final child in reopenedToggle.children) {
        for (final operation in child.delta!) {
          expect(operation.attributes?[AppFlowyRichTextKeys.bold], isNull);
        }
      }
      expect(
        reopenedToggle.children[1].delta!
            .slice(0, 3)
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://nested.example',
      );
      expect(
        reopenedToggle
            .children[0]
            .children
            .single
            .delta!
            .first
            .attributes?[AppFlowyRichTextKeys.href],
        'https://nested.example',
      );
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    },
  );

  testWidgets('rich editor changes are saved in the note and its outbox', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final editor = EditorState.blank(withInitialText: true);
    await tester.binding.setSurfaceSize(const Size(430, 900));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, testEditor: editor),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).autoFocus,
      isTrue,
    );
    expect(editor.selection, isNotNull);
    await editor.insertText(0, '富文本测试', path: [0]);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(store.notes, hasLength(1));
    expect(store.notes.single.body, contains('富文本测试'));
    expect(store.notes.single.documentJson, contains('富文本测试'));
    expect(store.notes.single.documentVersion, 1);
    expect(store.pendingOperationCount, greaterThan(0));
    expect(find.byTooltip('本机已保存'), findsOneWidget);
    expect(find.text('本机已保存'), findsNothing);
    await tester.tap(find.byTooltip('本机已保存'));
    await tester.pumpAndSettle();
    expect(find.text('本机已保存'), findsOneWidget);
    expect(find.text('当前笔记尚未接入 WebDAV 同步'), findsOneWidget);
    await tester.tap(find.text('确认').last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets('failed transaction keeps editor text and never reports saved', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async => throw StateError('disk'),
    );
    await store.open();
    final editor = EditorState.blank(withInitialText: true);
    await tester.binding.setSurfaceSize(const Size(430, 900));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, testEditor: editor),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await editor.insertText(0, '未保存', path: [0]);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(store.notes, isEmpty);
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('本机已保存'), findsNothing);
    expect(editor.document.toJson().toString(), contains('未保存'));
    final draft = jsonEncode(editor.document.toJson());
    final messenger = tester.binding.defaultBinaryMessenger;
    var attempts = 0;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.setData') return null;
      if (++attempts == 1) throw PlatformException(code: 'clipboard_denied');
      copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(find.text('复制文档 JSON'), findsOneWidget);
    expect(find.text('应急导出 ZIP'), findsOneWidget);
    expect(find.text('重试'), findsWidgets);
    final labels = l10n.dailynotes;
    final copy = find.text(labels.copyRichJson);
    expect(attempts, 0);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(attempts, 1);
    expect(copied, isNull);
    expect(find.text(labels.copied), findsNothing);
    expect(find.text(labels.editorClipboardFailed).hitTestable(), findsOneWidget);
    expect(jsonEncode(editor.document.toJson()), draft);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(jsonDecode(copied!), {
      'format': 'dailynotes-appflowy-document',
      'version': 1,
      'title': '',
      'document': jsonDecode(draft),
    });
    expect(find.text(labels.editorClipboardFailed), findsNothing);
    expect(find.text(labels.unsavedExitTitle), findsOneWidget);
    expect(store.notes, isEmpty);
    expect(store.pendingOperationCount, 0);
    await tester.tap(find.text('放弃未保存内容'));
    await tester.pumpAndSettle();
    expect(find.text('确认丢失未保存内容？'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(editor.document.toJson().toString(), contains('未保存'));

    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
    await tester.binding.setSurfaceSize(null);
  });


  testWidgets('finishing note save on exit cannot open another app-bar dialog', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final release = Completer<void>();
    final entered = Completer<void>();
    final store = DailyNotesStore(db, beforeOutboxWrite: () async {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    });
    await store.open();
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      store.dispose();
      await db.close();
    });
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final editor = EditorState.blank(withInitialText: true);
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          AppFlowyEditorLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Builder(builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => RichNoteEditorPage(store: store, testEditor: editor),
            )),
            child: const Text('Open editor'),
          ),
        )),
      ),
    ));
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await editor.insertText(0, 'Saved once on exit', path: [0]);
    await tester.pump();
    await tester.runAsync(() => tester.tap(find.byIcon(LucideIcons.arrowLeft)));
    for (var i = 0; i < 70 && !entered.isCompleted; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(entered.isCompleted, isTrue);
    final status = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == l10n.dailynotes.saving,
    );
    final menu = find.byKey(const ValueKey('note-document-more'));
    expect(tester.widget<IconButton>(status).onPressed, isNull);
    expect(tester.widget<IconButton>(menu).onPressed, isNull);
    await tester.tap(status, warnIfMissed: false);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    release.complete();
    for (var i = 0; i < 70 && find.byType(RichNoteEditorPage).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(find.byType(RichNoteEditorPage), findsNothing);
    expect(find.text('Open editor'), findsOneWidget);
    expect(store.notes.single.body, contains('Saved once on exit'));
  });

  testWidgets('saved document reopens read-only with original content', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final source = EditorState.blank(withInitialText: true);
    await source.insertText(0, '已保存文本', path: [0]);
    final note = await store.saveRichNote(
      title: 'Title',
      plainText: '已保存文本',
      documentJson: jsonEncode(source.document.toJson()),
      documentVersion: 1,
    );
    source.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 900));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    expect(editor.editorState.editable, isFalse);
    expect(editor.autoFocus, isFalse);
    expect(editor.editorState.document.toJson().toString(), contains('已保存文本'));
    expect(find.byTooltip('解锁编辑'), findsOneWidget);
    final before = jsonEncode(editor.editorState.document.toJson());
    final pending = store.pendingOperationCount;
    AppFlowyClipboard.lastText = null;
    unawaited(
      editor.editorState.updateSelectionWithReason(
        Selection.single(path: [0], startOffset: 0, endOffset: 3),
        reason: SelectionUpdateReason.uiEvent,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-floating-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('rich-floating-bold')), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.byKey(const ValueKey('rich-floating-copy')));
    await tester.pumpAndSettle();
    expect(AppFlowyClipboard.lastText, '已保存');
    expect(jsonEncode(editor.editorState.document.toJson()), before);
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets('unknown node fields remain protected and cannot be edited', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    const raw =
        '{"document":{"type":"page","children":[{"type":"paragraph","future_field":"must keep"}]}}';
    final note = DailyNote(
      id: 'future',
      title: 'Title',
      body: 'preview',
      documentJson: raw,
      documentVersion: 1,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('文档格式暂不支持或内容损坏，已保留原文，请勿覆盖。'), findsOneWidget);
    expect(find.text('复制原始文档 JSON'), findsOneWidget);
    expect(store.pendingOperationCount, 0);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
  });
  testWidgets('a damaged table retains its original document for recovery', (
    tester,
  ) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = Document(
      root: pageNode(
        children: [
          TableNode.fromList([
            ['保留'],
          ]).node,
        ],
      ),
    );
    final broken =
        jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>;
    document.dispose();
    final table =
        ((broken['document'] as Map)['children'] as List).single as Map;
    (table['children'] as List).clear();
    final raw = jsonEncode(broken);
    final note = DailyNote(
      id: 'damaged-table',
      title: 'Title',
      body: '保留',
      documentJson: raw,
      documentVersion: 1,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppFlowyEditor), findsNothing);
    expect(find.text('文档格式暂不支持或内容损坏，已保留原文，请勿覆盖。'), findsOneWidget);
    await tester.tap(find.text('复制原始文档 JSON'));
    await tester.pumpAndSettle();
    expect(copied, raw);
    expect(store.pendingOperationCount, 0);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
  });
  testWidgets(
    'delete moves a rich note to trash and restoration preserves the document',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final source = EditorState.blank(withInitialText: true);
      await source.insertText(0, '保留格式', path: [0]);
      final original = jsonEncode(source.document.toJson());
      final note = await store.saveRichNote(
        title: 'Title',
        plainText: '保留格式',
        documentJson: original,
        documentVersion: 1,
      );
      source.dispose();
      await tester.binding.setSurfaceSize(const Size(430, 900));
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              AppFlowyEditorLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          RichNoteEditorPage(store: store, note: note),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SimpleDialogOption>(
              find.byKey(const ValueKey('note-document-delete')),
            )
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(store.notes.single.id, note.id);
      expect(store.deletedNotes, isEmpty);
      await tester.tap(find.byTooltip('解锁编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-delete')));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      editor.editable = false;
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(store.notes.single.id, note.id);
      expect(store.deletedNotes, isEmpty);
      editor.editable = true;
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-delete')));
      await tester.pumpAndSettle();
      expect(find.text('删除这篇笔记？'), findsOneWidget);
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(store.notes, isEmpty);
      expect(store.deletedNotes.single.documentJson, original);
      await store.restoreNote(note.id);
      expect(store.notes.single.documentJson, original);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    },
  );
  testWidgets('delete is blocked if the latest rich edit cannot be saved', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var fail = false;
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (fail) throw StateError('disk');
      },
    );
    await store.open();
    final source = EditorState.blank(withInitialText: true);
    await source.insertText(0, 'original', path: [0]);
    final note = await store.saveRichNote(
      title: 'Title',
      plainText: 'original',
      documentJson: jsonEncode(source.document.toJson()),
      documentVersion: 1,
    );
    source.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 900));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: RichNoteEditorPage(store: store, note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('解锁编辑'));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
        .editorState;
    fail = true;
    await editor.insertText(8, ' latest', path: [0]);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('note-document-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('note-document-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(store.notes.single.id, note.id);
    expect(store.deletedNotes, isEmpty);
    expect(editor.document.toJson().toString(), contains('latest'));
    expect(find.textContaining('保存失败'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets('confirming equivalent ordered tags preserves the note revision', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2026, 1, 1);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final doc = Document(root: pageNode(children: [paragraphNode(text: 'Body')]));
    final note = await store.saveRichNote(
      title: 'Title',
      plainText: 'Body',
      documentJson: jsonEncode(doc.toJson()),
      documentVersion: 1,
      tags: ['East', 'West'],
    );
    final pending = store.pendingOperationCount;
    now = DateTime(2026, 1, 2);
    await tester.binding.setSurfaceSize(const Size(320, 900));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: RichNoteEditorPage(store: store, note: note),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> confirm([String? input]) async {
      await tap(find.byKey(const ValueKey('note-document-more')));
      await tap(find.byKey(const ValueKey('note-document-tags')));
      final dialog = find.byType(AlertDialog);
      final field = find.descendant(
        of: dialog,
        matching: find.byType(EditableText),
      );
      final editable = tester.state<EditableTextState>(field).renderEditable;
      final value = tester.widget<EditableText>(field).controller.text;
      expect(value, store.notes.single.tags.join(', '));
      // A trailing separator space can extend past a soft line break.
      for (final tag in note.tags) {
        final start = value.indexOf(tag);
        final boxes = editable.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: start + tag.length),
        );
        expect(boxes, isNotEmpty);
        for (final box in boxes) {
          expect(box.left, greaterThanOrEqualTo(-1));
          expect(box.right, lessThanOrEqualTo(editable.size.width + 1));
          expect(box.top, greaterThanOrEqualTo(-1));
          expect(box.bottom, lessThanOrEqualTo(editable.size.height + 1));
        }
      }
      if (input != null) {
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(TextField)),
          input,
        );
      }
      await tap(find.descendant(of: dialog, matching: find.text('确认')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('解锁编辑'));
    for (final input in [null, ' East ， West, East, ']) {
      await confirm(input);
      final current = store.notes.single;
      expect(current.storageRevision, note.storageRevision);
      expect(current.updatedAt, note.updatedAt);
      expect(current.tags, note.tags);
      expect(store.pendingOperationCount, pending);
    }
    await confirm('West, East');
    final changed = store.notes.single;
    expect(changed.id, note.id);
    expect(changed.body, note.body);
    expect(changed.documentJson, note.documentJson);
    expect(changed.tags, ['West', 'East']);
    expect(changed.storageRevision, note.storageRevision! + 1);
    expect(changed.updatedAt.isAfter(note.updatedAt), isTrue);
    expect(store.pendingOperationCount, pending + 1);

    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor));
    await editor.editorState.insertText(4, '!', path: [0]);
    await confirm();
    expect(store.notes.single.body, 'Body!');
    expect(store.notes.single.tags, changed.tags);
    expect(store.pendingOperationCount, pending + 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'moving a rich note and editing tags preserve its original document',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final folder = await store.createFolder('设备');
      final source = EditorState.blank(withInitialText: true);
      await source.insertText(0, '带格式的正文', path: [0]);
      final document = jsonEncode(source.document.toJson());
      final note = await store.saveRichNote(
        title: 'Title',
        plainText: '带格式的正文',
        documentJson: document,
        documentVersion: 1,
      );
      source.dispose();
      await tester.binding.setSurfaceSize(const Size(430, 900));
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              AppFlowyEditorLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: RichNoteEditorPage(store: store, note: note),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('解锁编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-folder')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设备').last);
      await tester.pumpAndSettle();
      expect(find.text('移动笔记'), findsOneWidget);
      await tester.tap(find.text('确认').last);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.notes.single.folderId, folder.id);
      expect(store.notes.single.documentJson, document);
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('note-document-tags')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '维护, 观察');
      await tester.tap(find.text('确认').last);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.notes.single.tags, ['维护', '观察']);
      expect(store.notes.single.documentJson, document);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    },
  );
  testWidgets(
    'locking after a rich save failure preserves edits through unlock and retry',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var fail = false;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (fail) throw StateError('disk');
        },
      );
      await store.open();
      final source = EditorState.blank(withInitialText: true);
      await source.insertText(0, 'original', path: [0]);
      final note = await store.saveRichNote(
        title: 'Title',
        plainText: 'original',
        documentJson: jsonEncode(source.document.toJson()),
        documentVersion: 1,
      );
      source.dispose();
      await tester.binding.setSurfaceSize(const Size(430, 900));
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              AppFlowyEditorLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: RichNoteEditorPage(store: store, note: note),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('解锁编辑'));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      fail = true;
      await editor.insertText(8, ' latest', path: [0]);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('锁定编辑'));
      await tester.pumpAndSettle();
      expect(editor.editable, isFalse);
      expect(find.textContaining('保存失败'), findsOneWidget);
      expect(editor.document.toJson().toString(), contains('latest'));
      await tester.tap(find.byTooltip('解锁编辑'));
      await tester.pumpAndSettle();
      expect(editor.editable, isTrue);
      fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(store.notes.single.body, contains('latest'));
      expect(find.byTooltip('本机已保存'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    },
  );
}
