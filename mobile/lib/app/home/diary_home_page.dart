import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/moodiary_diary.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

import '../dailynotes/data/daily_notes_store.dart';
import '../dailynotes/notes/rich_note_editor_page.dart';
import 'daily_notes_sort_sheet.dart';
import 'diary_long_records.dart';
import 'mod_continuous.dart';
import 'mod_day_home_panel.dart';

class _DiaryListView extends ConsumerStatefulWidget {
  final VoidCallback? onOpenDrawer;
  final DailyNotesStore? store;

  const _DiaryListView({this.onOpenDrawer, this.store});

  @override
  ConsumerState<_DiaryListView> createState() => _DiaryListViewState();
}

class _DiaryListViewState extends ConsumerState<_DiaryListView>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_tabChanged);
  bool _showLongRecords = false;
  bool _movingToRecycle = false;
  DiaryDateLayout? _dateLayout;

  void _tabChanged() {
    final showLongRecords = _tabs.index == 1;
    if (showLongRecords != _showLongRecords) {
      setState(() => _showLongRecords = showLongRecords);
    }
  }

  @override
  void initState() {
    super.initState();
    MoodiaryKVs.homeViewMode.getNotifier().addListener(_legacyViewChanged);
  }

  void _legacyViewChanged() {
    if (_dateLayout != null) setState(() => _dateLayout = null);
  }

  @override
  void dispose() {
    MoodiaryKVs.homeViewMode.getNotifier().removeListener(_legacyViewChanged);
    _tabs.dispose();
    super.dispose();
  }

  Widget _buildDiaryView(DiaryFilter filter) {
    return ValueListenableBuilder(
      valueListenable: MoodiaryKVs.homeViewMode.getNotifier(),
      builder: (context, viewMode, _) {
        return ValueListenableBuilder(
          valueListenable: MoodiaryKVs.homeSortMode.getNotifier(),
          builder: (context, sortMode, _) {
            final viewModeType = ViewModeType.getType(viewMode);
            final sort = DiarySort.getType(sortMode);
            return AnimatedSwitcher(
              duration: Durations.short3,
              child: DiaryLayoutViewport(
                key: ValueKey((viewMode, sortMode, filter)),
                layout: _dateLayout,
                child: switch ((_dateLayout, viewModeType)) {
                  (final layout?, _) => DiaryTimelineView(
                    filter: filter,
                    sort: sort,
                    dateLayout: layout,
                  ),
                  (null, .timeline) => DiaryTimelineView(
                    filter: filter,
                    sort: sort,
                  ),
                  (null, .feed) => DiaryFeedView(filter: filter, sort: sort),
                },
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = ref.watch(diarySelectionProvider);
    final selecting = selection.isNotEmpty;
    final filter = ref.watch(homeDiaryFilterProvider);

    // Keep editor metadata warm while the home route remains mounted.
    ref.listen(orderedPlacesProvider, (_, _) {});
    ref.listen(secretKvProvider(MoodiarySecureKVs.qweatherKey), (_, _) {});

    ref.listen(orderedCategoriesProvider, (_, next) {
      final id = ref.read(homeDiaryFilterProvider).categoryId;
      final categories = next.value;
      if (id == null || categories == null) return;
      if (!categories.any((c) => c.id == id)) {
        ref.read(homeDiaryFilterProvider.notifier).reset();
        ref.read(diarySelectionProvider.notifier).clear();
        toast.info(message: context.l10n.app.categoryDeletedReset);
      }
    });

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(diarySelectionProvider.notifier).clear();
      },
      child: Scaffold(
        appBar: selecting
            ? _selectionAppBar(context, selection.length)
            : _normalAppBar(context, filter),
        body: DiaryLongRecords(
          showAll: _showLongRecords && !selecting,
          selecting: selecting,
          home: _buildDiaryView(filter),
          store: widget.store,
        ),
      ),
    );
  }

  PreferredSizeWidget _selectionAppBar(BuildContext context, int count) {
    return AppBar(
      leading: IconButton(
        tooltip: context.l10n.common.cancel,
        icon: const Icon(LucideIcons.x),
        onPressed: () => ref.read(diarySelectionProvider.notifier).clear(),
      ),
      title: Text(context.l10n.app.homeSelected(count: count)),
      actions: [
        IconButton(
          tooltip: context.l10n.common.delete,
          icon: const Icon(LucideIcons.trash2),
          onPressed: count == 0 || _movingToRecycle ? null : _deleteSelected,
        ),
      ],
    );
  }

  PreferredSizeWidget _normalAppBar(BuildContext context, DiaryFilter filter) {
    final store = widget.store;
    final tabs = TabBar(
      controller: _tabs,
      tabs: [
        Tab(text: context.l10n.dailynotes.diaryHomeTab),
        Tab(text: context.l10n.dailynotes.diaryLongRecords),
      ],
    );
    // Reserve space for the drawer, four actions and the filter chevron.
    const toolbarControls = 52 + 4 * kMinInteractiveDimension + 16;
    final separateFilter =
        !_showLongRecords &&
        !filter.isAll &&
        MediaQuery.sizeOf(context).width <
            toolbarControls + MediaQuery.textScalerOf(context).scale(14) * 6;
    final filterButton = Tooltip(
      message: context.l10n.dailynotesNavigation.categoryFilter,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: () => CategoryDrawer.showFilter(context),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: _FilterTitle(filter: filter, inline: separateFilter),
              ),
              const Icon(LucideIcons.chevronDown, size: 16),
            ],
          ),
        ),
      ),
    );
    return AppBar(
      leadingWidth: 52,
      leading: ValueListenableBuilder(
        valueListenable: getIt<SyncPendingTracker>().listenable,
        builder: (context, pending, _) => IconButton(
          tooltip: context.l10n.diary.allCategories,
          onPressed: widget.onOpenDrawer,
          icon: Badge(
            isLabelVisible: pending.newCategoryIds.isNotEmpty,
            smallSize: 7,
            child: const Icon(LucideIcons.menu),
          ),
        ),
      ),
      titleSpacing: 0,
      title: _showLongRecords || separateFilter
          ? const _FilterTitle(filter: DiaryFilter.all())
          : filterButton,
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(
          tabs.preferredSize.height + (separateFilter ? kToolbarHeight : 0),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (separateFilter)
              SizedBox(
                height: kToolbarHeight,
                child: Center(child: filterButton),
              ),
            Row(
              children: [
                Expanded(child: tabs),
                if (!_showLongRecords && store != null)
                  _newNoteShortcut(context, store),
              ],
            ),
          ],
        ),
      ),
      actions: [
        IconButton(
          tooltip: '常用日记与长期记录',
          icon: const Icon(LucideIcons.pin),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ModHubPage(
                store: widget.store,
                dailyRecords: ModDayHomePanel(archiveStore: widget.store),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: context.l10n.diary.search,
          icon: const Icon(LucideIcons.search),
          onPressed: () => const DiarySearchRoute().push(context),
        ),
        const SyncStatusButton(),
        if (!_showLongRecords)
          IconButton(
            tooltip: context.l10n.diary.sortTitle,
            icon: const Icon(LucideIcons.arrowDownUp),
            onPressed: () => showDailyNotesDiarySort(
              context,
              currentLayout: _dateLayout,
              onLayout: (layout) => setState(() => _dateLayout = layout),
            ),
          ),
      ],
    );
  }

  Widget _newNoteShortcut(BuildContext context, DailyNotesStore store) {
    final label = context.l10n.dailynotes.newNote;
    Future<void> open() async {
      // Diary home has no selected note folder or knowledge topic.
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RichNoteEditorPage(store: store),
        ),
      );
    }

    const icon = Icon(LucideIcons.filePen, size: 18);
    if (MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 17) {
      return IconButton(tooltip: label, onPressed: open, icon: icon);
    }
    return Tooltip(
      message: label,
      child: TextButton.icon(onPressed: open, icon: icon, label: Text(label)),
    );
  }

  Future<void> _deleteSelected() async {
    final ids = ref.read(diarySelectionProvider);
    if (ids.isEmpty || _movingToRecycle) return;
    setState(() => _movingToRecycle = true);
    try {
      final t = context.l10n;
      final confirmed = await MAlert.confirm(
        context,
        title: t.app.homeDeleteTitle,
        message: t.app.homeDeleteMessage(count: ids.length),
        confirmLabel: t.common.delete,
        isDestructive: true,
      );
      if (!confirmed || !mounted) return;
      final filter = ref.read(homeDiaryFilterProvider);
      final moved = await ref
          .read(
            diaryControllerProvider(
              categoryId: filter.categoryId,
              uncategorized: filter.uncategorized,
              ordinaryOnly: true,
            ).notifier,
          )
          .softDeleteByIds(ids);
      if (!mounted) return;
      ref.read(diarySelectionProvider.notifier).removeAll(moved);
      final remaining = ids.length - moved.length;
      final message = remaining == 0
          ? t.app.homeMovedToRecycle(count: moved.length)
          : t.app.homeRecyclePartial(moved: moved.length, remaining: remaining);
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _movingToRecycle = false);
    }
  }
}

class _FilterTitle extends ConsumerWidget {
  final DiaryFilter filter;

  final bool inline;

  const _FilterTitle({required this.filter, this.inline = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.theme.colors;
    final counts = filter.isAll
        ? null
        : ref.watch(ordinaryDiaryCategoryCountsProvider).value;
    final category = filter.categoryId == null
        ? null
        : ref.watch(categoryByIdProvider(filter.categoryId));

    final (String label, Color? dot, int? count) = switch (filter) {
      _ when filter.isAll => (context.l10n.common.appName, null, null),
      _ when filter.uncategorized => (
        context.l10n.diary.categoryNoCategory,
        null,
        counts?.uncategorized,
      ),
      _ => (
        category?.categoryName ?? context.l10n.common.appName,
        category == null
            ? null
            : categoryColorOf(colorValue: category.color, id: category.id),
        counts == null ? null : counts.byCategory[filter.categoryId] ?? 0,
      ),
    };

    final name = Text(
      label,
      maxLines: 1,
      overflow: .ellipsis,
      style: count == null ? null : context.theme.typography.titleSmall.onSurface,
    );
    final total = count == null
        ? null
        : Text(
            context.l10n.diary.searchResult(count: count),
            maxLines: 1,
            overflow: .ellipsis,
            style: context.theme.typography.labelSmall.onSurfaceVariant,
          );

    return Row(
      mainAxisSize: .min,
      children: [
        if (dot != null) ...[
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: .circle),
          ),
          const SizedBox(width: 8),
        ] else if (filter.uncategorized) ...[
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: .circle,
              border: .all(color: scheme.outline, width: 1.4),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (inline) ...[
          Flexible(child: name),
          if (total != null) ...[
            const SizedBox(width: 8),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: total)),
          ],
        ] else
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [name, if (total != null) Flexible(child: total)],
            ),
          ),
      ],
    );
  }
}

class DiaryHomePage extends StatelessWidget {
  final VoidCallback? onOpenDrawer;
  final DailyNotesStore? store;

  const DiaryHomePage({super.key, this.onOpenDrawer, this.store});

  @override
  Widget build(BuildContext context) {
    return _DiaryListView(onOpenDrawer: onOpenDrawer, store: store);
  }
}
