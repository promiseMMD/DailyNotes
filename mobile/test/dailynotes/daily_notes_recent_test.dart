import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recent_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/recent_visits.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _Diaries implements DiaryRepository {
  @override
  Stream<DiaryEvent> get diaryEvents => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  test(
    'recent visits retain only typed IDs and deduplicate a reopened record',
    () {
      final storage = MemoryKVStorage();
      final history = RecentVisits(storage);
      final yesterday = DateTime(2026, 11, 30, 12);
      final today = DateTime(2026, 12, 1, 12);
      history.record(RecentRecordKind.diary, 'same-id', at: yesterday);
      history.record(RecentRecordKind.note, 'same-id', at: yesterday);
      history.record(RecentRecordKind.note, 'same-id', at: today);
      final reopened = RecentVisits(storage).read();
      expect(reopened.map((visit) => visit.kind), [
        RecentRecordKind.note,
        RecentRecordKind.diary,
      ]);
      expect(reopened.first.at, today.toUtc());
    },
  );

  testWidgets(
    'recent history opens the original task and omits deleted records',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      final history = RecentVisits(getIt<IKVStorage>());
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final task = await tester.runAsync(() async {
        await store.open();
        final note = await store.saveNote(title: 'Original note', body: 'Body');
        final deleted = await store.saveTask(title: 'Deleted task');
        await store.deleteTask(deleted.id);
        history.record(
          RecentRecordKind.note,
          note.id,
          at: DateTime(2026, 11, 30, 12),
        );
        history.record(RecentRecordKind.task, deleted.id);
        return store.saveTask(title: 'Original task');
      });
      history.record(RecentRecordKind.task, task!.id);
      final pending = store.pendingOperationCount;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesRecentPage(
              store: store,
              diaries: _Diaries(),
              history: history,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Original note'), findsOneWidget);
      expect(find.text('Deleted task'), findsNothing);
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(ListView)),
      );
      expect(
        find.text(dates.formatFullDate(DateTime(2026, 11, 30))),
        findsOneWidget,
      );
      await tester.tap(find.text('Original task'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DailyNotesTodoEditorPage>(
              find.byType(DailyNotesTodoEditorPage),
            )
            .task
            ?.id,
        task.id,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Original task'), findsOneWidget);
      expect(
        history.read().where((visit) => visit.id == task.id),
        hasLength(1),
      );
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
