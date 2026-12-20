import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/src/application/search_controller.dart';
import 'package:moodiary_models/moodiary_models.dart';

class _FailNextPageRepository extends DiaryRepository {
  _FailNextPageRepository(super.db);

  bool failNextPage = false;
  final attemptedOffsets = <int>[];

  @override
  Future<List<DiarySearchHit>> searchDiaries({
    required String query,
    String? categoryId,
    DateTime? start,
    DateTime? end,
    SearchSort sort = SearchSort.relevance,
    int limit = -1,
    int offset = 0,
  }) async {
    attemptedOffsets.add(offset);
    if (offset > 0 && failNextPage) {
      failNextPage = false;
      throw StateError('synthetic page read failure');
    }
    return super.searchDiaries(
      query: query, categoryId: categoryId, start: start, end: end,
      sort: sort, limit: limit, offset: offset,
    );
  }
}

void main() {
  late MoodiaryDatabase db;
  late ProviderContainer container;
  late _FailNextPageRepository repository;

  setUp(() async {
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    await db.customStatement('PRAGMA foreign_keys = ON');
    repository = _FailNextPageRepository(db);
    await repository.insertDiaries([
      for (var i = 0; i < 40; i++)
        Diary.create(
          title: '第 $i 篇',
          content: '今天吃了一个苹果',
          contentText: '今天吃了一个苹果',
          mood: null,
          imageName: const [],
          audioName: const [],
          videoName: const [],
          tags: const [],
          type: .tiptap,
        ),
    ]);
    getIt.registerSingleton<DiaryRepository>(repository);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await getIt.reset();
    await db.close();
  });

  test('换查询会作废在途的 loadMore，不会把分页卡死', () async {
    final controller = container.read(diarySearchControllerProvider.notifier);
    await controller.search('苹果');
    expect(container.read(diarySearchControllerProvider).totalCount, 40);
    expect(container.read(diarySearchControllerProvider).hasMore, isTrue);

    final pending = controller.loadMore();
    await controller.search('苹果');
    await pending;

    final state = container.read(diarySearchControllerProvider);
    expect(state.isLoadingMore, isFalse, reason: '过期的 loadMore 不清标志');
    expect(state.results, hasLength(30));

    await controller.loadMore();
    expect(
      container.read(diarySearchControllerProvider).results,
      hasLength(40),
    );
  });
  test('return refresh retains loaded hits and skips unchanged visits', () async {
    final subscription = container.listen(diarySearchControllerProvider, (_, _) {});
    addTearDown(subscription.close);
    final controller = container.read(diarySearchControllerProvider.notifier);
    await controller.setSort(.timeAsc);
    await controller.search('苹果');
    await controller.loadMore();
    final before = subscription.read().results;
    expect(before, hasLength(40));
    await controller.refreshIfStale();
    expect(repository.attemptedOffsets, [0, 30]);

    final last = before.last.diary;
    final update = repository.diaryEvents.first;
    await repository.updateADiary(newDiary: last.copyWith(title: '修改后的末篇'));
    await update;
    await controller.refreshIfStale();
    final after = subscription.read();
    expect(after.sort, SearchSort.timeAsc);
    expect(after.results.map((h) => h.diary.id), before.map((h) => h.diary.id));
    expect(after.results.last.diary.title, '修改后的末篇');
    expect(after.hasMore, isFalse);
    await controller.refreshIfStale();
    expect(repository.attemptedOffsets, [0, 30, 0]);
  });

  test('failed next page retains the first page until one manual retry', () async {
    final controller = container.read(diarySearchControllerProvider.notifier);
    await controller.search('苹果');
    final first = container.read(diarySearchControllerProvider).results
        .map((hit) => hit.diary.id).toList();
    expect(first, hasLength(30));
    repository.failNextPage = true;
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    expect(container.read(diarySearchControllerProvider).isLoadingMore, isFalse);
    expect(container.read(diarySearchControllerProvider).results
        .map((hit) => hit.diary.id), first);

    await controller.loadMore();
    expect(repository.attemptedOffsets, [0, 30]);
    await controller.loadMore(retry: true);
    expect(repository.attemptedOffsets, [0, 30, 30]);
    final all = container.read(diarySearchControllerProvider).results
        .map((hit) => hit.diary.id).toList();
    expect(all.take(30), first);
    expect(all.toSet(), hasLength(40));
    expect(controller.loadMoreFailed, isFalse);
  });

}
