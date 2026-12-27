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
  for (final scenario in ['mixed', 'parent', 'child']) {
    testWidgets('DN-032 scoped selection and guarded restore: $scenario', (
      tester,
    ) async {
      await LocaleSettings.setLocale(AppLocale.zh);
      await tester.binding.setSurfaceSize(const Size(390, 900));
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
        await tester.binding.setSurfaceSize(null);
        await getIt.reset();
        store.dispose();
        await db.close();
      });

      final time = DateTime(2026, 11, 7, 9).toUtc();
      const day = '2026-11-07';
      const month = '2026-11';
      final parent = Diary.empty(type: DiaryType.tiptap)
          .copyWith(id: 'parent-a', title: '骑行', tags: [ModDiary.topicTag]);
      final twin = parent.copyWith(id: 'parent-b', show: false);
      final live = parent.copyWith(id: 'active', title: '另一记录');
      Diary old(String id, String owner) => Diary.empty(type: DiaryType.tiptap)
          .copyWith(
            id: id,
            title: '相同标题',
            time: time,
            show: false,
            tags: ['${ModDiary.entryPrefix}$owner'],
          );
      final legacy = old('shared-id', parent.id);
      final ordinary = old('unrelated', live.id).copyWith(tags: []);
      const body =
          '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"旧追加"}]}]}';
      await tester.runAsync(() async {
        await store.open();
        await diaries.insertDiaries([
          parent,
          twin,
          live,
          legacy,
          ordinary,
          old('blocked', twin.id),
          old('independent', live.id),
          old('orphan', 'not-found'),
        ], index: .skip);
        final original = await repo.commit(
          ModMonthMutation(
            operationId: 'add-old-entry',
            revisionId: 'original',
            blockId: legacy.id,
            topicId: parent.id,
            monthKey: month,
            kind: 'entry',
            parentRevisionId: null,
            dayKey: day,
            occurredAtMs: time.millisecondsSinceEpoch,
            tiptapJson: body,
          ),
        );
        await repo.commit(
          ModMonthMutation.fromBlock(
            original,
            operationId: 'trash-old',
            revisionId: 'rev-deleted',
            deleted: true,
          ),
        );
        await repo.commit(
          ModMonthMutation(
            operationId: 'add-new-entry',
            revisionId: 'rev-newer',
            blockId: 'existing',
            topicId: parent.id,
            monthKey: month,
            kind: 'entry',
            parentRevisionId: null,
            dayKey: day,
            occurredAtMs: time.millisecondsSinceEpoch + 1000,
            tiptapJson: body.replaceFirst('旧追加', '新追加'),
          ),
        );
        await diaries.setVisibility(parent, show: false);
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: DailyNotesRecyclePage(store: store),
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = l10n.dailynotesNavigation;
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> waitUntil(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await diaries.getRecycleBinDiaries();
          await tester.pump(const Duration(milliseconds: 25));
        }
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
      }

      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      await tap(find.widgetWithText(ChoiceChip, text.archiveLongRecords));
      await tester.runAsync(() async {
        await tester.tap(find.text(text.longRecycle));
        await waitUntil(key('parent-a'));
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(key('long-bin-manage').hitTestable());
        await waitUntil(key('long-batch-preview'));
      });
      await tester.pumpAndSettle();
      final before = await tester.runAsync(changes);
      await tap(find.text(text.recycleSelectAll));
      expect(find.text('预览 (6)'), findsOneWidget);
      expect(key('legacy/orphan'), findsNothing);
      expect(key('legacy/unrelated'), findsNothing);
      await tap(find.text(text.recycleDeselectAll));
      await tap(key('legacy/blocked'));
      await tap(key('long-batch-preview'));
      expect(find.textContaining('不在本次恢复范围'), findsOneWidget);
      expect(find.text(text.recycleRestoreSelected(count: 1)), findsNothing);
      await tap(find.text(l10n.common.cancel));
      await tap(key('parent/parent-a'));
      final dayTile = find.byKey(ValueKey((parent.id, day)));
      await tap(key('native/shared-id'));
      expect(tester.widget<CheckboxListTile>(dayTile).value, isNull);
      await tap(dayTile);
      expect(tester.widget<CheckboxListTile>(dayTile).value, isTrue);
      await tap(key('legacy/independent'));
      await tap(key('long-batch-preview'));
      expect(key('preview/native/shared-id'), findsOneWidget);
      expect(key('preview/legacy/shared-id'), findsOneWidget);
      expect(find.text(text.recycleRestoreSelected(count: 4)), findsOneWidget);
      await tap(find.text(l10n.common.cancel));
      expect(await tester.runAsync(changes), before);
      await tester.runAsync(() => tap(key('long-batch-preview')));

      final successes = scenario == 'parent'
          ? 1
          : scenario == 'child'
          ? 3
          : 4;
      final summary = find.text(
        text.recycleRestoreCounts(restored: successes, failed: 4 - successes),
      );
      await tester.runAsync(() async {
        await diaries.insertADiary(old('late', parent.id), index: .skip);
        if (scenario != 'mixed') {
          final target = scenario == 'child' ? legacy : parent;
          final current = (await diaries.getDiaryByBusinessId(target.id))!;
          await diaries.updateADiary(
            newDiary: touched(current.copyWith(title: '更新后的标题')),
            index: .skip,
          );
        }
        await tester.tap(
          find.text(text.recycleRestoreSelected(count: 4)).hitTestable(),
        );
        await waitUntil(summary);
      });
      await tester.pumpAndSettle();
      if (scenario != 'mixed') {
        expect(find.text(text.recycleRevisionConflict), findsOneWidget);
      }
      await tester.runAsync(() async {
        await tester.tap(find.text(text.recycleDone));
        await waitUntil(key('long-bin-manage'));
        final items = {for (final d in await diaries.getAllDiaries()) d.id: d};
        expect(items[parent.id]!.show, scenario != 'parent');
        expect(items[legacy.id]!.show, scenario == 'mixed');
        if (scenario == 'child') expect(items[legacy.id]!.title, '更新后的标题');
        for (final id in [twin.id, ordinary.id, 'blocked', 'orphan', 'late']) {
          expect(items[id]!.show, isFalse);
        }
        expect(items['independent']!.show, isTrue);
        final entries = await repo.store.readMonth(
          topicId: parent.id,
          monthKey: month,
        );
        expect(entries.map((b) => b.blockId), [
          if (scenario != 'parent') legacy.id,
          'existing',
        ]);
        expect(entries.last.revisionId, 'rev-newer');
        if (scenario != 'parent') {
          expect(entries.first.tiptapJson, body);
          expect(entries.first.dayKey, day);
          expect(entries.first.occurredAtMs, time.millisecondsSinceEpoch);
        }
      });
      await tester.pumpAndSettle();
      expect(key('long-bin-manage'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
