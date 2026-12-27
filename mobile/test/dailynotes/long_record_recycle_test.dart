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
import 'package:moodiary_mobile/app/home/mod_period_reader.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('DN-035 inspect a trashed long record without restoring it', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    final store = DailyNotesStore(db);
    final repo = ModNativeMonthRepository(
      store: ModMonthStore(db),
      diaries: diaries,
    );
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await getIt.reset();
      store.dispose();
      await db.close();
    });
    final parent = Diary.empty(type: DiaryType.tiptap)
        .copyWith(title: '阅读日志', tags: [ModDiary.topicTag]);
    final day = DateTime(2026, 11, 7, 12);
    final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
      time: day.toUtc(),
      tags: ['${ModDiary.entryPrefix}${parent.id}'],
    );
    await tester.runAsync(() async {
      await store.open();
      await diaries.insertDiaries([
        parent,
        legacy,
        legacy.copyWith(id: 'unrelated', tags: ['${ModDiary.entryPrefix}other']),
      ], index: .skip);
      final entry = await repo.commit(
        ModMonthMutation(
          operationId: 'add-entry',
          revisionId: 'first-revision',
          blockId: 'impact-entry',
          topicId: parent.id,
          monthKey: '2026-11',
          kind: 'entry',
          parentRevisionId: null,
          dayKey: '2026-11-07',
          occurredAtMs: day.millisecondsSinceEpoch,
          tiptapJson:
              '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
        ),
      );
      await repo.commit(
        ModMonthMutation.fromBlock(
          entry,
          operationId: 'trash-entry',
          revisionId: 'second-revision',
          deleted: true,
        ),
      );
      await diaries.setVisibility(parent, show: false);
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesRecyclePage(store: store),
        ),
      ),
    );
    Future<void> open(Finder target, Finder ready) async {
      await tester.runAsync(() async {
        await tester.tap(target);
        await tester.pumpAndSettle();
        for (var i = 0; i < 40 && ready.evaluate().isEmpty; i++) {
          await diaries.getRecycleBinDiaries();
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(ready, findsOneWidget);
    }

    Future<int> changes() async => (await tester.runAsync(
      () async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n'),
    ))!;
    final text = l10n.month;
    final row = find.byKey(ValueKey(parent.id));
    await open(find.text(l10n.dailynotesNavigation.longRecycle), row);
    final inspect = find.descendant(
      of: row,
      matching: find.text(text.impactTitle),
    );
    expect(inspect, findsOneWidget);
    final before = await changes();
    for (var i = 0; i < 2; i++) {
      await open(inspect, find.text(text.impactDays));
      expect(find.text(parent.title), findsOneWidget);
      for (final label in [
        text.impactDays,
        text.impactActiveAppends,
        text.impactTrashedItems,
        text.impactHistory,
      ]) {
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, label),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );
      }
      expect(find.text(text.impactRecycleTitle), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inspect.hitTestable(), findsOneWidget);
    }
    expect(await changes(), before);

    await tester.runAsync(() async {
      await diaries.insertDiaries([
        legacy.copyWith(id: 'scope-legacy', title: '旧条目', show: false),
        legacy.copyWith(
          id: 'scope-yesterday',
          title: '昨天旧条目',
          time: day.subtract(const Duration(days: 1)).toUtc(),
          show: false,
        ),
        parent.copyWith(id: 'another', show: false),
        legacy.copyWith(
          id: 'scope-namesake',
          title: '不属于原主题',
          tags: ['${ModDiary.entryPrefix}another'],
          show: false,
        ),
      ], index: .skip);
    });
    final scopeBefore = await changes();
    final linked = find.text(text.impactTrashedItems);
    final date = find.text('2026-11-07');
    await open(inspect, find.text(text.impactDays));
    await open(linked, date);
    expect(find.text('已删除的追加 · 2 天，共 3 条'), findsOneWidget);
    expect(find.text('原生追加 1 条 · 旧格式追加 1 条'), findsOneWidget);
    await open(date, find.text('旧条目'));
    expect(find.textContaining('原生追加 · '), findsOneWidget);
    expect(find.text('不属于原主题'), findsNothing);
    expect(find.text('昨天旧条目'), findsNothing);
    expect(find.text(l10n.dailynotesNavigation.restore), findsNothing);
    final back = find.byType(BackButton);
    await open(back, date);
    await open(back, find.text(text.impactDays));
    await open(linked, date);
    expect(await changes(), scopeBefore);

    // Another operation restored the parent after this list was displayed.
    await tester.runAsync(() async {
      final hidden = (await diaries.getDiaryByBusinessId(parent.id))!;
      expect(await repo.restoreTopic(hidden), isTrue);
    });
    final restored = await changes();
    await open(date, find.text(l10n.dailynotesNavigation.longRecycleLoadFailed));
    expect(find.text('旧条目'), findsNothing);
    await open(back, find.text(text.impactUnknown));
    await open(back, find.text(text.impactUnknown));
    await open(back, inspect);
    await open(inspect, find.text(text.impactUnknown));
    expect(find.text(text.impactDays), findsNothing);
    expect(await changes(), restored);
  });

  testWidgets('DN-028 resolve the exact parent then resume the blocked entry', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    final store = DailyNotesStore(db);
    final repo = ModNativeMonthRepository(
      store: ModMonthStore(db),
      diaries: diaries,
    );
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
      await getIt.reset();
      store.dispose();
      await db.close();
    });
    final day = DateTime(2026, 11, 7, 12);
    final parent = Diary.empty(type: DiaryType.tiptap)
        .copyWith(id: 'north-123456', title: '骑行', tags: [ModDiary.topicTag]);
    final twin = parent.copyWith(id: 'south-123456', show: false);
    final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
      id: 'old-entry',
      title: '桥边',
      time: day.toUtc(),
      tags: ['${ModDiary.entryPrefix}${twin.id}'],
      show: false,
    );
    const id = 'native-entry';
    await tester.runAsync(() async {
      await store.open();
      await diaries.insertDiaries([
        parent,
        twin,
        legacy,
        legacy.copyWith(id: 'orphan', tags: ['${ModDiary.entryPrefix}missing']),
        for (var i = 1; i <= 8; i++)
          legacy.copyWith(
            id: 'later-$i',
            time: day.add(Duration(days: i)).toUtc(),
          ),
      ], index: .skip);
      final block = await repo.commit(
        ModMonthMutation(
          operationId: 'create-entry',
          revisionId: 'original-entry',
          blockId: id,
          topicId: parent.id,
          monthKey: '2026-11',
          kind: 'entry',
          parentRevisionId: null,
          dayKey: '2026-11-07',
          occurredAtMs: day.millisecondsSinceEpoch,
          tiptapJson: '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"北岸"}]}]}',
        ),
      );
      await repo.commit(
        ModMonthMutation.fromBlock(
          block,
          operationId: 'trash-entry',
          revisionId: 'hidden-entry',
          deleted: true,
        ),
      );
      await diaries.setVisibility(parent, show: false);
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesRecyclePage(store: store),
        ),
      ),
    );
    final text = l10n.dailynotesNavigation;
    Finder row(String key) => find.byKey(ValueKey(key));
    Finder link(String key) =>
        find.descendant(of: row(key), matching: find.text('查看所属记录'));
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> reveal(String key) async {
      await tester.scrollUntilVisible(
        row(key),
        240,
        scrollable: find.byType(Scrollable),
      );
      await tester.pumpAndSettle();
    }

    // Start and await the SQLite work in the same real async zone.
    Future<void> openAndWait(Finder target, Finder finder) async {
      await tester.runAsync(() async {
        await tap(target);
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await diaries.getRecycleBinDiaries().timeout(
            const Duration(seconds: 5),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
    }

    Future<int> changes() async => (await tester.runAsync(
      () async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n'),
    ))!;
    await openAndWait(find.text(text.longRecycle), row(parent.id));
    await reveal(id);
    expect(link(id), findsOneWidget);
    final before = await changes();
    await tap(link(id));
    final dialog = find.byType(AlertDialog);
    Finder label(String code) =>
        find.descendant(of: dialog, matching: find.textContaining('#$code'));
    expect(label(parent.id), findsOneWidget);
    expect(label(twin.id), findsNothing);
    await tap(find.text(l10n.common.cancel));
    expect(await changes(), before);
    expect(link(id).hitTestable(), findsOneWidget);
    await reveal('orphan');
    expect(link('orphan'), findsNothing);
    expect(find.textContaining(text.longRecycleMissingParent), findsOneWidget);
    await reveal(legacy.id);
    await tap(link(legacy.id));
    expect(label(twin.id), findsOneWidget);
    expect(label(parent.id), findsNothing);
    await tap(find.text(l10n.common.cancel));
    expect(await changes(), before);
    await tester.ensureVisible(row(id));
    await tester.pumpAndSettle();
    await tap(link(id));
    final restore = find.descendant(
      of: row(id),
      matching: find.widgetWithText(TextButton, text.restore),
    );
    await openAndWait(find.text('恢复所属记录'), restore.hitTestable());
    expect(tester.widget<TextButton>(restore).onPressed, isNotNull);
    await tester.runAsync(() async {
      expect((await diaries.getDiaryByBusinessId(parent.id))!.show, isTrue);
      expect((await diaries.getDiaryByBusinessId(twin.id))!.show, isFalse);
      expect((await diaries.getDiaryByBusinessId(legacy.id))!.show, isFalse);
      expect(
        (await repo.listTrashedAppends()).single.revisionId,
        'hidden-entry',
      );
    });
    await openAndWait(restore, find.text(l10n.month.openDay));
    await openAndWait(
      find.text(l10n.month.openDay),
      find.byType(ModPeriodReader),
    );
    expect(
      tester.widget<ModPeriodReader>(find.byType(ModPeriodReader)).topicId,
      parent.id,
    );
    expect(find.text('北岸'), findsOneWidget);

    // If the link changes during review, neither the stale parent nor the
    // new one is a substitute for the selection the user inspected.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await reveal(legacy.id);
    await tap(link(legacy.id));
    expect(label(twin.id), findsOneWidget);
    await tester.runAsync(() async {
      final old = (await diaries.getDiaryByBusinessId(legacy.id))!;
      expect(
        await diaries.updateADiaryIfCurrent(
          expectedSnapshot: old,
          newDiary: old.copyWith(tags: ['${ModDiary.entryPrefix}${parent.id}']),
          index: .skip,
        ),
        isTrue,
      );
    });
    final afterChange = await changes();
    await openAndWait(
      find.text('恢复所属记录'),
      find.text(text.recycleRevisionConflict),
    );
    expect(await changes(), afterChange);
    await tester.runAsync(() async {
      expect((await diaries.getDiaryByBusinessId(twin.id))!.show, isFalse);
      expect((await diaries.getDiaryByBusinessId(legacy.id))!.show, isFalse);
    });
  });

  testWidgets('day restore previews the scope and preserves a conflicting append',
      (tester) => _dayRestore(tester, retry: false));
  testWidgets('DN-029 day restore retries only original failed entries',
      (tester) => _dayRestore(tester, retry: true));
}

Future<void> _dayRestore(WidgetTester tester, {required bool retry}) async {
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
    final sameDay = DateTime(2026, 11, 7, 8).millisecondsSinceEpoch;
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
      time: DateTime(2026, 12, 7, 11).toUtc(),
      show: false,
      tags: ['${ModDiary.entryPrefix}${topic.id}'],
    );
    final legacyForDay = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Legacy day entry',
      content: laterBody.replaceFirst('Later append', 'Legacy at noon'),
      time: DateTime(2026, 11, 7, 12).toUtc(),
      show: false,
      tags: legacy.tags,
    );
    final addedAfterPreview = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Newly trashed entry',
      content: originalBody,
      time: legacyForDay.time,
      show: false,
      tags: legacy.tags,
    );
    late Diary originalLegacy;
    late Diary originalLegacyForDay;
    late ModTrashedAppend selected;
    await tester.runAsync(() async {
      await dailyStore.open();
      await diaryRepository.insertADiary(topic, index: .skip);
      final twin = Diary.empty(type: DiaryType.tiptap)
          .copyWith(title: topic.title, tags: topic.tags);
      await diaryRepository.insertADiary(twin, index: .skip);
      await diaryRepository.insertDiaries([
        legacy.copyWith(
          id: 'same-day-earlier',
          show: true,
          time: DateTime(2026, 12, 7, 7).toUtc(),
          content: originalBody.replaceFirst(
            'Original append',
            List.filled(60, 'Earlier').join(r'\n'),
          ),
        ),
        legacy.copyWith(
          id: 'other-topic',
          show: true,
          tags: ['${ModDiary.entryPrefix}${twin.id}'],
          content: originalBody.replaceFirst('Original append', 'Other topic'),
        ),
      ], index: .skip);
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
      await diaryRepository.insertDiaries([legacy, legacyForDay], index: .skip);
      originalLegacyForDay = (await diaryRepository.getDiaryByBusinessId(
        legacyForDay.id,
      ))!;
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
    Future<void> openDay(String expectedDay) async {
      final reader = find.byType(ModPeriodReader);
      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      await tester.runAsync(() async {
        final before = await changes();
        await tester.tap(find.text(l10n.month.openDay));
        for (var i = 0; i < 25 && reader.evaluate().isEmpty; i++) {
          await diaryRepository.getRecycleBinDiaries();
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(await changes(), before);
      });
      await tester.pumpAndSettle();
      final page = tester.widget<ModPeriodReader>(reader);
      expect(page.topicId, topic.id);
      expect(page.anchorMonth, expectedDay.substring(0, 7));
      expect(find.text(expectedDay).hitTestable(), findsOneWidget);
      expect(find.text('Other topic'), findsNothing);
      expect(find.text(l10n.common.delete), findsNothing);
      expect(find.text(text.restore), findsNothing);
    }

    await tester.runAsync(() async {
      await tester.tap(find.text(text.longRecycle));
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    expect(find.textContaining(text.longRecycleNeedsParent), findsNWidgets(4));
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

    expect(find.text(legacy.title), findsOneWidget);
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
    expect(find.text(legacy.title), findsNothing);
    await openDay('2026-12-07');
    expect(find.text('Original append').hitTestable(), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(find.text(text.longRecycleRestoreDay));
      await tester.pumpAndSettle();
      expect(
        find.text(text.longRecycleDayPreview(day: date, count: 3)),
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
      await diaryRepository.insertADiary(addedAfterPreview, index: .skip);
      if (retry) {
        await db.customStatement('''
          CREATE TEMP TRIGGER reject_entry BEFORE INSERT ON mod_month_revisions
          WHEN NEW.block_id = 'append-original' AND NEW.deleted = 0
          BEGIN SELECT RAISE(ABORT, 'blocked'); END
        ''');
        await db.customStatement('''
          CREATE TEMP TRIGGER reject_legacy BEFORE UPDATE ON diaries
          WHEN NEW.title = 'Legacy day entry' AND NEW.show = 1
          BEGIN SELECT RAISE(ABORT, 'blocked'); END
        ''');
      }
      await tester.tap(find.widgetWithText(FilledButton, text.restore));
      final result = find.text(text.recycleRestoreResult);
      for (var i = 0; i < 25 && result.evaluate().isEmpty; i++) {
        await repository.listTrashedAppends();
        await tester.pump(const Duration(milliseconds: 20));
      }
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    if (retry) {
      expect(find.text(text.recycleRestoreCounts(restored: 0, failed: 3)), findsOneWidget);
      expect(find.textContaining(text.recycleRevisionConflict), findsOneWidget);
      expect(find.text(l10n.month.openDay), findsNothing);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tap(find.text(l10n.dailynotes.batchMoveFailureDetails));
      final choices = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(CheckboxListTile),
      );
      expect(choices, findsNWidgets(2));
      await tap(choices.first);
      await tap(choices.last);
      await tap(find.text(l10n.dailynotes.batchMoveRetrySelected));
      await tester.runAsync(() async {
        await db.customStatement('DROP TRIGGER reject_entry');
        await db.customStatement('DROP TRIGGER reject_legacy');
        await tester.tap(find.text(text.recycleRestoreSelected(count: 2)));
        final done = find.text(text.recycleRestoreCounts(restored: 2, failed: 1));
        for (var i = 0; i < 40 && done.evaluate().isEmpty; i++) {
          await repository.listTrashedAppends();
          await tester.pump(const Duration(milliseconds: 20));
        }
        await waitForSnapshot();
      });
      await tester.pumpAndSettle();
      expect(find.text(l10n.dailynotes.batchMoveRetrySelected), findsNothing);
    }
    expect(
      find.text(text.recycleRestoreCounts(restored: 2, failed: 1)),
      findsOneWidget,
    );
    expect(find.textContaining(text.recycleRevisionConflict), findsOneWidget);
    expect(find.text(l10n.month.openDay), findsOneWidget);
    await openDay(date);
    final entries = ['Original append', 'Later append', 'Legacy at noon'];
    final positions = [
      for (final body in entries)
        tester.getTopLeft(find.text(body).hitTestable()).dy,
    ];
    expect(positions[0], lessThan(positions[1]));
    expect(positions[1], lessThan(positions[2]));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(restoreButton('append-conflict'), findsOneWidget);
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
      final legacyRestored = (await diaryRepository.getDiaryByBusinessId(
        legacyForDay.id,
      ))!;
      expect(
        legacyRestored,
        originalLegacyForDay.copyWith(
          show: true,
          lastModified: legacyRestored.lastModified,
        ),
      );
      final pending = (await diaryRepository.getDiaryByBusinessId(
        addedAfterPreview.id,
      ))!;
      expect(pending.show, isFalse);
      await expectLater(
        repository.restoreDay(
          topicId: topic.id,
          dayKey: date,
          appends: const [],
          legacyAppends: [
            pending,
            pending.copyWith(time: DateTime(2026, 11, 8, 12)),
          ],
        ),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'invalid_day_selection',
          ),
        ),
      );
      expect(
        (await diaryRepository.getDiaryByBusinessId(pending.id))!.show,
        isFalse,
      );
      final remaining = (await repository.listTrashedAppends()).single;
      expect(remaining.blockId, 'append-conflict');
      expect(remaining.revisionId, 'rev-altered-sibling');
      final duplicate = await repository.restoreDay(
        topicId: topic.id,
        dayKey: date,
        appends: [remaining, remaining],
        legacyAppends: [pending, pending],
      );
      expect(duplicate.restored, 2);
      expect(duplicate.failures, isEmpty);
      expect(duplicate.restoredEntries, {
        (id: remaining.blockId, legacy: false),
        (id: pending.id, legacy: true),
      });
      expect(await repository.listTrashedAppends(), isEmpty);
    });

    // A change from another view after a single restore must not open an
    // archived topic, fall through to its namesake or undo the restoration.
    final otherView = DailyNotesStore(db);
    addTearDown(otherView.dispose);
    await tester.runAsync(() async {
      await otherView.open();
      final item = await repository.commit(
        create('append-single', originalBody, sameDay + 3000),
      );
      await repository.commit(
        ModMonthMutation.fromBlock(
          item,
          operationId: 'op-delete-single',
          revisionId: 'rev-deleted-single',
          deleted: true,
        ),
      );
      await tester.tap(find.byTooltip(text.refresh));
      await waitForSnapshot();
      await tester.tap(restoreButton(item.blockId));
      final open = find.text(l10n.month.openDay);
      for (var i = 0; i < 25 && open.evaluate().isEmpty; i++) {
        await repository.listTrashedAppends();
        await tester.pump(const Duration(milliseconds: 20));
      }
      await waitForSnapshot();
      expect(open, findsOneWidget);
      await otherView.setLongRecordArchived(topic.id, archived: true);
      expect(dailyStore.isLongRecordArchived(topic.id), isFalse);
      await tester.tap(open);
      await tester.pump();
      await dailyStore.open();
      expect(await repository.listTrashedAppends(), isEmpty);
    });
    await tester.pumpAndSettle();
    expect(dailyStore.isLongRecordArchived(topic.id), isTrue);
    expect(find.byType(ModPeriodReader), findsNothing);
    expect(find.text(text.recycleRevisionConflict), findsOneWidget);
    expect(find.text(text.restoreFailed), findsNothing);
 }
