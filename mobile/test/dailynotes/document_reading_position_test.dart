// The application currently uses this bridge during its Material migration.
// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/diary_entry_gateway.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

class _ReadingStorage extends IKVStorage {
  final data = <String, Object>{};
  bool failWrites = false;

  @override
  Future<void> init() async {}

  @override
  T? get<T extends Object>(String key) => data[key] as T?;

  @override
  void set<T extends Object>(String key, T value) {
    if (failWrites) throw StateError('storage unavailable');
    data[key] = value;
    super.set(key, value);
  }

  @override
  void remove(String key) {
    data.remove(key);
    super.remove(key);
  }

  @override
  void clear() => data.clear();
}

class _UncertainReadingRepository extends ModNativeMonthRepository {
  _UncertainReadingRepository({required super.store, required super.diaries});

  bool loseAcknowledgement = false;

  @override
  Future<ModStoredBlock> commit(ModMonthMutation operation) async {
    final saved = await super.commit(operation);
    if (loseAcknowledgement) throw StateError('acknowledgement lost');
    return saved;
  }
}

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

af.Document _document([String prefix = '正文']) => af.Document(
  root: af.pageNode(
    children: [
      for (var i = 0; i < 60; i++) af.paragraphNode(text: '$prefix $i'),
    ],
  ),
);

af.EditorScrollController _scroll(WidgetTester tester) => tester
    .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
    .scrollController;

double _position(WidgetTester tester, int index) =>
    _scroll(tester).itemPositionsListener.itemPositions.value
        .singleWhere((item) => item.index == index)
        .itemLeadingEdge;

int _firstVisibleIndex(WidgetTester tester) {
  final positions =
      _scroll(tester).itemPositionsListener.itemPositions.value
          .where(
            (item) => item.itemLeadingEdge >= 0 && item.itemLeadingEdge < 1,
          )
          .toList()
        ..sort((a, b) => a.itemLeadingEdge.compareTo(b.itemLeadingEdge));
  return positions.first.index;
}

Future<double> _moveAndSave(WidgetTester tester) async {
  _scroll(tester).itemScrollController.jumpTo(index: 25, alignment: 0.2);
  await tester.pumpAndSettle();
  final before = _position(tester, 25);
  await tester.pump(const Duration(milliseconds: 750));
  return before;
}

Future<void> _checkReopen(WidgetTester tester, Widget Function() page) async {
  await tester.pumpWidget(_app(page()));
  await tester.pumpAndSettle();
  final before = await _moveAndSave(tester);
  expect(before, closeTo(0.2, 0.03));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(_app(page()));
  await tester.pumpAndSettle();
  expect(_position(tester, 25), closeTo(before, 0.03));
  final canvas = tester.widget<DailyNotesDocumentCanvas>(
    find.byType(DailyNotesDocumentCanvas),
  );
  expect(canvas.editable, isFalse);
  expect(canvas.editor.selection, isNull);
  expect(canvas.focusNode.hasFocus, isFalse);
}

void main() {
  late _ReadingStorage storage;
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  setUp(() {
    storage = _ReadingStorage();
    getIt.registerSingleton<IKVStorage>(storage);
  });
  tearDown(() => getIt.reset());

  testWidgets('note reopens at its last reading position', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final json = jsonEncode(document.toJson());
    document.dispose();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: json,
      documentVersion: 1,
    );
    final pending = store.pendingOperationCount;
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await _checkReopen(
      tester,
      () => RichNoteEditorPage(store: store, note: note),
    );
    expect(store.pendingOperationCount, pending);
    expect(store.notes.single.documentJson, json);
  });

  testWidgets('DN-226 note cursor is local and never applied on unlock', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final doc = _document();
    final json = jsonEncode(doc.toJson());
    doc.dispose();
    Future<DailyNote> seed() => store.saveRichNote(
      title: '笔记', plainText: '正文', documentJson: json, documentVersion: 1,
    );
    final note = await seed();
    final other = await seed();
    final pending = store.pendingOperationCount;
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    Future<DailyNotesDocumentCanvas> open() async {
      await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
      await tester.pumpAndSettle();
      return tester.widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas));
    }
    Future<void> unlock() async {
      tester.testTextInput.log.clear();
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.log.map((e) => e.method), isNot(contains('TextInput.show')));
    }
    final first = await open();
    await _moveAndSave(tester);
    final reading = 'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    final anchor = storage.data[reading];
    expect(anchor, isNotNull);
    await unlock();
    expect(readNoteCursor(note, first.editor.document), isNull);
    final line = find.textContaining('正文 26', findRichText: true).hitTestable();
    await tester.tap(line.first);
    await tester.pumpAndSettle();
    final point = first.editor.selection!.start;
    expect(point.path, [26]);
    final key = 'dailynotes.noteCursor.v1.${note.id}';
    final raw = storage.data[key] as String;
    expect(raw, isNot(contains('正文')));
    expect(storage.data[reading], anchor);
    await tester.pumpWidget(const SizedBox());
    final second = await open();
    expect(second.editable, isFalse);
    expect(_position(tester, 25), closeTo(0.2, 0.03));
    final current = second.editor.document;
    final saved = readNoteCursor(note, current)!;
    expect(saved.path, point.path);
    expect(saved.offset, point.offset);
    expect(readNoteCursor(other, current), isNull);
    final changed = _document('不同正文');
    expect(readNoteCursor(note, changed), isNull);
    changed.dispose();
    final action = find.byKey(const ValueKey('note-return-to-cursor'));
    Future<void> menu() async {
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
    }
    Future<void> absent() async {
      await menu();
      expect(action, findsNothing);
      Navigator.pop(tester.element(find.byType(SimpleDialog)));
      await tester.pumpAndSettle();
    }
    await absent();
    await unlock();
    expect(second.focusNode.hasFocus, isFalse);
    expect(second.editor.selection, isNull);
    expect(storage.data[key], raw);
    expect(store.pendingOperationCount, pending);
    _scroll(tester).itemScrollController.jumpTo(index: 1);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    final before = storage.data[reading];
    await menu();
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('正文 26', findRichText: true).hitTestable(),
        findsWidgets);
    expect(second.editor.selection!.isCollapsed, isTrue);
    expect(second.editor.selection!.start.path, point.path);
    expect(second.editor.selection!.start.offset, point.offset);
    expect(second.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.log.map((e) => e.method),
        isNot(contains('TextInput.show')));
    expect(storage.data[reading], before);
    expect(storage.data[key], raw);
    expect(store.pendingOperationCount, pending);

    storage.data[key] = jsonEncode({...(jsonDecode(raw) as Map), 'revision': -1});
    await absent();
    storage.data[key] = raw;
    await second.editor.apply(second.editor.transaction
      ..insertNode([0], af.paragraphNode(text: '修改')));
    await absent();
    expect(storage.data[key], raw);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store)));
    await tester.pumpAndSettle();
    await absent();
  });

  testWidgets('a reopened note follows its reading block after a saved edit', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    final before = jsonDecode(storage.data[key] as String) as Map;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    expect(_position(tester, 25), closeTo(0.2, 0.03));
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final visibleIndex = _firstVisibleIndex(tester);
    expect(visibleIndex, greaterThan(0));
    final target = editor.document.root.children[visibleIndex - 1];
    await editor.apply(
      editor.transaction..insertNode([0], af.paragraphNode(text: '新增')),
    );
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final after = jsonDecode(storage.data[key] as String) as Map;
    expect(after['digest'], isNot(before['digest']));
    expect(after['index'], target.path.first + 1);
    final saved = store.notes.single;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: saved)),
    );
    await tester.pumpAndSettle();
    expect(
      _position(tester, after['index'] as int),
      closeTo((after['alignment'] as num).toDouble(), 0.06),
    );
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final reopenedEditor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    await reopenedEditor.insertText(0, '再次编辑', path: [0]);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final beforeNavigation = jsonDecode(storage.data[key] as String) as Map;
    _scroll(tester).itemScrollController.jumpTo(index: 40, alignment: 0.2);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    final afterNavigation = jsonDecode(storage.data[key] as String) as Map;
    expect(afterNavigation['index'], _firstVisibleIndex(tester));
    expect(
      afterNavigation['index'],
      greaterThan(beforeNavigation['index'] as int),
    );
    final latest = store.notes.single;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: latest)),
    );
    await tester.pumpAndSettle();
    expect(_position(tester, 40), closeTo(0.2, 0.06));
  });

  testWidgets('a replaced identical reading block is not silently restored', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final visibleIndex = _firstVisibleIndex(tester);
    expect(visibleIndex, greaterThan(0));
    final target = editor.document.root.children[visibleIndex - 1];
    final targetText = target.delta!.toPlainText();
    final targetPath = target.path;
    final before = jsonEncode(editor.document.toJson());
    await editor.apply(editor.transaction..deleteNode(target));
    await editor.apply(
      editor.transaction
        ..insertNode(targetPath, af.paragraphNode(text: targetText)),
    );
    expect(jsonEncode(editor.document.toJson()), before);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final after = jsonDecode(storage.data[key] as String) as Map;
    expect(after['invalidated'], isTrue);
    final saved = store.notes.single;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: saved)),
    );
    await tester.pumpAndSettle();
    expect(
      _scroll(tester).itemPositionsListener.itemPositions.value
          .any((item) => item.index == 0 && item.itemTrailingEdge > 0),
      isTrue,
    );
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    expect(
      (jsonDecode(storage.data[key] as String) as Map)['invalidated'],
      isTrue,
    );
    await tester.drag(find.byType(af.AppFlowyEditor), const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    final refreshed = jsonDecode(storage.data[key] as String) as Map;
    expect(refreshed['v'], 1);
    expect(refreshed['index'], greaterThan(0));
  });

  testWidgets('another view can update reading metadata while an edit saves', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    await editor.insertText(0, '修改', path: [0]);
    final otherView = jsonEncode({'v': 2, 'invalidated': true});
    storage.data[key] = otherView;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(storage.data[key], otherView);
    await tester.drag(find.byType(af.AppFlowyEditor), const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    final afterDrag = jsonDecode(storage.data[key] as String) as Map;
    expect(afterDrag['v'], 1);
    await tester.pumpWidget(const SizedBox());
    expect((jsonDecode(storage.data[key] as String) as Map)['v'], 1);
  });

  testWidgets('diary reopens without editing or rewriting its content', (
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
      contentText: '正文',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: DiaryType.tiptap,
    );
    await repository.insertADiary(diary);
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await _checkReopen(
      tester,
      () => RichDiaryPage(repository: repository, diary: diary),
    );
    expect((await repository.getDiaryByBusinessId(diary.id))!.content, body);
  });

  testWidgets('DN-226 saved diary cursor stays separate from reading', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = DiaryRepository(db);
    final document = _document();
    final body = DailyNotesDocumentEnvelope.encode(document);
    document.dispose();
    final diary = Diary.create(
      title: '日记',
      content: body,
      contentText: '正文',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: DiaryType.tiptap,
    );
    await repository.insertADiary(diary);
    final initial = (await repository.getDiaryByBusinessId(diary.id))!;
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    Future<DailyNotesDocumentCanvas> open() async {
      tester.testTextInput.log.clear();
      await tester.pumpWidget(
        _app(
          DailyNotesDiaryEntryGateway(
            repository: repository,
            diaryId: initial.id,
            legacy: (_) => const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final canvas = tester.widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas));
      expect(canvas.editable, isFalse);
      expect(canvas.focusNode.hasFocus, isFalse);
      expect(canvas.editor.selection, isNull);
      expect(tester.testTextInput.log.map((e) => e.method), isNot(contains('TextInput.show')));
      return canvas;
    }
    Future<void> unlock(DailyNotesDocumentCanvas canvas) async {
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      expect(canvas.focusNode.hasFocus, isFalse);
      expect(canvas.editor.selection, isNull);
      expect(tester.testTextInput.log.map((e) => e.method), isNot(contains('TextInput.show')));
    }
    final first = await open();
    await _moveAndSave(tester);
    final reading = 'dailynotes.reading.v1.${base64Url.encode(utf8.encode('diary:${initial.id}'))}';
    final anchor = storage.data[reading];
    expect(anchor, isNotNull);
    final key = 'dailynotes.diaryCursor.v1.${initial.id}';
    await unlock(first);
    expect(storage.data[key], isNull);
    await tester.tap(find.textContaining('正文 26', findRichText: true).hitTestable().first);
    await tester.pumpAndSettle();
    final point = first.editor.selection!.start;
    expect(point.path, [26]);
    final raw = storage.data[key] as String;
    expect(raw, isNot(contains('正文')));
    expect(storage.data[reading], anchor);
    expect(storage.data['dailynotes.noteCursor.v1.${initial.id}'], isNull);
    await tester.pumpWidget(const SizedBox());
    final second = await open();
    expect(_position(tester, 25), closeTo(0.2, 0.03));
    final doc = second.editor.document;
    final saved = readDiaryCursor(initial, doc)!;
    expect(saved.path, point.path);
    expect(saved.offset, point.offset);
    expect(readDiaryCursor(initial.copyWith(id: 'other'), doc), isNull);
    final changed = _document('不同正文');
    expect(readDiaryCursor(initial.copyWith(
      content: DailyNotesDocumentEnvelope.encode(changed),
    ), changed), isNull);
    changed.dispose();
    final action = find.text(l10n.dailynotes.returnToLastEdit);
    Future<void> menu() async {
      await tester.tap(find.byKey(const ValueKey('diary-document-more')));
      await tester.pumpAndSettle();
    }

    await menu();
    expect(action, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _scroll(tester).itemScrollController.jumpTo(index: 40, alignment: 0.2);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    final laterReading = storage.data[reading];
    expect(laterReading, isNotNull);
    expect(laterReading, isNot(anchor));
    await unlock(second);
    expect(_position(tester, 40), closeTo(0.2, 0.03));
    await menu();
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    expect(
      find.textContaining('正文 26', findRichText: true).hitTestable(),
      findsWidgets,
    );
    expect(second.editor.selection, af.Selection.collapsed(point));
    expect(second.focusNode.hasFocus, isFalse);
    expect(
      tester.testTextInput.log.map((e) => e.method),
      isNot(contains('TextInput.show')),
    );
    expect(storage.data[reading], laterReading);
    expect(storage.data[key], raw);
    expect(await repository.getDiaryByBusinessId(initial.id), initial);

    // The saved reading anchor survives the jump. A revision changed while
    // the menu is open must invalidate the old cursor even with identical text.
    await tester.pumpWidget(const SizedBox());
    final third = await open();
    expect(_position(tester, 40), closeTo(0.2, 0.03));
    await unlock(third);
    await menu();
    expect(action, findsOneWidget);
    final newer = initial.copyWith(
      lastModified: initial.lastModified.add(const Duration(seconds: 1)),
    );
    await repository.updateADiary(newDiary: newer);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.lastEditUnavailable), findsOneWidget);
    expect(third.editor.selection, isNull);
    expect(_position(tester, 40), closeTo(0.2, 0.03));
    expect(storage.data[key], raw);
    expect(await repository.getDiaryByBusinessId(initial.id), newer);
    await menu();
    expect(action, findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('a saved diary edit carries its live reading position', (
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
      contentText: '正文',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: DiaryType.tiptap,
    );
    await repository.insertADiary(diary);
    final initial = (await repository.getDiaryByBusinessId(diary.id))!;
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await _checkReopen(
      tester,
      () => RichDiaryPage(repository: repository, diary: initial),
    );
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    final target =
        editor.document.root.children[_firstVisibleIndex(tester) - 1];
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('diary:${diary.id}'))}';
    final original = jsonDecode(storage.data[key] as String) as Map;
    await editor.apply(
      editor.transaction..insertNode([0], af.paragraphNode(text: '新增')),
    );
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    final updated = jsonDecode(storage.data[key] as String) as Map;
    expect(updated['digest'], isNot(original['digest']));
    expect(updated['index'], target.path.first + 1);
    final saved = (await repository.getDiaryByBusinessId(diary.id))!;
    expect(saved.content, isNot(body));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichDiaryPage(repository: repository, diary: saved)),
    );
    await tester.pumpAndSettle();
    expect(_position(tester, updated['index'] as int), greaterThanOrEqualTo(0));
  });

  testWidgets('an existing long record reopens without another submission', (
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
        operationId: 'reading-operation-1',
        revisionId: 'reading-revision-1',
        blockId: 'reading-block-1',
        topicId: topic.id,
        monthKey: '2026-11',
        kind: 'entry',
        parentRevisionId: null,
        dayKey: '2026-11-17',
        occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
        tiptapJson: body,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await _checkReopen(
      tester,
      () => ModMonthComposer(
        repository: repository,
        topicId: topic.id,
        topicTitle: topic.title,
        monthKey: '2026-11',
        block: block,
      ),
    );
    final identity = jsonEncode([topic.id, block.blockId]);
    final key = 'dailynotes.longCursor.v1.$identity';
    final reading = 'dailynotes.reading.v1.${base64Url.encode(utf8.encode('long:$identity'))}';
    final anchor = storage.data[reading];
    expect(anchor, isNotNull);
    final canvas = tester.widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas));
    tester.testTextInput.log.clear();
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    expect(canvas.focusNode.hasFocus, isFalse);
    expect(canvas.editor.selection, isNull);
    expect(tester.testTextInput.log.map((e) => e.method), isNot(contains('TextInput.show')));
    expect(storage.data[key], isNull);
    Future<void> locate(int index) async {
      await tester.tap(find.textContaining('正文 $index', findRichText: true).hitTestable().first);
      await tester.pumpAndSettle();
      expect(canvas.editor.selection!.start.path, [index]);
    }
    await locate(26);
    final raw = storage.data[key] as String;
    final cursor = jsonDecode(raw) as Map;
    expect(cursor['revision'], block.revisionId);
    expect(cursor['index'], 26);
    expect(cursor['offset'], canvas.editor.selection!.start.offset);
    expect(raw, isNot(contains('正文')));
    expect(storage.data[reading], anchor);
    final blocks = (await repository.load(topic.id, '2026-11')).blocks;
    expect(blocks, hasLength(1));
    expect(blocks.single.revisionId, block.revisionId);
    expect(blocks.single.tiptapJson, body);
    // Identical bytes under a newer head must invalidate the old editor.
    await repository.commit(ModMonthMutation(
      operationId: 'reading-operation-2', revisionId: 'reading-revision-2',
      blockId: block.blockId, topicId: topic.id, monthKey: block.monthKey,
      kind: 'entry', parentRevisionId: block.revisionId,
      dayKey: block.dayKey, occurredAtMs: block.occurredAtMs, tiptapJson: body,
    ));
    await locate(27);
    expect(storage.data[key], raw);
  });

  testWidgets('long-record reading position waits for an acknowledged commit', (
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
    final repository = _UncertainReadingRepository(
      store: ModMonthStore(db),
      diaries: diaries,
    );
    final document = _document();
    final body = DailyNotesDocumentEnvelope.encode(document);
    document.dispose();
    var block = await repository.commit(
      ModMonthMutation(
        operationId: 'reading-edit-operation-1',
        revisionId: 'reading-edit-revision-1',
        blockId: 'reading-edit-block-1',
        topicId: topic.id,
        monthKey: '2026-11',
        kind: 'entry',
        parentRevisionId: null,
        dayKey: '2026-11-17',
        occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
        tiptapJson: body,
      ),
    );
    final identity = 'long:${jsonEncode([topic.id, block.blockId])}';
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode(identity))}';
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.binding.setSurfaceSize(null);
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
    await _moveAndSave(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    final target =
        editor.document.root.children[_firstVisibleIndex(tester) - 1];
    final original = storage.data[key];
    await editor.apply(
      editor.transaction..insertNode([0], af.paragraphNode(text: '新增')),
    );
    final expectedIndex = target.path.first + 1;
    await tester.pumpAndSettle();
    expect(storage.data[key], original);
    repository.loseAcknowledgement = true;
    await tester.tap(find.widgetWithText(FilledButton, l10n.common.save));
    await tester.pumpAndSettle();
    expect(storage.data[key], original);
    expect(find.byType(ModMonthComposer), findsOneWidget);
    repository.loseAcknowledgement = false;
    await tester.tap(find.widgetWithText(FilledButton, l10n.month.retrySame));
    await tester.pumpAndSettle();
    expect(find.byType(ModMonthComposer), findsNothing);
    final updated = jsonDecode(storage.data[key] as String) as Map;
    expect(updated['index'], expectedIndex);
    expect(
      updated['digest'],
      isNot((jsonDecode(original! as String) as Map)['digest']),
    );
    block = (await repository.load(topic.id, '2026-11')).blocks.single;
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(_position(tester, updated['index'] as int), greaterThanOrEqualTo(0));
  });

  testWidgets('changed content never reuses a stale document position', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final original = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(original.toJson()),
      documentVersion: 1,
    );
    original.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final readingKey =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    final saved = storage.data[readingKey];
    expect(saved, isNotNull);
    await tester.pumpWidget(const SizedBox());
    final changed = _document('已变化');
    final revised = await store.saveRichNote(
      id: note.id,
      expectedRevision: note.storageRevision,
      title: note.title,
      plainText: '已变化',
      documentJson: jsonEncode(changed.toJson()),
      documentVersion: 1,
    );
    changed.dispose();
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: revised)),
    );
    await tester.pumpAndSettle();
    expect(
      _scroll(tester).itemPositionsListener.itemPositions.value
          .any((item) => item.index == 0 && item.itemTrailingEdge > 0),
      isTrue,
    );
    expect(storage.data[readingKey], saved);
  });

  testWidgets('failed position writes preserve the last stored position', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final saved = Map<String, Object>.of(storage.data);
    expect(saved, isNotEmpty);
    storage.failWrites = true;
    _scroll(tester).itemScrollController.jumpTo(index: 40);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpWidget(const SizedBox());
    expect(storage.data, saved);
    storage.failWrites = false;
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    expect(_position(tester, 25), closeTo(0.2, 0.03));
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    final key =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    final beforeEdit = storage.data[key];
    storage.failWrites = true;
    await editor.insertText(0, '已保存的修改', path: [0]);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(store.notes.single.body, contains('已保存的修改'));
    expect(storage.data[key], beforeEdit);
    storage.failWrites = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(storage.data[key], isNot(beforeEdit));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('unsaved edits cannot replace a confirmed reading position', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var failSave = false;
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (failSave) throw StateError('disk full');
      },
    );
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    final saved = Map<String, Object>.of(storage.data);
    expect(saved, isNotEmpty);
    failSave = true;
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    final editor = tester
        .widget<DailyNotesDocumentCanvas>(find.byType(DailyNotesDocumentCanvas))
        .editor;
    await editor.insertText(0, '未保存', path: [0]);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.retry), findsOneWidget);
    _scroll(tester).itemScrollController.jumpTo(index: 40, alignment: 0.2);
    await tester.pumpAndSettle();
    final newPosition = _position(tester, 40);
    await tester.pump(const Duration(milliseconds: 800));
    expect(storage.data, saved);
    failSave = false;
    await tester.tap(find.text(l10n.dailynotes.retry));
    await tester.pumpAndSettle();
    expect(storage.data, isNot(saved));
    final persisted = store.notes.single;
    expect(persisted.body, contains('未保存'));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: persisted)),
    );
    await tester.pumpAndSettle();
    expect(_position(tester, 40), closeTo(newPosition, 0.03));
  });

  testWidgets('identical documents keep independent reading positions', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final body = jsonEncode(document.toJson());
    document.dispose();
    Future<DailyNote> create(String title) => store.saveRichNote(
      title: title,
      plainText: '正文',
      documentJson: body,
      documentVersion: 1,
    );

    final first = await create('第一篇');
    final second = await create('第二篇');
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: first)),
    );
    await tester.pumpAndSettle();
    await _moveAndSave(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      _app(RichNoteEditorPage(store: store, note: second)),
    );
    await tester.pumpAndSettle();
    expect(
      _scroll(tester).itemPositionsListener.itemPositions.value
          .any((item) => item.index == 0 && item.itemTrailingEdge > 0),
      isTrue,
    );
    expect(store.notes, hasLength(2));
    expect(store.notes.every((note) => note.documentJson == body), isTrue);
  });

  testWidgets('backgrounding flushes a pending reading position', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
    document.dispose();
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    _scroll(tester).itemScrollController.jumpTo(index: 25, alignment: 0.2);
    await tester.pump();
    final before = _position(tester, 25);
    final readingKey =
        'dailynotes.reading.v1.${base64Url.encode(utf8.encode('note:${note.id}'))}';
    expect(storage.data[readingKey], isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(storage.data[readingKey], isNotNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    expect(_position(tester, 25), closeTo(before, 0.03));
    _scroll(tester).itemScrollController.jumpTo(index: 40, alignment: 0.2);
    await tester.pump();
    final beforeExit = _position(tester, 40);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    expect(_position(tester, 40), closeTo(beforeExit, 0.03));
  });

  testWidgets('damaged position metadata cannot prevent opening a note', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final document = _document();
    final body = jsonEncode(document.toJson());
    final note = await store.saveRichNote(
      title: '笔记',
      plainText: '正文',
      documentJson: body,
      documentVersion: 1,
    );
    document.dispose();
    final encodedId = base64Url.encode(utf8.encode('note:${note.id}'));
    final key = 'dailynotes.reading.v1.$encodedId';
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    for (final damaged in <Object>[
      '{invalid json',
      42,
      '{"v":1,"digest":"unknown","index":9999,"alignment":0.2}',
      '{"v":1,"digest":"unknown","index":3,"alignment":-1}',
    ]) {
      storage.data[key] = damaged;
      await tester.pumpWidget(
        _app(RichNoteEditorPage(store: store, note: note)),
      );
      await tester.pumpAndSettle();
      expect(
        _scroll(tester).itemPositionsListener.itemPositions.value
            .any((item) => item.index == 0 && item.itemTrailingEdge > 0),
        isTrue,
      );
      expect(storage.data[key], damaged);
      expect(store.notes.single.documentJson, body);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
