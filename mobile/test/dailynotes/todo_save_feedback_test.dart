import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  for (final completesWhileEditing in [true, false]) {
    testWidgets('editing a title preserves the current completed state ($completesWhileEditing)', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var now = DateTime(2026, 12, 15, 14, 37);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      const body = 'Do not modify these details';
      final originalDate = DateTime(2026, 12, 21, 10, 15);
      await store.open();
      final task = await store.saveTask(
        title: 'Original title',
        body: body,
        dueAt: originalDate,
        completed: !completesWhileEditing,
      );
      final t = l10n.dailynotes;
      await tester.pumpWidget(TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Builder(builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => DailyNotesTodoEditorPage(store: store, task: task),
              )),
              child: const Text('Open existing task'),
            ),
          )),
        ),
      ));
      await tester.tap(find.text('Open existing task'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Updated title');
      await tester.pumpAndSettle();
      now = now.add(const Duration(hours: 1));
      await store.toggleTask(task.id);
      final live = store.tasks.single;
      expect(live.completed, completesWhileEditing);
      final priorFacts = await store.taskCompletions(task.id);
      final pending = store.pendingOperationCount;
      now = now.add(const Duration(hours: 1));
      await tester.tap(find.widgetWithText(TextButton, t.save));
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesTodoEditorPage), findsNothing);
      await store.refresh();
      final saved = store.tasks.single;
      expect(saved.id, task.id);
      expect(saved.title, 'Updated title');
      expect(saved.body, body);
      expect(saved.dueAt?.millisecondsSinceEpoch, originalDate.millisecondsSinceEpoch);
      expect(saved.completed, live.completed, reason: 'Metadata edit must not toggle completed state');
      expect(saved.completedAt, live.completedAt);
      expect((await store.taskCompletions(task.id)).length, priorFacts.length);
      expect(store.pendingOperationCount, pending + 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final differentDay in [false, true]) {
    testWidgets('editing the planned date respects the chosen day ($differentDay)', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var writes = 0;
      final store = DailyNotesStore(db, beforeOutboxWrite: () async { writes++; });
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const body = 'Existing details';
      final original = DateTime(2026, 12, 15, 14, 37, 11, 17);
      await store.open();
      final task = await store.saveTask(title: 'Original title', body: body, dueAt: original);
      final pending = store.pendingOperationCount;
      final t = l10n.dailynotes;
      await tester.pumpWidget(TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Builder(builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => DailyNotesTodoEditorPage(store: store, task: task),
              )),
              child: const Text('Open existing task'),
            ),
          )),
        ),
      ));
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tap(find.text('Open existing task'));
      await tap(find.widgetWithText(ListTile, t.dueDate));
      final dialog = find.byType(DatePickerDialog);
      final selected = differentDay ? '16' : '15';
      await tap(find.descendant(of: dialog, matching: find.text(selected)));
      final ok = MaterialLocalizations.of(tester.element(dialog)).okButtonLabel;
      await tap(find.descendant(of: dialog, matching: find.widgetWithText(TextButton, ok)));
      expect(writes, 1);
      expect(store.pendingOperationCount, pending);
      await tester.enterText(find.byType(TextField).first, 'Changed title');
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(TextButton, t.save));
      expect(find.byType(DailyNotesTodoEditorPage), findsNothing);
      await store.refresh();
      final saved = store.tasks.single;
      expect(saved.id, task.id);
      expect(saved.title, 'Changed title');
      expect(saved.body, body);
      expect(
        saved.dueAt?.millisecondsSinceEpoch,
        (differentDay ? DateTime(2026, 12, 16) : original).millisecondsSinceEpoch,
      );
      expect(writes, 2);
      expect(store.pendingOperationCount, pending + 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'todo failed save stays visible with a long draft and retries once',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var attempts = 0;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (++attempts == 1) throw StateError('synthetic disk error');
        },
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final day = DateTime(2026, 12, 12);
      final t = l10n.dailynotes;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => DailyNotesTodoEditorPage(
                        store: store,
                        initialDueDate: day,
                      ),
                    ),
                  ),
                  child: const Text('Open new task'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Open new task'));
      final fields = find.byType(TextField);
      const heading = 'Save the draft';
      final draft = List.generate(
        34,
        (i) => 'Long task draft line $i',
      ).join('\n');
      await tester.enterText(fields.first, heading);
      await tester.enterText(fields.last, draft);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final list = find
          .descendant(
            of: find.byType(DailyNotesTodoEditorPage),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(0);
      await tester.pumpAndSettle();
      final save = find.descendant(
        of: find.byType(AppBar),
        matching: find.text(t.save),
      );
      await tap(save);
      expect(attempts, 1);
      expect(store.tasks, isEmpty);
      expect(store.pendingOperationCount, 0);
      expect(find.text(t.savedLocally), findsNothing);
      expect(find.text(t.saveFailed).hitTestable(), findsOneWidget);
      expect(find.text('synthetic disk error'), findsNothing);

      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text(t.saveFailed).hitTestable(), findsOneWidget);
      await tap(save);
      expect(find.byType(DailyNotesTodoEditorPage), findsNothing);
      expect(attempts, 2);
      expect(store.tasks.single.title, heading);
      expect(store.tasks.single.body, draft);
      expect(store.tasks.single.dueAt, day);
      expect(store.pendingOperationCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
