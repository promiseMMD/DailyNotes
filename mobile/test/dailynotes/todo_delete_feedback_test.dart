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
  testWidgets(
    'failed todo deletion keeps original and names the failed action',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var armed = false;
      var attempts = 0;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (armed && ++attempts == 1)
            throw StateError('synthetic delete error');
        },
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final item = await store.saveTask(
        title: 'Existing task',
        body: 'Do not lose this.',
      );
      final pending = store.pendingOperationCount;
      armed = true;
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
                      builder: (_) =>
                          DailyNotesTodoEditorPage(store: store, task: item),
                    ),
                  ),
                  child: const Text('Open task'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, t.delete),
      );
      await tap(find.text('Open task'));
      await tap(find.byTooltip(t.delete));
      await tap(confirm);
      expect(attempts, 1);
      expect(store.tasks.single.toJson(), item.toJson());
      expect(store.pendingOperationCount, pending);
      expect(find.text(t.saveFailed), findsNothing);
      expect(find.text(t.deleteTodoFailed).hitTestable(), findsOneWidget);
      await tap(find.byTooltip(t.delete));
      await tap(confirm);
      expect(store.tasks, isEmpty);
      expect(store.pendingOperationCount, pending + 1);
      expect(attempts, 2);
      expect(find.byType(DailyNotesTodoEditorPage), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
