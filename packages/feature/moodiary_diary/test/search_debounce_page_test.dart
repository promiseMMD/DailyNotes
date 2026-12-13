import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/src/application/search_controller.dart';
import 'package:moodiary_diary/src/presentation/search/search_page.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _SearchSpy extends DiarySearchController {
  final calls = <String>[];

  @override
  DiarySearchState build() => const DiarySearchState();

  @override
  Future<void> search(String text) async {
    calls.add(text);
    state = state.copyWith(query: text);
  }
}

class _FailOneDiarySearch extends DiaryRepository {
  Completer<int>? pendingFirst;
  _FailOneDiarySearch(super.db, {this.failWarmup = false});
  final bool failWarmup;
  final queries = <String>[];

  @override
  Future<void> warmUpSearch() async {
    if (failWarmup) throw StateError('synthetic diary search warm-up failure');
  }

  @override
  Future<int> countSearchDiaries({
    required String query,
    String? categoryId,
    DateTime? start,
    DateTime? end,
  }) async {
    queries.add(query);
    if (!failWarmup && queries.length == 1) {
      if (pendingFirst case final pending?) return pending.future;
      throw StateError('synthetic index read failure');
    }
    return 0;
  }

  @override
  Future<List<DiarySearchHit>> searchDiaries({
    required String query,
    String? categoryId,
    DateTime? start,
    DateTime? end,
    SearchSort sort = SearchSort.relevance,
    int limit = -1,
    int offset = 0,
  }) async => const [];
}

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  Future<_SearchSpy> mount(WidgetTester tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    addTearDown(() async {
      await getIt.reset();
      await db.close();
    });
    MoodiaryKVs.searchHistory.set(['Saved earlier']);
    MoodiaryKVs.searchIndexBackfilled.set(true);
    final spy = _SearchSpy();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [diarySearchControllerProvider.overrideWith(() => spy)],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            home: const DiarySearchPage(),
          ),
        ),
      ),
    );
    await tester.pump();
    return spy;
  }

  testWidgets('narrow large-text diary search history remains usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.en));
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zh));
    final spy = await mount(tester);
    await tester.pumpAndSettle();
    final clearHistory = find.text(l10n.diary.searchHistoryClear);
    expect(clearHistory.hitTestable(), findsOneWidget);
    expect(find.text('Saved earlier').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Saved earlier').hitTestable());
    await tester.pumpAndSettle();
    expect(spy.calls, ['Saved earlier']);
    await tester.tap(find.descendant(
      of: find.byType(AppBar),
      matching: find.byIcon(LucideIcons.x),
    ).hitTestable());
    await tester.pumpAndSettle();
    expect(spy.calls, ['Saved earlier', '']);
    await tester.tap(clearHistory.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(l10n.diary.searchHistoryEmpty), findsOneWidget);
    expect(spy.calls, ['Saved earlier', '']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('diary search works when optional warm-up fails', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _FailOneDiarySearch(db, failWarmup: true);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    getIt.registerSingleton<DiaryRepository>(repository);
    addTearDown(() async {
      await getIt.reset();
      await db.close();
    });
    MoodiaryKVs.searchIndexBackfilled.set(true);
    await tester.pumpWidget(ProviderScope(
      child: TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          home: const DiarySearchPage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'query after warmup');
    await tester.pump(const Duration(milliseconds: 401));
    await tester.pumpAndSettle();
    expect(repository.queries, ['query after warmup']);
    expect(find.text(l10n.diary.searchNoResult), findsOneWidget);
    expect(find.text(l10n.common.loadFailed), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('clearing diary search cancels a pending older keyword', (
    tester,
  ) async {
    final spy = await mount(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Old draft query');
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(LucideIcons.x),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(spy.calls, ['']);
    expect(find.text('Saved earlier'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selecting search history wins over a pending older keyword', (
    tester,
  ) async {
    final spy = await mount(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, 'Old draft query');
    await tester.pump();
    await tester.tap(find.text('Saved earlier'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(tester.widget<TextField>(field).controller!.text, 'Saved earlier');
    expect(spy.calls, ['Saved earlier']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('failed diary search keeps keyword and retries instead of spinning', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _FailOneDiarySearch(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    getIt.registerSingleton<DiaryRepository>(repository);
    addTearDown(() async {
      await getIt.reset();
      await db.close();
    });
    MoodiaryKVs.searchIndexBackfilled.set(true);
    await tester.pumpWidget(ProviderScope(
      child: TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          home: const DiarySearchPage(),
        ),
      ),
    ));
    await tester.pump();
    final field = find.byType(TextField);
    await tester.enterText(field, 'Keep this keyword');
    await tester.pump(const Duration(milliseconds: 401));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.common.loadFailed), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(l10n.diary.searchNoResult), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'Keep this keyword');
    expect(repository.queries, ['Keep this keyword']);
    await tester.tap(find.widgetWithText(TextButton, l10n.common.retry));
    await tester.pumpAndSettle();
    expect(repository.queries, ['Keep this keyword', 'Keep this keyword']);
    expect(find.text(l10n.common.loadFailed), findsNothing);
    expect(find.text(l10n.diary.searchNoResult), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final next in ['New keyword', '']) {
    testWidgets('stale diary failure ignored during debounce before "$next"', (
      tester,
    ) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final lateFirst = Completer<int>();
      final repository = _FailOneDiarySearch(db)..pendingFirst = lateFirst;
      getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
      getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
      getIt.registerSingleton<DiaryRepository>(repository);
      addTearDown(() async {
        await getIt.reset();
        await db.close();
      });
      MoodiaryKVs.searchIndexBackfilled.set(true);
      await tester.pumpWidget(ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            home: const DiarySearchPage(),
          ),
        ),
      ));
      await tester.pump();
      final field = find.byType(TextField);
      await tester.enterText(field, 'Old keyword');
      await tester.pump(const Duration(milliseconds: 401));
      expect(repository.queries, ['Old keyword']);
      await tester.enterText(field, next);
      lateFirst.completeError(StateError('old delayed search error'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(repository.queries, ['Old keyword']);
      expect(find.text(l10n.common.loadFailed), findsNothing);
      await tester.pumpAndSettle(const Duration(milliseconds: 180));
      expect(find.text(l10n.common.loadFailed), findsNothing);
      if (next.isEmpty) {
        expect(repository.queries, ['Old keyword']);
        expect(find.text(l10n.diary.searchHistoryEmpty), findsOneWidget);
      } else {
        expect(repository.queries, ['Old keyword', next]);
        expect(find.text(l10n.diary.searchNoResult), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

}
