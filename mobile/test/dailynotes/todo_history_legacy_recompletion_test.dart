import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todos_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  testWidgets(
    'ordinary task completed Dec 20, undone, and recompleted Jan 3 updates reopened history across stages',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var now = DateTime(2025, 12, 20, 12);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });

      final createdId = await tester.runAsync(() async {
        await store.open();
        final task = await store.saveTask(title: 'Synthetic ordinary task');
        await store.toggleTask(task.id);
        expect(
          store.tasks.singleWhere((t) => t.id == task.id).completedAt,
          DateTime(2025, 12, 20, 12).toUtc(),
        );
        return task.id;
      });
      final taskId = createdId!;

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesTodosPage(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final t = l10n.dailynotes;
      final history = find.byTooltip(t.todoHistory);

      await tester.tap(history);
      await tester.pumpAndSettle();
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(TextField)),
      );
      final decMonth = dates.formatMonthYear(DateTime(2025, 12));
      final janMonth = dates.formatMonthYear(DateTime(2026, 1));
      expect(find.text('Synthetic ordinary task'), findsOneWidget);
      expect(find.text(decMonth), findsOneWidget);
      expect(find.text(janMonth), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();

      now = DateTime(2025, 12, 21, 12);
      await tester.runAsync(() async {
        await store.toggleTask(taskId);
        final current = store.tasks.single;
        expect(current.id, taskId);
        expect(current.completed, isFalse);
        expect(current.completedAt, isNull);

        final reopened = DailyNotesStore(db);
        try {
          await reopened.open();
          final persisted = reopened.tasks.single;
          expect(persisted.id, taskId);
          expect(persisted.completed, isFalse);
          expect(persisted.completedAt, isNull);
        } finally {
          reopened.dispose();
        }
      });
      await tester.pumpAndSettle();

      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(store.tasks.map((task) => task.id), [taskId]);
      expect(find.text('Synthetic ordinary task'), findsNothing);
      expect(find.text(decMonth), findsNothing);
      expect(find.text(janMonth), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();

      now = DateTime(2026, 1, 3, 12);
      await tester.runAsync(() async {
        await store.toggleTask(taskId);
        final current = store.tasks.single;
        expect(current.id, taskId);
        expect(current.completed, isTrue);
        expect(current.completedAt, DateTime(2026, 1, 3, 12).toUtc());

        final reopened = DailyNotesStore(db);
        try {
          await reopened.open();
          final persisted = reopened.tasks.single;
          expect(persisted.id, taskId);
          expect(persisted.completed, isTrue);
          expect(persisted.completedAt, DateTime(2026, 1, 3, 12).toUtc());
        } finally {
          reopened.dispose();
        }
      });
      await tester.pumpAndSettle();

      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(store.tasks.map((task) => task.id), [taskId]);
      expect(find.text('Synthetic ordinary task'), findsOneWidget);
      expect(find.text(decMonth), findsNothing);
      expect(find.text(janMonth), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
