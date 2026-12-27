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
  for (final scenario in ['original', 'repeat', 'changed']) {
    final retry = scenario != 'original';
    testWidgets(
      retry
          ? 'DN-029 retry selected original diary snapshots: $scenario'
          : 'diary batch restore excludes long records and keeps newer data',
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
        final twins = [
          for (var i = 0; i < 3; i++)
            trashed('Same title').copyWith(
              id: 'twin-$i',
              time: DateTime.utc(2026, 11, 5),
              content: 'Body $i',
            ),
        ];
        final topic = trashed('Long record', [ModDiary.topicTag]);
        final append = trashed('Long append', [
          '${ModDiary.entryPrefix}${topic.id}',
        ]);
        await tester.runAsync(() async {
          await store.open();
          await repository.insertDiaries([
            normal,
            stale,
            if (retry) ...twins,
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
        expect(find.byType(CheckboxListTile), findsNWidgets(retry ? 5 : 2));
        await tester.tap(find.text(text.recycleSelectAll));
        await tester.pumpAndSettle();

        final positions = [
          for (final tile in tester.widgetList<CheckboxListTile>(
            find.byType(CheckboxListTile),
          ))
            (tile.key! as ValueKey<String>).value,
        ];
        Finder inResult(Finder target) =>
            find.descendant(of: find.byType(AlertDialog), matching: target);
        Future<void> waitForResult(int success, int failed) async {
          final counts = find.text(
            text.recycleRestoreCounts(restored: success, failed: failed),
          );
          for (var i = 0; i < 50 && counts.evaluate().isEmpty; i++) {
            await repository.getRecycleBinDiaries();
            await tester.pump(const Duration(milliseconds: 30));
          }
          await tester.pumpAndSettle();
          expect(counts, findsOneWidget);
        }

        await tester.runAsync(() async {
          if (retry) {
            await db.customStatement('''
            CREATE TEMP TRIGGER reject_twins BEFORE UPDATE ON diaries
            WHEN NEW.show = 1 AND NEW.id LIKE 'twin-%'
            BEGIN SELECT RAISE(ABORT, 'injected'); END
          ''');
          }
          await repository.updateADiary(
            newDiary: touched(stale.copyWith(content: 'Newer content')),
            index: .skip,
          );
          await tester.tap(
            find.text(text.recycleRestoreSelected(count: retry ? 5 : 2)),
          );
          await waitForResult(1, retry ? 4 : 1);
        });
        await tester.pumpAndSettle();
        expect(
          find.textContaining(text.recycleRevisionConflict),
          findsOneWidget,
        );
        if (retry) {
          Future<void> tap(Finder finder) async {
            final target = inResult(finder);
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();
            await tester.tap(target);
            await tester.pumpAndSettle();
          }

          final details = find.text(l10n.dailynotes.batchMoveFailureDetails);
          await tap(details);
          expect(inResult(find.byType(CheckboxListTile)), findsNWidgets(3));
          for (final note in twins.take(2)) {
            final row = find.byKey(ValueKey(note.id));
            expect(
              find.descendant(
                of: inResult(row),
                matching: find.textContaining(
                  '#${positions.indexOf(note.id) + 1} · Same title',
                ),
              ),
              findsOneWidget,
            );
            await tap(row);
          }
          final submit = find.text(l10n.dailynotes.batchMoveRetrySelected);
          await tap(submit);
          expect(inResult(find.textContaining('Same title')), findsNWidgets(2));
          await tap(find.text(l10n.common.cancel));
          await tap(submit);
          await tester.runAsync(() async {
            expect(
              (await repository.getRecycleBinDiaries()).where(
                (d) => d.title == 'Same title',
              ),
              hasLength(3),
            );
            await db.customStatement('DROP TRIGGER reject_twins');
            if (scenario == 'changed') {
              await repository.updateADiary(
                newDiary: touched(
                  twins[1].copyWith(content: 'Changed during confirmation'),
                ),
                index: .skip,
              );
            } else {
              await db.customStatement('''
              CREATE TEMP TRIGGER reject_again BEFORE UPDATE ON diaries
              WHEN NEW.show = 1 AND NEW.id = 'twin-1'
              BEGIN SELECT RAISE(ABORT, 'still failing'); END
            ''');
            }
            await tester.tap(
              inResult(find.text(text.recycleRestoreSelected(count: 2))),
            );
            await waitForResult(2, 3);
          });
          await tester.pumpAndSettle();
          expect(inResult(submit), findsNothing);
          expect(
            inResult(find.text(text.recycleRevisionConflict)),
            findsNWidgets(scenario == 'changed' ? 2 : 1),
          );
          await tap(details);
          expect(inResult(find.byType(CheckboxListTile)), findsNothing);
          expect(inResult(find.textContaining('Same title')), findsNWidgets(2));
          await tap(find.text(text.recycleDone));
        }
        final stored = await tester.runAsync(repository.getAllDiaries);
        final byId = {for (final diary in stored!) diary.id: diary};
        expect(byId[normal.id]!.show, isTrue);
        expect(byId[normal.id]!.contentText, 'Original content');
        expect(byId[stale.id]!.show, isFalse);
        expect(byId[stale.id]!.contentText, 'Newer content');
        if (retry) {
          expect(byId[twins[0].id]!.show, isTrue);
          expect(byId[twins[1].id]!.show, isFalse);
          expect(
            byId[twins[1].id]!.contentText,
            scenario == 'changed' ? 'Changed during confirmation' : 'Body 1',
          );
          expect(byId[twins[2].id]!.show, isFalse);
        }
        expect(byId[topic.id]!.show, isFalse);
        expect(byId[append.id]!.show, isFalse);
      },
    );
  }
}
