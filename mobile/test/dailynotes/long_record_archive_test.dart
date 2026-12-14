import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_archive_page.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/long_record_history_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 50; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(finder, findsOneWidget);
}

class _FailOneRefresh extends DiaryRepository {
  _FailOneRefresh(MoodiaryDatabase db) : super(db);

  bool failNext = false;

  @override
  Future<List<Diary>> getAllDiaries() async {
    if (failNext) {
      failNext = false;
      throw StateError('synthetic read failure');
    }
    return super.getAllDiaries();
  }
}

void main() {
  testWidgets('failed refresh keeps pinned record disabled until retry', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = _FailOneRefresh(db);
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);
    final topic = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: '旧标题',
      tags: [ModDiary.topicTag, ModDiary.pinTag],
    );
    final row = find.byKey(ValueKey('long-record-${topic.id}-home'));
    IconButton append() => tester.widget<IconButton>(find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == l10n.month.append,
      ),
    ));
    Future<int> writes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    var taps = 0;
    await tester.runAsync(() async {
      await diaries.insertDiaries([topic], index: .skip);
      await tester.pumpWidget(TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Scaffold(
            body: DiaryLongRecords(
              showAll: false,
              selecting: false,
              home: TextButton(onPressed: () => taps++, child: const Text('日记')),
            ),
          ),
        ),
      ));
      await _waitFor(tester, row);
      expect(append().onPressed, isNotNull);
      diaries.failNext = true;
      await diaries.updateADiary(
        newDiary: topic.copyWith(title: '新标题'),
        index: .skip,
      );
      final before = await writes();
      final failure = find.text(l10n.dailynotes.diaryLongRecordsLoadFailed);
      await _waitFor(tester, failure);
      expect(find.text('旧标题'), findsOneWidget);
      expect(tester.widget<ListTile>(row).onTap, isNull);
      expect(append().onPressed, isNull);
      await tester.tap(find.text('日记'));
      await tester.pump();
      expect(taps, 1);
      await tester.tap(find.widgetWithText(TextButton, l10n.dailynotes.retry));
      await _waitFor(tester, find.text('新标题'));
      expect(failure, findsNothing);
      expect(find.text('旧标题'), findsNothing);
      expect(tester.widget<ListTile>(row).onTap, isNotNull);
      expect(append().onPressed, isNotNull);
      expect(await writes(), before);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('stale history menu cannot open an archived long record', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    final store = DailyNotesStore(db);
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);
    addTearDown(store.dispose);
    Diary topic() => Diary.empty(type: DiaryType.tiptap)
        .copyWith(title: 'Shared title', tags: [ModDiary.topicTag]);
    final a = topic();
    final b = topic();
    expect(a.id, isNot(b.id));
    Finder row(Diary d) => find.byKey(ValueKey('long-record-${d.id}-all'));
    final history = find.byType(LongRecordHistoryPage);
    final action = find.text(l10n.month.revisionHistory);
    Future<void> menu(Diary d) async {
      await tester.tap(find.descendant(
        of: row(d),
        matching: find.byTooltip(l10n.common.more),
      ));
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
    }

    await tester.runAsync(() async {
      await store.open();
      await diaries.insertDiaries([a, b], index: .skip);
      await tester.pumpWidget(TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Scaffold(
            body: DiaryLongRecords(
              showAll: true,
              selecting: false,
              home: const SizedBox.shrink(),
              store: store,
            ),
          ),
        ),
      ));
      await _waitFor(tester, row(a));
      await menu(a);
      await store.setLongRecordArchived(a.id, archived: true);
      expect(store.isLongRecordArchived(a.id), isTrue);
      final pending = store.pendingOperationCount;
      // Tap the already rendered menu before the next list frame.
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(history, findsNothing);
      expect(row(a), findsNothing);
      expect(row(b), findsOneWidget);

      await menu(b);
      await tester.tap(action.hitTestable());
      await _waitFor(tester, history);
      expect(tester.widget<LongRecordHistoryPage>(history).topic.id, b.id);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(row(b), findsOneWidget);
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('archive and unarchive the same long record from its two lists', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    final store = DailyNotesStore(db);
    final target = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Archive target',
      tags: [ModDiary.topicTag, ModDiary.pinTag],
    );
    final other = Diary.empty(type: DiaryType.tiptap)
        .copyWith(title: 'Other record', tags: [ModDiary.topicTag]);
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);
    addTearDown(store.dispose);
    final nav = GlobalKey<NavigatorState>();

    final targetRow = find.widgetWithText(ListTile, target.title);
    final topicPage = find.byType(ModMonthPage);
    final archiveButton = find.byKey(
      const ValueKey('long-record-document-archive'),
    );

    await tester.runAsync(() async {
      await store.open();
      await diaries.insertDiaries([target, other], index: .skip);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            navigatorKey: nav,
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: Scaffold(
              body: DiaryLongRecords(
                showAll: true,
                selecting: false,
                home: const SizedBox.shrink(),
                store: store,
              ),
            ),
          ),
        ),
      );
      await _waitFor(tester, targetRow);
      await tester.tap(
        find.descendant(
          of: targetRow,
          matching: find.byTooltip(l10n.common.more),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dailynotes.archiveNote));
      await tester.pumpAndSettle();
      await store.refresh();
      await tester.pumpAndSettle();
      expect(targetRow, findsNothing);
      expect(find.widgetWithText(ListTile, other.title), findsOneWidget);
      expect(store.isLongRecordArchived(target.id), isTrue);

      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => DailyNotesArchivePage(store: store)),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(Tab, l10n.dailynotesNavigation.archiveLongRecords),
      );
      await _waitFor(tester, targetRow);
      await tester.tap(targetRow);
      final menu = find.byKey(const ValueKey('long-record-document-actions'));
      await _waitFor(tester, menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: archiveButton,
          matching: find.text(l10n.dailynotes.unarchiveNote),
        ),
        findsOneWidget,
      );
      await tester.tap(archiveButton);
      await tester.pumpAndSettle();
      await store.refresh();
      await tester.pumpAndSettle();
      expect(topicPage, findsOneWidget);
      expect(store.isLongRecordArchived(target.id), isFalse);

      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.dailynotesNavigation.archiveLongRecordsEmpty),
        findsOneWidget,
      );
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(targetRow, findsOneWidget);
      expect(store.pendingOperationCount, 0);
      expect(
        (await diaries.getDiaryByBusinessId(target.id))?.tags,
        target.tags,
      );
    });
  });

  testWidgets('archived long records retain scroll through tabs and refresh', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    final store = DailyNotesStore(db);
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);
    addTearDown(store.dispose);
    final nav = GlobalKey<NavigatorState>();
    final records = [
      for (var index = 0; index < 24; index++)
        Diary.empty(type: DiaryType.tiptap).copyWith(
          title: 'Archived topic $index',
          time: DateTime.utc(2026, 10, 1 + index),
          tags: [ModDiary.topicTag],
        ),
    ];
    final target = records[17];
    final list = find.byKey(const PageStorageKey('archive-long-records'));
    final targetRow = find.byKey(ValueKey('long-record-${target.id}-all'));
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    final longRecords = find.widgetWithText(
      Tab,
      l10n.dailynotesNavigation.archiveLongRecords,
    );

    await tester.runAsync(() async {
      await store.open();
      await diaries.insertDiaries(records, index: .skip);
      for (final record in records) {
        await store.setLongRecordArchived(record.id, archived: true);
      }
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            navigatorKey: nav,
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesArchivePage(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(longRecords);
      await _waitFor(tester, list);
      position().jumpTo(300);
      await tester.pumpAndSettle();
      final original = position().pixels;
      expect(original, greaterThan(0));
      await tester.tap(
        find.widgetWithText(Tab, l10n.dailynotesNavigation.archiveNotes),
      );
      await tester.pumpAndSettle();
      await tester.tap(longRecords);
      await tester.pumpAndSettle();
      expect(position().pixels, closeTo(original, 1));

      // A database write without a repository event still appears after refresh.
      await db.customStatement('UPDATE diaries SET title = ? WHERE id = ?', [
        'Updated archived topic',
        target.id,
      ]);
      expect(find.text('Updated archived topic'), findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotesNavigation.refresh));
      await _waitFor(tester, find.text('Updated archived topic'));
      await tester.pumpAndSettle();
      expect(position().pixels, closeTo(original, 1));

      await tester.tap(targetRow.hitTestable());
      final menu = find.byKey(const ValueKey('long-record-document-actions'));
      await _waitFor(tester, menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('long-record-document-archive')),
      );
      await tester.pumpAndSettle();
      await store.refresh();
      expect(store.isLongRecordArchived(target.id), isFalse);
      expect(find.byType(ModMonthPage), findsOneWidget);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(targetRow, findsNothing);
      expect(position().pixels, closeTo(original, 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  test(
    'archive metadata is durable, idempotent and rejects invalid targets',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      final store = DailyNotesStore(db);
      final fresh = DailyNotesStore(db);
      addTearDown(db.close);
      addTearDown(store.dispose);
      addTearDown(fresh.dispose);
      final topic = Diary.empty(type: DiaryType.tiptap)
          .copyWith(tags: [ModDiary.topicTag]);
      final child = Diary.empty(type: DiaryType.tiptap).copyWith(
        tags: [ModDiary.topicTag, '${ModDiary.entryPrefix}${topic.id}'],
      );
      await store.open();
      await diaries.insertDiaries([topic, child], index: .skip);
      await expectLater(
        store.setLongRecordArchived(child.id, archived: true),
        throwsStateError,
      );
      await Future.wait([
        store.setLongRecordArchived(topic.id, archived: true),
        store.setLongRecordArchived(topic.id, archived: true),
      ]);
      await fresh.open();
      expect(fresh.isLongRecordArchived(topic.id), isTrue);
      expect(fresh.isLongRecordArchived(child.id), isFalse);

      await db.customStatement('''
      CREATE TRIGGER reject_unarchive BEFORE DELETE ON dn_metadata
      WHEN OLD.key LIKE 'archive:long:%'
      BEGIN SELECT RAISE(ABORT, 'test archive failure'); END
    ''');
      await expectLater(
        store.setLongRecordArchived(topic.id, archived: false),
        throwsA(anything),
      );
      await fresh.refresh();
      expect(store.isLongRecordArchived(topic.id), isTrue);
      expect(fresh.isLongRecordArchived(topic.id), isTrue);
      expect(fresh.pendingOperationCount, 0);
    },
  );
}
