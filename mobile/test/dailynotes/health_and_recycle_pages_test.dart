import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_health_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recycle_page.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() => LocaleSettings.setLocale(AppLocale.zh));

  Future<void> showPage(WidgetTester tester, Widget page) async {
    await tester.binding.setSurfaceSize(const Size(392, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: page,
        ),
      ),
    );
  }

  testWidgets('recycle filters keep single note restore scoped to that note', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    await tester.runAsync(() async {
      await store.open();
      final note = await store.saveNote(
        title: 'Deleted note',
        body: 'Original',
      );
      final task = await store.saveTask(title: 'Deleted task');
      await store.deleteNote(note.id);
      await store.deleteTask(task.id);
    });
    await showPage(tester, DailyNotesRecyclePage(store: store));
    final text = l10n.dailynotesNavigation;
    expect(find.text(text.diaryRecycle), findsOneWidget);
    expect(find.text('Deleted note'), findsOneWidget);
    expect(find.text('Deleted task'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, text.archiveDiary));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryRecycle), findsOneWidget);
    expect(find.text('Deleted note'), findsNothing);
    expect(find.text('Deleted task'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, text.archiveNotes));
    await tester.pumpAndSettle();
    expect(find.text(text.diaryRecycle), findsNothing);
    expect(find.text('Deleted task'), findsNothing);
    expect(find.text('Deleted note'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text(text.restore));
      await store.open();
    });
    await tester.pumpAndSettle();
    expect(find.text(text.recycleNotesEmpty), findsOneWidget);
    expect(store.notes.single.body, 'Original');
    expect(store.deletedTasks.single.title, 'Deleted task');
  });

  testWidgets('database check updates only its own verification status', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(store.dispose);
    addTearDown(db.close);
    await tester.runAsync(store.open);
    await showPage(tester, DailyNotesHealthPage(store: store));
    final text = l10n.dailynotesNavigation;
    expect(find.text(text.healthPending(count: 4)), findsOneWidget);
    expect(
      find.text(text.healthLastCheck(time: text.notChecked)),
      findsOneWidget,
    );
    expect(find.text(text.healthIssues(count: 0)), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.text(text.runLocalCheck));
      await tester.pump();
      final rows = await db.customSelect('PRAGMA quick_check').get();
      expect(rows.map((row) => row.data.values.single), ['ok']);
      await tester.pumpAndSettle();
    });
    await tester.pumpAndSettle();

    final displayed = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data);
    expect(
      find.text(text.quickCheckPassed),
      findsOneWidget,
      reason: displayed.join(' | '),
    );
    expect(find.text(text.healthPending(count: 3)), findsOneWidget);
    expect(find.text(text.unverified), findsNWidgets(3));
    expect(
      find.text(text.healthLastCheck(time: text.notChecked)),
      findsNothing,
    );
    await tester.tap(find.text(text.localDatabase));
    await tester.pumpAndSettle();
    final details = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(details.data, contains(text.databaseScope));
    expect(store.pendingOperationCount, 0);
  });
}
