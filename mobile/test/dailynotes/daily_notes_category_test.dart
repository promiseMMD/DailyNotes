import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_category_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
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

  Future<void> mount(WidgetTester tester, DailyNotesStore store) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesCategoryPage(store: store),
        ),
      ),
    );
  }

  testWidgets('DN-327 vanished list rejects creation and keeps the draft', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      await db.close();
    });
    await store.open();
    final task = await store.saveTask(title: 'Plans', listName: 'Travel');
    await mount(tester, store);
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.text(l10n.dailynotesNavigation.manageTaskLists));
    await tap(find.byKey(const ValueKey(('open-task-list', 'Travel'))));
    await tap(find.text(l10n.dailynotes.newTodo));
    await tester.enterText(find.byType(TextField).first, 'Keep draft');
    await store.saveTask(id: task.id, title: task.title, listName: 'Work');
    final pending = store.pendingOperationCount;
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(TextButton, l10n.dailynotes.save));
    expect(find.text(l10n.dailynotes.saveFailed), findsOneWidget);
    expect(find.text('Keep draft'), findsOneWidget);
    expect(store.pendingOperationCount, pending);
    expect(store.tasks.single.id, task.id);
    expect(store.tasks.single.listName, 'Work');
  });

  for (final moved in [false, true]) {
    testWidgets('DN-327 rechecks list membership (moved=$moved)', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        store.dispose();
        await db.close();
      });
      await store.open();
      final task = await store.saveTask(
        title: 'Plan',
        body: 'Original details',
        listName: 'Work',
      );
      await store.saveTask(title: 'Stay here', listName: 'Work');
      await store.saveTask(title: task.title, listName: 'Home');
      await store.saveTask(title: 'Another task', listName: 'Travel');
      await mount(tester, store);
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(l10n.dailynotesNavigation.manageTaskLists);
      await tap('Work');
      expect(find.text(task.title), findsOneWidget);
      // Commit a change while the previous list row is still on screen.
      final latest = await store.saveTask(
        id: task.id,
        title: task.title,
        body: 'Updated details',
        listName: moved ? 'Travel' : 'Work',
      );
      final pending = store.pendingOperationCount;
      await tap(task.title);
      final page = find.byType(DailyNotesTodoEditorPage);
      if (moved) {
        expect(page, findsNothing);
        expect(find.text('Stay here'), findsOneWidget);
        expect(find.text(task.title), findsNothing);
        await tap('Travel');
        await tap(task.title);
      }
      final editor = tester.widget<DailyNotesTodoEditorPage>(page);
      expect(editor.task!.id, task.id);
      expect(editor.task!.listName, latest.listName);
      expect(editor.task!.body, latest.body);
      expect(find.text(latest.body), findsOneWidget);
      expect(find.text(task.body), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(DailyNotesTaskListsPage), findsOneWidget);
      expect(find.text(task.title).hitTestable(), findsOneWidget);
      expect(store.pendingOperationCount, pending);
    });
  }

  testWidgets(
    'category sections use the actual folder, topic and task records',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final task = await tester.runAsync(() async {
        await store.open();
        final folder = await store.createFolder('Real folder');
        await store.createFolder('Child folder', parentId: folder.id);
        final topic = await store.createTopic('Real topic');
        await store.createTopic('Child topic', parentId: topic.id);
        return store.saveTask(title: 'Original task', listName: 'Trip list');
      });
      final pending = store.pendingOperationCount;
      await mount(tester, store);
      final t = l10n.dailynotesNavigation;
      expect(find.text(t.manageDiaryCategories), findsOneWidget);

      await tester.tap(find.text(t.manageNoteFolders));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Real folder'));
      await tester.pumpAndSettle();
      expect(find.text('Child folder'), findsOneWidget);
      expect(find.byTooltip(l10n.dailynotes.folderMore), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text(t.topics));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Real topic'));
      await tester.pumpAndSettle();
      expect(find.text('Child topic'), findsOneWidget);
      expect(find.byTooltip(l10n.dailynotes.newSubtopic), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Child topic'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Child topic'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Real topic'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Child topic'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Real topic'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text(t.manageTaskLists));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trip list'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Original task'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DailyNotesTodoEditorPage>(
              find.byType(DailyNotesTodoEditorPage),
            )
            .task
            ?.id,
        task!.id,
      );
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
