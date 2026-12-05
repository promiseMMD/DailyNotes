import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recycle_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets(
    'diary batch restore excludes long records and keeps newer data',
    (tester) async {
      await LocaleSettings.setLocale(AppLocale.zh);
      await tester.binding.setSurfaceSize(const Size(390, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final repository = DiaryRepository(db);
      final container = ProviderContainer();
      addTearDown(db.close);
      addTearDown(store.dispose);
      addTearDown(container.dispose);
      getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
      getIt.registerSingleton<DiaryRepository>(repository);
      addTearDown(() => getIt.reset());

      Diary trashed(String title, [List<String> tags = const []]) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            title: title,
            content: 'Original content',
            tags: tags,
            show: false,
          );

      final normal = trashed('Recover this diary');
      final stale = trashed('Changed diary');
      final topic = trashed('Long record', [ModDiary.topicTag]);
      final append = trashed('Long append', [
        '${ModDiary.entryPrefix}${topic.id}',
      ]);
      await tester.runAsync(() async {
        await store.open();
        await repository.insertDiaries([
          normal,
          stale,
          topic,
          append,
        ], index: .skip);
      });

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => DailyNotesRecyclePage(store: store),
          ),
          buildMobileRoutes().whereType<GoRoute>().singleWhere(
            (route) => route.path == RecycleRoute.path,
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TranslationProvider(
            child: MaterialApp.router(
              routerConfig: router,
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
            ),
          ),
        ),
      );

      final text = l10n.dailynotesNavigation;
      await tester.tap(find.widgetWithText(ChoiceChip, text.archiveDiary));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text(text.diaryRecycle));
        await tester.pump();
        await container.read(recycleBinDiariesProvider.future);
      });
      await tester.pumpAndSettle();
      expect(find.text(normal.title), findsOneWidget);
      expect(find.text(stale.title), findsOneWidget);
      expect(find.text(topic.title), findsNothing);
      expect(find.text(append.title), findsNothing);
      expect(find.text(l10n.diary.recyclePurgeConfirm), findsNothing);
      expect(find.byTooltip(l10n.diary.recycleClear), findsNothing);

      await tester.tap(find.text(text.recycleManage));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      await tester.tap(find.text(text.recycleSelectAll));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await repository.updateADiary(
          newDiary: touched(stale.copyWith(content: 'Newer content')),
          index: .skip,
        );
        await tester.tap(find.text(text.recycleRestoreSelected(count: 2)));
        await tester.pump();
        await repository.getRecycleBinDiaries();
        await repository.getRecycleBinDiaries();
        await tester.pumpAndSettle();
      });
      await tester.pumpAndSettle();
      expect(
        find.text(text.recycleRestoreCounts(restored: 1, failed: 1)),
        findsOneWidget,
      );
      expect(find.textContaining(text.recycleRevisionConflict), findsOneWidget);
      final stored = await tester.runAsync(repository.getAllDiaries);
      final byId = {for (final diary in stored!) diary.id: diary};
      expect(byId[normal.id]!.show, isTrue);
      expect(byId[normal.id]!.contentText, 'Original content');
      expect(byId[stale.id]!.show, isFalse);
      expect(byId[stale.id]!.contentText, 'Newer content');
      expect(byId[topic.id]!.show, isFalse);
      expect(byId[append.id]!.show, isFalse);
    },
  );
}
