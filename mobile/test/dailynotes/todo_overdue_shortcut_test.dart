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
}
