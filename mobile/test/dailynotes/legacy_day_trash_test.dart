import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('legacy timeline previews and trashes only the chosen day', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);

    final topic = Diary.empty(type: DiaryType.tiptap)
        .copyWith(title: 'Legacy record', tags: [ModDiary.topicTag]);
    Diary legacy(String title, int day) =>
        Diary.empty(type: DiaryType.tiptap).copyWith(
          title: title,
          content: title,
          tags: ['${ModDiary.entryPrefix}${topic.id}'],
          time: DateTime(2026, 11, day, 12).toUtc(),
        );
    final first = legacy('First selected entry', 7);
    final second = legacy('Second selected entry', 7);
    final other = legacy('Previous day entry', 6);
    await tester.runAsync(() async {
      await diaries.insertDiaries([topic, first, second, other], index: .skip);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: ModLegacyTopicPage(topicId: topic.id),
          ),
        ),
      );
      await diaries.getAllDiaries();
      await tester.pumpAndSettle();
    });

    final text = l10n.month;
    final action = find.widgetWithText(TextButton, text.trashDayAction);
    expect(action, findsOneWidget);
    final confirmation = find.text(
      text.trashLegacyDayConfirm(day: '2026-11-07', count: 2),
    );
    await tester.runAsync(() async {
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(confirmation, findsOneWidget);
      await tester.tap(find.text(l10n.common.cancel));
      await tester.pumpAndSettle();
      expect(await diaries.getRecycleBinDiaries(), isEmpty);

      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(confirmation, findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, text.trashDayAction));
      final result = find.text(text.trashDayDone(count: 2));
      for (var i = 0; i < 25 && result.evaluate().isEmpty; i++) {
        await diaries.getAllDiaries();
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(result, findsOneWidget);
      expect(
        (await diaries.getRecycleBinDiaries()).map((d) => d.id),
        unorderedEquals([first.id, second.id]),
      );
      expect((await diaries.getDiaryByBusinessId(other.id))!.show, isTrue);
      expect((await diaries.getDiaryByBusinessId(topic.id))!.show, isTrue);
    });
  });
}
