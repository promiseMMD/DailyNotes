import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_assistant/src/data/llm_provider_repository.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';


class _IdleSyncRunner implements SyncRunner {
  @override
  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MoodiaryDatabase database;
  late DiaryRepository diaries;

  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  setUp(() {
    database = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    diaries = DiaryRepository(database);
    final secure = MemorySecureKVStorage();
    getIt.registerSingleton<MoodiaryDatabase>(database);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<ISecureKVStorage>(secure);
    getIt.registerSingleton<DiaryRepository>(diaries);
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(database));
    getIt.registerSingleton<PlaceRepository>(PlaceRepository(database));
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    getIt.registerSingleton<SyncPendingTracker>(SyncPendingTracker());
    getIt.registerSingleton<SyncDirtyTracker>(SyncDirtyTracker());
    final sync = _IdleSyncRunner();
    getIt.registerSingleton<SyncRunner>(
      sync,
      dispose: (_) => sync.status.dispose(),
    );
    getIt.registerSingleton<LlmProviderRepository>(
      LlmProviderRepository(database, secure),
    );
    MoodiaryKVs.assistantDisclaimerAccepted.set(true);
  });

  tearDown(() async {
    await getIt.reset();
    await database.close();
  });

  testWidgets('bottom todo lists return to the original tab without writes', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    await seed.saveTask(title: 'Same', listName: 'Home');
    final task = await seed.saveTask(title: 'Same', listName: 'Work');
    final pending = seed.pendingOperationCount;
    seed.dispose();

    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final router = createMobileRouter(navigatorKey: GlobalKey<NavigatorState>());
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp.router(
            routerConfig: router,
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            // ignore: deprecated_member_use
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    final t = l10n.dailynotes;
    final nav = find.byType(MNavBar);
    await tap(find.descendant(of: nav, matching: find.text(t.todosTitle)));
    expect(tester.widget<MNavBar>(nav).selectedIndex, 1);
    for (final index in [0, 1]) {
      if (index == 1) await tap(find.widgetWithText(Tab, t.groupedTodos));
      final tabs = find.byType(TabBar);
      final controller = tester.widget<TabBar>(tabs).controller!;
      expect(controller.index, index);
      await tap(find.byTooltip(l10n.dailynotesNavigation.manageTaskLists));
      await tap(find.text('Work'));
      await tap(find.text('Same'));
      final editor = tester.widget<DailyNotesTodoEditorPage>(
        find.byType(DailyNotesTodoEditorPage),
      );
      expect(editor.task!.id, task.id);
      for (var i = 0; i < 2; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.widget<TabBar>(tabs).controller, same(controller));
      expect(controller.index, index);
      expect(editor.store.pendingOperationCount, pending);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
