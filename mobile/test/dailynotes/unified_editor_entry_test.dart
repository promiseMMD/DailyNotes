import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_editor/moodiary_editor.dart' show MoodiaryEditor;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/diary_entry_gateway.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_block.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/appflowy_preview_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _HeldDiaryWrites extends DiaryRepository {
  _HeldDiaryWrites(super.database);
  final insert = Completer<void>();
  final update = Completer<void>();
  int inserts = 0;
  int updates = 0;

  @override
  Future<bool> insertADiaryIfAbsent(Diary diary) async {
    inserts++;
    await insert.future;
    return super.insertADiaryIfAbsent(diary);
  }

  @override
  Future<bool> updateADiaryIfCurrent({
    required Diary newDiary,
    required Diary expectedSnapshot,
    IndexMode index = .inline,
  }) async {
    updates++;
    await update.future;
    return super.updateADiaryIfCurrent(
      newDiary: newDiary,
      expectedSnapshot: expectedSnapshot,
      index: index,
    );
  }
}

class _ChangedBeforeReadback extends DiaryRepository {
  _ChangedBeforeReadback(super.database);

  @override
  Future<bool> insertADiaryIfAbsent(Diary diary) async {
    final inserted = await super.insertADiaryIfAbsent(diary);
    if (inserted) {
      final other = af.EditorState.blank(withInitialText: true);
      await other.insertText(0, '另一份正文', path: [0]);
      await insertADiary(
        diary.copyWith(
          content: DailyNotesDocumentEnvelope.encode(other.document),
        ),
      );
      other.dispose();
    }
    return inserted;
  }
}

class _ReadbackFailureRepository extends DiaryRepository {
  _ReadbackFailureRepository(super.database);
  bool _failReadback = false;
  bool _injected = false;

  @override
  Future<bool> insertADiaryIfAbsent(Diary diary) async {
    final inserted = await super.insertADiaryIfAbsent(diary);
    if (inserted && !_injected) {
      _injected = true;
      _failReadback = true;
    }
    return inserted;
  }

  @override
  Future<Diary?> getDiaryByBusinessId(String id) async {
    if (_failReadback) {
      _failReadback = false;
      throw StateError('readback_interrupted');
    }
    return super.getDiaryByBusinessId(id);
  }
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  Widget app(Widget home) => TranslationProvider(
    child: MaterialApp(
      theme: buildMuiTheme(brightness: Brightness.light),
      localizationsDelegates: const [
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      // The test reproduces the app's current compatibility wrapper.
      // ignore: deprecated_member_use
      builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
      home: home,
    ),
  );

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
  }

  Future<void> applyInlineCode(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('rich-overflow-code'));
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
  }

  Future<void> applyAaLink(
    WidgetTester tester, {
    String? text,
    String address = 'example.com',
  }) async {
    final link = find.byKey(const ValueKey('rich-format-link'));
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    if (text != null) {
      await tester.enterText(
        find.byKey(const ValueKey('rich-link-text')),
        text,
      );
    }
    await tester.enterText(
      find.byKey(const ValueKey('rich-link-address')),
      address,
    );
    await tester.tap(find.byKey(const ValueKey('rich-link-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
  }

  Future<void> applyMultiBlockAaLink(
    WidgetTester tester,
    af.EditorState editor,
  ) async {
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    editor.selection = af.Selection(
      start: af.Position(path: [0], offset: 1),
      end: af.Position(path: [1], offset: 2),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
    await tester.pumpAndSettle();
    await applyAaLink(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-format-panel')), findsNothing);
  }

  Future<void> addLinkedToggle(
    WidgetTester tester,
    af.EditorState editor,
  ) async {
    final index = editor.document.root.children.length;
    await editor.apply(
      editor.transaction..insertNode(
        [index],
        documentToggleNode(
          delta: af.Delta()..insert('折叠标题'),
          children: [
            af.paragraphNode(
              text: '嵌套第一段',
              children: [af.paragraphNode(text: '更深一层')],
            ),
            af.paragraphNode(text: '嵌套第二段'),
          ],
        ),
      ),
    );
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    editor.selection = af.Selection(
      start: af.Position(path: [index, 0], offset: 1),
      end: af.Position(path: [index, 1], offset: 3),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
    await tester.pumpAndSettle();
    await applyAaLink(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  void expectLinkedToggle(af.Document document) {
    final toggle = document.root.children.firstWhere(
      (node) => node.type == DocumentToggleKeys.type,
    );
    expect(toggle.type, DocumentToggleKeys.type);
    expect(toggle.delta!.toPlainText(), '折叠标题');
    expect(toggle.children.map((node) => node.delta!.toPlainText()), [
      '嵌套第一段',
      '嵌套第二段',
    ]);
    expect(
      toggle.children[0].delta!
          .slice(1, 2)
          .first
          .attributes?[af.AppFlowyRichTextKeys.href],
      'https://example.com',
    );
    expect(
      toggle.children[1].delta!
          .slice(0, 3)
          .first
          .attributes?[af.AppFlowyRichTextKeys.href],
      'https://example.com',
    );
    expect(
      toggle.children[0].children.single.delta!.first.attributes?[af
          .AppFlowyRichTextKeys
          .href],
      'https://example.com',
    );
  }

  Future<void> formatAcrossFoldedToggle(
    WidgetTester tester,
    af.EditorState editor,
  ) async {
    final toggle = editor.document.root.children.last;
    final hiddenBefore = jsonEncode(
      toggle.children.map((node) => node.toJson()).toList(),
    );
    final trailingIndex = editor.document.root.children.length;
    await editor.apply(
      editor.transaction
        ..insertNode([trailingIndex], af.paragraphNode(text: '尾部内容')),
    );
    final canvasEditor = tester.widget<af.AppFlowyEditor>(
      find.byType(af.AppFlowyEditor),
    );
    final builder =
        canvasEditor.blockComponentBuilders[DocumentToggleKeys.type]!
            as DocumentToggleBuilder;
    builder.folds.setCollapsed(toggle, true);
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    editor.selection = af.Selection(
      start: af.Position(path: [0], offset: 1),
      end: af.Position(path: [trailingIndex], offset: 3),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
    await tester.pumpAndSettle();
    expect(builder.folds.isCollapsed(toggle), isTrue);
    expect(
      jsonEncode(toggle.children.map((node) => node.toJson()).toList()),
      hiddenBefore,
    );
    expect(
      toggle.delta!.first.attributes?[af.AppFlowyRichTextKeys.bold],
      isTrue,
    );
    editor.selection = af.Selection(
      start: af.Position(path: [trailingIndex - 1], offset: 1),
      end: af.Position(path: [trailingIndex], offset: 3),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
    await tester.pumpAndSettle();
    await applyAaLink(tester, address: 'visible.example');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(builder.folds.isCollapsed(toggle), isTrue);
    expect(
      jsonEncode(toggle.children.map((node) => node.toJson()).toList()),
      hiddenBefore,
    );
    expect(
      toggle.delta!.slice(1, 2).first.attributes?[af.AppFlowyRichTextKeys.href],
      'https://visible.example',
    );
  }

  void expectFoldedFormatting(af.Document document) {
    final toggle = document.root.children.firstWhere(
      (node) => node.type == DocumentToggleKeys.type,
    );
    expect(
      toggle.delta!.first.attributes?[af.AppFlowyRichTextKeys.bold],
      isTrue,
    );
    expect(
      toggle.delta!.slice(1, 2).first.attributes?[af.AppFlowyRichTextKeys.href],
      'https://visible.example',
    );
    for (final node in toggle.children) {
      for (final operation in node.delta!) {
        expect(operation.attributes?[af.AppFlowyRichTextKeys.bold], isNull);
      }
    }
    expect(
      document.root.children.last.delta!
          .slice(0, 3)
          .first
          .attributes?[af.AppFlowyRichTextKeys.bold],
      isTrue,
    );
    expect(
      document.root.children.last.delta!
          .slice(0, 3)
          .first
          .attributes?[af.AppFlowyRichTextKeys.href],
      'https://visible.example',
    );
  }

  Future<void> insertHeading(
    WidgetTester tester,
    af.EditorState editor, {
    required List<int> path,
    required int offset,
    required String text,
  }) async {
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    editor.selection = af.Selection.single(path: path, startOffset: offset);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-insert-h2')));
    await tester.pumpAndSettle();
    final insertedPath = [...path]..last += 1;
    await editor.insertText(0, text, path: insertedPath);
  }

  testWidgets('the actual new-diary route opens the shared editor', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    getIt.registerSingleton<DiaryRepository>(DiaryRepository(db));
    final router = createMobileRouter(
      initialLocation: NewDiaryRoute.path,
      navigatorKey: GlobalKey<NavigatorState>(),
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            af.AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          builder: (context, child) =>
              // The test reproduces the app's current compatibility wrapper.
              // ignore: deprecated_member_use
              MaterialUiCompatibilityBridge(child: child!),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RichDiaryPage), findsOneWidget);
    expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
    expect(find.byType(MoodiaryEditor), findsNothing);
    final canvasEditor = tester.widget<af.AppFlowyEditor>(
      find.byType(af.AppFlowyEditor),
    );
    expect(
      canvasEditor.editorStyle.padding,
      const EdgeInsets.symmetric(horizontal: 20),
    );
    expect(canvasEditor.editorStyle.mobileDragHandleBallSize, const Size(8, 8));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).decoration!.filled,
      isFalse,
    );
    expect(getIt<OpenDiaryRegistry>().snapshot(), hasLength(1));
    expect(getIt<OpenDiaryRegistry>().editingSnapshot(), hasLength(1));
    final t = l10n.dailynotes;
    await tester.tap(find.byTooltip(t.unsaved));
    await tester.pumpAndSettle();
    expect(find.text(t.diarySaveEmptyHint), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await getIt<DiaryRepository>().getAllDiaries(), isEmpty);
    await canvasEditor.editorState.insertText(0, '路由测试', path: [0]);
    canvasEditor.editorState.selection = af.Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: 4,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-format-font')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-format-font-page')), findsOneWidget);
    tester.testTextInput.log.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(RichDiaryPage), findsOneWidget);
    expect(
      tester.testTextInput.log.map((call) => call.method),
      isNot(contains('TextInput.show')),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(getIt<OpenDiaryRegistry>().snapshot(), isEmpty);
    router.dispose();
    await getIt.unregister<DiaryRepository>();
    await db.close();
  });

  testWidgets('preview uses the same document canvas as the real editor', (
    tester,
  ) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
    expect(find.byType(af.MobileToolbarV2), findsNothing);
    expect(find.byKey(const ValueKey('rich-toolbar-insert')), findsOneWidget);
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await editor.insertText(0, 'preview', path: [0]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rich-overflow-undo')), findsNothing);
    expect(find.byKey(const ValueKey('rich-overflow-redo')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(editor.document.root.children.single.delta!.toPlainText(), isEmpty);
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect(
      editor.document.root.children.single.delta!.toPlainText(),
      'preview',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('table example is isolated from the preview document', (
    tester,
  ) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await editor.insertText(0, 'draft', path: [0]);
    await tester.pumpAndSettle();
    final original = jsonEncode(editor.document.toJson());
    await tester.tap(find.byKey(const ValueKey('simple-table-preview-button')));
    await tester.pumpAndSettle();
    expect(find.text('表格示例'), findsOneWidget);
    expect(find.text('这是静态示例，可在体验页的「+」中插入表格；体验内容不会保存。'), findsOneWidget);
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('B2'), findsOneWidget);
    expect(jsonEncode(editor.document.toJson()), original);
    await tester.tap(find.text('确认').last);
    await tester.pumpAndSettle();
    expect(find.text('A1'), findsNothing);
    expect(jsonEncode(editor.document.toJson()), original);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('table example fits a narrow, short viewport', (tester) async {
    await phone(tester);
    tester.view.physicalSize = const Size(320, 360);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('simple-table-preview-button')));
    await tester.pumpAndSettle();
    expect(find.text('表格示例'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('simple-table-preview-scroll')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DN-197 selecting a note title does not save it', (tester) async {
    await phone(tester);
    tester.view.resetViewInsets();
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2026, 12, 1, 9);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    final original = await store.saveNote(
      title: 'Project notes for December',
      body: '第一行\n\n第三行',
      tags: ['work'],
    );
    final pending = store.pendingOperationCount;
    now = now.add(const Duration(hours: 1));
    await tester.pumpWidget(app(DailyNotesNotesPage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(original.title).hitTestable());
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: find.byKey(const ValueKey('note-document-header')),
      matching: find.byType(TextField),
    );
    TextField field() => tester.widget<TextField>(title);
    bool titleFocused() => tester
        .widget<EditableText>(
          find.descendant(of: title, matching: find.byType(EditableText)),
        )
        .focusNode
        .hasFocus;
    Future<void> waitForAutosave() async {
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    void expectUnchanged() {
      final current = store.notes.single;
      expect(current.storageRevision, original.storageRevision);
      expect(current.updatedAt, original.updatedAt);
      expect(current.documentJson, isNull);
      expect(store.pendingOperationCount, pending);
    }

    expect(field().readOnly, isTrue);
    await tester.longPressAt(tester.getCenter(title) - const Offset(90, 0));
    await waitForAutosave();
    expect(field().controller!.selection.isCollapsed, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expectUnchanged();

    // DN-198: unlocking alone must not activate text input, even briefly.
    tester.testTextInput.log.clear();
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    expect(field().readOnly, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(
      tester.testTextInput.log.map((call) => call.method),
      isNot(contains('TextInput.show')),
    );
    expect(titleFocused(), isFalse);
    expectUnchanged();
    await tester.tap(title);
    await waitForAutosave();
    expect(titleFocused(), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(field().controller!.selection.isCollapsed, isTrue);
    expectUnchanged();

    await tester.enterText(title, '十二月项目笔记');
    await waitForAutosave();
    final saved = store.notes.single;
    expect(saved.id, original.id);
    expect(saved.title, '十二月项目笔记');
    expect(saved.body, original.body);
    expect(saved.tags, original.tags);
    expect(saved.storageRevision, original.storageRevision! + 1);
    expect(store.pendingOperationCount, pending + 1);

    await tester.tap(find.byTooltip(l10n.dailynotes.lockEditing));
    await waitForAutosave();
    expect(field().readOnly, isTrue);
    expect(titleFocused(), isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(store.notes.single.storageRevision, saved.storageRevision);
    expect(store.pendingOperationCount, pending + 1);
  });

  testWidgets(
    'existing plain note opens in the shared canvas and retains blank lines',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final note = await store.saveNote(title: '旧笔记', body: '第一行\n\n第三行');
      await tester.pumpWidget(app(DailyNotesNotesPage(store: store)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('旧笔记').first);
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor.insertText(3, '续', path: [2]);
      await insertHeading(tester, editor, path: [2], offset: 4, text: '笔记标题');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      final saved = store.notes.singleWhere((value) => value.id == note.id);
      expect(saved.body, '第一行\n\n第三行续\n笔记标题');
      expect(saved.documentJson, isNotNull);
      expect(saved.documentJson, contains('"type":"heading"'));
      expect(saved.documentJson, contains('笔记标题'));
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    },
  );

  testWidgets(
    'new diary uses AppFlowy and reopens its formatted saved document',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final repository = DiaryRepository(db);
      await tester.pumpWidget(app(RichDiaryPage(repository: repository)));
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
      expect(find.byType(MoodiaryEditor), findsNothing);
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor.insertText(0, '日记正文', path: [0]);
      await insertHeading(tester, editor, path: [0], offset: 4, text: '日记标题');
      editor.selection = af.Selection.single(
        path: [0],
        startOffset: 0,
        endOffset: 4,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
      await tester.pumpAndSettle();
      await applyInlineCode(tester);
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      await tester.tap(
        find.byKey(ValueKey('rich-format-${l10n.dailynotes.editorTextColor}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('rich-quick-color-text-0xffdb3636')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-color-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      await applyAaLink(tester, text: '日记正文参考');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsNothing);
      expect(find.byType(RichDiaryPage), findsOneWidget);
      await applyMultiBlockAaLink(tester, editor);
      await addLinkedToggle(tester, editor);
      await formatAcrossFoldedToggle(tester, editor);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      final saved = (await repository.getAllDiaries()).single;
      expect(saved.contentText, contains('日记正文参考'));
      expect(saved.contentText, contains('日记标题'));
      expect(
        DailyNotesDocumentEnvelope.hasNativeDocument(saved.content),
        isTrue,
      );
      expect(
        jsonEncode(DailyNotesDocumentEnvelope.decode(saved.content).toJson()),
        contains('"bold":true'),
      );
      expect(
        jsonEncode(DailyNotesDocumentEnvelope.decode(saved.content).toJson()),
        contains('"code":true'),
      );
      expect(
        jsonEncode(DailyNotesDocumentEnvelope.decode(saved.content).toJson()),
        contains('0xffdb3636'),
      );
      expect(
        jsonEncode(DailyNotesDocumentEnvelope.decode(saved.content).toJson()),
        contains('"href":"https://example.com"'),
      );
      final diaryHeading = DailyNotesDocumentEnvelope.decode(saved.content)
          .root
          .children
          .elementAt(1);
      expect(
        diaryHeading.delta!
            .slice(0, 2)
            .first
            .attributes?[af.AppFlowyRichTextKeys.href],
        'https://example.com',
      );
      expectLinkedToggle(DailyNotesDocumentEnvelope.decode(saved.content));
      expectFoldedFormatting(DailyNotesDocumentEnvelope.decode(saved.content));
      await tester.pumpWidget(const SizedBox());
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpWidget(
        app(
          DailyNotesDiaryEntryGateway(
            repository: repository,
            diaryId: saved.id,
            legacy: (_) => const Text('legacy'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
      expect(find.text('legacy'), findsNothing);
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editable,
        isFalse,
      );
      expectLinkedToggle(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .document,
      );
      expectFoldedFormatting(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .document,
      );
      await tester.pumpWidget(const SizedBox());
      await db.close();
    },
  );

  testWidgets('confirmed diary persists across a fresh SQLite connection', (
    tester,
  ) async {
    await phone(tester);
    final directory = Directory.systemTemp.createTempSync('daily-notes-diary-');
    final file = File('${directory.path}/diary.sqlite');
    final writerDb = MoodiaryDatabase.forTesting(NativeDatabase(file));
    var writerClosed = false;
    MoodiaryDatabase? readerDb;
    addTearDown(() async {
      try {
        if (!writerClosed) await writerDb.close();
        await readerDb?.close();
      } finally {
        directory.deleteSync(recursive: true);
      }
    });

    final writer = DiaryRepository(writerDb);
    final initial = await tester.runAsync(writer.getAllDiaries);
    expect(initial, isEmpty);
    await tester.pumpWidget(app(RichDiaryPage(repository: writer)));
    await tester.pumpAndSettle();

    const text = '假数据：本机保存回归 A1';
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await editor.insertText(0, text, path: [0]);
    editor.selection = af.Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: text.length,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));

    await tester.pump(const Duration(milliseconds: 700));
    final confirmed = find.byTooltip(l10n.dailynotes.savedLocally);
    // The debounce uses the widget clock, but file I/O can need a real turn.
    for (var tick = 0; tick < 100 && confirmed.evaluate().isEmpty; tick++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(confirmed, findsOneWidget);
    final saved = (await tester.runAsync(writer.getAllDiaries))!.single;
    expect(saved.contentText, text);
    expect(saved.content, contains('"bold":true'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(writerDb.close);
    writerClosed = true;

    final freshDb = MoodiaryDatabase.forTesting(NativeDatabase(file));
    readerDb = freshDb;
    final reader = DiaryRepository(freshDb);
    final reopened = (await tester.runAsync(reader.getAllDiaries))!.single;
    expect(reopened.id, saved.id);
    expect(reopened.contentText, text);
    expect(reopened.content, saved.content);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpWidget(
      app(
        DailyNotesDiaryEntryGateway(
          repository: reader,
          diaryId: saved.id,
          legacy: (_) => const Text('legacy'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final canvas = tester.widget<af.AppFlowyEditor>(
      find.byType(af.AppFlowyEditor),
    );
    expect(canvas.editable, isFalse);
    expect(
      DailyNotesDocumentEnvelope.plainText(canvas.editorState.document),
      text,
    );
    expect(
      jsonEncode(canvas.editorState.document.toJson()),
      contains('"bold":true'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('DN-240 diary details track the latest edit and preserve focus', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _HeldDiaryWrites(db);
    addTearDown(() async {
      if (!repository.insert.isCompleted) repository.insert.complete();
      if (!repository.update.isCompleted) repository.update.complete();
      await db.close();
    });
    await tester.pumpWidget(app(RichDiaryPage(repository: repository)));
    await tester.pumpAndSettle();
    final canvas = tester.widget<DailyNotesDocumentCanvas>(
      find.byType(DailyNotesDocumentCanvas),
    );
    final editor = canvas.editor;
    final t = l10n.dailynotes;
    canvas.focusNode.requestFocus();
    await tester.pumpAndSettle();
    await editor.insertText(0, '甲', path: [0]);
    editor.selection = af.Selection.single(path: [0], startOffset: 1);
    await tester.pump();
    expect(canvas.focusNode.hasFocus, isTrue);
    final cursor = editor.selection;
    await tester.tap(find.byIcon(LucideIcons.clock));
    await tester.pump();
    expect(find.text(t.diarySaveQueuedHint), findsOneWidget);
    expect(repository.inserts, 0);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text(t.diarySaveWritingHint), findsOneWidget);
    expect(repository.inserts, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(canvas.focusNode.hasFocus, isTrue);
    expect(editor.selection, cursor);
    expect(DailyNotesDocumentEnvelope.plainText(editor.document), '甲');

    await editor.insertText(1, '乙', path: [0]);
    await tester.pump();
    await tester.tap(find.byTooltip(t.saving));
    await tester.pumpAndSettle();
    repository.insert.complete();
    await tester.pumpAndSettle();
    expect(repository.updates, 1);
    expect(find.text(t.diarySaveWritingHint), findsOneWidget);
    expect(find.text(t.savedLocally), findsNothing);
    final first = (await repository.getAllDiaries()).single;
    expect(first.contentText, '甲');
    repository.update.complete();
    await tester.pumpAndSettle();
    expect(find.text(t.diarySaveConfirmedHint), findsOneWidget);
    expect(find.text(t.diarySaveScope), findsOneWidget);
    final saved = (await repository.getAllDiaries()).single;
    expect(saved.id, first.id);
    expect(saved.contentText, '甲乙');
    await tester.tap(find.text(l10n.common.close));
    await tester.pumpAndSettle();
    expect(find.byTooltip(t.savedLocally), findsOneWidget);
    expect(canvas.focusNode.hasFocus, isTrue);
    expect(repository.inserts, 1);
    expect(repository.updates, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      app(
        DailyNotesDiaryEntryGateway(
          repository: repository,
          diaryId: saved.id,
          legacy: (_) => const Text('legacy'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.savedLocally));
    await tester.pumpAndSettle();
    expect(find.text(t.diarySaveConfirmedHint), findsOneWidget);
    await tester.tap(find.text(l10n.common.close));
    await tester.pumpAndSettle();
    final reopened = tester.widget<DailyNotesDocumentCanvas>(
      find.byType(DailyNotesDocumentCanvas),
    );
    expect(reopened.editor.editable, isFalse);
    expect(reopened.focusNode.hasFocus, isFalse);
    expect(
      DailyNotesDocumentEnvelope.plainText(reopened.editor.document),
      '甲乙',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'DN-240 a different body on readback cannot confirm a diary save',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repository = _ChangedBeforeReadback(db);
      await tester.pumpWidget(app(RichDiaryPage(repository: repository)));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<DailyNotesDocumentCanvas>(
            find.byType(DailyNotesDocumentCanvas),
          )
          .editor;
      final t = l10n.dailynotes;
      await editor.insertText(0, '当前草稿', path: [0]);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect((await repository.getAllDiaries()).single.contentText, '另一份正文');
      expect(find.byTooltip(t.savedLocally), findsNothing);
      expect(find.text(t.diarySaveUnconfirmed), findsOneWidget);
      await tester.tap(find.byTooltip(t.diarySaveUnconfirmed));
      await tester.pumpAndSettle();
      expect(find.text(t.diarySaveUnconfirmedHint), findsOneWidget);
      await tester.tap(find.text(l10n.common.close));
      await tester.pumpAndSettle();
      expect(find.text(t.diarySaveUnconfirmed), findsOneWidget);
      await tester.tap(find.text(t.retry));
      await tester.pumpAndSettle();
      expect(find.byTooltip(t.savedLocally), findsNothing);
      expect(DailyNotesDocumentEnvelope.plainText(editor.document), '当前草稿');
      expect((await repository.getAllDiaries()).single.contentText, '另一份正文');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('diary reconciles a committed write after readback fails', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _ReadbackFailureRepository(db);
    await tester.pumpWidget(app(RichDiaryPage(repository: repository)));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await editor.insertText(0, '甲', path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.diarySaveUnconfirmed), findsOneWidget);
    expect(find.byTooltip(l10n.dailynotes.savedLocally), findsNothing);
    await editor.insertText(1, '乙', path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    final diaries = await repository.getAllDiaries();
    expect(diaries, hasLength(1));
    expect(diaries.single.contentText, '甲乙');
    expect(find.text(l10n.dailynotes.saveFailed), findsNothing);
    expect(find.text(l10n.dailynotes.diarySaveUnconfirmed), findsNothing);
    expect(find.byTooltip(l10n.dailynotes.savedLocally), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await db.close();
  });

  testWidgets(
    'long-record append keeps a native draft until explicit submission',
    (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      final topic = Diary.create(
        title: '工作',
        content:
            '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
        contentText: '',
        imageName: [],
        audioName: [],
        videoName: [],
        tags: [ModDiary.topicTag],
        type: DiaryType.tiptap,
      );
      await diaries.insertADiary(topic);
      final repository = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: diaries,
      );
      final drafts = DailyNotesStore(db);
      await drafts.open();
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ModMonthComposer(
                      repository: repository,
                      topicId: topic.id,
                      topicTitle: topic.title,
                      monthKey: '2026-11',
                      initialDayKey: '2026-11-17',
                      draftStore: drafts,
                      draftKey: 'unified-test',
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesDocumentCanvas), findsOneWidget);
      expect(find.byType(MoodiaryEditor), findsNothing);
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor.insertText(0, '追加内容', path: [0]);
      await insertHeading(tester, editor, path: [0], offset: 4, text: '追加标题');
      editor.selection = af.Selection.single(
        path: [0],
        startOffset: 0,
        endOffset: 4,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-bold')));
      await tester.pumpAndSettle();
      await applyInlineCode(tester);
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rich-format-font')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('rich-format-font-page')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('rich-font-serif')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsOneWidget);
      await applyAaLink(tester, text: '追加内容参考');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rich-format-panel')), findsNothing);
      expect(find.byType(ModMonthComposer), findsOneWidget);
      await applyMultiBlockAaLink(tester, editor);
      await addLinkedToggle(tester, editor);
      await formatAcrossFoldedToggle(tester, editor);
      tester.view.physicalSize = const Size(320, 700);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final heading = editor.document.root.children[1];
      final beforeOutline = jsonEncode(editor.document.toJson());
      await tester.tap(
        find.byKey(const ValueKey('long-document-outline-button')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('outline-${heading.id}')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('long-document-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('long-document-outline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('outline-${heading.id}')));
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), beforeOutline);
      expect((await repository.load(topic.id, '2026-11')).blocks, isEmpty);
      tester.view.physicalSize = const Size(430, 900);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      final draft = drafts.draft('unified-test');
      expect(draft, isNotNull);
      expect(
        DailyNotesDocumentEnvelope.hasNativeDocument(draft!['body'] as String),
        isTrue,
      );
      expect(
        DailyNotesDocumentEnvelope.plainText(
          DailyNotesDocumentEnvelope.decode(draft['body'] as String),
        ),
        contains('追加内容参考'),
      );
      expect(
        DailyNotesDocumentEnvelope.plainText(
          DailyNotesDocumentEnvelope.decode(draft['body'] as String),
        ),
        contains('追加标题'),
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(draft['body'] as String).toJson(),
        ),
        contains('"code":true'),
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(draft['body'] as String).toJson(),
        ),
        contains('"font_family":"serif"'),
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(draft['body'] as String).toJson(),
        ),
        contains('"href":"https://example.com"'),
      );
      final draftHeading = DailyNotesDocumentEnvelope.decode(
        draft['body'] as String,
      ).root.children.elementAt(1);
      expect(
        draftHeading.delta!
            .slice(0, 2)
            .first
            .attributes?[af.AppFlowyRichTextKeys.href],
        'https://example.com',
      );
      expectLinkedToggle(
        DailyNotesDocumentEnvelope.decode(draft['body'] as String),
      );
      expectFoldedFormatting(
        DailyNotesDocumentEnvelope.decode(draft['body'] as String),
      );
      expect((await repository.load(topic.id, '2026-11')).blocks, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
      await tester.pumpAndSettle();
      final block = (await repository.load(topic.id, '2026-11')).blocks.single;
      expect(
        DailyNotesDocumentEnvelope.plainText(
          DailyNotesDocumentEnvelope.decode(block.tiptapJson),
        ),
        contains('追加标题'),
      );
      expect(
        DailyNotesDocumentEnvelope.hasNativeDocument(block.tiptapJson),
        isTrue,
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(block.tiptapJson).toJson(),
        ),
        contains('"bold":true'),
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(block.tiptapJson).toJson(),
        ),
        contains('"code":true'),
      );
      expect(
        jsonEncode(
          DailyNotesDocumentEnvelope.decode(block.tiptapJson).toJson(),
        ),
        contains('"href":"https://example.com"'),
      );
      final committedHeading = DailyNotesDocumentEnvelope.decode(
        block.tiptapJson,
      ).root.children.elementAt(1);
      expect(
        committedHeading.delta!
            .slice(0, 2)
            .first
            .attributes?[af.AppFlowyRichTextKeys.href],
        'https://example.com',
      );
      expectLinkedToggle(DailyNotesDocumentEnvelope.decode(block.tiptapJson));
      expectFoldedFormatting(
        DailyNotesDocumentEnvelope.decode(block.tiptapJson),
      );
      expect(drafts.draft('unified-test'), isNull);
      await tester.pumpWidget(
        app(
          ModMonthComposer(
            repository: repository,
            topicId: topic.id,
            topicTitle: topic.title,
            monthKey: '2026-11',
            block: block,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editable,
        isFalse,
      );
      expectLinkedToggle(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .document,
      );
      expectFoldedFormatting(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .document,
      );
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editable,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      drafts.dispose();
      await db.close();
    },
  );
}
