import 'package:fast_image/fast_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../widget/diary_entry_tile.dart';
import '../widget/today_glyph.dart';

const double _kCellAspect = 46 / 54;
const double _kCellGap = 3;
const double _kGridPadding = 8;
const double _kCompactCalendarWidth = 360;
const double _kDayPanelSpace = 160;

// 恒定六行，翻月时下半屏不跳动
const int _kGridRows = 6;

double _monthGridHeight(double width) {
  final cell = (width - _kGridPadding * 2 - _kCellGap * 6) / 7;
  return cell / _kCellAspect * _kGridRows + _kCellGap * (_kGridRows - 1) + 8;
}

// 锚页：往前 6000 个周期，往后不设界
const int _kAnchorPage = 6000;
const int _kYearAnchorPage = 6000;

// 系统字号放大时日期与篇数互顶，故封顶
const double _kCellMaxTextScale = 1.15;

const double _kHeaderHeight = 18;

// 年视图：达到该宽度切 4 列，否则 3 列
const double _kYearWideWidth = 600;

// 上下滑切换月/年视图的速度阈值（px/s）
const double _kScopeSwipeVelocity = 300;

// 年视图迷你月内部行高下限
const double _kMiniWeekdayHeight = 12;
const double _kMiniDayHeight = 13;

enum _Scope { month, year }

@visibleForTesting
({int leading, int days}) monthGeometry(DateTime month) => (
  leading: DateTime(month.year, month.month).weekday % 7,
  // 下个月第 0 天 = 本月最后一天
  days: DateTime(month.year, month.month + 1, 0).day,
);

// Dart 的 % 不是数学取模，负数月份用手写表达式会差一年
@visibleForTesting
DateTime monthForPage(DateTime anchorMonth, int page) =>
    DateTime(anchorMonth.year, anchorMonth.month + page - _kAnchorPage);

@visibleForTesting
int pageForMonth(DateTime anchorMonth, DateTime month) =>
    _kAnchorPage +
    (month.year - anchorMonth.year) * 12 +
    (month.month - anchorMonth.month);

@visibleForTesting
DateTime yearForPage(int anchorYear, int page) =>
    DateTime(anchorYear + page - _kYearAnchorPage);

@visibleForTesting
int pageForYear(int anchorYear, int year) =>
    _kYearAnchorPage + year - anchorYear;

class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({
    super.key,
    this.daySupplement,
    this.activeOrdinaryIndex,
    this.scheduledTaskCounts = const {},
  });

  /// Only the DailyNotes overview restricts the index and taps to active
  /// ordinary diaries. Its provider already watches changes while offstage.
  final FutureProvider<Map<DateTime, DayWriting>>? activeOrdinaryIndex;

  /// Optional app content for the selected day, inside the journal list.
  final Widget Function(BuildContext context, DateTime day)? daySupplement;
  final Map<DateTime, int> scheduledTaskCounts;

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> with RouteAware {
  _Scope _scope = _Scope.month;

  // 所有视图共享的“当前日期”，切换视图时从这里推导落点
  late DateTime _current = _today();

  // 仅用于标题/统计的“当前展示周期”镜像
  late DateTime _month = _monthOf(_current);
  late int _year = _current.year;

  Future<_DayResult>? _dayEntries;
  Map<String, Diary?> _resolved = {};
  DateTime? _indexedDate;
  int _dayRead = 0;
  DayWriting? _indexedDay;
  DashboardStats? _staleIndex;

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static DateTime _monthOf(DateTime d) => DateTime(d.year, d.month);

  late final DateTime _anchorMonth = _monthOf(_today());
  late final int _anchorYear = _today().year;

  late PageController _pageCtl = PageController(initialPage: _kAnchorPage);
  final _monthPagerKey = GlobalKey();

  bool _pendingToday = false;

  DateTime _monthForPage(int page) => monthForPage(_anchorMonth, page);

  int _pageForMonth(DateTime month) => pageForMonth(_anchorMonth, month);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) moodiaryRouteObserver.subscribe(this, route);
  }

  @override
  void didPopNext() async {
    if (widget.activeOrdinaryIndex != null) return;
    final previous = ref.read(dashboardControllerProvider).value;
    try {
      await ref.read(dashboardControllerProvider.notifier).refreshIfStale();
    } catch (_) {
      // refreshIfStale leaves the old snapshot in the provider on failure.
      // Don't offer its pre-edit titles or rows, or hide a newer result.
      if (!mounted ||
          previous == null ||
          !identical(previous, ref.read(dashboardControllerProvider).value)) {
        return;
      }
      setState(() => _staleIndex = previous);
    }
  }

  Map<DateTime, DayWriting>? _currentDays({required bool watch}) {
    final index = widget.activeOrdinaryIndex;
    if (index != null) {
      final result = watch ? ref.watch(index) : ref.read(index);
      // Riverpod retains the last value during refresh and on error.
      return result.isLoading || result.hasError ? null : result.value;
    }
    return _days(
      watch ? ref.watch(dashboardControllerProvider) : ref.read(dashboardControllerProvider),
    );
  }

  Map<DateTime, DayWriting>? _days(AsyncValue<DashboardStats> dashboard) {
    if (dashboard.hasError || identical(dashboard.value, _staleIndex)) {
      return null;
    }
    return dashboard.value?.byDay;
  }

  @override
  void dispose() {
    moodiaryRouteObserver.unsubscribe(this);
    _pageCtl.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    _pageCtl.animateToPage(
      page,
      duration: Durations.medium4,
      curve: Easing.emphasizedDecelerate,
    );
  }

  void _onPageChanged(int page) {
    setState(() {
      switch (_scope) {
        case _Scope.month:
          _month = _monthForPage(page);
        case _Scope.year:
          _year = yearForPage(_anchorYear, page).year;
      }
    });
  }

  void _onSettled() {
    final target = _pendingToday ? _today() : _pickDayIn(_month);
    _pendingToday = false;
    if (target == _current) return;
    setState(() => _current = target);
  }

  void _backToToday() {
    final today = _today();
    if (_scope == _Scope.year) {
      setState(() {
        _current = today;
        _month = _monthOf(today);
      });
      _goToPage(pageForYear(_anchorYear, today.year));
      return;
    }
    _pendingToday = true;
    final page = _pageForMonth(_monthOf(today));
    _goToPage(page);
    if (_pageCtl.hasClients && _pageCtl.page?.round() == page) {
      _onSettled();
    }
  }

  void _toggleYearScope() {
    _setScope(_scope == _Scope.year ? _Scope.month : _Scope.year);
  }

  // 左右滑翻页由 pager 处理，这里只接上下滑
  void _setScope(_Scope scope) {
    if (scope == _scope) return;
    switch (scope) {
      case _Scope.month:
        if (_scope == _Scope.year) {
          // 年 → 月：保留月份，年份跟随浏览位置
          _month = DateTime(_year, _month.month);
          final days = monthGeometry(_month).days;
          _current = DateTime(
            _month.year,
            _month.month,
            _current.day.clamp(1, days),
          );
        } else {
          _month = _monthOf(_current);
        }
      case _Scope.year:
        _year = _current.year;
    }
    final old = _pageCtl;
    _scope = scope;
    _pageCtl = PageController(initialPage: _pageForScope(scope));
    old.dispose();
    HapticFeedback.selectionClick();
    setState(() {});
  }

  int _pageForScope(_Scope scope) => switch (scope) {
    _Scope.month => _pageForMonth(_month),
    _Scope.year => pageForYear(_anchorYear, _year),
  };

  DateTime _periodForPage(int page) => switch (_scope) {
    _Scope.month => monthForPage(_anchorMonth, page),
    _Scope.year => yearForPage(_anchorYear, page),
  };

  void _onVerticalDragEnd(DragEndDetails details) {
    final v = details.velocity.pixelsPerSecond.dy;
    if (v > _kScopeSwipeVelocity && _scope == _Scope.month) {
      // 下滑：月 → 年
      _setScope(_Scope.year);
    } else if (v < -_kScopeSwipeVelocity && _scope == _Scope.year) {
      // 上滑：年 → 月
      _setScope(_Scope.month);
    }
  }

  DateTime _pickDayIn(DateTime month) {
    final byDay = _currentDays(watch: false);
    final days = monthGeometry(month).days;
    final sameDom = DateTime(
      month.year,
      month.month,
      _current.day.clamp(1, days),
    );
    bool hasRecords(DateTime day) =>
        byDay?.containsKey(day) == true ||
        (widget.scheduledTaskCounts[day] ?? 0) > 0;
    if (hasRecords(sameDom)) return sameDom;
    for (var d = 1; d <= days; d++) {
      final day = DateTime(month.year, month.month, d);
      if (hasRecords(day)) return day;
    }
    return sameDom;
  }

  // 年视图点选月份：进入该月的月视图
  void _openMonth(DateTime month) {
    _month = month;
    _current = _pickDayIn(month);
    _setScope(_Scope.month);
  }

  void _syncDayEntries(DayWriting? writing) {
    final ids = writing?.ids ?? const <String>[];
    // Keep readable siblings during a partial retry. A fresh index, even
    // with the same IDs, must not reuse the previous titles or bodies.
    if (_indexedDate == _current && identical(writing, _indexedDay)) return;
    _indexedDate = _current;
    _indexedDay = writing;
    _dayRead++;
    _resolved = {};
    _dayEntries = _readDay(ids, _resolved);
  }

  Future<_DayResult> _readDay(List<String> ids, Map<String, Diary?> resolved) async {
    final key = _dayRead;
    if (ids.isEmpty) return (key: key, items: const <Diary>[], failed: false);
    final repo = getIt<DiaryRepository>();
    final day = _current;
    var failed = false;
    await Future.wait(ids.map((id) async {
      if (resolved.containsKey(id)) return;
      try {
        if (widget.activeOrdinaryIndex == null) {
          resolved[id] = await repo.getDiaryByBusinessId(id);
        } else {
          final entry = await repo.getActiveOrdinaryDiary(id);
          resolved[id] = _matches(entry, id, day) ? entry : null;
        }
      } catch (_) {
        failed = true;
      }
    }));
    return (key: key, items: ids.map((id) => resolved[id]).whereType<Diary>().toList(), failed: failed);
  }

  static bool _matches(Diary? entry, String id, DateTime day) =>
      entry != null && entry.show && entry.id == id &&
      DateUtils.isSameDay(entry.time.toLocal(), day);

  bool _opening = false;

  Future<void> _openOrdinary(Diary shown, DateTime day, int read) async {
    final index = widget.activeOrdinaryIndex;
    if (_opening || index == null || read != _dayRead || day != _current) return;
    _opening = true;
    try {
      final entry = await getIt<DiaryRepository>().getActiveOrdinaryDiary(shown.id);
      if (!mounted ||
          read != _dayRead ||
          day != _current ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final entries = _currentDays(watch: false)?[day];
      if (entries == null || !entries.ids.contains(shown.id)) return;
      if (!_matches(entry, shown.id, day)) {
        ref.invalidate(index);
        return;
      }
      await DiaryRoute(diaryId: shown.id).push<void>(context);
    } catch (_) {
      if (mounted && read == _dayRead && day == _current) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotesNavigation.calendarDiaryReadFailed)),
        );
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final byDay = _currentDays(watch: true);
    if (byDay != null) {
      _staleIndex = null;
      _syncDayEntries(byDay[_current]);
    }

    final count = _periodCount(byDay);

    // Leave room for a second line when the count no longer fits beside the month.
    Widget titlePart(String text, TextStyle style) => ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: kToolbarHeight / 2),
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, style: style)),
    );

    return Scaffold(
      bottomNavigationBar: byDay == null ? _indexStatus() : null,
      appBar: AppBar(
        title: OverflowBar(
          overflowAlignment: OverflowBarAlignment.start,
          children: [
            titlePart(
              _titleText(context),
              theme.typography.titleMedium.emphasized.onSurface,
            ),
            if (count != null)
              titlePart(
                ' [${context.l10n.diary.timelineMonthCount(count: count)}]',
                theme.typography.titleMedium.onSurfaceVariant,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _scope == _Scope.year
                ? context.l10n.diary.calendarMonthView
                : context.l10n.diary.calendarYearView,
            icon: Icon(
              _scope == _Scope.year
                  ? LucideIcons.calendarDays
                  : LucideIcons.layoutGrid,
            ),
            onPressed: _toggleYearScope,
          ),
          IconButton(
            tooltip: context.l10n.diary.calendarBackToToday,
            icon: TodayGlyph(day: _current.day),
            onPressed: _backToToday,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: _scope == _Scope.year
            ? GestureDetector(
                onVerticalDragEnd: _onVerticalDragEnd,
                behavior: .opaque,
                child: _YearPager(
                  controller: _pageCtl,
                  byDay: byDay,
                  today: _today(),
                  yearForPage: (page) => yearForPage(_anchorYear, page).year,
                  onPageChanged: _onPageChanged,
                  onSelectMonth: _openMonth,
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  // The list uses the user's text size even when grid labels
                  // are capped. Keep enough space to reach a whole entry.
                  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                  final scrollTogether = _monthGridHeight(width) +
                          _kDayPanelSpace * (scale > 1 ? scale : 1) >
                      constraints.maxHeight;
                  final calendar = Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: scrollTogether
                            ? _kCompactCalendarWidth
                            : double.infinity,
                      ),
                      child: Column(
                        children: [
                          const _WeekdayHeader(),
                          GestureDetector(
                            onVerticalDragEnd: scrollTogether
                                ? null
                                : _onVerticalDragEnd,
                            behavior: .opaque,
                            child: _PeriodPager(
                              key: _monthPagerKey,
                              controller: _pageCtl,
                              periodForPage: _periodForPage,
                              onPageChanged: _onPageChanged,
                              onSettled: _onSettled,
                              pageBuilder: _buildPeriodPage,
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                      ),
                    ),
                  );
                  final day = _current;
                  final request = _dayEntries;
                  final entries = _DayEntries(
                    dayKey: _dayRead,
                    openDiary: widget.activeOrdinaryIndex == null ? null : _openOrdinary,
                    day: _current,
                    entries: byDay == null ? null : request,
                    onRetry: () {
                      if (byDay == null || day != _current || request != _dayEntries) {
                        return;
                      }
                      setState(() {
                        _dayEntries = _readDay(byDay[day]!.ids, _resolved);
                      });
                    },
                    supplement: widget.daySupplement?.call(context, _current),
                    scrollingCalendar: scrollTogether ? calendar : null,
                  );
                  return scrollTogether
                      ? entries
                      : Column(
                          children: [
                            calendar,
                            Expanded(child: entries),
                          ],
                        );
                },
              ),
      ),
    );
  }

  Widget _indexStatus() {
    final index = widget.activeOrdinaryIndex;
    final dashboard = index == null
        ? ref.read(dashboardControllerProvider)
        : ref.read(index);
    final t = context.l10n.dailynotesNavigation;
    final error = _scope == _Scope.year
        ? t.calendarIndexReadFailed
        : t.calendarDiaryReadFailed;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(dashboard.isLoading ? t.calendarIndexLoading : error),
              ),
            ),
            if (!dashboard.isLoading)
              TextButton(
                onPressed: () {
                  if (index != null) {
                    if (identical(ref.read(index), dashboard)) ref.invalidate(index);
                    return;
                  }
                  final current = ref.read(dashboardControllerProvider);
                  if (identical(current, dashboard)) {
                    ref.invalidate(dashboardControllerProvider);
                  }
                },
                child: Text(context.l10n.common.retry),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodPage(BuildContext context, DateTime period) => _MonthGrid(
    month: period,
    byDay: _currentDays(watch: true),
    scheduledTaskCounts: widget.scheduledTaskCounts,
    selected: _current,
    today: _today(),
    onSelect: (d) => setState(() => _current = d),
  );

  String _titleText(BuildContext context) => switch (_scope) {
    _Scope.year => TimeFormat.yearTitle(DateTime(_year)),
    _Scope.month => TimeFormat.monthTitle(_month),
  };

  // 统计一律走 from–to 闭区间逐日累加，任何跨月/跨年边界都精确
  int? _periodCount(Map<DateTime, DayWriting>? byDay) {
    if (byDay == null) return null;
    final (:from, :to) = switch (_scope) {
      _Scope.month => (
        from: _month,
        to: DateTime(_month.year, _month.month + 1, 0),
      ),
      _Scope.year => (from: DateTime(_year), to: DateTime(_year, 12, 31)),
    };
    var sum = 0;
    var d = from;
    // 步进用构造器归一化：add(Duration) 是绝对时长，DST 切换后会偏出午夜导致漏算
    while (!d.isAfter(to)) {
      sum += byDay[d]?.count ?? 0;
      d = DateTime(d.year, d.month, d.day + 1);
    }
    return sum;
  }
}

class _WeekdayHeader extends StatelessWidget {
  const _WeekdayHeader();

  @override
  Widget build(BuildContext context) {
    final sunday = DateTime(2026, 8, 2);
    return Padding(
      padding: const .symmetric(horizontal: _kGridPadding),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(
                TimeFormat.weekdayShort(sunday.add(Duration(days: i))),
                textAlign: .center,
                maxLines: 1,
                style: context.theme.typography.labelSmall.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _PeriodPager extends StatelessWidget {
  final PageController controller;
  final DateTime Function(int page) periodForPage;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onSettled;
  final Widget Function(BuildContext context, DateTime period) pageBuilder;

  const _PeriodPager({
    super.key,
    required this.controller,
    required this.periodForPage,
    required this.onPageChanged,
    required this.onSettled,
    required this.pageBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return AnimatedSize(
          duration: Durations.medium4,
          curve: Easing.emphasizedDecelerate,
          alignment: .topCenter,
          child: SizedBox(
            height: _monthGridHeight(constraints.maxWidth),
            child: NotificationListener<ScrollEndNotification>(
              // 只认分页器自身的滚动结束通知
              onNotification: (n) {
                if (n.depth == 0) onSettled();
                return false;
              },
              child: PageView.builder(
                controller: controller,
                onPageChanged: onPageChanged,
                itemBuilder: (context, page) =>
                    pageBuilder(context, periodForPage(page)),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final Map<DateTime, DayWriting>? byDay;
  final Map<DateTime, int> scheduledTaskCounts;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;

  const _MonthGrid({
    required this.month,
    required this.byDay,
    required this.scheduledTaskCounts,
    required this.selected,
    required this.today,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final (:leading, :days) = monthGeometry(month);

    return Padding(
      padding: const .symmetric(horizontal: _kGridPadding, vertical: 4),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: _kCellMaxTextScale,
        child: GridView.count(
          crossAxisCount: 7,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: _kCellGap,
          crossAxisSpacing: _kCellGap,
          childAspectRatio: _kCellAspect,
          children: [
            for (var i = 0; i < leading; i++) const SizedBox.shrink(),
            for (var d = 1; d <= days; d++)
              () {
                final day = DateTime(month.year, month.month, d);
                return _DayCell(
                  day: day,
                  indexReady: byDay != null,
                  writing: byDay?[day],
                  scheduledTasks: scheduledTaskCounts[day] ?? 0,
                  isToday: day == today,
                  isSelected: day == selected,
                  onTap: () => onSelect(day),
                );
              }(),
            for (var i = leading + days; i < _kGridRows * 7; i++)
              const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }
}

class _YearPager extends StatelessWidget {
  final PageController controller;
  final Map<DateTime, DayWriting>? byDay;
  final DateTime today;
  final int Function(int page) yearForPage;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<DateTime> onSelectMonth;

  const _YearPager({
    required this.controller,
    required this.byDay,
    required this.today,
    required this.yearForPage,
    required this.onPageChanged,
    required this.onSelectMonth,
  });

  @override
  Widget build(BuildContext context) {
    return PageView.builder(
      controller: controller,
      onPageChanged: onPageChanged,
      itemBuilder: (context, page) => _YearGrid(
        year: yearForPage(page),
        byDay: byDay,
        today: today,
        onSelectMonth: onSelectMonth,
      ),
    );
  }
}

class _YearGrid extends StatelessWidget {
  final int year;
  final Map<DateTime, DayWriting>? byDay;
  final DateTime today;
  final ValueChanged<DateTime> onSelectMonth;

  const _YearGrid({
    required this.year,
    required this.byDay,
    required this.today,
    required this.onSelectMonth,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= _kYearWideWidth ? 4 : 3;
        const gap = 12.0;
        final rows = 12 ~/ columns;
        final cardWidth =
            (constraints.maxWidth - _kGridPadding * 2 - gap * (columns - 1)) /
            columns;

        // 把可用高度均摊给卡片行，多余空间摊给卡片内的日期行
        final cardHeight =
            (constraints.maxHeight - _kGridPadding * 2 - gap * (rows - 1)) /
            rows;
        final dayHeight =
            (cardHeight - _kHeaderHeight - 4 - _kMiniWeekdayHeight) /
            _kGridRows;
        final cell = dayHeight
            .clamp(_kMiniDayHeight, double.infinity)
            .toDouble();
        final filledHeight =
            _kHeaderHeight + 4 + _kMiniWeekdayHeight + cell * _kGridRows;

        return Padding(
          padding: const .all(_kGridPadding),
          child: GridView.count(
            crossAxisCount: columns,
            physics: filledHeight <= cardHeight
                ? const NeverScrollableScrollPhysics()
                : null,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            childAspectRatio: cardWidth / filledHeight,
            children: [
              for (var m = 1; m <= 12; m++)
                _YearMonthCard(
                  month: DateTime(year, m),
                  count: _monthTotal(byDay, year, m),
                  byDay: byDay,
                  dayHeight: cell,
                  today: today,
                  onTap: () => onSelectMonth(DateTime(year, m)),
                ),
            ],
          ),
        );
      },
    );
  }

  int _monthTotal(Map<DateTime, DayWriting>? byDay, int year, int month) {
    if (byDay == null) return 0;
    var sum = 0;
    byDay.forEach((day, w) {
      if (day.year == year && day.month == month) sum += w.count;
    });
    return sum;
  }
}

class _YearMonthCard extends StatelessWidget {
  final DateTime month;
  final int count;
  final Map<DateTime, DayWriting>? byDay;
  final double dayHeight;
  final DateTime today;
  final VoidCallback onTap;

  const _YearMonthCard({
    required this.month,
    required this.count,
    required this.byDay,
    required this.dayHeight,
    required this.today,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final (:leading, :days) = monthGeometry(month);
    // 周日锚，与 _WeekdayHeader 同源
    final sunday = DateTime(2026, 8, 2);

    return MInkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Semantics(
        button: true,
        label: [
          TimeFormat.monthTitle(month),
          if (byDay != null)
            context.l10n.diary.timelineMonthCount(count: count),
        ].join(' · '),
        child: ExcludeSemantics(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: _kCellMaxTextScale,
            child: Column(
              crossAxisAlignment: .start,
              children: [
                SizedBox(
                  height: _kHeaderHeight,
                  child: Row(
                    crossAxisAlignment: .end,
                    children: [
                      Flexible(
                        // 年视图月份不带年份
                        child: Text(
                          TimeFormat.monthAbbr(month),
                          maxLines: 1,
                          overflow: .ellipsis,
                          style:
                              theme.typography.titleSmall.emphasized.onSurface,
                        ),
                      ),
                      if (byDay != null)
                        Padding(
                          padding: const .only(bottom: 1),
                          child: Text(
                            '[$count]',
                            maxLines: 1,
                            style: theme.typography.labelSmall.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: _kMiniWeekdayHeight,
                  child: Row(
                    children: [
                      for (var i = 0; i < 7; i++)
                        Expanded(
                          // narrow 形式：zh「日一二三四五六」，不加“周”前缀
                          child: Text(
                            TimeFormat.weekdayNarrow(
                              sunday.add(Duration(days: i)),
                            ),
                            textAlign: .center,
                            maxLines: 1,
                            style: theme.typography.labelSmall.outline.copyWith(
                              fontSize: 8,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (var r = 0; r < _kGridRows; r++)
                  SizedBox(
                    height: dayHeight,
                    child: Row(
                      children: [
                        for (var c = 0; c < 7; c++)
                          () {
                            final idx = r * 7 + c - leading;
                            if (idx < 0 || idx >= days) {
                              return const Expanded(child: SizedBox.shrink());
                            }
                            final day = DateTime(
                              month.year,
                              month.month,
                              idx + 1,
                            );
                            final hasWriting = byDay?.containsKey(day) ?? false;
                            // 今天 > 有日记 > 普通，三档强调
                            final style = day == today
                                ? theme.typography.labelSmall.emphasized.primary
                                : hasWriting
                                ? theme
                                      .typography
                                      .labelSmall
                                      .emphasized
                                      .onSurface
                                : theme.typography.labelSmall.outline;
                            return Expanded(
                              child: Center(
                                child: Text(
                                  '${day.day}',
                                  maxLines: 1,
                                  textAlign: .center,
                                  style: style.copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }(),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  final DateTime day;
  final bool indexReady;
  final DayWriting? writing;
  final int scheduledTasks;
  final bool isToday;
  final bool isSelected;
  final VoidCallback onTap;

  const _DayCell({
    required this.day,
    required this.indexReady,
    required this.writing,
    required this.scheduledTasks,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final radius = BorderRadius.circular(9);
    final w = writing;

    Widget content;
    if (w == null) {
      final showLunar = Localizations.localeOf(context).languageCode == 'zh';
      final typo = context.theme.typography;
      final dateStyle = !isToday
          ? typo.titleSmall.onSurfaceVariant
          : typo.titleSmall.emphasized.primary;
      content = Padding(
        padding: const .fromLTRB(4, 3, 4, 3),
        child: Column(
          mainAxisAlignment: .center,
          crossAxisAlignment: .stretch,
          children: [
            Text(
              '${day.day}',
              textAlign: .center,
              maxLines: 1,
              style: dateStyle.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (showLunar) ...[
              const SizedBox(height: 2),
              Text(
                TimeFormat.lunarDay(day),
                textAlign: .center,
                maxLines: 1,
                overflow: .ellipsis,
                style: typo.labelSmall.outline.copyWith(fontSize: 8, height: 1),
              ),
            ],
          ],
        ),
      );
    } else if (w.coverName != null) {
      content = _CoverCell(writing: w, day: day, isToday: isToday);
    } else {
      content = _TextCell(writing: w, day: day, isToday: isToday);
    }

    return Semantics(
      button: true,
      selected: isSelected,
      onTap: onTap,
      label: [
        TimeFormat.monthDay(day),
        if (w != null)
          context.l10n.diary.timelineMonthCount(count: w.count)
        else if (indexReady)
          context.l10n.diary.calendarEmptyDay,
        if (scheduledTasks > 0)
          context.l10n.dailynotesNavigation.calendarScheduledTaskCount(
            count: scheduledTasks,
          ),
      ].join(' · '),
      child: ExcludeSemantics(child: _cell(context, content, colors, radius)),
    );
  }

  Widget _cell(
    BuildContext context,
    Widget content,
    ColorScheme colors,
    BorderRadius radius,
  ) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: isSelected
            ? Border.all(color: colors.onSurface, width: 2)
            : null,
      ),
      child: MInkWell(
        borderRadius: radius,
        onTap: onTap,
        child: scheduledTasks == 0
            ? content
            : Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  PositionedDirectional(
                    end: 3,
                    bottom: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          LucideIcons.listTodo,
                          size: 10,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _CellHeader extends StatelessWidget {
  final DateTime day;

  // 只有 >1 才显示
  final int count;
  final bool onCover;
  final bool isToday;

  const _CellHeader({
    required this.day,
    required this.count,
    required this.onCover,
    required this.isToday,
  });

  @override
  Widget build(BuildContext context) {
    final typo = context.theme.typography;
    const tabular = [FontFeature.tabularFigures()];
    final style =
        (onCover
                ? typo.labelSmall.onMedia
                : count == 0
                ? typo.labelSmall.outline
                : typo.labelSmall.onSurfaceVariant)
            .copyWith(fontFeatures: tabular);

    // 加粗必须用 .emphasized：copyWith(fontWeight) 在可变字体下不生效
    final dateStyle = !isToday
        ? style
        : (onCover
                  ? typo.labelSmall.emphasized.onMedia
                  : typo.labelSmall.emphasized.primary)
              .copyWith(fontFeatures: tabular);

    final row = SizedBox(
      height: _kHeaderHeight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${day.day}', style: dateStyle),
            if (count > 1) ...[
              const SizedBox(width: 4),
              Text('$count', style: style),
            ],
          ],
        ),
      ),
    );

    if (!onCover) return row;
    return Container(
      padding: const .fromLTRB(4, 2, 4, 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: .topCenter,
          end: .bottomCenter,
          colors: [
            context.theme.colors.scrim.withValues(alpha: 0.55),
            Colors.transparent,
          ],
        ),
      ),
      child: row,
    );
  }
}

class _CoverCell extends StatelessWidget {
  final DayWriting writing;
  final DateTime day;
  final bool isToday;

  const _CoverCell({
    required this.writing,
    required this.day,
    required this.isToday,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final path = AppFiles.getRealPath(
      writing.coverIsVideo ? 'thumbnail' : 'image',
      writing.coverName!,
    );
    final cacheWidth = (48 * MediaQuery.devicePixelRatioOf(context)).round();

    return Stack(
      fit: .expand,
      children: [
        ColoredBox(color: colors.surfaceContainerHigh),
        Image(
          image: FastImage(path, tier: .s, decodeWidth: cacheWidth),
          fit: .cover,
          filterQuality: .low,
          gaplessPlayback: true,
          errorBuilder: (context, _, _) =>
              _TextCell(writing: writing, day: day, isToday: isToday),
        ),
        Align(
          alignment: .topCenter,
          child: _CellHeader(
            day: day,
            count: writing.count,
            onCover: true,
            isToday: isToday,
          ),
        ),
      ],
    );
  }
}

class _TextCell extends StatelessWidget {
  final DayWriting writing;
  final DateTime day;
  final bool isToday;

  const _TextCell({
    required this.writing,
    required this.day,
    required this.isToday,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final categoryId = writing.categoryId;
    final title = writing.title.trim().isEmpty
        ? context.l10n.common.untitled
        : writing.title;

    return ColoredBox(
      color: colors.surfaceContainerHigh,
      child: Padding(
        padding: const .fromLTRB(4, 3, 4, 3),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            _CellHeader(
              day: day,
              count: writing.count,
              onCover: false,
              isToday: isToday,
            ),
            if (categoryId != null)
              Container(
                width: 12,
                height: 3,
                margin: const .only(top: 2, bottom: 2),
                decoration: BoxDecoration(
                  color: categoryColorOf(id: categoryId),
                  borderRadius: .circular(2),
                ),
              ),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: .ellipsis,
                style: context.theme.typography.labelSmall.onSurfaceVariant
                    .copyWith(fontSize: 9, height: 1.25),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _DayResult = ({int key, List<Diary> items, bool failed});

class _DayEntries extends StatelessWidget {
  final DateTime day;
  final Future<_DayResult>? entries;
  final int dayKey;
  final void Function(Diary, DateTime, int)? openDiary;

  final Widget? supplement;
  final Widget? scrollingCalendar;
  final VoidCallback onRetry;

  const _DayEntries({
    required this.dayKey,
    required this.openDiary,
    required this.day,
    required this.entries,
    this.supplement,
    this.scrollingCalendar,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<_DayResult>(
    future: entries,
    builder: (context, snapshot) {
      // FutureBuilder retains data while the next date loads.
      final loaded = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final list = entries != null && snapshot.data?.key == dayKey
          ? snapshot.data!.items
          : const <Diary>[];
      final extra = supplement;
      final count = list.length + (extra == null ? 0 : 1);
      final padding = EdgeInsets.fromLTRB(
        12,
        0,
        12,
        12 + MediaQuery.paddingOf(context).bottom,
      );
      final header = Padding(
        padding: const .fromLTRB(16, 4, 16, 6),
        child: Row(
          children: [
            Text(
              TimeFormat.monthDay(day),
              style: context.theme.typography.titleSmall.emphasized.onSurface,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _summary(
                context,
                loaded?.items.length,
                snapshot.connectionState == ConnectionState.done &&
                    (snapshot.hasError || loaded?.failed == true),
              ),
            ),
          ],
        ),
      );
      Widget item(BuildContext context, int index) =>
          index == list.length
              ? extra!
              : DiaryEntryTile(
                  diary: list[index],
                  onTap: openDiary == null
                      ? null
                      : () => openDiary!(list[index], day, dayKey),
                );

      final calendar = scrollingCalendar;
      if (calendar != null) {
        return CustomScrollView(
          key: const PageStorageKey('calendar-and-day-entries'),
          slivers: [
            SliverToBoxAdapter(child: calendar),
            SliverToBoxAdapter(child: header),
            SliverPadding(
              padding: padding,
              sliver: SliverList.builder(itemCount: count, itemBuilder: item),
            ),
          ],
        );
      }

      return Column(
        crossAxisAlignment: .stretch,
        children: [
          header,
          if (count > 0)
            Expanded(
              child: ListView.builder(
                key: ValueKey(day),
                padding: padding,
                itemCount: count,
                itemBuilder: item,
              ),
            ),
        ],
      );
    },
  );

  Widget _summary(BuildContext context, int? count, bool readFailed) {
    if (readFailed) {
      final message = Text(
        context.l10n.dailynotesNavigation.calendarDiaryReadFailed,
      );
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          message,
          TextButton(onPressed: onRetry, child: Text(context.l10n.common.retry)),
        ],
      );
    }
    if (count == null) return const SizedBox.shrink();
    return Text(
      count == 0
          ? context.l10n.diary.calendarEmptyDay
          : context.l10n.diary.timelineMonthCount(count: count),
      style: context.theme.typography.labelMedium.onSurfaceVariant,
    );
  }
}
