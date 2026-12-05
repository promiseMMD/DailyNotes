import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recycle_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('day restore previews the scope and preserves a conflicting append', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaryRepository = DiaryRepository(db);
    final dailyStore = DailyNotesStore(db);
    final repository = ModNativeMonthRepository(
      store: ModMonthStore(db),
      diaries: diaryRepository,
    );
    addTearDown(db.close);
    addTearDown(dailyStore.dispose);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaryRepository);
    addTearDown(() => getIt.reset());

    const date = '2026-11-07';
    const month = '2026-11';
    const sameDay = 1794038400000;
    const originalBody =
        '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"Original append"}]}]}';
    const laterBody =
        '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"Later append"}]}]}';
    final topic = Diary.empty(type: DiaryType.tiptap)
        .copyWith(title: 'Long record', tags: [ModDiary.topicTag]);

    ModMonthMutation create(String id, String body, int time) =>
        ModMonthMutation(
          operationId: 'op-$id',
          revisionId: 'rev-$id',
          blockId: id,
          topicId: topic.id,
          monthKey: month,
          kind: 'entry',
          parentRevisionId: null,
          dayKey: date,
          occurredAtMs: time,
          tiptapJson: body,
        );

    final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Legacy entry',
      content: originalBody,
      show: false,
      tags: ['${ModDiary.entryPrefix}${topic.id}'],
    );
    late Diary originalLegacy;
    late ModTrashedAppend selected;
    await tester.runAsync(() async {
      await dailyStore.open();
      await diaryRepository.insertADiary(topic, index: .skip);
      final original = await repository.commit(
        create('append-original', originalBody, sameDay),
      );
      await repository.commit(
        ModMonthMutation.fromBlock(
          original,
          operationId: 'op-delete',
          revisionId: 'rev-deleted',
          deleted: true,
        ),
      );
      await repository.commit(
        create('append-later', laterBody, sameDay + 1000),
      );
      final sibling = await repository.commit(
        create('append-conflict', laterBody, sameDay + 2000),
      );
      await repository.commit(
        ModMonthMutation.fromBlock(
          sibling,
          operationId: 'op-delete-sibling',
          revisionId: 'rev-deleted-sibling',
          deleted: true,
        ),
      );
      await diaryRepository.insertADiary(legacy, index: .skip);
      originalLegacy = (await diaryRepository.getDiaryByBusinessId(legacy.id))!;
      await diaryRepository.setVisibility(topic, show: false);
      await expectLater(
        repository.restoreLegacyAppend(originalLegacy),
        throwsA(
          isA<ModMonthStoreException>().having(
            (e) => e.code,
            'code',
            'topic_not_available',
          ),
        ),
      );
      selected = (await repository.listTrashedAppends()).singleWhere(
        (row) => row.blockId == 'append-original',
      );
      await expectLater(
        repository.restoreAppend(selected),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'topic_not_available',
          ),
        ),
      );
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesRecyclePage(store: dailyStore),
        ),
      ),
    );

    Future<void> waitForSnapshot() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final future = tester
          .widget<FutureBuilder<Object?>>(
            find.byWidgetPredicate(
              (widget) => widget is FutureBuilder,
              skipOffstage: false,
            ),
          )
          .future;
      await future;
      await tester.pumpAndSettle();
    }

    final text = l10n.dailynotesNavigation;
    await tester.runAsync(() async {
      await tester.tap(find.text(text.longRecycle));
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    expect(find.textContaining(text.longRecycleNeedsParent), findsNWidgets(3));
    Finder restoreButton(String id) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.widgetWithText(TextButton, text.restore),
    );
    expect(
      tester.widget<TextButton>(restoreButton('append-original')).onPressed,
      isNull,
    );

    await tester.runAsync(() async {
      await tester.tap(restoreButton(topic.id));
      await diaryRepository.getRecycleBinDiaries();
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    expect(find.textContaining(text.longRecycleNeedsParent), findsNothing);
    expect(
      tester.widget<TextButton>(restoreButton('append-original')).onPressed,
      isNotNull,
    );

    expect(find.text(text.longRecycleLegacyAppends), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(restoreButton(legacy.id));
      await diaryRepository.getRecycleBinDiaries();
      await waitForSnapshot();
      final restored = (await diaryRepository.getDiaryByBusinessId(legacy.id))!;
      expect(
        restored,
        originalLegacy.copyWith(
          show: true,
          lastModified: restored.lastModified,
        ),
      );
      await expectLater(
        repository.restoreLegacyAppend(originalLegacy),
        throwsA(
          isA<ModMonthStoreException>().having(
            (e) => e.code,
            'code',
            'stale_revision',
          ),
        ),
      );
    });
    expect(find.text(text.longRecycleLegacyAppends), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.text(text.longRecycleRestoreDay));
      await tester.pumpAndSettle();
      expect(
        find.text(text.longRecycleDayPreview(day: date, count: 2)),
        findsOneWidget,
      );
      final blocks = await repository.store.readMonth(
        topicId: topic.id,
        monthKey: month,
        includeDeleted: true,
      );
      final conflict = blocks.singleWhere(
        (block) => block.blockId == 'append-conflict',
      );
      await repository.commit(
        ModMonthMutation.fromBlock(
          conflict,
          operationId: 'op-alter-sibling',
          revisionId: 'rev-altered-sibling',
          deleted: true,
        ),
      );
      await tester.tap(find.widgetWithText(FilledButton, text.restore));
      final result = find.text(text.recycleRestoreResult);
      for (var i = 0; i < 25 && result.evaluate().isEmpty; i++) {
        await repository.listTrashedAppends();
        await tester.pump(const Duration(milliseconds: 20));
      }
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    expect(
      find.text(text.recycleRestoreCounts(restored: 1, failed: 1)),
      findsOneWidget,
    );
    expect(find.textContaining(text.recycleRevisionConflict), findsOneWidget);
    await tester.runAsync(() async {
      final active = await repository.store.readMonth(
        topicId: topic.id,
        monthKey: month,
      );
      expect(active.map((entry) => entry.blockId), [
        'append-original',
        'append-later',
      ]);
      expect(active.map((entry) => entry.tiptapJson), [
        originalBody,
        laterBody,
      ]);
      expect(active.map((entry) => entry.occurredAtMs), [
        sameDay,
        sameDay + 1000,
      ]);
      expect(active.map((entry) => entry.dayKey), [date, date]);
      await expectLater(
        repository.restoreAppend(selected),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'stale_revision',
          ),
        ),
      );
      final remaining = (await repository.listTrashedAppends()).single;
      expect(remaining.blockId, 'append-conflict');
      expect(remaining.revisionId, 'rev-altered-sibling');
      final duplicate = await repository.restoreDay(
        topicId: topic.id,
        dayKey: date,
        appends: [remaining, remaining],
      );
      expect(duplicate.restored, 1);
      expect(duplicate.failures, isEmpty);
      expect(await repository.listTrashedAppends(), isEmpty);
    });
  });
}
