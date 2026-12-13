import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/appflowy_preview_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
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
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      // ignore: deprecated_member_use
      builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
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

  Future<af.EditorState> openPreview(WidgetTester tester) async {
    await phone(tester);
    await tester.pumpWidget(app(const AppFlowyPreviewPage()));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await editor.insertText(0, 'alpha beta', path: [0]);
    await tester.pumpAndSettle();
    return editor;
  }

  Future<void> select(
    WidgetTester tester,
    af.EditorState editor,
    int start,
    int end,
  ) async {
    editor.selection = af.Selection.single(
      path: [0],
      startOffset: start,
      endOffset: end,
    );
    tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .focusNode
        .requestFocus();
    await tester.pumpAndSettle();
  }

  void mockClipboard(
    WidgetTester tester,
    Future<Object?> Function(MethodCall) handler,
  ) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      handler,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  String body(af.EditorState editor) =>
      editor.document.root.children.single.delta!.toPlainText();

  Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 20));
      if (condition()) return;
    }
    fail('Timed out waiting for the clipboard UI');
  }

  bool toolbarReady(WidgetTester tester) {
    final button = find.byKey(const ValueKey('rich-toolbar-format'));
    return button.evaluate().isNotEmpty &&
        tester.widget<IconButton>(button).onPressed != null;
  }

  for (final relock in [false, true]) {
    testWidgets('ordinary note selection paste, relock=$relock', (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      const original = 'left old right';
      final note = await store.saveNote(title: 'Test', body: original);
      final pending = store.pendingOperationCount;
      final read = Completer<Object?>();
      final calls = <String>[];
      mockClipboard(tester, (call) async {
        // Flutter's standard selection UI can ask whether text exists. This
        // is not a clipboard content read or write.
        if (call.method == 'Clipboard.hasStrings') return {'value': true};
        if (call.method.startsWith('Clipboard.')) calls.add(call.method);
        if (call.method == 'Clipboard.getData') return read.future;
        return null;
      });
      af.EditorState current() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await tester.pumpWidget(app(RichNoteEditorPage(store: store, note: note)));
      await tester.pumpAndSettle();
      final editor = current();
      final paste = find.byKey(const ValueKey('rich-floating-paste-plain-text'));
      final t = l10n.dailynotes;
      await select(tester, editor, 5, 8);
      expect(paste, findsNothing);
      expect(calls, isEmpty);
      await tester.tap(find.byTooltip(t.unlockEditing));
      await tester.pumpAndSettle();
      await select(tester, editor, 5, 8);
      expect(find.byKey(const ValueKey('rich-floating-cut-preview')), findsNothing);
      expect(calls, isEmpty);
      await tester.tap(paste.hitTestable());
      await tester.pump();
      expect(calls, ['Clipboard.getData']);
      if (relock) {
        await tester.tap(find.byTooltip(t.lockEditing));
        await tester.pump();
        expect(find.byTooltip(t.unlockEditing), findsOneWidget);
      }
      read.complete({'text': 'A **B**'});
      if (relock) {
        await waitFor(tester, () =>
            find.text(t.editorClipboardUnavailable).evaluate().isNotEmpty);
      } else {
        await waitFor(tester, () => body(editor) == 'left A **B** right');
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final expected = relock ? original : 'left A **B** right';
      expect(body(editor), expected);
      await tester.pumpWidget(const SizedBox());
      final fresh = DailyNotesStore(db);
      addTearDown(fresh.dispose);
      await fresh.open();
      final saved = fresh.notes.single;
      expect(saved.id, note.id);
      expect(saved.body, expected);
      expect(fresh.pendingOperationCount, pending + (relock ? 0 : 1));
      await tester.pumpWidget(app(RichNoteEditorPage(store: fresh, note: saved)));
      await tester.pumpAndSettle();
      expect(body(current()), expected);
      expect(calls, ['Clipboard.getData']);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final relock in [false, true]) {
    testWidgets('ordinary diary selection paste, relock=$relock', (tester) async {
      await phone(tester);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      addTearDown(db.close);
      const original = 'left old right';
      final document = af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: original)]),
      );
      final seed = Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'R197 Diary',
        content: DailyNotesDocumentEnvelope.encode(document),
        contentText: original,
      );
      document.dispose();
      expect(await tester.runAsync(() => diaries.insertADiaryIfAbsent(seed)), isTrue);
      final diary = (await tester.runAsync(() => diaries.getDiaryByBusinessId(seed.id)))!;
      final read = Completer<Object?>();
      final calls = <String>[];
      mockClipboard(tester, (call) async {
        // Flutter's standard selection UI can ask whether text exists. This
        // is not a clipboard content read or write.
        if (call.method == 'Clipboard.hasStrings') return {'value': true};
        if (call.method.startsWith('Clipboard.')) calls.add(call.method);
        if (call.method == 'Clipboard.getData') return read.future;
        return null;
      });
      af.EditorState current() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await tester.pumpWidget(app(RichDiaryPage(repository: diaries, diary: diary)));
      await tester.pumpAndSettle();
      final editor = current();
      final paste = find.byKey(const ValueKey('rich-floating-paste-plain-text'));
      final t = l10n.dailynotes;
      await select(tester, editor, 5, 8);
      expect(paste, findsNothing);
      expect(calls, isEmpty);
      await tester.tap(find.byTooltip(t.unlockEditing));
      await tester.pumpAndSettle();
      await select(tester, editor, 5, 8);
      expect(find.byKey(const ValueKey('rich-floating-cut-preview')), findsNothing);
      expect(calls, isEmpty);
      await tester.tap(paste.hitTestable());
      await tester.pump();
      expect(calls, ['Clipboard.getData']);
      if (relock) {
        await tester.tap(find.byTooltip(t.lockEditing));
        await tester.pump();
        expect(find.byTooltip(t.unlockEditing), findsOneWidget);
      }
      read.complete({'text': 'A **B**'});
      if (relock) {
        await waitFor(tester, () =>
            find.text(t.editorClipboardUnavailable).evaluate().isNotEmpty);
      } else {
        await waitFor(tester, () => body(editor) == 'left A **B** right');
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final expected = relock ? original : 'left A **B** right';
      expect(body(editor), expected);
      await waitFor(tester, () => find.byTooltip(t.savedLocally).evaluate().isNotEmpty);
      await tester.pumpWidget(const SizedBox());
      final fresh = DiaryRepository(db);
      final saved = (await tester.runAsync(fresh.getAllDiaries))!.single;
      expect(saved.id, diary.id);
      expect(saved.title, diary.title);
      final reopened = DailyNotesDocumentEnvelope.decode(saved.content);
      expect(reopened.root.children.single.delta!.toPlainText(), expected);
      reopened.dispose();
      await tester.pumpWidget(app(RichDiaryPage(repository: fresh, diary: saved)));
      await tester.pumpAndSettle();
      expect(body(current()), expected);
      expect(calls, ['Clipboard.getData']);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('new long record paste stays a draft until one explicit save', (
    tester,
  ) async {
    await phone(tester);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    addTearDown(db.close);
    final topic = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Test topic',
      tags: [ModDiary.topicTag],
    );
    await tester.runAsync(() => diaries.insertADiary(topic));
    final repo = ModNativeMonthRepository(store: ModMonthStore(db), diaries: diaries);
    final drafts = DailyNotesStore(db);
    await drafts.open();
    addTearDown(drafts.dispose);
    final reads = <String>[];
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      if (call.method.startsWith('Clipboard.')) reads.add(call.method);
      if (call.method == 'Clipboard.getData') return {'text': 'A **B**'};
      return null;
    });
    Future<void> open({ModStoredBlock? block, bool summary = false}) async {
      await tester.pumpWidget(app(Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => ModMonthComposer(
                repository: repo, topicId: topic.id, topicTitle: topic.title,
                monthKey: '2026-11', initialDayKey: '2026-11-17',
                draftStore: drafts, draftKey: 'r200-append',
                block: block, summary: summary,
              ),
            )),
            child: const Text('Open'),
          ),
        ),
      )));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }
    af.EditorState editor() => tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    final paste = find.byKey(const ValueKey('rich-floating-paste-plain-text'));
    await open();
    await editor().insertText(0, 'left old right', path: [0]);
    await select(tester, editor(), 5, 8);
    expect(reads, isEmpty);
    expect(find.byKey(const ValueKey('rich-floating-cut-preview')), findsNothing);
    expect(paste.hitTestable(), findsOneWidget);
    await tester.tap(paste.hitTestable());
    await waitFor(tester, () => body(editor()) == 'left A **B** right');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect((await repo.load(topic.id, '2026-11')).blocks, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    final saved = (await repo.load(topic.id, '2026-11')).blocks.single;
    expect(saved.topicId, topic.id);
    expect(saved.kind, 'entry');
    expect(saved.dayKey, '2026-11-17');
    final document = DailyNotesDocumentEnvelope.decode(saved.tiptapJson);
    expect(DailyNotesDocumentEnvelope.plainText(document), 'left A **B** right');
    document.dispose();
    await tester.pumpWidget(const SizedBox());
    await open(block: saved);
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await select(tester, editor(), 5, 6);
    expect(paste, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(summary: true);
    await editor().insertText(0, 'summary', path: [0]);
    await select(tester, editor(), 0, 2);
    expect(paste, findsNothing);
    expect(reads, ['Clipboard.getData']);
    final unchanged = (await repo.load(topic.id, '2026-11')).blocks.single;
    expect(unchanged.revisionId, saved.revisionId);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview cuts and pastes plain text with independent undo', (
    tester,
  ) async {
    var clipboard = '';
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-cut-preview')));
    await waitFor(tester, () => toolbarReady(tester));
    expect(clipboard, 'alpha');
    expect(body(editor), ' beta');
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(body(editor), 'alpha beta');

    await select(tester, editor, 6, 10);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await waitFor(tester, () => toolbarReady(tester));
    expect(body(editor), 'alpha alpha');
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview pastes multiple lines at a collapsed cursor', (
    tester,
  ) async {
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': '一\n二'};
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 10, 10);
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
    await tester.pumpAndSettle();
    final paste = find.byKey(const ValueKey('rich-overflow-paste-preview'));
    await tester.ensureVisible(paste);
    await tester.tap(paste);
    await waitFor(tester, () => toolbarReady(tester));
    expect(
      editor.document.root.children.map((node) => node.delta!.toPlainText()),
      ['alpha beta一', '二'],
    );
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(body(editor), 'alpha beta');
    editor.undoManager.redo();
    await tester.pumpAndSettle();
    expect(
      editor.document.root.children.map((node) => node.delta!.toPlainText()),
      ['alpha beta一', '二'],
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('simulated Android can cut and paste in preview', (tester) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var clipboard = '';
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      return null;
    });
    try {
      final editor = await openPreview(tester);
      await select(tester, editor, 0, 5);
      await tester.tap(find.byKey(const ValueKey('rich-floating-cut-preview')));
      await waitFor(tester, () => toolbarReady(tester));
      expect(clipboard, 'alpha');
      expect(body(editor), ' beta');
      await select(tester, editor, 1, 5);
      await tester.tap(
        find.byKey(const ValueKey('rich-floating-paste-preview')),
      );
      await waitFor(tester, () => toolbarReady(tester));
      expect(body(editor), ' alpha');
    } finally {
      try {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    }
  });

  testWidgets('preview refuses to cut formatted text without copying it', (
    tester,
  ) async {
    var writes = 0;
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.setData') writes++;
      return null;
    });
    final editor = await openPreview(tester);
    final node = editor.document.root.children.single;
    final transaction = editor.transaction
      ..formatText(node, 0, 5, {af.AppFlowyRichTextKeys.bold: true});
    await editor.apply(transaction);
    await select(tester, editor, 0, 5);
    final before = jsonEncode(editor.document.toJson());
    await tester.tap(find.byKey(const ValueKey('rich-floating-cut-preview')));
    await waitFor(
      tester,
      () => find.text('暂不支持剪切带格式的文字。').evaluate().isNotEmpty,
    );
    expect(writes, 0);
    expect(jsonEncode(editor.document.toJson()), before);
    expect(find.text('暂不支持剪切带格式的文字。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview reports clipboard read errors without editing', (
    tester,
  ) async {
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') {
        throw PlatformException(code: 'clipboard_unavailable');
      }
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await waitFor(
      tester,
      () => find.text('无法读写剪贴板，请重试。').evaluate().isNotEmpty,
    );
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview explains unsupported clipboard text without editing', (
    tester,
  ) async {
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'a\u2028b'};
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await waitFor(
      tester,
      () => find.text('暂不支持粘贴该内容或在当前位置粘贴多行文字。').evaluate().isNotEmpty,
    );
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a late clipboard read cannot apply to a changed selection', (
    tester,
  ) async {
    final read = Completer<Object?>();
    var reads = 0;
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return read.future;
      }
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await tester.pump();
    expect(reads, 1);
    await select(tester, editor, 6, 10);
    await select(tester, editor, 0, 5);
    read.complete({'text': 'replacement'});
    await waitFor(
      tester,
      () => find.text('剪贴板操作未完成，请结束输入并重新选择后重试。').evaluate().isNotEmpty,
    );
    expect(body(editor), 'alpha beta');
    expect(find.text('剪贴板操作未完成，请结束输入并重新选择后重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a late clipboard write cannot cut a changed selection', (
    tester,
  ) async {
    final write = Completer<void>();
    var copied = '';
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
        await write.future;
      }
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-cut-preview')));
    await tester.pump();
    expect(copied, 'alpha');
    await select(tester, editor, 6, 10);
    await select(tester, editor, 0, 5);
    write.complete();
    await waitFor(
      tester,
      () => find.text('剪贴板操作未完成，请结束输入并重新选择后重试。').evaluate().isNotEmpty,
    );
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('active IME composition prevents a clipboard read', (
    tester,
  ) async {
    var reads = 0;
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') reads++;
      return {'text': 'replacement'};
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    final action = tester
        .widget<IconButton>(
          find.byKey(const ValueKey('rich-floating-paste-preview')),
        )
        .onPressed!;
    final current = tester.testTextInput.editingState!;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: current['text'] as String,
        selection: TextSelection(
          baseOffset: current['selectionBase'] as int,
          extentOffset: current['selectionExtent'] as int,
        ),
        composing: const TextRange(start: 1, end: 2),
      ),
    );
    expect(editor.service.keyboardService!.isInputSettled, isFalse);
    action();
    await waitFor(
      tester,
      () =>
          find.text('剪贴板操作未完成，请结束输入并重新选择后重试。').evaluate().isNotEmpty ||
          find.text('选区或正文已变化，请返回正文重新选择。').evaluate().isNotEmpty,
    );
    expect(reads, 0);
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving preview while clipboard is pending is harmless', (
    tester,
  ) async {
    final read = Completer<Object?>();
    var reads = 0;
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return read.future;
      }
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await tester.pump();
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox());
    expect(editor.isDisposed, isTrue);
    read.complete({'text': 'replacement'});
    for (var attempt = 0; attempt < 4; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('backgrounding invalidates a pending preview paste', (
    tester,
  ) async {
    final read = Completer<Object?>();
    mockClipboard(tester, (call) async {
      if (call.method == 'Clipboard.getData') return read.future;
      return null;
    });
    final editor = await openPreview(tester);
    await select(tester, editor, 0, 5);
    await tester.tap(find.byKey(const ValueKey('rich-floating-paste-preview')));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    read.complete({'text': 'replacement'});
    await waitFor(
      tester,
      () => find.text('剪贴板操作未完成，请结束输入并重新选择后重试。').evaluate().isNotEmpty,
    );
    expect(body(editor), 'alpha beta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'preview selection menu fits clipboard actions on a narrow screen',
    (tester) async {
      final editor = await openPreview(tester);
      tester.view.physicalSize = const Size(160, 900);
      await select(tester, editor, 0, 5);
      final menu = find.byKey(const ValueKey('rich-selection-menu'));
      expect(menu, findsOneWidget);
      final menuRect = tester.getRect(menu);
      for (final id in ['cut-preview', 'copy', 'paste-preview', 'select-all']) {
        final button = find.byKey(ValueKey('rich-floating-$id'));
        expect(button, findsOneWidget);
        final rect = tester.getRect(button);
        expect(menuRect.contains(rect.topLeft), isTrue);
        expect(
          menuRect.contains(rect.bottomRight - const Offset(0.1, 0.1)),
          isTrue,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('persistent document canvas does not expose preview controls', (
    tester,
  ) async {
    await phone(tester);
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: 'saved text')]),
      ),
    );
    final focus = FocusNode();
    final scroll = af.EditorScrollController(editorState: editor);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
          ),
        ),
      ),
    );
    focus.requestFocus();
    editor.selection = af.Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: 5,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rich-floating-cut-preview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('rich-floating-paste-preview')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('rich-overflow-cut-preview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('rich-overflow-paste-preview')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
    editor.dispose();
    focus.dispose();
  });
}
