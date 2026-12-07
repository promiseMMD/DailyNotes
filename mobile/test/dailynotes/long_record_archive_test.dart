import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_archive_page.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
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

    Future<void> waitFor(Finder finder) async {
      for (var attempt = 0; attempt < 50; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (finder.evaluate().isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(finder, findsOneWidget);
    }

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
      await waitFor(targetRow);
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
      await waitFor(targetRow);
      await tester.tap(targetRow);
      final menu = find.byKey(const ValueKey('long-record-document-actions'));
      await waitFor(menu);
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
