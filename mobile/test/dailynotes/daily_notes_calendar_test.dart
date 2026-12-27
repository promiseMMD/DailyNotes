import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
// The existing calendar uses the diary feature's actual entry tile.
// ignore: implementation_imports
import 'package:moodiary_diary/src/presentation/widget/diary_entry_tile.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todos_page.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_calendar_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_drawer.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

class _PartialRead extends DiaryRepository {
  _PartialRead(MoodiaryDatabase db) : super(db);
  String? failOnce;

  @override
  Future<Diary?> getActiveOrdinaryDiary(String id) async {
    if (id == failOnce) {
      failOnce = null;
      throw StateError('synthetic read failure');
    }
    return super.getActiveOrdinaryDiary(id);
  }
}

class _InterruptedIndex extends DiaryRepository {
  _InterruptedIndex(super.db, {required this.failAt});

  final int failAt;
  final resume = Completer<void>();
  int reads = 0;

  @override
  Future<List<Diary>> getAllDiaries() async {
    reads++;
    if (reads == failAt) throw StateError('synthetic calendar index failure');
    if (reads > failAt) await resume.future;
    return super.getAllDiaries();
  }
}

class _RetryDiaries extends Fake implements DiaryRepository {
  final reads = <String>[];
  final retry = Completer<Diary?>();

  @override
  Future<Diary?> getActiveOrdinaryDiary(String id) async {
    reads.add(id);
    if (reads.length == 1) throw StateError('read failed');
    return retry.future;
  }
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  Future<void> roundTrip(
    WidgetTester tester, {
    bool partial = false,
    bool editDiary = false,
    bool interruptIndex = false,
    bool compact = false,
    bool organize = false,
  }) async {
    tester.view.physicalSize = const Size(320, 1040);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final repo = switch ((interruptIndex, partial)) {
      (true, _) => _InterruptedIndex(db, failAt: editDiary ? 2 : 1),
      (_, true) => _PartialRead(db),
      _ => DiaryRepository(db),
    };
    getIt.registerSingleton<DiaryRepository>(repo);
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    addTearDown(() async {
      await getIt.unregister<CategoryRepository>();
      await getIt.unregister<OpenDiaryRegistry>();
      await getIt.unregister<DiaryRepository>();
      store.dispose();
      await db.close();
    });
    final now = DateTime.now();
    final target = compact ? 17 : 7;
    final number = now.day == target ? target + 1 : target;
    final date = DateTime(now.year, now.month, number);
    final adjacent = DateTime(now.year, now.month, number + 1);
    const title = 'Shared calendar title';
    final document = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: 'Source diary body')]),
    );
    final diary = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: title,
      content: DailyNotesDocumentEnvelope.encode(document),
      contentText: 'Source diary body',
      time: date,
    );
    final second = Diary.create(
      title: editDiary ? title : 'Recovered sibling',
      content: diary.content,
      contentText: 'Source diary body',
      imageName: [], audioName: [], videoName: [], tags: [], type: DiaryType.tiptap,
    ).copyWith(time: editDiary ? date.add(const Duration(hours: 1)) : date);
    if (repo is _PartialRead) repo.failOnce = second.id;
    final records = [diary, if (partial || editDiary) second];
    if (organize) {
      Diary extra(String name, {List<String> tags = const [], bool show = true}) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            title: name, time: date.add(const Duration(minutes: 30)),
            content: diary.content, tags: tags, show: show,
          );
      final hidden = extra('Archived before entry');
      records.addAll([
        hidden,
        extra('Deleted before entry', show: false),
        extra('Long record', tags: ['__moodiary_mod_topic_v1']),
        extra('Long entry', tags: ['__moodiary_mod_entry_v1:parent']),
        second.copyWith(time: date.add(const Duration(hours: 2))),
      ]);
    }
    document.dispose();
    final pair = (await tester.runAsync(() async {
      await store.open();
      await repo.insertDiaries(records, index: .skip);
      if (organize) await repo.setDiaryArchived(records[1].id, archived: true);
      final original = await store.saveTask(title: title, dueAt: date);
      final decoy = await store.saveTask(title: title, dueAt: adjacent);
      return (original, decoy);
    }))!;
    final before = store.pendingOperationCount;
    final router = GoRouter(observers: [moodiaryRouteObserver], routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(
          appBar: AppBar(),
          drawer: DailyNotesDrawer(store: store),
          body: DailyNotesTodosPage(store: store),
        ),
      ),
      buildMobileRoutes().whereType<GoRoute>().singleWhere(
        (route) => route.path == DiaryRoute.path,
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      // Surface the exhausted index read immediately in the fault cases.
      retry: interruptIndex ? (_, _) => null : null,
      child: TranslationProvider(
        child: MaterialApp.router(
          routerConfig: router,
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            af.AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          // ignore: deprecated_member_use
          builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> expectTaskAndReturn(Finder row) async {
      await tester.ensureVisible(row);
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<DailyNotesTodoEditorPage>(
          find.byType(DailyNotesTodoEditorPage),
        ).task?.id,
        pair.$1.id,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    }

    await tester.tap(find.byTooltip(l10n.dailynotes.chooseDate));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(CalendarDatePicker),
      matching: find.text('$number'),
    ).hitTestable());
    await tester.pumpAndSettle();
    await expectTaskAndReturn(find.text(title));
    final selected = MaterialLocalizations.of(
      tester.element(find.byType(DailyNotesTodosPage)),
    ).formatFullDate(date);
    expect(find.text(selected), findsOneWidget);

    final outer = find.ancestor(
      of: find.byType(DailyNotesTodosPage),
      matching: find.byType(Scaffold),
    ).first;
    tester.state<ScaffoldState>(outer).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.dailynotesNavigation.calendar));
    await tester.pumpAndSettle();
    if (compact) {
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('$number').hitTestable().first);
    await tester.pumpAndSettle();
    final taskRow = find.byKey(ValueKey('calendar-task-${pair.$1.id}'));
    final decoy = find.byKey(ValueKey('calendar-task-${pair.$2.id}'));
    expect(taskRow, findsOneWidget);
    expect(decoy, findsNothing);
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 70 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(finder, findsOneWidget);
    }

    final diaryTile = find.byWidgetPredicate(
      (widget) => widget is DiaryEntryTile && widget.diary.id == diary.id,
    );
    final failure = find.text(l10n.dailynotesNavigation.calendarDiaryReadFailed);
    Future<void> recoverIndex(_InterruptedIndex index) async {
      await waitFor(failure);
      final t = l10n.dailynotesNavigation;
      final taskOnly = find.bySemanticsLabel(
        '${TimeFormat.monthDay(date)} · ${t.calendarScheduledTaskCount(count: 1)}',
      );
      expect(index.reads, index.failAt);
      expect(find.text(l10n.diary.calendarEmptyDay), findsNothing);
      expect(taskOnly, findsOneWidget);
      expect(taskRow, findsOneWidget);
      expect(decoy, findsNothing);
      final retry = find.widgetWithText(TextButton, l10n.common.retry);
      expect(retry.hitTestable(), findsOneWidget);
      expect(diaryTile, findsNothing);
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pump();
      await waitFor(find.text(t.calendarIndexLoading));
      expect(index.reads, index.failAt + 1);
      expect(retry, findsNothing);
      expect(taskOnly, findsOneWidget);
      expect(taskRow, findsOneWidget);
      expect(diaryTile, findsNothing);
      expect(find.text(l10n.diary.calendarEmptyDay), findsNothing);
      index.resume.complete();
      await waitFor(diaryTile);
      expect(failure, findsNothing);
      expect(taskOnly, findsNothing);
      expect(find.text(t.calendarIndexLoading), findsNothing);
      expect(index.reads, index.failAt + 1);
      expect(taskRow, findsOneWidget);
      expect(decoy, findsNothing);
    }

    if (repo is _InterruptedIndex && !editDiary) await recoverIndex(repo);
    if (partial) {
      await waitFor(failure);
      expect(diaryTile, findsOneWidget);
      expect(find.text(l10n.diary.calendarEmptyDay), findsNothing);
      expect(find.text(second.title), findsNothing);
    }
    await waitFor(diaryTile);
    if (compact) {
      for (final size in [const Size(320, 640), const Size(640, 320)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final cell = find.descendant(
          of: find.byType(GridView),
          matching: find.text('$number'),
        ).first;
        await tester.ensureVisible(cell);
        await tester.pumpAndSettle();
        for (final text in [find.text(TimeFormat.monthTitle(date)), cell]) {
          expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
              isFalse, reason: text.toString());
        }
        if (size.width > size.height) {
          await tester.scrollUntilVisible(
            taskRow,
            100,
            scrollable: find.descendant(
              of: find.byKey(const PageStorageKey('calendar-and-day-entries')),
              matching: find.byType(Scrollable),
            ).first,
          );
          await tester.pumpAndSettle();
          expect(taskRow.hitTestable(), findsOneWidget);
        }
        expect(taskRow, findsOneWidget);
        expect(decoy, findsNothing);
      }
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();
    }
    if (organize) {
      expect(find.byType(DiaryEntryTile), findsNWidgets(2));
      expect(find.text('Archived before entry'), findsNothing);
      expect(find.text('Long record'), findsNothing);
      expect(find.text('Long entry'), findsNothing);
      expect(find.text('Deleted before entry'), findsNothing);
    }
    final diaryTitle = find.descendant(of: diaryTile, matching: find.text(title));
    await tester.ensureVisible(diaryTitle);
    await tester.tap(diaryTitle.hitTestable());
    await waitFor(find.byType(RichDiaryPage));
    await tester.pumpAndSettle();
    expect(
      tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary?.id,
      diary.id,
    );
    if (organize) {
      final more = find.byKey(const ValueKey('diary-document-more'));
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(
        SimpleDialogOption, l10n.dailynotes.diaryClassification,
      ));
      await tester.pumpAndSettle();
      final category = find.byKey(const ValueKey('diary-classification-category'));
      await waitFor(category);
      await tester.tap(category);
      await tester.pumpAndSettle();
      await waitFor(find.byKey(ValueKey(('diary-peer', second.id))));
      for (var i = 0; i < 2; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('diary-document-more')));
      await waitFor(find.text(l10n.dailynotes.archiveNote));
      await tester.pumpAndSettle();
      final action = find.byKey(const ValueKey('diary-document-archive'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      await waitFor(find.text(l10n.dailynotes.archiveSucceeded));
    }
    const updatedTitle = '日历返回时的新标题';
    if (editDiary) {
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('diary-document-header'));
      final input = find.descendant(of: header, matching: find.byType(TextField));
      await tester.enterText(input, updatedTitle);
      final editor = tester.widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor));
      await editor.editorState.insertText(0, '更新 ', path: [0]);
      await tester.pump(const Duration(milliseconds: 600));
      await waitFor(find.byTooltip(l10n.dailynotes.savedLocally));
      final stored = await tester.runAsync(() => repo.getDiaryByBusinessId(diary.id));
      expect(stored?.title, updatedTitle);
      expect(stored?.contentText, '更新 Source diary body');
      expect(stored?.time.toLocal(), date);
    }
    await tester.tap(find.byTooltip(l10n.common.close));
    await tester.pumpAndSettle();
    if (organize) {
      final survivor = find.byWidgetPredicate(
        (w) => w is DiaryEntryTile && w.diary.id == second.id,
      );
      await waitFor(survivor);
      await waitFor(find.descendant(of: find.byType(GridView), matching: find.text(second.title)));
      expect(diaryTile, findsNothing);
      expect(find.byType(DiaryEntryTile), findsOneWidget);
      expect(taskRow, findsOneWidget);
      expect(decoy, findsNothing);
      await tester.tap(survivor);
      await waitFor(find.byType(RichDiaryPage));
      await tester.pumpAndSettle();
      expect(tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary?.id, second.id);
      await tester.tap(find.byTooltip(l10n.common.close));
      await tester.pumpAndSettle();
      await waitFor(survivor);
    }
    if (repo is _InterruptedIndex && editDiary) await recoverIndex(repo);
    if (editDiary) {
      await waitFor(
        find.descendant(of: diaryTile, matching: find.text(updatedTitle)),
      );
      // The first entry also supplies the month cell's title.
      expect(find.text(updatedTitle), findsNWidgets(2));
      expect(
        tester.widget<DiaryEntryTile>(diaryTile).diary.contentText,
        '更新 Source diary body',
      );
      expect(diaryTitle, findsNothing);
      final sibling = find.byWidgetPredicate(
        (widget) => widget is DiaryEntryTile && widget.diary.id == second.id,
      );
      expect(
        find.descendant(of: sibling, matching: find.text(title)),
        findsOneWidget,
      );
    }
    expect(taskRow, findsOneWidget);
    expect(decoy, findsNothing);
    if (partial) {
      final retry = find.widgetWithText(TextButton, l10n.common.retry);
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await waitFor(find.text(second.title));
      expect(failure, findsNothing);
      expect(diaryTile, findsOneWidget);
      expect(taskRow, findsOneWidget);
    }
    await expectTaskAndReturn(taskRow);
    expect(decoy, findsNothing);
    expect(store.pendingOperationCount, before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('DN-327 calendar uses active ordinary entries before and after archiving',
      (tester) => roundTrip(tester, organize: true));
  testWidgets('DN-327 narrow calendar keeps marked dates readable across rotation',
      (tester) => roundTrip(tester, compact: true));
  testWidgets('calendar round trips preserve original diary, task and date',
      (tester) => roundTrip(tester));
  testWidgets('DN-327 recover index on the selected date from the drawer',
      (tester) => roundTrip(tester, interruptIndex: true));
  testWidgets('DN-327 recover index after an edit without reopening a stale row',
      (tester) => roundTrip(tester, editDiary: true, interruptIndex: true));
  testWidgets('DN-327 calendar shows the saved diary on return beside its namesake',
      (tester) => roundTrip(tester, editDiary: true));
  testWidgets('calendar keeps a readable sibling during partial failure',
      (tester) => roundTrip(tester, partial: true));

  testWidgets('drawer calendar keeps the original task when the index fails', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final repo = _RetryDiaries();
    getIt.registerSingleton<DiaryRepository>(repo);
    addTearDown(() async {
      await getIt.unregister<DiaryRepository>();
      store.dispose();
      await db.close();
    });
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day == 1 ? 2 : 1);
    await store.open();
    final task = await store.saveTask(title: 'Index-independent task', dueAt: day);
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          ordinaryCalendarIndex.overrideWith((_) async => throw StateError('index unavailable')),
        ],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: Scaffold(
              appBar: AppBar(),
              drawer: DailyNotesDrawer(store: store),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
    final labels = l10n.dailynotesNavigation;
    await tester.tap(find.text(labels.calendar));
    await tester.pumpAndSettle();
    final error = find.text(labels.calendarDiaryReadFailed);
    final row = find.byKey(ValueKey('calendar-task-${task.id}'));
    expect(error, findsOneWidget);
    expect(row, findsNothing);
    await tester.tap(find.text('${day.day}').hitTestable().first);
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(editor.task?.id, task.id);
    expect(editor.task?.dueAt, day);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(row, findsOneWidget);
    expect(repo.reads, isEmpty);
    expect(store.tasks.single.id, task.id);
    expect(store.pendingOperationCount, pending);
    await tester.tap(find.byTooltip(l10n.diary.calendarYearView));
    await tester.pumpAndSettle();
    expect(find.text(labels.calendarIndexReadFailed), findsOneWidget);
    expect(find.text('[0]'), findsNothing);
    expect(find.widgetWithText(TextButton, l10n.common.retry).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('drawer calendar retries only the failed day and keeps tasks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final repo = _RetryDiaries();
    getIt.registerSingleton<DiaryRepository>(repo);
    addTearDown(() async {
      await getIt.unregister<DiaryRepository>();
      store.dispose();
      await db.close();
    });
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final diary = Diary.create(
      title: 'Recovered',
      content: '',
      contentText: '',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: DiaryType.tiptap,
    );
    DayWriting writing(String id) => DayWriting(
      count: 1,
      words: 0,
      level: 1,
      ids: [id],
      coverName: null,
      coverIsVideo: false,
      categoryId: null,
      title: 'Index',
    );
    await tester.runAsync(() async {
      await store.open();
      await store.saveTask(title: 'Task', dueAt: day);
    });
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ordinaryCalendarIndex.overrideWith((_) async => {
            day: writing(diary.id),
            DateTime(day.year, day.month, day.day + 1): writing('other'),
          }),
        ],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: Scaffold(
              appBar: AppBar(),
              drawer: DailyNotesDrawer(store: store),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
    final labels = l10n.dailynotesNavigation;
    await tester.tap(find.text(labels.calendar));
    await tester.pumpAndSettle();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final retry = find.widgetWithText(TextButton, l10n.common.retry);
    final error = find.text(labels.calendarDiaryReadFailed);
    final task = find.text('Task').hitTestable();
    expect(repo.reads, [diary.id]);
    expect(error, findsOneWidget);
    expect(task, findsOneWidget);
    await tester.tap(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(repo.reads, [diary.id, diary.id]);
    expect(retry, findsNothing);
    expect(error, findsNothing);
    expect(task, findsOneWidget);
    repo.retry.complete(diary);
    await tester.pumpAndSettle();
    expect(find.text(diary.title), findsOneWidget);
    expect(task, findsOneWidget);
    expect(error, findsNothing);
    expect(retry, findsNothing);
    expect(repo.reads, [diary.id, diary.id]);
    expect(store.pendingOperationCount, pending);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'calendar rejects a rescheduled task before repaint and keeps both IDs',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final now = DateTime.now();
      final otherDay = now.day == 1 ? 2 : 1;
      final moved = DateTime(now.year, now.month, otherDay, 15);
      await store.open();
      final a = await store.saveTask(
        title: 'Same', body: 'A', dueAt: now, listName: 'Work',
      );
      final b = await store.saveTask(
        title: 'Same', body: 'B', dueAt: now, listName: 'Home', completed: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ordinaryCalendarIndex.overrideWith((_) async => const {}),
          ],
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              home: DailyNotesCalendarPage(store: store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder row(String id) => find.byKey(ValueKey('calendar-task-$id'));
      expect(find.text('Same'), findsNWidgets(2));
      final before = store.pendingOperationCount;
      expect(find.text(l10n.dailynotes.completed), findsOneWidget);
      for (final task in [a, b]) {
        final label = find.descendant(
          of: row(task.id),
          matching: find.text(task.listName),
        );
        expect(label, findsOneWidget);
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        await tester.tap(label.hitTestable());
        await tester.pumpAndSettle();
        final opened = tester.widget<DailyNotesTodoEditorPage>(
          find.byType(DailyNotesTodoEditorPage),
        ).task!;
        expect((opened.id, opened.dueAt), (task.id, task.dueAt));
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(store.pendingOperationCount, before);
      }
      await tester.ensureVisible(row(a.id));
      await tester.pumpAndSettle();
      await tester.runAsync(() => store.saveTask(
        id: a.id, title: a.title, body: a.body, dueAt: moved, listName: a.listName,
      ));
      final pending = store.pendingOperationCount;
      // The old row is still mounted until the next frame.
      await tester.tap(row(a.id).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesTodoEditorPage, skipOffstage: false), findsNothing);
      expect(store.pendingOperationCount, pending);

      Future<void> openAndReturn(String id, String absent, DateTime due) async {
        expect(row(absent), findsNothing);
        await tester.ensureVisible(row(id));
        await tester.pumpAndSettle();
        await tester.tap(row(id).hitTestable());
        await tester.pumpAndSettle();
        final editor = tester.widget<DailyNotesTodoEditorPage>(
          find.byType(DailyNotesTodoEditorPage),
        );
        expect(editor.task?.id, id);
        expect(editor.task?.dueAt, due);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(row(id), findsOneWidget);
        expect(row(absent), findsNothing);
        expect(store.pendingOperationCount, pending);
      }

      await openAndReturn(b.id, a.id, now);
      expect(find.text(b.listName), findsNothing);
      expect(find.text(l10n.dailynotes.completed), findsOneWidget);
      await tester.tap(find.text('$otherDay').hitTestable().first);
      await tester.pumpAndSettle();
      await openAndReturn(a.id, b.id, moved);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'changing calendar date selects real tasks and opens the original task',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final now = DateTime.now();
      final otherDay = now.day == 1 ? 2 : 1;
      final selectedDate = DateTime(now.year, now.month, otherDay, 15);
      final nextMonthDate = DateTime(now.year, now.month + 1, 12, 9);
      Finder marked(DateTime day, int count) {
        final date = RegExp.escape(TimeFormat.monthDay(day));
        final label = RegExp.escape(
          l10n.dailynotesNavigation.calendarScheduledTaskCount(count: count),
        );
        return find.bySemanticsLabel(RegExp('^$date · .* · $label' r'$'));
      }

      final original = await tester.runAsync(() async {
        await store.open();
        await store.saveTask(title: 'Today item', dueAt: now);
        await store.saveTask(title: 'Unscheduled item');
        await store.saveTask(title: 'Next month item', dueAt: nextMonthDate);
        final removed = await store.saveTask(
          title: 'Deleted item',
          dueAt: selectedDate,
        );
        await store.deleteTask(removed.id);
        return store.saveTask(
          title: 'Selected item',
          dueAt: selectedDate,
          completed: true,
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ordinaryCalendarIndex.overrideWith((_) async => const {}),
          ],
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              home: DailyNotesCalendarPage(store: store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Today item'), findsOneWidget);
      expect(find.text('Selected item'), findsNothing);
      expect(marked(now, 1), findsOneWidget);
      expect(marked(selectedDate, 1), findsOneWidget);

      await tester.tap(find.text('$otherDay').hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('Today item'), findsNothing);
      expect(find.text('Unscheduled item'), findsNothing);
      expect(find.text('Deleted item'), findsNothing);
      expect(find.text(l10n.dailynotes.completed), findsOneWidget);
      await tester.tap(find.text('Selected item'));
      await tester.pumpAndSettle();
      final editor = tester.widget<DailyNotesTodoEditorPage>(
        find.byType(DailyNotesTodoEditorPage),
      );
      expect(editor.task?.id, original!.id);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Selected item'), findsOneWidget);
      expect(find.text('Today item'), findsNothing);
      await tester.runAsync(
        () => store.saveTask(
          id: original.id,
          title: original.title,
          dueAt: nextMonthDate,
          completed: original.completed,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected item'), findsNothing);
      expect(marked(selectedDate, 1), findsNothing);
      expect(
        find.text(l10n.dailynotesNavigation.calendarNoTasks),
        findsOneWidget,
      );

      await tester.drag(find.byType(PageView), const Offset(-340, 0));
      await tester.pumpAndSettle();
      expect(marked(nextMonthDate, 2), findsOneWidget);
      expect(find.text('Next month item'), findsOneWidget);
      expect(find.text('Selected item'), findsOneWidget);
      expect(find.text('Unscheduled item'), findsNothing);

      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final monthPage = tester
          .widget<PageView>(find.byType(PageView))
          .controller!
          .page;
      for (final size in [const Size(844, 390), const Size(340, 470)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final viewport = find.byKey(
          const PageStorageKey('calendar-and-day-entries'),
        );
        final vertical = find
            .descendant(of: viewport, matching: find.byType(Scrollable))
            .first;
        tester.state<ScrollableState>(vertical).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          tester.widget<PageView>(find.byType(PageView)).controller!.page,
          monthPage,
        );
        expect(marked(nextMonthDate, 2), findsOneWidget);

        // Start on the month grid to check that it lets the page scroll down.
        await tester.dragFrom(
          tester.getCenter(find.byType(PageView)),
          const Offset(0, -290),
        );
        await tester.pumpAndSettle();
        expect(find.text('Next month item').hitTestable(), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Selected item'),
          120,
          scrollable: vertical,
        );
        await tester.pumpAndSettle();
        expect(find.text('Selected item').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
