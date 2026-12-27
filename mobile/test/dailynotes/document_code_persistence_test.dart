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
  await _chooseBlock(tester, kind);
}

Future<void> _chooseBlock(WidgetTester tester, String kind) async {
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

Future<(DiaryRepository, Diary)> _openDiary(
  WidgetTester tester, {
  bool reorder = false,
}) async {
  final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
  final repository = DiaryRepository(db);
  final document = reorder ? _paragraphs() : _document();
  final body = DailyNotesDocumentEnvelope.encode(document);
  document.dispose();
  final diary = Diary.create(
    title: '日记',
    content: body,
    contentText: reorder ? _initialText : '已有',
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

Future<(DailyNotesStore, DailyNote)> _openNote(
  WidgetTester tester, {
  bool reorder = false,
  af.Document? initial,
}) async {
  final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
  final store = DailyNotesStore(db);
  await store.open();
  final document = initial ?? (reorder ? _paragraphs() : _document());
  final note = await store.saveRichNote(
    title: '笔记',
    plainText: DailyNotesDocumentEnvelope.plainText(document),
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
  WidgetTester tester, {
  bool reorder = false,
}) async {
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
  final document = reorder ? _paragraphs() : _document();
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

const _initialText = '开篇\n重点📌\n引文';

af.Document _paragraphs() => af.Document(
  root: af.pageNode(
    children: [
      af.paragraphNode(text: '开篇'),
      af.paragraphNode(
        delta: af.Delta()
          ..insert('重点📌', attributes: {af.AppFlowyRichTextKeys.bold: true}),
      ),
      af.quoteNode(delta: af.Delta()..insert('引文')),
    ],
  ),
);

void _checkOrder(af.Document doc, {bool moved = true}) {
  final nodes = doc.root.children;
  expect(
    nodes.map((node) => node.delta!.toPlainText()).join('\n'),
    moved ? '重点📌\n开篇\n引文' : _initialText,
  );
  expect(nodes.last.type, af.QuoteBlockKeys.type);
  expect(nodes[moved ? 0 : 1].delta!.toJson(), [
    {
      'insert': '重点📌',
      'attributes': {af.AppFlowyRichTextKeys.bold: true},
    },
  ]);
}

Future<void> _moveParagraph(WidgetTester tester, {bool down = false}) async {
  expect(find.byKey(const ValueKey('rich-toolbar-more')), findsNothing);
  await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
  await tester.pumpAndSettle();
  final canvas = _canvas(tester);
  final editor = canvas.editor;
  editor.selection = af.Selection.collapsed(
    af.Position(path: [down ? 0 : 1], offset: 1),
  );
  canvas.focusNode.requestFocus();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
  await tester.pumpAndSettle();
  final labels = l10n.editor.toolbar;
  final action = find.text(down ? labels.moveDown : labels.moveUp);
  expect(action, findsOneWidget);
  // The second paragraph can now move past the following quote.
  expect(find.text(labels.moveUp), down ? findsNothing : findsOneWidget);
  expect(find.text(labels.moveDown), findsOneWidget);
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(editor.selection!.start.path, [down ? 1 : 0]);
  expect(editor.selection!.start.offset, 1);
  _checkOrder(editor.document);
}

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDown(() => getIt.reset());

  testWidgets(
    'DN-256 reorder quote, heading and nested list, undo and reopen',
    (tester) async {
      final heading = af.headingNode(level: 2, text: '标题');
      final quote = af.quoteNode(
        delta: af.Delta()
          ..insert('引文', attributes: {af.AppFlowyRichTextKeys.italic: true}),
      );
      final numbered = af.numberedListNode(
        delta: af.Delta()..insert('编号'),
        number: 3,
      );
      final todo = af.todoListNode(checked: true, text: '已完成');
      final list = af.bulletedListNode(text: '父项', children: [numbered, todo]);
      final initial = af.Document(
        root: af.pageNode(children: [heading, quote, list, af.dividerNode()]),
      );
      final original = initial.root.children.map((n) => n.toJson()).toList();
      final (store, note) = await _openNote(tester, initial: initial);
      final more = find.byKey(const ValueKey('rich-toolbar-more'));
      expect(more, findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final canvas = _canvas(tester);
      final editor = canvas.editor;
      Future<void> move(List<int> from, int step, {bool edge = false}) async {
        editor.selection = af.Selection.collapsed(
          af.Position(path: from, offset: 1),
        );
        canvas.focusNode.requestFocus();
        await tester.pumpAndSettle();
        await tester.tap(more);
        await tester.pumpAndSettle();
        final labels = l10n.editor.toolbar;
        final action = find.text(step < 0 ? labels.moveUp : labels.moveDown);
        if (edge) {
          expect(
            find.text(step < 0 ? labels.moveDown : labels.moveUp),
            findsNothing,
          );
        }
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(editor.selection!.start.path, [...from]..last += step);
        expect(editor.selection!.start.offset, 1);
      }

      // Quote passes the heading, then move the heading past a complete list.
      await move([1], -1);
      expect(editor.document.root.children.first.toJson(), original[1]);
      await move([1], 1);
      final nodes = editor.document.root.children;
      expect(nodes[1].toJson(), original[2]);
      expect(nodes[2].toJson(), original[0]);
      // The last child cannot leave its parent. Move it up one sibling.
      await move([1, 1], -1, edge: true);
      final reordered = <String, dynamic>{
        ...original[2],
        'children': (original[2]['children'] as List).reversed.toList(),
      };
      final expected = [original[1], reordered, original[0], original[3]];
      expect(editor.document.root.children.map((n) => n.toJson()), expected);
      for (final action in ['undo', 'redo']) {
        await tester.tap(find.byKey(ValueKey('document-top-$action')));
        await tester.pumpAndSettle();
        expect(
          editor.document.root.children[1].toJson(),
          action == 'undo' ? original[2] : reordered,
        );
      }
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(find.byTooltip(l10n.dailynotes.savedLocally), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      final fresh = DailyNotesStore(store.database);
      await fresh.open();
      final saved = fresh.notes.single;
      expect(saved.id, note.id);
      await tester.pumpWidget(
        _app(RichNoteEditorPage(store: fresh, note: saved)),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
      expect(more, findsNothing);
      expect(
        _canvas(tester).editor.document.root.children.map((n) => n.toJson()),
        expected,
      );
      await tester.pumpWidget(const SizedBox());
      fresh.dispose();
    },
  );

  testWidgets('DN-260 insert after code, move with callout, undo and reopen', (
    tester,
  ) async {
    final (store, note) = await _openNote(tester);
    await _insertCode(tester);
    await _choosePython(tester);
    final canvas = _canvas(tester);
    final editor = canvas.editor;
    final code = editor.document.root.children[1].toJson();
    final caret = af.Position(path: [1], offset: 3);
    editor.selection = af.Selection.collapsed(caret);
    canvas.focusNode.requestFocus();
    await tester.pumpAndSettle();
    final format = find.byKey(const ValueKey('rich-toolbar-format'));
    expect(tester.widget<IconButton>(format).onPressed, isNull);
    await _chooseBlock(tester, 'callout');
    expect(editor.selection!.start.path, [2]);
    await _enterMessage(tester, _message);
    final callout = editor.document.root.children[2].toJson();

    void check(af.Document document, {required bool moved}) {
      final nodes = document.root.children;
      expect(nodes, hasLength(4));
      expect(nodes.first.delta!.toPlainText(), '已有');
      expect(nodes[moved ? 2 : 1].toJson(), code);
      expect(nodes[moved ? 1 : 2].toJson(), callout);
      expect(nodes[moved ? 1 : 2].delta!.toPlainText(), _message);
      expect(nodes.last.type, af.ParagraphBlockKeys.type);
    }

    check(editor.document, moved: false);
    editor.selection = af.Selection.collapsed(caret);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-more')));
    await tester.pumpAndSettle();
    final down = find.text(l10n.editor.toolbar.moveDown);
    await tester.ensureVisible(down);
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(editor.selection!.start.path, [2]);
    expect(editor.selection!.start.offset, 3);
    check(editor.document, moved: true);
    for (final action in ['undo', 'redo']) {
      await tester.tap(find.byKey(ValueKey('document-top-$action')));
      await tester.pumpAndSettle();
      check(editor.document, moved: action == 'redo');
    }
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.dailynotes.savedLocally), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final fresh = DailyNotesStore(store.database);
    await fresh.open();
    final saved = fresh.notes.single;
    expect(saved.id, note.id);
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: fresh, note: saved)),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
    expect(find.byKey(const ValueKey('rich-toolbar-more')), findsNothing);
    expect(find.text('Python'), findsOneWidget);
    check(_canvas(tester).editor.document, moved: true);
    await tester.pumpWidget(const SizedBox());
    fresh.dispose();
  });

  testWidgets('DN-256 note moves a styled paragraph, undoes and reopens', (
    tester,
  ) async {
    final (store, original) = await _openNote(tester, reorder: true);
    await _moveParagraph(tester);
    for (final action in ['undo', 'redo']) {
      await tester.tap(find.byKey(ValueKey('document-top-$action')));
      await tester.pumpAndSettle();
      _checkOrder(_canvas(tester).editor.document, moved: action == 'redo');
    }
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.dailynotes.savedLocally), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final fresh = DailyNotesStore(store.database);
    await fresh.open();
    final saved = fresh.notes.single;
    expect(saved.id, original.id);
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: fresh, note: saved)),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
    _checkOrder(_canvas(tester).editor.document);
    await tester.pumpWidget(const SizedBox());
    fresh.dispose();
  });

  testWidgets('DN-256 diary moves a paragraph down and autosaves', (
    tester,
  ) async {
    final (repository, diary) = await _openDiary(tester, reorder: true);
    await _moveParagraph(tester, down: true);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    final saved = (await repository.getDiaryByBusinessId(diary.id))!;
    final doc = DailyNotesDocumentEnvelope.decode(saved.content);
    _checkOrder(doc);
    doc.dispose();
  });

  testWidgets('DN-256 long record reorder waits for manual save', (
    tester,
  ) async {
    final (repository, block) = await _openMonth(tester, reorder: true);
    Future<ModStoredBlock> read() async =>
        (await repository.load(block.topicId, block.monthKey)).blocks.single;
    await _moveParagraph(tester);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect((await read()).revisionId, block.revisionId);
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    final saved = await read();
    expect(saved.blockId, block.blockId);
    expect(saved.revisionId, isNot(block.revisionId));
    final doc = DailyNotesDocumentEnvelope.decode(saved.tiptapJson);
    _checkOrder(doc);
    doc.dispose();
  });

  testWidgets(
    'DN-200 note equation survives locked reopens and a second edit',
    (tester) async {
      final (store, original) = await _openNote(tester);
      final input = find.byKey(const ValueKey('equation-source'));
      final apply = find.byKey(const ValueKey('equation-apply'));
      final edit = find.byKey(const ValueKey('equation-edit'));
      final rendered = find.byKey(const ValueKey('equation-rendered'));
      const first = r'\frac{1}{2}x^2';
      const second = r'\sqrt{x^2 + y^2}';
      Future<void> submit(String source) async {
        await tester.enterText(input, source);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('equation-preview')), findsOneWidget);
        await tester.tap(apply);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pumpAndSettle();
        expect(input, findsNothing);
        expect(rendered, findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label ==
                    '${l10n.dailynotes.editorEquation}  $source',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(l10n.dailynotes.editorEquationInvalid),
          findsNothing,
        );
      }

      Future<int> reopen(String source) async {
        await tester.pumpWidget(const SizedBox());
        final fresh = DailyNotesStore(store.database);
        await fresh.open();
        addTearDown(fresh.dispose);
        final note = fresh.notes.single;
        expect(note.id, original.id);
        expect(note.body, '已有\n$source\n');
        final nodes =
            jsonDecode(note.documentJson!)['document']['children'] as List;
        expect(nodes, hasLength(3));
        expect(nodes[1], {
          'type': 'math_equation',
          'data': {'formula': source},
        });
        await tester.pumpWidget(
          _app(RichNoteEditorPage(store: fresh, note: note)),
        );
        await tester.pumpAndSettle();
        expect(_canvas(tester).editable, isFalse);
        expect(
          _canvas(tester).editor.document.root.children.first.delta!
              .toPlainText(),
          '已有',
        );
        expect(rendered, findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label ==
                    '${l10n.dailynotes.editorEquation}  $source',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(l10n.dailynotes.editorEquationInvalid),
          findsNothing,
        );
        expect(edit, findsNothing);
        await tester.tap(rendered);
        await tester.pumpAndSettle();
        expect(input, findsNothing);
        expect(fresh.notes.single.storageRevision, note.storageRevision);
        return note.storageRevision!;
      }

      await _insertBlock(tester, 'equation');
      expect(input, findsOneWidget);
      expect(find.text('数学公式'), findsOneWidget);
      await submit(first);
      final revision = await reopen(first);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, first);
      await submit(second);
      expect(await reopen(second), greaterThan(revision));
    },
  );

  testWidgets(
    'DN-200 note equation rejects invalid or stale input without losing the draft',
    (tester) async {
      final (store, saved) = await _openNote(tester);
      final editor = _canvas(tester).editor;
      final before = store.pendingOperationCount;
      final t = l10n.dailynotes;
      final input = find.byKey(const ValueKey('equation-source'));
      final apply = find.byKey(const ValueKey('equation-apply'));
      await _insertBlock(tester, 'equation');
      for (final (source, error) in [
        ('  ', t.editorEquationEmpty),
        (r'\frac{', t.editorEquationInvalid),
        ('x' * 2100, t.editorEquationLimit),
      ]) {
        await tester.enterText(input, source);
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(input);
        expect(field.controller!.text, source);
        expect(field.decoration!.errorText, error);
        expect(tester.widget<TextButton>(apply).onPressed, isNull);
      }
      const composing = TextEditingValue(
        text: 'x^2',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(apply).onPressed, isNull);
      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(apply).onPressed, isNotNull);
      editor.editable = false;
      editor.editable = true;
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input).decoration!.errorText,
        t.editorEquationChanged,
      );
      expect(tester.widget<TextField>(input).controller!.text, 'x^2');
      await tester.tap(find.byTooltip(t.cancel));
      await tester.pumpAndSettle();
      expect(editor.document.root.children.single.delta!.toPlainText(), '已有');
      expect(store.notes.single.documentJson, saved.documentJson);
      expect(store.notes.single.storageRevision, saved.storageRevision);
      expect(store.pendingOperationCount, before);
    },
  );

  testWidgets('DN-200 note equation alone can create a note without a title', (
    tester,
  ) async {
    final (store, original) = await _openNote(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-toolbar-insert')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -650));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rich-insert-equation')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('equation-source')),
      'a^2+b^2=c^2',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('equation-apply')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final note = store.notes.singleWhere((note) => note.id != original.id);
    expect(note.body, 'a^2+b^2=c^2\n');
    expect(
      _canvas(tester).editor.document.root.children.first.type,
      'math_equation',
    );
    expect(_canvas(tester).editor.selection!.start.path, [1]);
    expect(
      () => DailyNotesDocumentEnvelope.encode(_canvas(tester).editor.document),
      throwsFormatException,
    );
    expect(
      store.notes.singleWhere((n) => n.id == original.id).documentJson,
      original.documentJson,
    );
  });

  testWidgets(
    'DN-200 note equation with future metadata retains the exact original',
    (tester) async {
      final (store, saved) = await _openNote(tester);
      final before = store.pendingOperationCount;
      const raw =
          '{"document":{"type":"page","children":[{"type":"math_equation",'
          '"data":{"formula":"x^2","future":"保留原文"}}]}}';
      await tester.pumpWidget(const SizedBox());
      final note = DailyNote(
        id: saved.id,
        title: saved.title,
        body: 'x^2',
        documentVersion: 1,
        documentJson: raw,
        createdAt: saved.createdAt,
        updatedAt: saved.updatedAt,
      );
      await tester.pumpWidget(
        _app(RichNoteEditorPage(store: store, note: note)),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<UnsupportedDocumentRecoveryView>(
              find.byType(UnsupportedDocumentRecoveryView),
            )
            .raw,
        raw,
      );
      expect(find.byType(DailyNotesDocumentCanvas), findsNothing);
      await expectLater(
        store.saveRichNote(
          id: saved.id,
          title: saved.title,
          plainText: 'x^2',
          documentJson: raw,
          documentVersion: 1,
        ),
        throwsFormatException,
      );
      expect(store.notes.single.documentJson, saved.documentJson);
      expect(store.pendingOperationCount, before);
    },
  );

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
