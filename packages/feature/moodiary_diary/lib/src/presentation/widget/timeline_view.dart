import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/src/application/diary_filter.dart';
import 'package:moodiary_diary/src/application/diary_selection.dart';
import 'package:moodiary_diary/src/application/timeline_controller.dart';
import 'package:moodiary_diary/src/application/timeline_group.dart';
import 'package:moodiary_diary/src/presentation/widget/diary_layout_viewport.dart';
import 'package:moodiary_diary/src/presentation/widget/diary_list_failure.dart';
import 'package:moodiary_diary/src/presentation/widget/diary_nav.dart';
import 'package:moodiary_diary/src/presentation/widget/diary_tile_frame.dart';
import 'package:moodiary_diary/src/presentation/widget/timeline_tile.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';

class DiaryTimelineView extends ConsumerWidget {
  final DiaryFilter filter;

  final DiarySort sort;

  final DiaryDateLayout? dateLayout;

  const DiaryTimelineView({
    super.key,
    this.filter = const .all(),
    this.sort = .timeDesc,
    this.dateLayout,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = diaryControllerProvider(
      categoryId: filter.categoryId,
      uncategorized: filter.uncategorized,
      ordinaryOnly: true,
    );
    final diaryAsync = ref.watch(provider);
    final selection = ref.watch(diarySelectionProvider);
    final selecting = selection.isNotEmpty;

    return diaryAsync.buildLoading(
      error: (_) => DiaryListFailure(provider: provider),
      data: (diaries) {
        return ListenableBuilder(
          listenable: .merge([
            getIt<SyncPendingTracker>().listenable,
            getIt<SyncDirtyTracker>().listenable,
          ]),
          builder: (context, _) {
            final pending = getIt<SyncPendingTracker>().listenable.value;
            final dirty = getIt<SyncDirtyTracker>().listenable.value;
            Widget body;
            if (diaries.isEmpty) {
              body = Center(child: Text(context.l10n.diary.tabViewEmpty));
            } else {
              final showMonths =
                  dateLayout == null ||
                  dateLayout == DiaryDateLayout.monthHierarchy;
              final showRail =
                  dateLayout == null || dateLayout == DiaryDateLayout.dateRail;
              final monthCounts = !showMonths
                  ? null
                  : ref
                        .watch(
                          timelineMonthCountsProvider(
                            categoryId: filter.categoryId,
                            uncategorized: filter.uncategorized,
                            sort: sort,
                          ),
                        )
                        .value;
              final months = buildTimeline(diaries, sort);
              final flat = [for (final m in months) ...m.entries];
              final selNotifier = ref.read(diarySelectionProvider.notifier);
              var offset = 0;

              final slivers = <Widget>[];
              for (final month in months) {
                final base = offset;
                offset += month.entries.length;
                final header = PinnedHeaderSliver(
                  child: _MonthHeader(
                    month: month.month,
                    count: monthCounts?[month.month],
                  ),
                );
                final list = SliverList.builder(
                  itemCount: month.entries.length,
                  itemBuilder: (context, index) {
                    final flatIndex = base + index;
                    final entry = flat[flatIndex];
                    final diary = entry.diary;
                    final syncState =
                        (pending.updateDiaryIds.contains(diary.id) ||
                            pending.newDiaryIds.contains(diary.id))
                        ? DiaryCardSyncState.syncing
                        : dirty.contains(diary.id)
                        ? DiaryCardSyncState.dirty
                        : DiaryCardSyncState.none;
                    return Consumer(
                      builder: (context, ref, _) {
                        final category = ref.watch(
                          categoryByIdProvider(diary.categoryId),
                        );
                        final place = ref.watch(
                          placeByIdProvider(diary.placeId),
                        );
                        final next = flatIndex == flat.length - 1
                            ? null
                            : flat[flatIndex + 1];
                        final card = DiaryTimelineTile(
                          key: ValueKey(diary.id),
                          diary: diary,
                          stamp: entry.stamp,
                          dayStart: entry.dayStart,
                          showDateRail: showRail,
                          showMonthInRail:
                              dateLayout == DiaryDateLayout.dateRail,
                          breakBefore: entry.breakBefore,
                          breakAfter: next?.breakBefore ?? false,
                          hasAbove: flatIndex > 0,
                          moodBelow: next?.diary.mood,
                          hasBelow: next != null,
                          category: category,
                          place: place,
                          showCategoryLabel: filter.isAll,
                          onCategoryTap:
                              selecting || category == null || !filter.isAll
                              ? null
                              : () => ref
                                    .read(homeDiaryFilterProvider.notifier)
                                    .select(.category(category.id)),
                          syncState: syncState,
                          selecting: selecting,
                          selected: selection.contains(diary.id),
                          onTap: selecting
                              ? () => selNotifier.toggle(diary.id)
                              : () => openDiaryDetail(context, diary),
                          onLongPress: selecting
                              ? null
                              : () => selNotifier.enter(diary.id),
                        );
                        final tile = DiaryLayoutEntry(
                          diaries: diaries,
                          index: flatIndex,
                          child: card,
                        );
                        if (showRail || !entry.dayStart) return tile;
                        return Column(
                          crossAxisAlignment: .stretch,
                          children: [
                            Padding(
                              key: ValueKey((
                                'diary-date-heading',
                                entry.stamp.year,
                                entry.stamp.month,
                                entry.stamp.day,
                              )),
                              padding: const EdgeInsets.only(
                                top: 12,
                                bottom: 4,
                              ),
                              child: Text(
                                MaterialLocalizations.of(context)
                                    .formatFullDate(entry.stamp),
                                style: context
                                    .theme
                                    .typography
                                    .labelLarge
                                    .onSurfaceVariant,
                              ),
                            ),
                            tile,
                          ],
                        );
                      },
                    );
                  },
                );
                slivers.add(
                  showMonths
                      ? SliverMainAxisGroup(slivers: [header, list])
                      : list,
                );
              }
              slivers.add(
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 24 + MediaQuery.paddingOf(context).bottom,
                  ),
                ),
              );

              body = MRefresh(
                onLoadMore: () => ref.read(provider.notifier).loadMore(),
                onRefresh: () => ref.read(provider.notifier).refresh(),
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const .symmetric(horizontal: 14),
                      sliver: SliverMainAxisGroup(slivers: slivers),
                    ),
                  ],
                ),
              );
            }
            final showSummary =
                filter.isAll &&
                (pending.newDiaryIds.isNotEmpty ||
                    pending.updateDiaryIds.isNotEmpty);
            if (!showSummary) return body;
            return Column(
              children: [
                Padding(
                  padding: const .fromLTRB(12, 12, 12, 0),
                  child: SyncPendingSummaryCard(
                    newCount: pending.newDiaryIds.length,
                    updateCount: pending.updateDiaryIds.length,
                    label: (newCount, updateCount) =>
                        context.l10n.sync.pendingSummary(
                          parts: [
                            if (newCount > 0)
                              context.l10n.sync.pendingNew(count: newCount),
                            if (updateCount > 0)
                              context.l10n.sync.pendingUpdate(
                                count: updateCount,
                              ),
                          ].join(' · '),
                        ),
                  ),
                ),
                Expanded(child: body),
              ],
            );
          },
        );
      },
    );
  }
}

class _MonthHeader extends StatelessWidget {
  final DateTime month;
  final int? count;

  const _MonthHeader({required this.month, required this.count});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typo = context.theme.typography;
    return Container(
      key: ValueKey(('diary-month-heading', month.year, month.month)),
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.symmetric(vertical: 4),
      alignment: .centerLeft,
      color: colors.surface,
      child: Row(
        children: [
          Flexible(
            flex: 50,
            child: Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: .center,
              children: [
                Text(
                  TimeFormat.monthTitle(month),
                  style: typo.titleSmall.emphasized.onSurface,
                ),
                if (count != null)
                  Text(
                    context.l10n.diary.timelineMonthCount(count: count!),
                    style: typo.labelSmall.onSurfaceVariant,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Divider(height: 1, color: colors.outlineVariant)),
        ],
      ),
    );
  }
}
