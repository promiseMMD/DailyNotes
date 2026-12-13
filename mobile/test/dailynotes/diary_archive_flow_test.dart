import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_archive_page.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Diary _entry(String title, {String? categoryId, List<String> tags = const []}) {
  final document = af.Document(
    root: af.pageNode(children: [af.paragraphNode(text: 'Original content')]),
  );
  final result = Diary.empty(type: DiaryType.tiptap).copyWith(
    title: title,
    categoryId: categoryId,
    content: DailyNotesDocumentEnvelope.encode(document),
    tags: tags,
  );
  document.dispose();
  return result;
}

class _RetryArchiveRepository extends DiaryRepository {
  _RetryArchiveRepository(super.db);
  final retry = Completer<List<Diary>>();
  int reads = 0;

  @override
  Future<List<Diary>> getDiaryByCategory({
    String? categoryId,
    bool uncategorized = false,
    int? offset,
    int? limit,
    DiarySort sort = .timeDesc,
    bool? archived,
  }) async {
    if (++reads == 1) throw StateError('synthetic archive read failure');
    return retry.future;
  }
}

void main() {
  setUp(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDown(() => getIt.reset());

  test(
    'archive query filters before pagination and writes only local metadata',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DiaryRepository(db);
      final unarchived = _entry('Visible old diary')
          .copyWith(time: DateTime.utc(2024));
      final archived = [for (var i = 0; i < 31; i++) _entry('Archived $i')];
      final topic = _entry('Long record', tags: ['__moodiary_mod_topic_v1']);
      await repo.insertDiaries([unarchived, ...archived, topic], index: .skip);

      final events = <DiaryEvent>[];
      final subscription = repo.diaryEvents.listen(events.add);
      addTearDown(subscription.cancel);
      final original = await repo.getDiaryByBusinessId(archived.first.id);
      for (final diary in archived) {
        await repo.setDiaryArchived(diary.id, archived: true);
      }
      await repo.setDiaryArchived(archived.first.id, archived: true);
      expect(
        (await repo.getDiaryByCategory(
          archived: false,
          limit: 30,
        )).map((diary) => diary.id),
        [unarchived.id],
      );
      expect((await repo.diaryCountByMonth(archived: false)).values, [1]);
      expect(
        await DiaryRepository(db).getDiaryByCategory(archived: true),
        hasLength(31),
      );
      expect(await repo.getDiaryByBusinessId(archived.first.id), original);
      await expectLater(
        repo.setDiaryArchived(topic.id, archived: true),
        throwsStateError,
      );
      await db.customStatement('''
      CREATE TRIGGER reject_unarchive BEFORE DELETE ON local_diary_archive
      BEGIN SELECT RAISE(ABORT, 'test archive write failure'); END
    ''');
      await expectLater(
        repo.setDiaryArchived(archived.first.id, archived: false),
        throwsA(anything),
      );
      expect(await repo.isDiaryArchived(archived.first.id), isTrue);
      expect(events, isEmpty);
    },
  );

  testWidgets('archived diary retry is single-flight while reading', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _RetryArchiveRepository(db);
    final store = DailyNotesStore(db);
    await store.open();
    final before = store.pendingOperationCount;
    getIt.registerSingleton<DiaryRepository>(repository);
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    addTearDown(db.close);
    addTearDown(store.dispose);
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesArchivePage(store: store),
      ),
    ));
    await tester.pumpAndSettle();
    final t = l10n;
    await tester.tap(find.widgetWithText(Tab, t.dailynotesNavigation.archiveDiary));
    await tester.pumpAndSettle();
    expect(repository.reads, 1);
    expect(find.text(t.dailynotesNavigation.archiveLoadFailed), findsOneWidget);
    final retry = find.widgetWithText(TextButton, t.dailynotes.retry);
    final position = tester.getCenter(retry);
    await tester.tapAt(position);
    await tester.tapAt(position);
    await tester.pump();
    expect(repository.reads, 2, reason: 'Retry must not issue another read while pending');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final diary = _entry('Recovered archived diary');
    repository.retry.complete([diary]);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('archive-diary-${diary.id}')), findsOneWidget);
    expect(find.text(t.dailynotesNavigation.archiveLoadFailed), findsNothing);
    expect(store.pendingOperationCount, before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('archive and reopen the same diary in its original category', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repo = DiaryRepository(db);
    final categories = CategoryRepository(db);
    final store = DailyNotesStore(db);
    getIt.registerSingleton<DiaryRepository>(repo);
    getIt.registerSingleton<CategoryRepository>(categories);
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    addTearDown(db.close);
    addTearDown(store.dispose);
    final category = Category.create(categoryName: 'Original category');
    final diary = _entry(
      'Diary to archive',
      categoryId: category.id,
      tags: ['Original tag'],
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                final visible = ref
                    .watch(diaryControllerProvider(ordinaryOnly: true))
                    .value;
                final categoryCounts = ref
                    .watch(ordinaryDiaryCategoryCountsProvider)
                    .value;
                return Column(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => DailyNotesArchivePage(store: store),
                        ),
                      ),
                      child: const Text('Open archive'),
                    ),
                    if (visible?.isEmpty == true)
                      const Text('No active diaries'),
                    if (categoryCounts != null)
                      Text(
                        'Visible category count ${categoryCounts.byCategory[category.id] ?? 0}',
                      ),
                    for (final entry in visible ?? const <Diary>[])
                      TextButton(
                        onPressed: () =>
                            DiaryRoute(diaryId: entry.id).push(context),
                        child: Text(entry.title),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        buildMobileRoutes().whereType<GoRoute>().singleWhere(
          (route) => route.path == DiaryRoute.path,
        ),
      ],
    );
    addTearDown(router.dispose);

    Future<void> waitFor(Finder finder) async {
      for (var attempt = 0; attempt < 50; attempt++) {
        await tester.pump(const Duration(milliseconds: 80));
        if (finder.evaluate().isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(finder, findsOneWidget);
    }

    final archiveOption = find.byKey(const ValueKey('diary-document-archive'));
    final menu = find.byKey(const ValueKey('diary-document-more'));
    Future<void> toggleArchive({required bool archived}) async {
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await waitFor(
        find.text(
          archived
              ? l10n.dailynotes.archiveNote
              : l10n.dailynotes.unarchiveNote,
        ),
      );
      await tester.pumpAndSettle();
      final changed = repo.diaryArchiveChanges.first.timeout(
        const Duration(seconds: 2),
      );
      await tester.tap(archiveOption);
      await tester.pumpAndSettle();
      await changed;
      expect(await repo.isDiaryArchived(diary.id), archived);
      await waitFor(
        find.text(
          archived
              ? l10n.dailynotes.archiveSucceeded
              : l10n.dailynotes.unarchiveSucceeded,
        ),
      );
    }

    await tester.runAsync(() async {
      await store.open();
      await categories.insertACategory(category);
      await repo.insertDiaries([diary], index: .skip);
      final original = await repo.getDiaryByBusinessId(diary.id);
      await tester.pumpWidget(
        ProviderScope(
          child: TranslationProvider(
            child: MaterialApp.router(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                af.AppFlowyEditorLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              builder: (_, child) =>
                  // ignore: deprecated_member_use
                  MaterialUiCompatibilityBridge(child: child!),
              routerConfig: router,
            ),
          ),
        ),
      );
      await waitFor(find.text(diary.title));
      await waitFor(find.text('Visible category count 1'));
      await tester.tap(find.text(diary.title));
      await waitFor(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await waitFor(find.text(l10n.dailynotes.archiveNote));
      expect(
        tester.widget<SimpleDialogOption>(archiveOption).onPressed,
        isNull,
      );
      router.pop();
      await tester.pumpAndSettle();
      await toggleArchive(archived: true);
      expect(find.byType(RichDiaryPage), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.common.close));
      await waitFor(find.text('No active diaries'));
      await waitFor(find.text('Visible category count 0'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, diary.title), findsNothing);
      await tester.tap(find.text('Open archive'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(Tab, l10n.dailynotesNavigation.archiveDiary),
      );
      final archived = find.byKey(ValueKey('archive-diary-${diary.id}'));
      await waitFor(archived);
      await tester.pumpAndSettle();
      expect(find.textContaining('Original category'), findsOneWidget);
      expect(find.textContaining('Original tag'), findsOneWidget);
      await tester.tap(archived);
      await waitFor(menu);
      await tester.pumpAndSettle();
      await toggleArchive(archived: false);
      expect(find.byType(RichDiaryPage), findsOneWidget);
      expect(await repo.getDiaryByBusinessId(diary.id), original);
      await tester.tap(find.byTooltip(l10n.common.close));
      await waitFor(find.text(l10n.dailynotesNavigation.archiveDiaryEmpty));
      await tester.pumpAndSettle();
      expect(archived, findsNothing);
      router.pop();
      await waitFor(find.text(diary.title));
      await waitFor(find.text('Visible category count 1'));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
