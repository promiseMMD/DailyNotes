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
