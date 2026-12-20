import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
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
    'DN-054/169 upcoming and today follow resume but a picked date stays put',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var now = DateTime(2026, 12, 31, 23, 55);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
      });
      await store.open();
      final old = await store.saveTask(
        title: 'Year end',
        dueAt: DateTime(2026, 12, 31),
      );
      final next = await store.saveTask(
        title: 'New year',
        dueAt: DateTime(2027, 1, 1),
      );
      final retained = await store.saveTask(
        title: 'January review',
        dueAt: DateTime(2027, 1, 7, 23, 59),
      );
      final entering = [
        for (final list in ['Work', 'Home'])
          await store.saveTask(
            title: 'Same title',
            listName: list,
            dueAt: DateTime(2027, 1, 8),
          ),
      ];
      final pending = store.pendingOperationCount;
      final key = GlobalKey<DailyNotesTodosPageState>();
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesTodosPage(key: key, store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> resumeOn(DateTime day) async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        now = day;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
      }

      final t = l10n.dailynotes;
      expect(find.text(old.title).hitTestable(), findsOneWidget);
      expect(find.text(next.title), findsNothing);
      await tester.tap(find.text('${t.nextSevenDays} · 2'));
      await tester.pumpAndSettle();
      expect(find.text(next.title), findsOneWidget);
      expect(find.text(retained.title), findsOneWidget);
      expect(find.text(entering.first.title), findsNothing);
      await resumeOn(DateTime(2027, 1, 1, 8));
      expect(find.text(next.title), findsNothing);
      expect(find.text(retained.title), findsOneWidget);
      expect(find.text(entering.first.title), findsNWidgets(2));
      for (final task in entering) {
        await tester.tap(find.text(task.listName).hitTestable());
        await tester.pumpAndSettle();
        final editor = tester.widget<DailyNotesTodoEditorPage>(
          find.byType(DailyNotesTodoEditorPage),
        );
        expect(editor.task!.id, task.id);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('${t.nextSevenDays} · 3'), findsOneWidget);
      expect(find.text(next.title).hitTestable(), findsOneWidget);
      expect(find.text(old.title), findsNothing);
      expect(find.text('${t.overdue} · 1').hitTestable(), findsOneWidget);
      final route = key.currentState!.createTodo();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DailyNotesTodoEditorPage>(
              find.byType(DailyNotesTodoEditorPage),
            )
            .initialDueDate,
        next.dueAt,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await route;

      await tester.tap(find.byTooltip(t.chooseDate));
      await tester.pumpAndSettle();
      final picker = find.byType(CalendarDatePicker);
      await tester.tap(find.descendant(of: picker, matching: find.text('10')));
      await tester.pumpAndSettle();
      await resumeOn(DateTime(2027, 1, 2, 8));
      expect(
        tester.widget<CalendarDatePicker>(picker).initialDate,
        DateTime(2027, 1, 10),
      );
      await tester.tap(find.widgetWithText(TextButton, t.today));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CalendarDatePicker>(picker).initialDate,
        DateTime(2027, 1, 2),
      );
      expect(find.text('${t.overdue} · 2'), findsOneWidget);
      expect(
        store.tasks.map((task) => (task.id, task.dueAt)),
        unorderedEquals([
          for (final task in [old, next, retained, ...entering])
            (task.id, task.dueAt),
        ]),
      );
      expect(store.pendingOperationCount, pending);
    },
  );

  for (final offset in [-1, 1]) {
    testWidgets('shortcut prevents false empty state: $offset', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final database = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.now();
      final store = DailyNotesStore(database, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await database.close();
      });
      await tester.runAsync(() async {
        await store.open();
        await store.saveTask(
          title: 'Existing task',
          dueAt: DateTime(now.year, now.month, now.day + offset),
        );
      });
      final pending = store.pendingOperationCount;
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
      final shortcut = find.byKey(
        ValueKey(
          offset < 0 ? 'todo-overdue-shortcut' : 'todo-upcoming-shortcut',
        ),
      );
      expect(shortcut.hitTestable(), findsOneWidget);
      expect(find.text(l10n.dailynotes.noTodos), findsNothing);
      expect(find.text(l10n.dailynotes.noTodosHint), findsNothing);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(find.text('Existing task'), findsOneWidget);
      expect(store.pendingOperationCount, pending);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('completed-only todo pages do not claim there are no tasks', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime.now();
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(store.open);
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
    final labels = l10n.dailynotes;
    expect(find.text(labels.noTodos), findsOneWidget);
    await tester.runAsync(() async {
      await store.saveTask(title: 'Done only', completed: true);
    });
    await tester.pumpAndSettle();
    final completed = find.text('${labels.completed} · 1');
    for (final tab in [labels.todayTodos, labels.groupedTodos]) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(completed, findsOneWidget);
      expect(find.text(labels.noTodos), findsNothing);
      expect(find.text(labels.noTodosHint), findsNothing);
      await tester.tap(completed);
      await tester.pumpAndSettle();
      expect(find.text('Done only').hitTestable(), findsOneWidget);
    }
    expect(store.tasks.single.completed, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('today links to the real overdue tasks without changing them', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final overdue = await tester.runAsync(() async {
      await store.open();
      await store.saveTask(
        title: 'Previously completed',
        dueAt: yesterday,
        completed: true,
      );
      return store.saveTask(title: 'Unfinished overdue', dueAt: yesterday);
    });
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
    final shortcut = find.byKey(const ValueKey('todo-overdue-shortcut'));
    expect(find.text('${l10n.dailynotes.overdue} · 1'), findsOneWidget);
    expect(find.text('Unfinished overdue'), findsNothing);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    expect(find.text('Unfinished overdue').hitTestable(), findsOneWidget);
    expect(
      store.tasks.singleWhere((t) => t.id == overdue!.id).dueAt,
      overdue!.dueAt,
    );
    expect(store.tasks.where((t) => !t.completed), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('both tabs open read-only history across completion months', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2025, 12, 20, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(() async {
      await store.open();
      final task = await store.saveTask(
        title: 'Winter task',
        dueAt: DateTime(2024, 9, 6),
      );
      await store.toggleTask(task.id);
      now = DateTime(2026, 1, 3, 12);
      await store.saveTask(title: 'January task', completed: true);
      await store.saveTask(
        id: task.id,
        title: 'Winter task edited',
        completed: true,
      );
      expect(
        store.tasks.singleWhere((t) => t.id == task.id).completedAt,
        DateTime(2025, 12, 20, 12).toUtc(),
      );
      final reopened = DailyNotesStore(db);
      try {
        await reopened.open();
        expect(
          reopened.tasks.singleWhere((t) => t.id == task.id).completedAt,
          DateTime(2025, 12, 20, 12).toUtc(),
        );
      } finally {
        reopened.dispose();
      }
    });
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
    for (final tab in [t.todayTodos, t.groupedTodos]) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      final activeTab = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      final index = activeTab.index;
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('Winter task edited'), findsOneWidget);
      expect(find.text('January task'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(TextField)),
      );
      expect(
        find.text(dates.formatMonthYear(DateTime(2025, 12))),
        findsOneWidget,
      );
      expect(
        find.text(dates.formatMonthYear(DateTime(2026, 1))),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'winter');
      await tester.pumpAndSettle();
      expect(find.text('January task'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(activeTab.index, index);
    }
    expect(store.tasks.where((task) => task.completed), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('clear history keyword keeps selected month and task records', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2025, 12, 20, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(() async {
      await store.open();
      await store.saveTask(title: 'December saved task', completed: true);
      now = DateTime(2026, 1, 3, 12);
      await store.saveTask(title: 'January saved task', completed: true);
    });
    final before = store.tasks.map((task) => task.toJson()).toList();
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
    await tester.tap(find.byTooltip(t.todoHistory));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    final january = MaterialLocalizations.of(tester.element(field))
        .formatMonthYear(DateTime(2026, 1));
    await tester.tap(find.byTooltip(t.todoHistoryAllMonths));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is CheckedPopupMenuItem<DateTime> &&
            widget.value == DateTime(2026, 1),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip(january), findsOneWidget);
    expect(find.text('January saved task'), findsOneWidget);
    expect(find.text('December saved task'), findsNothing);

    final clear = find.byKey(const ValueKey('todo-history-clear-query'));
    expect(clear, findsNothing);
    await tester.enterText(field, 'December');
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    expect(find.text('December'), findsOneWidget);
    expect(clear, findsOneWidget);
    await tester.tap(clear);
    await tester.pumpAndSettle();

    expect(find.text('December'), findsNothing);
    expect(clear, findsNothing);
    expect(find.byTooltip(january), findsOneWidget);
    expect(find.text('January saved task'), findsOneWidget);
    expect(find.text('December saved task'), findsNothing);
    expect(store.tasks.map((task) => task.toJson()).toList(), before);
    await tester.pumpWidget(const SizedBox());
  });
}
