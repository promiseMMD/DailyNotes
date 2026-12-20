import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/data/foreground_usage.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_profile_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('DN-158 counts resumed intervals once across months and reopen', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(db.close);
    addTearDown(store.dispose);
    var ms = 0;
    ForegroundUsage create() => ForegroundUsage(
      db,
      ticks: () => ms,
      now: () =>
          DateTime(2026, 12, 31, 23, 59, 50).add(Duration(milliseconds: ms)),
    );
    await tester.runAsync(() async {
      await store.open();
      final tracker = create()..start();
      tracker.didChangeAppLifecycleState(AppLifecycleState.resumed);
      ms += 5000;
      tracker.didChangeAppLifecycleState(AppLifecycleState.resumed);
      ms += 25000;
      tracker.didChangeAppLifecycleState(AppLifecycleState.inactive);
      ms += 7200000;
      tracker.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tracker.checkpoint();
      expect(tracker.months, {
        DateTime(2026, 12): 10000,
        DateTime(2027): 20000,
      });
      tracker.didChangeAppLifecycleState(AppLifecycleState.resumed);
      ms += 5000;
      await tracker.checkpoint();
      ms += 2000;
      tracker.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tracker.checkpoint();
      tracker.dispose();
      ms += 300000;
      final reopened = create()..start();
      await reopened.checkpoint();
      expect(reopened.months, {
        DateTime(2026, 12): 10000,
        DateTime(2027): 27000,
      });
      reopened.dispose();
    });
  });

  testWidgets('profile trends and annual totals use dated, live records', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    await tester.binding.setSurfaceSize(const Size(352, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = DiaryRepository(db);
    final now = DateTime.now();
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(db.close);
    addTearDown(store.dispose);
    getIt.registerSingleton<DiaryRepository>(repository);
    addTearDown(() => getIt.unregister<DiaryRepository>());

    Diary diary({
      List<String> tags = const [],
      bool show = true,
      DateTime? at,
    }) => Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'DailyNotes',
      contentText: '记录',
      tags: tags,
      show: show,
      time: (at ?? now).toUtc(),
    );

    await tester.runAsync(() async {
      await store.open();
      final topic = diary(tags: [ModDiary.topicTag]);
      final hiddenTopic = diary(tags: [ModDiary.topicTag], show: false);
      for (final entry in [
        diary(),
        diary(at: DateTime(now.year - 1, 12, 15)),
        diary(show: false),
        topic,
        hiddenTopic,
        diary(tags: ['${ModDiary.entryPrefix}${topic.id}']),
        diary(tags: ['${ModDiary.entryPrefix}${hiddenTopic.id}']),
      ]) {
        await repository.insertADiary(entry);
      }
      final monthly = ModMonthStore(db);
      for (final kind in ['entry', 'summary']) {
        await monthly.appendRevision(
          operationId: 'op-$kind',
          blockId: 'block-$kind',
          revisionId: 'rev-$kind',
          topicId: topic.id,
          monthKey: modMonthKey(now),
          kind: kind,
          parentRevisionId: null,
          dayKey: kind == 'entry' ? modDayKey(now) : null,
          occurredAtMs: now.millisecondsSinceEpoch,
          tiptapJson: '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"追加"}]}]}',
        );
      }
      final note = await store.saveNote(title: 'Hidden note', body: '不计入');
      await store.deleteNote(note.id);
      await store.saveNote(title: 'Active note', body: '正文');
      await store.createTopic('Knowledge topic');
      await store.saveTask(title: 'Done task', completed: true);
      await store.saveTask(title: 'Open task');
    });

    await tester.runAsync(() async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesProfilePage(store: store),
          ),
        ),
      );
      final builder = tester.widget<FutureBuilder<Object?>>(
        find.byWidgetPredicate((widget) => widget is FutureBuilder),
      );
      await builder.future;
    });
    await tester.pumpAndSettle();

    final text = l10n.dailynotesNavigation;
    await tester.tap(find.text(text.totalWords));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryWords), findsOneWidget);
    await tester.tap(find.text(text.totalWords));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryWords), findsNothing);

    final trend = find.ancestor(
      of: find.text(text.reviewTrend),
      matching: find.byType(Card),
    );
    Finder trendValue(int value) =>
        find.descendant(of: trend, matching: find.text(value.toString()));
    await tester.scrollUntilVisible(find.text(text.reviewTrend), 220);
    await tester.pumpAndSettle();
    expect(trendValue(3), findsOneWidget);

    final knowledge = find.widgetWithText(ChoiceChip, text.reviewKnowledge);
    await tester.scrollUntilVisible(knowledge, 100);
    await tester.pumpAndSettle();
    await tester.tap(knowledge.hitTestable());
    await tester.pumpAndSettle();
    expect(trendValue(2), findsOneWidget);
    await tester.tap(
      find.widgetWithText(ChoiceChip, text.reviewTasks).hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(trendValue(1), findsOneWidget);

    final usage = find.widgetWithText(ChoiceChip, text.reviewUsage);
    await tester.ensureVisible(usage);
    await tester.pumpAndSettle();
    await tester.tap(usage.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(text.reviewUsageUnavailable), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    final annual = find.text(text.reviewAnnual(year: now.year));
    await tester.scrollUntilVisible(annual, 200);
    for (final (label, total) in [
      (text.reviewWritingScope, 3),
      (text.reviewKnowledgeScope, 2),
      (text.reviewTasksScope, 1),
    ]) {
      final row = find.widgetWithText(ListTile, label);
      await tester.scrollUntilVisible(row, 140);
      expect(
        find.descendant(of: row, matching: find.text('$total')),
        findsOneWidget,
      );
    }
    final recycle = find.text(text.recycle);
    await tester.scrollUntilVisible(recycle, 140);
    await tester.tap(recycle);
    await tester.pumpAndSettle();
    expect(find.text('Hidden note'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
