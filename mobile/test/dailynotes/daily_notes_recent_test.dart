import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recent_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/recent_visits.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _Diaries implements DiaryRepository {
  final entries = <String, Diary>{};
  final failures = <String>{};
  final reads = <String>[];
  Future<void>? gate;

  @override
  Stream<DiaryEvent> get diaryEvents => const Stream.empty();

  @override
  Stream<void> get diaryArchiveChanges => const Stream.empty();

  @override
  Future<Diary?> getActiveOrdinaryDiary(String id) async {
    reads.add(id);
    await gate;
    if (failures.contains(id)) throw StateError('cannot load $id');
    return entries[id];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  test(
    'recent visits retain only typed IDs and deduplicate a reopened record',
    () {
      final storage = MemoryKVStorage();
      final history = RecentVisits(storage);
      final yesterday = DateTime(2026, 11, 30, 12);
      final today = DateTime(2026, 12, 1, 12);
      history.record(RecentRecordKind.diary, 'same-id', at: yesterday);
      history.record(RecentRecordKind.note, 'same-id', at: yesterday);
      history.record(RecentRecordKind.note, 'same-id', at: today);
      final reopened = RecentVisits(storage).read();
      expect(reopened.map((visit) => visit.kind), [
        RecentRecordKind.note,
        RecentRecordKind.diary,
      ]);
      expect(reopened.first.at, today.toUtc());
    },
  );

  for (final kind in [RecentRecordKind.note, RecentRecordKind.task]) {
    testWidgets('recent ${kind.name} rejects a deleted row before repaint', (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final history = RecentVisits(getIt<IKVStorage>());
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final isNote = kind == RecentRecordKind.note;
      Future<String> create(String body) async => isNote
          ? (await store.saveNote(title: 'Same', body: body)).id
          : (await store.saveTask(title: 'Same', body: body)).id;
      final a = await create('A');
      final b = await create('B');
      history.record(kind, a);
      history.record(kind, b);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              af.AppFlowyEditorLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesRecentPage(store: store, diaries: _Diaries(), history: history),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder row(String id) => find.byKey(ValueKey((kind, id)));
      expect(find.text('Same'), findsNWidgets(2));
      final before = history.read().map((v) => (v.kind, v.id, v.at)).toList();
      // Keep the store's serialized operations on the widget test clock so
      // pumpAndSettle also drives the next tap's database refresh.
      await (isNote ? store.deleteNote(a) : store.deleteTask(a));
      final pending = store.pendingOperationCount;
      // Do not pump between the committed deletion and the stale tap.
      await tester.tap(row(a));
      await tester.pumpAndSettle();
      expect(find.byType(RichNoteEditorPage, skipOffstage: false), findsNothing);
      expect(find.byType(DailyNotesTodoEditorPage, skipOffstage: false), findsNothing);
      expect(history.read().map((v) => (v.kind, v.id, v.at)), before);
      expect(store.pendingOperationCount, pending);
      await tester.tap(row(b));
      await tester.pumpAndSettle();
      if (isNote) {
        expect(tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage)).note?.id, b);
      } else {
        expect(tester.widget<DailyNotesTodoEditorPage>(find.byType(DailyNotesTodoEditorPage)).task?.id, b);
      }
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('recent note paths identify the original records', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final history = RecentVisits(MemoryKVStorage());
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final ids = <String, String>{};
    for (final parent in ['East', 'West']) {
      final root = await store.createFolder(parent);
      final leaf = await store.createFolder('Team', parentId: root.id);
      final note = await store.saveNote(
        title: 'Plan',
        body: 'Body',
        folderId: leaf.id,
      );
      ids['$parent / Team'] = note.id;
      history.record(RecentRecordKind.note, note.id);
    }
    final unique = await store.saveNote(title: 'Solo', body: 'Body');
    history.record(RecentRecordKind.note, unique.id);
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            af.AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesRecentPage(
            store: store,
            diaries: _Diaries(),
            history: history,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final solo = tester.widget<ListTile>(find.widgetWithText(ListTile, 'Solo'));
    expect((solo.subtitle as Text).data, l10n.dailynotesNavigation.notes);
    expect(find.text('Plan'), findsNWidgets(2));
    for (final entry in ids.entries) {
      final path = find.text(entry.key);
      await tester.ensureVisible(path);
      await tester.pumpAndSettle();
      await tester.tap(path.hitTestable());
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note?.id, entry.value);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'recent history opens the original task and omits deleted records',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final history = RecentVisits(getIt<IKVStorage>());
      final diaries = _Diaries();
      for (final (id, title) in [
        ('readable-diary', 'Readable diary'),
        ('failing-diary', 'Recovered diary'),
      ]) {
        diaries.entries[id] = Diary.empty(type: DiaryType.tiptap)
            .copyWith(id: id, title: title);
        history.record(RecentRecordKind.diary, id);
      }
      diaries.failures.add('failing-diary');
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final note = await store.saveNote(title: 'Original note', body: 'Body');
      final deleted = await store.saveTask(title: 'Deleted task');
      await store.deleteTask(deleted.id);
      history.record(
        RecentRecordKind.note,
        note.id,
        at: DateTime(2026, 11, 30, 12),
      );
      history.record(RecentRecordKind.task, deleted.id);
      final task = await store.saveTask(title: 'Original task');
      history.record(RecentRecordKind.task, task.id);
      final pending = store.pendingOperationCount;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesRecentPage(
              store: store,
              diaries: diaries,
              history: history,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original note'), findsOneWidget);
      expect(find.text('Deleted task'), findsNothing);
      expect(find.text('Readable diary'), findsOneWidget);
      expect(find.text('Recovered diary'), findsNothing);
      expect(
        find.text(l10n.dailynotesNavigation.recentDiaryReadFailed),
        findsOneWidget,
      );
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(ListView)),
      );
      expect(
        find.text(dates.formatFullDate(DateTime(2026, 11, 30))),
        findsOneWidget,
      );
      await tester.tap(find.text('Original task'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DailyNotesTodoEditorPage>(
              find.byType(DailyNotesTodoEditorPage),
            )
            .task
            ?.id,
        task.id,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Original task'), findsOneWidget);
      expect(diaries.reads, hasLength(2));
      expect(
        history.read().where((visit) => visit.id == task.id),
        hasLength(1),
      );
      expect(store.pendingOperationCount, pending);
      final refresh = Completer<void>();
      diaries.gate = refresh.future;
      diaries.failures.clear();
      await tester.tap(find.text(l10n.dailynotes.retry));
      await tester.pump();
      expect(find.text('Readable diary'), findsOneWidget);
      final row = find.widgetWithText(ListTile, 'Readable diary');
      expect(tester.widget<ListTile>(row).onTap, isNull);
      refresh.complete();
      await tester.pumpAndSettle();
      expect(find.text('Recovered diary'), findsOneWidget);
      expect(
        find.text(l10n.dailynotesNavigation.recentDiaryReadFailed),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('returning to a long recent list keeps its scroll offset', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final storage = MemoryKVStorage();
    final history = RecentVisits(storage);
    getIt.pushNewScope();
    getIt.registerSingleton<IKVStorage>(storage);
    addTearDown(() async {
      store.dispose();
      await db.close();
      await getIt.popScope();
    });
    await store.open();
    late final DailyTask opened;
    for (var i = 0; i < 28; i++) {
      final task = await store.saveTask(title: 'Recent task $i');
      history.record(
        RecentRecordKind.task,
        task.id,
        at: DateTime(2026, 11, 30, 12, i),
      );
      if (i == 15) opened = task;
    }
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesRecentPage(
            store: store,
            diaries: _Diaries(),
            history: history,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = find.byKey(const PageStorageKey('recent-visits'));
    final viewport = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    ScrollPosition position() =>
        tester.state<ScrollableState>(viewport).position;
    final row = find.text(opened.title);
    await tester.scrollUntilVisible(row, 320, scrollable: viewport);
    await tester.pumpAndSettle();
    final before = position().pixels;
    expect(before, greaterThan(0));

    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DailyNotesTodoEditorPage>(
            find.byType(DailyNotesTodoEditorPage),
          )
          .task
          ?.id,
      opened.id,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(history.read().first.id, opened.id);
    expect(position().pixels, closeTo(before, 1));
    await tester.pumpWidget(const SizedBox());
  });
}
