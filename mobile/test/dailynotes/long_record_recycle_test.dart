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
  testWidgets('recycle restores the parent before an individual append', (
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
      await diaryRepository.setVisibility(topic, show: false);
      selected = (await repository.listTrashedAppends()).single;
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
    expect(find.textContaining(text.longRecycleNeedsParent), findsOneWidget);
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

    await tester.runAsync(() async {
      await tester.tap(restoreButton('append-original'));
      for (var i = 0; i < 3; i++) {
        await repository.listTrashedAppends();
      }
      await waitForSnapshot();
    });
    await tester.pumpAndSettle();
    expect(find.text(text.longRecycleEmpty), findsOneWidget);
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
      expect(await repository.listTrashedAppends(), isEmpty);
    });
  });
}
