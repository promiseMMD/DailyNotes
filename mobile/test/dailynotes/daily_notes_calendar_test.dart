import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_calendar_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

class _EmptyDashboard extends DashboardController {
  @override
  Future<DashboardStats> build() async => const DashboardStats(
    journalDays: 0,
    diaryCount: 0,
    wordCount: 0,
    categoryCount: 0,
    streakDays: 0,
    thisMonthCount: 0,
    tagCount: 0,
    byDay: {},
    lastYearCount: 0,
  );
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  testWidgets(
    'changing calendar date selects real tasks and opens the original task',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final now = DateTime.now();
      final otherDay = now.day == 1 ? 2 : 1;
      final selectedDate = DateTime(now.year, now.month, otherDay, 15);
      final nextMonthDate = DateTime(now.year, now.month + 1, 12, 9);
      Finder marked(DateTime day, int count) {
        final date = RegExp.escape(TimeFormat.monthDay(day));
        final label = RegExp.escape(
          l10n.dailynotesNavigation.calendarScheduledTaskCount(count: count),
        );
        return find.bySemanticsLabel(RegExp('^$date.*$label'));
      }

      final original = await tester.runAsync(() async {
        await store.open();
        await store.saveTask(title: 'Today item', dueAt: now);
        await store.saveTask(title: 'Unscheduled item');
        await store.saveTask(title: 'Next month item', dueAt: nextMonthDate);
        final removed = await store.saveTask(
          title: 'Deleted item',
          dueAt: selectedDate,
        );
        await store.deleteTask(removed.id);
        return store.saveTask(
          title: 'Selected item',
          dueAt: selectedDate,
          completed: true,
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardControllerProvider.overrideWith(_EmptyDashboard.new),
          ],
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              home: DailyNotesCalendarPage(store: store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Today item'), findsOneWidget);
      expect(find.text('Selected item'), findsNothing);
      expect(marked(now, 1), findsOneWidget);
      expect(marked(selectedDate, 1), findsOneWidget);

      await tester.tap(find.text('$otherDay').hitTestable().first);
      await tester.pumpAndSettle();
      expect(find.text('Today item'), findsNothing);
      expect(find.text('Unscheduled item'), findsNothing);
      expect(find.text('Deleted item'), findsNothing);
      expect(find.text(l10n.dailynotes.completed), findsOneWidget);
      await tester.tap(find.text('Selected item'));
      await tester.pumpAndSettle();
      final editor = tester.widget<DailyNotesTodoEditorPage>(
        find.byType(DailyNotesTodoEditorPage),
      );
      expect(editor.task?.id, original!.id);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Selected item'), findsOneWidget);
      expect(find.text('Today item'), findsNothing);
      await tester.runAsync(
        () => store.saveTask(
          id: original.id,
          title: original.title,
          dueAt: nextMonthDate,
          completed: original.completed,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected item'), findsNothing);
      expect(marked(selectedDate, 1), findsNothing);
      expect(
        find.text(l10n.dailynotesNavigation.calendarNoTasks),
        findsOneWidget,
      );

      await tester.drag(find.byType(PageView), const Offset(-340, 0));
      await tester.pumpAndSettle();
      expect(marked(nextMonthDate, 2), findsOneWidget);
      expect(find.text('Next month item'), findsOneWidget);
      expect(find.text('Selected item'), findsOneWidget);
      expect(find.text('Unscheduled item'), findsNothing);

      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final monthPage = tester
          .widget<PageView>(find.byType(PageView))
          .controller!
          .page;
      for (final size in [const Size(844, 390), const Size(340, 470)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final viewport = find.byKey(
          const PageStorageKey('calendar-and-day-entries'),
        );
        final vertical = find
            .descendant(of: viewport, matching: find.byType(Scrollable))
            .first;
        tester.state<ScrollableState>(vertical).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          tester.widget<PageView>(find.byType(PageView)).controller!.page,
          monthPage,
        );
        expect(marked(nextMonthDate, 2), findsOneWidget);

        // Start on the month grid to check that it lets the page scroll down.
        await tester.dragFrom(
          tester.getCenter(find.byType(PageView)),
          const Offset(0, -290),
        );
        await tester.pumpAndSettle();
        expect(find.text('Next month item').hitTestable(), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Selected item'),
          120,
          scrollable: vertical,
        );
        await tester.pumpAndSettle();
        expect(find.text('Selected item').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
