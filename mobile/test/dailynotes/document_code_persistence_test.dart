// The app still uses this bridge during its Material migration.
// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_components/moodiary_components.dart'
    show lightCodeTheme;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_recovery_view.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Widget _app(Widget page) => TranslationProvider(
  child: MaterialApp(
    theme: buildMuiTheme(brightness: Brightness.light),
    localizationsDelegates: const [
      af.AppFlowyEditorLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
      GlobalMuiLocalizations.delegate,
    ],
    builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
    home: page,
  ),
);

af.Document _document() => af.Document(
  root: af.pageNode(children: [af.paragraphNode(text: '已有')]),
);

DailyNotesDocumentCanvas _canvas(WidgetTester tester) =>
    tester.widget(find.byType(DailyNotesDocumentCanvas));

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(430, 900);
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
}

Future<void> _insertBlock(WidgetTester tester, String kind) async {
  await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
  await tester.pumpAndSettle();
  final canvas = _canvas(tester);
  canvas.editor.selection = af.Selection.collapsed(
    af.Position(path: [0], offset: 2),
  );
  canvas.focusNode.requestFocus();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
  await tester.pumpAndSettle();
  await tester.drag(find.byType(ListView).last, const Offset(0, -650));
  await tester.pumpAndSettle();
  final item = find.byKey(ValueKey('rich-insert-$kind'));
  expect(item, findsOneWidget);
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Future<void> _insertCode(WidgetTester tester) async {
  await _insertBlock(tester, 'code');
  final canvas = _canvas(tester);
  expect(canvas.editor.document.root.children[1].type, DocumentCodeKeys.type);
  expect(tester.testTextInput.isRegistered, isTrue);
  tester.testTextInput.updateEditingValue(
    const TextEditingValue(
      text: ' print("你好😀")',
      selection: TextSelection.collapsed(offset: 14),
    ),
  );
  await tester.pump(const Duration(milliseconds: 800));
  await tester.pumpAndSettle();
  _checkDocument(canvas.editor.document);
}

void _checkDocument(af.Document document) {
  final nodes = document.root.children;
  expect(nodes, hasLength(3));
  expect(nodes.first.delta!.toPlainText(), '已有');
  expect(nodes[1].type, DocumentCodeKeys.type);
  expect(nodes[1].delta!.toPlainText(), 'print("你好😀")');
  expect(nodes.last.type, af.ParagraphBlockKeys.type);
}

Finder _languageButton(WidgetTester tester) {
  final code = _canvas(tester).editor.document.root.children[1];
  return find.byKey(ValueKey('code-language-${code.id}'));
}

void _expectHighlightedCode(WidgetTester tester) {
  final code = _canvas(tester).editor.document.root.children[1];
  final rendered = tester
      .widgetList<RichText>(
        find.descendant(
          of: find.byKey(code.key),
          matching: find.byType(RichText),
        ),
      )
      .singleWhere((text) => text.text.toPlainText() == 'print("你好😀")');
  final colors = <Color?>{};
  rendered.text.visitChildren((span) {
    colors.add(span.style?.color);
    return true;
  });
  expect(colors, contains(lightCodeTheme['string']!.color));
}

Future<void> _choosePython(WidgetTester tester) async {
  final button = _languageButton(tester);
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  final search = find.byKey(const ValueKey('code-language-search'));
  await tester.enterText(search, 'pYtHon');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('code-language-option-python')));
  await tester.pumpAndSettle();
  expect(search, findsNothing);
  expect(find.text('Python'), findsOneWidget);
  _expectHighlightedCode(tester);
  await tester.pump(const Duration(milliseconds: 800));
  await tester.pumpAndSettle();
}

Future<(DiaryRepository, Diary)> _openDiary(WidgetTester tester) async {
  final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
  final repository = DiaryRepository(db);
  final document = _document();
  final body = DailyNotesDocumentEnvelope.encode(document);
  document.dispose();
  final diary = Diary.create(
    title: '日记',
    content: body,
    contentText: '已有',
    imageName: [],
    audioName: [],
    videoName: [],
    tags: [],
    type: DiaryType.tiptap,
  );
  await repository.insertADiary(diary);
  final initial = (await repository.getDiaryByBusinessId(diary.id))!;
  await _phone(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await db.close();
  });
  await tester.pumpWidget(
    _app(RichDiaryPage(repository: repository, diary: initial)),
  );
  await tester.pumpAndSettle();
  return (repository, initial);
}

Future<(DailyNotesStore, DailyNote)> _openNote(WidgetTester tester) async {
  final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
  final store = DailyNotesStore(db);
  await store.open();
  final document = _document();
  final note = await store.saveRichNote(
    title: '笔记',
    plainText: '已有',
    documentJson: jsonEncode(document.toJson()),
    documentVersion: 1,
  );
  document.dispose();
  await _phone(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
  });
  await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
  await tester.pumpAndSettle();
  return (store, note);
}

Future<(ModNativeMonthRepository, ModStoredBlock)> _openMonth(
  WidgetTester tester,
) async {
  final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
  final diaries = DiaryRepository(db);
  final topic = Diary.create(
    title: '长期记录',
    content: '',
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
  final document = _document();
  final body = DailyNotesDocumentEnvelope.encode(document);
  document.dispose();
  final block = await repository.commit(
    ModMonthMutation(
      operationId: 'code-operation-1',
      revisionId: 'code-revision-1',
      blockId: 'code-block-1',
      topicId: topic.id,
      monthKey: '2026-11',
      kind: 'entry',
      parentRevisionId: null,
      dayKey: '2026-11-17',
      occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
      tiptapJson: body,
    ),
  );
  await _phone(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await db.close();
  });
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ModMonthComposer(
                  repository: repository,
                  topicId: topic.id,
                  topicTitle: topic.title,
                  monthKey: '2026-11',
                  block: block,
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  return (repository, block);
}

const _message = '重要事项📌';

Future<void> _enterMessage(WidgetTester tester, String message) async {
  expect(tester.testTextInput.isRegistered, isTrue);
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: ' $message',
      selection: TextSelection.collapsed(offset: 1 + message.length),
    ),
  );
  await tester.pump(const Duration(milliseconds: 800));
  await tester.pumpAndSettle();
}

Future<void> _insertCallout(WidgetTester tester) async {
  await _insertBlock(tester, 'callout');
  final canvas = _canvas(tester);
  expect(canvas.editor.selection!.start.path, [1]);
  expect(canvas.editor.document.root.children[1].type, 'callout');
  await _enterMessage(tester, _message);
  _checkCallout(canvas.editor.document);
}

af.Node _checkCallout(af.Document document, {String message = _message}) {
  final nodes = document.root.children;
  expect(nodes, hasLength(3));
  expect(nodes.first.delta!.toPlainText(), '已有');
  expect(nodes[1].type, 'callout');
  expect(nodes[1].attributes['icon'], '📌');
  expect(nodes[1].delta!.toPlainText(), message);
  expect(nodes.last.type, af.ParagraphBlockKeys.type);
  return nodes[1];
}

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDown(() => getIt.reset());

  testWidgets('unknown callout data keeps the original note in recovery', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    const raw =
        '{"document":{"type":"page","children":[{"type":"callout",'
        '"data":{"icon":"📌","icon_type":"emoji","future":"keep",'
        '"delta":[{"insert":"不可降级"}]}}]}}';
    final note = DailyNote(
      id: 'imported-callout',
      title: '旧笔记',
      body: '不可降级',
      documentJson: raw,
      documentVersion: 1,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    final recovery = tester.widget<UnsupportedDocumentRecoveryView>(
      find.byType(UnsupportedDocumentRecoveryView),
    );
    expect(recovery.raw, raw);
    expect(find.byType(DailyNotesDocumentCanvas), findsNothing);
    expect(store.pendingOperationCount, 0);
  });

  testWidgets(
    'note reopens a callout and accepts further typing after unlock',
    (tester) async {
      final (store, initial) = await _openNote(tester);
      await _insertCallout(tester);
      final saved = store.notes.single;
      expect(saved.id, initial.id);
      expect(saved.body, contains(_message));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _app(RichNoteEditorPage(store: store, note: saved)),
      );
      await tester.pumpAndSettle();
      final locked = _canvas(tester);
      expect(locked.editable, isFalse);
      _checkCallout(locked.editor.document);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final unlocked = _canvas(tester);
      unlocked.editor.selection = af.Selection.collapsed(
        af.Position(path: [1], offset: _message.length),
      );
      unlocked.focusNode.requestFocus();
      await tester.pumpAndSettle();
      const revised = '$_message已补充';
      await _enterMessage(tester, revised);
      final updated = store.notes.single;
      expect(updated.id, initial.id);
      final document = af.Document.fromJson(
        jsonDecode(updated.documentJson!) as Map<String, dynamic>,
      );
      _checkCallout(document, message: revised);
      document.dispose();
    },
  );

  testWidgets('long record commits a callout only on explicit save', (
    tester,
  ) async {
    final (repository, block) = await _openMonth(tester);
    await _insertCallout(tester);
    Future<ModStoredBlock> read() async =>
        (await repository.load(block.topicId, block.monthKey)).blocks.single;
    expect((await read()).revisionId, block.revisionId);
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    final saved = await read();
    expect(saved.blockId, block.blockId);
    expect(saved.parentRevisionId, block.revisionId);
    expect(saved.revisionId, isNot(block.revisionId));
    final reopened = DailyNotesDocumentEnvelope.decode(saved.tiptapJson);
    _checkCallout(reopened);
    reopened.dispose();
  });

  testWidgets('note autosaves an inserted code block and reopens it', (
    tester,
  ) async {
    final (store, note) = await _openNote(tester);
    await _insertCode(tester);
    await _choosePython(tester);
    final saved = store.notes.single;
    final reopened = af.Document.fromJson(
      jsonDecode(saved.documentJson!) as Map<String, dynamic>,
    );
    _checkDocument(reopened);
    expect(
      reopened.root.children[1].attributes[DocumentCodeKeys.language],
      'python',
    );
    reopened.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: saved)),
    );
    await tester.pumpAndSettle();
    _checkDocument(_canvas(tester).editor.document);
    expect(_languageButton(tester), findsNothing);
    expect(find.text('Python'), findsOneWidget);
    _expectHighlightedCode(tester);

    // Unlocking the same record allows the user to return to plain text.
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final button = _languageButton(tester);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final python = find.byKey(const ValueKey('code-language-option-python'));
    expect(tester.widget<ListTile>(python).selected, isTrue);
    await tester.tap(
      find.byKey(const ValueKey('code-language-option-plaintext')),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final updated = store.notes.single;
    expect(updated.id, note.id);
    final plain = af.Document.fromJson(
      jsonDecode(updated.documentJson!) as Map<String, dynamic>,
    );
    _checkDocument(plain);
    expect(
      plain.root.children[1].attributes[DocumentCodeKeys.language],
      isNull,
    );
    plain.dispose();
  });

  testWidgets(
    'DN-200 insert a callout, reopen locked, format and reopen again',
    (tester) async {
      final (repository, diary) = await _openDiary(tester);
      await _insertCallout(tester);
      Future<void> reopen({required bool formatted}) async {
        final saved = (await repository.getDiaryByBusinessId(diary.id))!;
        expect(saved.contentText, contains(_message));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          _app(RichDiaryPage(repository: repository, diary: saved)),
        );
        await tester.pumpAndSettle();
        final locked = _canvas(tester);
        expect(locked.editable, isFalse);
        expect(find.byKey(const ValueKey('rich-toolbar-insert')), findsNothing);
        expect(find.text('📌'), findsOneWidget);
        final callout = _checkCallout(locked.editor.document);
        if (formatted) {
          expect(callout.delta!.first.attributes?['bold'], isTrue);
          expect(callout.delta!.last.attributes?['bold'], isNot(true));
        }
      }

      await reopen(formatted: false);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final unlocked = _canvas(tester);
      final selection = af.Selection(
        start: af.Position(path: [1]),
        end: af.Position(path: [1], offset: 2),
      );
      unlocked.editor.selection = selection;
      unlocked.focusNode.requestFocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rich-toolbar-format')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('rich-format-${l10n.editor.toolbar.bold}')),
      );
      await tester.pumpAndSettle();
      expect(unlocked.editor.selection, selection);
      await tester.tap(find.byKey(const ValueKey('rich-format-done')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      await reopen(formatted: true);
    },
  );

  testWidgets('diary autosaves an inserted code block and reopens it', (
    tester,
  ) async {
    final (repository, diary) = await _openDiary(tester);
    await _insertCode(tester);
    await _choosePython(tester);
    final saved = (await repository.getDiaryByBusinessId(diary.id))!;
    final reopened = DailyNotesDocumentEnvelope.decode(saved.content);
    _checkDocument(reopened);
    expect(
      reopened.root.children[1].attributes[DocumentCodeKeys.language],
      'python',
    );
    reopened.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichDiaryPage(repository: repository, diary: saved)),
    );
    await tester.pumpAndSettle();
    _checkDocument(_canvas(tester).editor.document);
    expect(_languageButton(tester), findsNothing);
    expect(find.text('Python'), findsOneWidget);
    _expectHighlightedCode(tester);
  });

  testWidgets('long record persists inserted code only on explicit save', (
    tester,
  ) async {
    final (repository, block) = await _openMonth(tester);
    await _insertCode(tester);
    await _choosePython(tester);
    expect(
      (await repository.load(
        block.topicId,
        block.monthKey,
      )).blocks.single.revisionId,
      block.revisionId,
    );
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    final saved = (await repository.load(
      block.topicId,
      block.monthKey,
    )).blocks.single;
    expect(saved.revisionId, isNot(block.revisionId));
    final reopened = DailyNotesDocumentEnvelope.decode(saved.tiptapJson);
    _checkDocument(reopened);
    expect(
      reopened.root.children[1].attributes[DocumentCodeKeys.language],
      'python',
    );
    reopened.dispose();
  });
}
