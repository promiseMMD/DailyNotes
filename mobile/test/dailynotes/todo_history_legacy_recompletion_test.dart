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

  testWidgets('DN-316 folds only matching weekly facts in one month', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2027, 1, 25, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    Future<void> finish(String series) async {
      final task = store.tasks.singleWhere(
        (t) => !t.completed && t.weeklySeriesId == series,
      );
      expect(await store.completeFixedWeekly(task.id,
          seriesId: series, expectedRevision: task.storageRevision!,
          operationId: task.id), isTrue);
    }

    final first = await store.saveTask(
      title: 'Review', createWeekly: true, dueAt: DateTime(2027, 1, 25),
    );
    final series = first.weeklySeriesId!;
    await finish(series);
    now = DateTime(2027, 2, 1, 12);
    await finish(series);
    now = DateTime(2027, 2, 3, 12);
    final other = await store.saveTask(
      title: 'Review', createWeekly: true, dueAt: DateTime(2027, 2, 3),
    );
    await finish(other.weeklySeriesId!);
    now = DateTime(2027, 2, 8, 12);
    final next = store.tasks.singleWhere(
      (t) => !t.completed && t.weeklySeriesId == series,
    );
    await store.saveTask(id: next.id, title: 'Review later', dueAt: next.dueAt,
        preserveExistingCompletion: true);
    await finish(series);
    await store.saveTask(title: 'Review', body: 'Ordinary', completed: true);
    Future<int> changes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(store: store),
      ),
    ));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    final group = find.byKey(ValueKey((DateTime(2027, 2), series)));
    expect(find.text('Review'), findsNWidgets(4));
    expect(find.text('Review later'), findsOneWidget);
    await tap(group);
    expect(find.text('Review'), findsNWidgets(3));
    expect(find.text('Review later'), findsNothing);
    expect(find.text('Ordinary'), findsOneWidget);
    await tap(group);
    expect(find.text('Review'), findsNWidgets(4));
    expect(find.text('Review later'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, '固定每周'));
    final field = find.byType(TextField);
    final feb = MaterialLocalizations.of(tester.element(field))
        .formatMonthYear(DateTime(2027, 2));
    await tap(find.byTooltip(t.todoHistoryAllMonths));
    await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, feb));
    await tap(group);
    expect(find.text('Review'), findsOneWidget);
    await tester.enterText(field, 'later');
    await tester.pumpAndSettle();
    expect(group, findsNothing);
    expect(find.text('Review later'), findsOneWidget);
    expect(await changes(), before);
  });

  testWidgets('DN-315 history results stay reachable above the keyboard', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(680, 380);
    addTearDown(tester.view.reset);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db, clock: () => DateTime(2027, 2, 7, 12));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    final task = await store.saveTask(
      title: 'Review plan',
      recurrence: TaskRecurrence.afterCompletion,
    );
    await store.setTaskCompleted(task.id, true);
    await store.saveTask(title: 'Review ordinary', completed: true);
    final before = store.tasks.map((task) => task.toJson()).toList();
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
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    final field = find.byType(TextField);
    final feb = MaterialLocalizations.of(tester.element(field))
        .formatMonthYear(DateTime(2027, 2));
    await tap(find.byTooltip(t.todoHistoryAllMonths));
    await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, feb));
    final interval = find.widgetWithText(ChoiceChip, t.todoHistoryInterval);
    await tap(interval);
    await tester.enterText(field, 'review');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Future<void> scrollToResults() async {
      await tester.dragFrom(const Offset(24, 145), const Offset(0, -110));
      await tester.pumpAndSettle();
    }

    await scrollToResults();
    expect(find.text(task.title).hitTestable(), findsOneWidget);
    expect(find.text('Review ordinary'), findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.dragFrom(const Offset(24, 70), const Offset(0, 110));
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
    tester.testTextInput.enterText('absent');
    await tester.pumpAndSettle();
    await scrollToResults();
    expect(find.text(t.todoHistoryNoMatches).hitTestable(), findsOneWidget);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byTooltip(feb), findsOneWidget);
    expect(tester.widget<ChoiceChip>(interval).selected, isTrue);
    expect(tester.widget<TextField>(field).controller!.text, 'absent');
    await tap(find.byTooltip(t.todoHistoryClearSearch));
    expect(find.text(task.title).hitTestable(), findsOneWidget);
    expect(find.text('Review ordinary'), findsNothing);
    expect(store.tasks.map((task) => task.toJson()).toList(), before);
    expect(store.pendingOperationCount, pending);
  });

  testWidgets('DN-314 selected completion day opens verified original snapshots', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final completed = DateTime(2027, 2, 7, 12);
    var now = completed;
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    const fixed = TaskRecurrence.fixedCalendar;
    const interval = TaskRecurrence.afterCompletion;
    final due = DateTime(2027, 2, 5);
    Future<String> finish(String name, TaskRecurrence? type) async {
      final task = await store.saveTask(
        title: 'Original $name',
        listName: 'List $name',
        body: 'Body $name',
        dueAt: due,
        recurrence: type,
        createOrdinary: type == null,
      );
      await store.setTaskCompleted(task.id, true);
      await store.saveTask(
        id: task.id,
        title: 'Edited $name',
        listName: 'Moved',
        body: 'New notes',
        recurrence: type == fixed ? interval : fixed,
        preserveExistingCompletion: true,
      );
      return task.id;
    }

    final original = await finish('A', fixed);
    final after = await finish('B', interval);
    final ordinary = await finish('D', null);
    await store.saveTask(title: 'Unproven', completed: true);
    final mismatch = await finish('C', fixed);
    now = DateTime(2027, 2, 8);
    // Same time and type, but the payload belongs to a different task.
    await db.customStatement(
      'UPDATE dn_task_completions SET snapshot = '
      '(SELECT snapshot FROM dn_task_completions WHERE task_id = ?) '
      'WHERE task_id = ?',
      [original, mismatch],
    );
    Future<int> changes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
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
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    final fold = find.text('${t.completed} · 5');
    expect(fold, findsNothing);
    await tap(find.byTooltip(t.chooseDate));
    final picker = find.byType(CalendarDatePicker);
    await tap(find.descendant(of: picker, matching: find.text('7')));
    await tap(fold);
    expect(find.byTooltip(t.todoCompletionSnapshot), findsNWidgets(3));
    Finder button(String id) => find.byKey(ValueKey(('completion', id)));
    expect(button(mismatch), findsNothing);
    expect(find.text('Unproven'), findsOneWidget);
    final dates = MaterialLocalizations.of(tester.element(picker));
    for (final (id, name, label) in [
      (original, 'A', t.todoHistoryFixedCalendar),
      (after, 'B', t.todoHistoryInterval),
      (ordinary, 'D', t.todoHistoryOrdinary),
    ]) {
      await tap(button(id));
      final dialog = find.byType(AlertDialog);
      for (final value in [
        label,
        'Original $name',
        'List $name',
        'Body $name',
        '${t.dueDate} · ${dates.formatFullDate(due)}',
      ]) {
        expect(find.descendant(of: dialog, matching: find.text(value)), findsOneWidget);
      }
      expect(find.descendant(of: dialog, matching: find.textContaining(
        dates.formatFullDate(completed),
      )), findsOneWidget);
      await tap(find.text(l10n.common.close));
      expect(tester.widget<CalendarDatePicker>(picker).initialDate, DateTime(2027, 2, 7));
      expect(button(id).hitTestable(), findsOneWidget);
    }
    await tap(find.descendant(of: picker, matching: find.text('5')));
    expect(fold, findsNothing);
    expect(await changes(), before);
  });

  testWidgets('DN-311 repeated tasks open only their verified completion', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final now = DateTime(2027, 2, 7, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    const fixed = TaskRecurrence.fixedCalendar;
    const interval = TaskRecurrence.afterCompletion;
    final due = DateTime(2027, 2, 5);
    Future<String> finish(String name, TaskRecurrence type) async {
      final task = await store.saveTask(
        title: 'Original $name',
        listName: 'List $name',
        body: 'Body $name',
        dueAt: due,
        recurrence: type,
      );
      await store.setTaskCompleted(task.id, true);
      await store.saveTask(
        id: task.id,
        title: 'Edited $name',
        listName: 'Moved',
        body: 'New notes',
        recurrence: type == fixed ? interval : fixed,
        preserveExistingCompletion: true,
      );
      return task.id;
    }

    final original = await finish('A', fixed);
    await finish('B', interval);
    final mismatch = await finish('C', fixed);
    // Same time and type, but the payload belongs to a different task.
    await db.customStatement(
      'UPDATE dn_task_completions SET snapshot = '
      '(SELECT snapshot FROM dn_task_completions WHERE task_id = ?) '
      'WHERE task_id = ?',
      [original, mismatch],
    );
    Future<int> changes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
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
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    final invalid = find.widgetWithText(ListTile, 'Edited C');
    expect(tester.widget<ListTile>(invalid).onTap, isNull);
    expect(find.text('无法核实完成快照，仅显示列表'), findsOneWidget);
    final field = find.byType(TextField);
    final dates = MaterialLocalizations.of(tester.element(field));
    await tester.enterText(field, 'Edited');
    await tester.pumpAndSettle();
    for (final (name, label) in [
      ('A', t.todoHistoryFixedCalendar),
      ('B', t.todoHistoryInterval),
    ]) {
      final chip = find.widgetWithText(ChoiceChip, label);
      await tap(chip);
      expect(find.text('Edited C'), findsNothing);
      await tap(find.text('Edited $name'));
      final dialog = find.byType(AlertDialog);
      for (final value in [
        label,
        'Original $name',
        'List $name',
        'Body $name',
        '${t.dueDate} · ${dates.formatFullDate(due)}',
      ]) {
        expect(find.descendant(of: dialog, matching: find.text(value)), findsOneWidget);
      }
      expect(find.textContaining(dates.formatFullDate(now)), findsOneWidget);
      expect(find.text('Moved'), findsNothing);
      await tap(find.text(l10n.common.close));
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      expect(tester.widget<TextField>(field).controller!.text, 'Edited');
    }
    expect(await changes(), before);
  });

  testWidgets('DN-315 interval filter uses completed types with month and search', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2027, 1, 7, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    Future<DailyTask> finish(String title, TaskRecurrence? type) async {
      final task = await store.saveTask(title: title, recurrence: type);
      await store.setTaskCompleted(task.id, true);
      return task;
    }

    Future<DailyTask> finishOrdinary(String title) async {
      final task = await store.saveTask(
        title: title,
        createOrdinary: true,
        listName: 'Original list',
        body: 'At completion',
      );
      await store.setTaskCompleted(task.id, true);
      return task;
    }

    await finishOrdinary('Review first month');
    await finish('Review January', TaskRecurrence.afterCompletion);
    now = DateTime(2027, 2, 7, 12);
    final february = await finish('Review February', TaskRecurrence.afterCompletion);
    await finish('Other', TaskRecurrence.afterCompletion);
    final known = await finishOrdinary('Review train tickets');
    await finishOrdinary('Buy flowers');
    await store.saveTask(
      id: known.id,
      title: known.title,
      listName: 'Later list',
      body: 'After editing',
      recurrence: TaskRecurrence.afterCompletion,
      preserveExistingCompletion: true,
    );
    // A legacy completion with a missing discriminator is still visible in All.
    await finish('Review ordinary', null);
    final fixed = await finish('Review calendar', TaskRecurrence.fixedCalendar);
    // Editing recurrence later does not change what was completed.
    await store.saveTask(id: fixed.id, title: fixed.title,
        recurrence: TaskRecurrence.afterCompletion, preserveExistingCompletion: true);
    await store.saveTask(id: february.id, title: february.title,
        recurrence: TaskRecurrence.fixedCalendar, preserveExistingCompletion: true);
    Future<int> changes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(store: store),
      ),
    ));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    expect(find.text('Review February'), findsOneWidget);
    final interval = find.widgetWithText(ChoiceChip, '完成后间隔重复');
    expect(interval, findsOneWidget);
    await tap(interval);
    expect(find.text('Review January'), findsOneWidget);
    expect(find.text('Review February'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);
    expect(find.text('Review calendar'), findsNothing);
    expect(find.text('Review ordinary'), findsNothing);
    final field = find.byType(TextField);
    final feb = MaterialLocalizations.of(tester.element(field)).formatMonthYear(DateTime(2027, 2));
    await tap(find.byTooltip(t.todoHistoryAllMonths));
    await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, feb));
    await tester.enterText(field, 'review');
    await tester.pumpAndSettle();
    expect(find.text('Review February'), findsOneWidget);
    expect(find.text('Review January'), findsNothing);
    expect(find.text('Other'), findsNothing);
    await tester.enterText(field, 'ordinary');
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, '全部'));
    expect(find.text('Review ordinary'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.widgetWithText(ListTile, 'Review ordinary')).onTap,
      isNull,
    );
    final ordinary = find.widgetWithText(ChoiceChip, t.todoHistoryOrdinary);
    await tap(ordinary);
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    expect(find.text(t.todoHistoryOrdinaryHint), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'ordinary');
    await tester.enterText(field, 'review');
    await tester.pumpAndSettle();
    expect(find.text(known.title), findsOneWidget);
    await tap(find.text(known.title));
    final dialog = find.byType(AlertDialog);
    Finder inside(String label) =>
        find.descendant(of: dialog, matching: find.text(label));
    expect(inside('Original list'), findsOneWidget);
    expect(inside('At completion'), findsOneWidget);
    expect(inside('Later list'), findsNothing);
    expect(inside('After editing'), findsNothing);
    await tap(find.text(l10n.common.close));
    expect(tester.widget<TextField>(field).controller!.text, 'review');
    expect(find.text('Review February'), findsNothing);
    expect(find.text('Review first month'), findsNothing);
    expect(find.text('Review calendar'), findsNothing);
    expect(find.text('Review ordinary'), findsNothing);
    expect(find.text('Buy flowers'), findsNothing);
    await tap(find.byKey(const ValueKey('todo-history-clear-query')));
    expect(find.text('Buy flowers'), findsOneWidget);
    expect(find.text('Review first month'), findsNothing);
    expect(tester.widget<ChoiceChip>(ordinary).selected, isTrue);
    await tap(find.byTooltip(feb));
    await tap(
      find.widgetWithText(CheckedPopupMenuItem<DateTime>, t.todoHistoryAllMonths),
    );
    expect(find.text('Review first month'), findsOneWidget);
    expect(find.text('Review ordinary'), findsNothing);
    expect(tester.widget<ChoiceChip>(ordinary).selected, isTrue);
    expect(await changes(), before);
  });

  testWidgets(
    'DN-315 fixed calendar combines proven occurrences with weekly history',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var now = DateTime(2027, 1, 25, 12);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
      });
      await store.open();
      Future<DailyTask> finish(String title, TaskRecurrence? type) async {
        final task = await store.saveTask(title: title, recurrence: type);
        await store.setTaskCompleted(task.id, true);
        return task;
      }

      const calendar = TaskRecurrence.fixedCalendar;
      const interval = TaskRecurrence.afterCompletion;
      await finish('Review January', calendar);
      now = DateTime(2027, 2, 1, 12);
      final fixed = await finish('Review calendar', calendar);
      await finish('Other', calendar);
      final after = await finish('Review interval', interval);
      final legacy = await finish('Review legacy', null);
      // The current recurrence can be stale evidence in either direction.
      for (final task in [fixed, after, legacy]) {
        await store.saveTask(
          id: task.id,
          title: task.title,
          recurrence: task == fixed ? interval : calendar,
          preserveExistingCompletion: true,
        );
      }
      final weekly = await store.saveTask(
        title: 'Review weekly',
        createWeekly: true,
        dueAt: DateTime(2027, 2, 1),
      );
      final original = store.tasks.singleWhere((task) => task.id == weekly.id);
      expect(
        await store.completeFixedWeekly(
          weekly.id,
          seriesId: weekly.weeklySeriesId!,
          expectedRevision: original.storageRevision!,
          operationId: weekly.id,
        ),
        isTrue,
      );
      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      final before = await changes();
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
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final t = l10n.dailynotes;
      await tap(find.byTooltip(t.todoHistory));
      final filter = find.widgetWithText(ChoiceChip, '固定日历重复');
      expect(filter, findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, after.title),
          matching: find.text(t.todoHistoryInterval),
        ),
        findsOneWidget,
      );
      await tap(filter);
      expect(find.text('Review January'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      expect(find.text(after.title), findsNothing);
      expect(find.text(legacy.title), findsNothing);
      final field = find.byType(TextField);
      final feb = MaterialLocalizations.of(tester.element(field))
          .formatMonthYear(DateTime(2027, 2));
      await tap(find.byTooltip(t.todoHistoryAllMonths));
      await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, feb));
      await tester.enterText(field, 'review');
      await tester.pumpAndSettle();
      expect(find.text('Review January'), findsNothing);
      expect(find.text('Other'), findsNothing);
      expect(find.text(fixed.title), findsOneWidget);
      expect(find.text(weekly.title), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, fixed.title),
          matching: find.text('固定日历重复'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, weekly.title),
          matching: find.text(t.todoHistoryWeekly),
        ),
        findsOneWidget,
      );
      await tap(find.widgetWithText(ChoiceChip, t.todoHistoryWeekly));
      expect(find.text(fixed.title), findsNothing);
      expect(find.text(weekly.title), findsOneWidget);
      await tap(filter);
      await tester.enterText(field, 'legacy');
      await tester.pumpAndSettle();
      expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
      await tap(find.widgetWithText(ChoiceChip, t.todoHistoryAllTypes));
      expect(find.text(legacy.title), findsOneWidget);
      expect(find.byTooltip(feb), findsOneWidget);
      expect(await changes(), before);
    },
  );

  testWidgets('DN-315 weekly history uses frozen occurrences and combines filters', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2027, 1, 25, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    await store.saveTask(title: 'Review', createWeekly: true, dueAt: DateTime(2027, 1, 25));
    Future<DailyTask> finish() async {
      final task = store.tasks.singleWhere((t) => !t.completed);
      expect(await store.completeFixedWeekly(task.id,
          seriesId: task.weeklySeriesId!, expectedRevision: task.storageRevision!,
          operationId: task.id), isTrue);
      return task;
    }
    final first = await finish();
    await store.deleteTask(first.id);
    now = DateTime(2027, 2, 1, 12);
    final second = await finish();
    expect(second.weeklySeriesId, first.weeklySeriesId);
    await store.saveTask(id: second.id, title: 'Edited', dueAt: second.dueAt,
        preserveExistingCompletion: true);
    await store.saveTask(title: 'Review', body: 'Ordinary', completed: true);
    Future<int> changes() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(store: store),
      ),
    ));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    expect(find.text('Review'), findsNWidgets(3));
    expect(find.text('Edited'), findsNothing);
    await tap(find.widgetWithText(ChoiceChip, '固定每周'));
    expect(find.text('Review'), findsNWidgets(2));
    expect(find.text('Ordinary'), findsNothing);
    final field = find.byType(TextField);
    final feb = MaterialLocalizations.of(tester.element(field)).formatMonthYear(DateTime(2027, 2));
    await tap(find.byTooltip(t.todoHistoryAllMonths));
    await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, feb));
    await tester.enterText(field, 'rev');
    await tester.pumpAndSettle();
    expect(find.text('Review'), findsOneWidget);
    await tester.enterText(field, 'ordinary');
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, '全部'));
    expect(find.text('Ordinary'), findsOneWidget);
    expect(await changes(), before);
  });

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
  testWidgets('history keeps the selected month when its last task leaves', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2026, 10, 15, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final older = await store.saveTask(title: 'October item', completed: true);
    now = DateTime(2026, 11, 15, 12);
    final newer = await store.saveTask(title: 'November item', completed: true);
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(store: store),
      ),
    ));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tap(find.byTooltip(t.todoHistory));
    final field = find.byType(TextField);
    final october = MaterialLocalizations.of(tester.element(field))
        .formatMonthYear(DateTime(2026, 10));
    await tap(find.byTooltip(t.todoHistoryAllMonths));
    final choice = find.widgetWithText(CheckedPopupMenuItem<DateTime>, october);
    await tap(choice);
    await tester.enterText(field, 'item');
    await tester.pumpAndSettle();
    expect(find.text(older.title), findsOneWidget);
    expect(find.text(newer.title), findsNothing);

    await store.toggleTask(older.id);
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    expect(find.text(newer.title), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'item');
    await tap(find.byTooltip(october));
    expect(tester.widget<CheckedPopupMenuItem<DateTime>>(choice).checked, isTrue);
    await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, t.todoHistoryAllMonths));
    expect(choice, findsNothing);
    expect(find.text(newer.title), findsOneWidget);
    expect(find.text(older.title), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'item');

    await store.toggleTask(newer.id);
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    expect(find.byTooltip(t.todoHistoryAllMonths), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'item');
    expect(store.pendingOperationCount, pending + 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('large completed history keeps month and keyword filters read-only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2026, 10, 15, 12);
    final store = DailyNotesStore(db, clock: () => now);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(() async {
      await store.open();
      await store.saveTask(title: 'Older completed', body: 'shared search', completed: true);
      await store.saveTask(title: 'Still pending', body: 'shared search');
      for (var i = 0; i < 40; i++) {
        now = DateTime(2026, 11, 15, 12, i);
        await store.saveTask(title: 'New history ${i.toString().padLeft(2, '0')}', body: 'shared search', completed: true);
      }
    });
    final originalCount = store.pendingOperationCount;
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(store: store),
      ),
    ));
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tester.tap(find.byTooltip(t.todoHistory));
    await tester.pumpAndSettle();
    expect(find.text('New history 39'), findsOneWidget);
    final field = find.byType(TextField);
    final dates = MaterialLocalizations.of(tester.element(field));
    final october = dates.formatMonthYear(DateTime(2026, 10));
    await tester.tap(find.byTooltip(t.todoHistoryAllMonths));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, october));
    await tester.pumpAndSettle();
    expect(find.byTooltip(october), findsOneWidget);
    expect(find.text('Older completed'), findsOneWidget);
    expect(find.text('New history 39'), findsNothing);
    await tester.enterText(field, 'absent phrase');
    await tester.pumpAndSettle();
    expect(find.text(t.todoHistoryNoMatches), findsOneWidget);
    await tester.enterText(field, 'shared search');
    await tester.pumpAndSettle();
    expect(find.text('Older completed'), findsOneWidget);
    expect(find.text('Still pending'), findsNothing);
    expect(store.tasks, hasLength(42));
    expect(store.pendingOperationCount, originalCount);
    await tester.pumpWidget(const SizedBox());
  });

}
