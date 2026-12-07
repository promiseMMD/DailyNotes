import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets(
    'long-record impact is read only and shows unknown for invalid heads',
    (tester) async {
      await LocaleSettings.setLocale(AppLocale.zh);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      final native = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: diaries,
      );
      getIt.registerSingleton<MoodiaryDatabase>(db);
      getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
      getIt.registerSingleton<DiaryRepository>(diaries);
      addTearDown(getIt.reset);
      addTearDown(db.close);

      final topic = Diary.empty(type: DiaryType.tiptap)
          .copyWith(title: 'Selected record', tags: [ModDiary.topicTag]);
      final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'Legacy append',
        tags: ['${ModDiary.entryPrefix}${topic.id}'],
        time: DateTime(2026, 11, 7, 12).toUtc(),
        show: false,
      );
      ModMonthMutation create(String id, String? day) => ModMonthMutation(
        operationId: 'op-$id',
        revisionId: 'rev-$id',
        blockId: id,
        topicId: topic.id,
        monthKey: '2026-11',
        kind: day == null ? 'summary' : 'entry',
        parentRevisionId: null,
        dayKey: day,
        occurredAtMs: 1794038400000,
        tiptapJson:
            '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
      );

      await tester.runAsync(() async {
        await diaries.insertDiaries([topic, legacy], index: .skip);
        await native.commit(create('append-active', '2026-11-07'));
        final removed = await native.commit(
          create('append-removed', '2026-11-08'),
        );
        await native.commit(
          ModMonthMutation.fromBlock(
            removed,
            operationId: 'operation-remove',
            revisionId: 'revision-remove',
            deleted: true,
          ),
        );
        await native.commit(create('monthly-summary', null));
        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              home: const Scaffold(
                body: DiaryLongRecords(
                  showAll: true,
                  selecting: false,
                  home: SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        await diaries.getAllDiaries();
        await tester.pumpAndSettle();
      });

      Future<void> openReport() async {
        await tester.runAsync(() async {
          await tester.tap(find.byTooltip(l10n.month.impactTitle));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          final report = tester
              .widget<FutureBuilder<Object?>>(
                find.byWidgetPredicate((widget) => widget is FutureBuilder),
              )
              .future;
          await report?.then<void>((_) {}, onError: (Object _) {});
          await tester.pumpAndSettle();
        });
      }

      Future<List<int>> rowCounts() async => [
        for (final table in [
          'diaries',
          'mod_month_blocks',
          'mod_month_revisions',
          'mod_month_ops',
        ])
          (await db
                  .customSelect('SELECT COUNT(*) AS n FROM $table')
                  .getSingle())
              .read<int>('n'),
      ];
      final before = await tester.runAsync(rowCounts);
      await openReport();
      final text = l10n.month;
      expect(find.text(topic.title), findsOneWidget);
      for (final (label, count) in [
        (text.impactDays, 2),
        (text.impactActiveAppends, 1),
        (text.impactSummaries, 1),
        (text.impactHistory, 1),
        (text.impactTrashedItems, 2),
      ]) {
        final row = find.widgetWithText(ListTile, label);
        expect(
          find.descendant(of: row, matching: find.text('$count')),
          findsOneWidget,
        );
      }
      expect(await tester.runAsync(rowCounts), before);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.runAsync(
        () => db.customStatement(
          'DELETE FROM mod_month_heads WHERE block_id = ?',
          ['append-active'],
        ),
      );
      await openReport();
      expect(find.text(text.impactUnknown), findsOneWidget);
      expect(find.text(text.impactActiveAppends), findsNothing);
      expect(await tester.runAsync(rowCounts), before);
    },
  );
}
