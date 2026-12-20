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

Future<void> _insertCode(WidgetTester tester) async {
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
  await tester.tap(find.byKey(const ValueKey('rich-insert-code')));
  await tester.pumpAndSettle();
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

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDown(() => getIt.reset());

  testWidgets('note autosaves an inserted code block and reopens it', (
    tester,
  ) async {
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

  testWidgets('diary autosaves an inserted code block and reopens it', (
    tester,
  ) async {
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
    await _insertCode(tester);
    await _choosePython(tester);
    expect(
      (await repository.load(topic.id, '2026-11')).blocks.single.revisionId,
      block.revisionId,
    );
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    final saved = (await repository.load(topic.id, '2026-11')).blocks.single;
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
