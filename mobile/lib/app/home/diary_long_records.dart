import 'dart:async';

import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import '../dailynotes/data/daily_notes_store.dart';
import '../dailynotes/notes/knowledge_topic_path.dart' show topicDisplayCodes;
import 'long_record_archive_action.dart';
import 'long_record_history_page.dart';
import 'long_record_identity.dart';
import 'long_record_impact_page.dart';
import 'mod_continuous.dart';
import 'mod_month_native.dart';
import 'mod_month_store.dart';
import 'mod_month_updates.dart';

enum _LongRecordOrder { recentAppend, creation, title }

enum _LongRecordAction { read, append, history, archive }

class DiaryLongRecords extends StatefulWidget {
  const DiaryLongRecords({
    super.key,
    required this.showAll,
    required this.selecting,
    required this.home,
    this.store,
  }) : archivedOnly = false,
       refreshCount = 0;

  const DiaryLongRecords.archived({
    super.key,
    required DailyNotesStore this.store,
    this.refreshCount = 0,
  }) : showAll = true,
       selecting = false,
       home = const SizedBox.shrink(),
       archivedOnly = true;

  final bool showAll;
  final bool selecting;
  final Widget home;
  final DailyNotesStore? store;
  final bool archivedOnly;
  final int refreshCount;

  @override
  State<DiaryLongRecords> createState() => _DiaryLongRecordsState();
}

class _DiaryLongRecordsState extends State<DiaryLongRecords> {
  late final StreamSubscription<DiaryEvent> _changes;
  StreamSubscription<String>? _monthChanges;
  List<Diary> _records = [];
  Map<String, int> _appendTimes = const {};
  var _order = _LongRecordOrder.creation;
  var _loading = true;
  var _failed = false;
  bool get _unavailable => _loading || _failed;
  var _opening = false;
  var _request = 0;
  final _archiving = <String>{};

  @override
  void initState() {
    super.initState();
    _changes = ModDiary.repo.diaryEvents.listen((_) => _load());
    if (!widget.archivedOnly) {
      _monthChanges = ModMonthUpdates.changes.listen((_) {
        if (_order == .recentAppend) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DiaryLongRecords oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshCount != oldWidget.refreshCount) unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_monthChanges?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    final byRecentAppend = _order == .recentAppend;
    setState(() => _loading = true);
    try {
      final diaries = await ModDiary.repo.getAllDiaries();
      if (!mounted || request != _request) return;
      final appendTimes = byRecentAppend
          ? await ModMonthStore(getIt<MoodiaryDatabase>())
                .latestAppendCommitTimes()
          : const <String, int>{};
      if (!mounted || request != _request) return;
      setState(() {
        _records = diaries.where(isVisibleLongRecord).toList();
        _appendTimes = appendTimes;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _selectOrder(_LongRecordOrder order) {
    if (order == _order) return;
    setState(() => _order = order);
    if (order == .recentAppend || _loading || _failed) unawaited(_load());
  }

  int _compareCreation(Diary a, Diary b) => (ModDiary.createdAtOf(b) ?? b.time)
      .compareTo(ModDiary.createdAtOf(a) ?? a.time);

  int _compare(Diary a, Diary b) {
    final order = switch (_order) {
      _LongRecordOrder.recentAppend => _compareRecentAppend(a, b),
      _LongRecordOrder.creation => _compareCreation(a, b),
      _LongRecordOrder.title => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
    };
    return order == 0 ? a.id.compareTo(b.id) : order;
  }

  int _compareRecentAppend(Diary a, Diary b) {
    final aTime = _appendTimes[a.id];
    final bTime = _appendTimes[b.id];
    if (aTime == bTime) return _compareCreation(a, b);
    if (aTime == null) return 1;
    if (bTime == null) return -1;
    return bTime.compareTo(aTime);
  }

  bool _inThisView(String id) =>
      (widget.store?.isLongRecordArchived(id) ?? false) == widget.archivedOnly;

  Future<void> _open(Diary topic, {required bool append, String? code}) async {
    if (_opening || _unavailable || !_records.any((d) => d.id == topic.id)) {
      return;
    }
    if (!_inThisView(topic.id) || (append && widget.archivedOnly)) return;
    _opening = true;
    try {
      final target = append
          ? await openLongRecordAppend(context, topic, topicCode: code)
          : null;
      if (!mounted || (append && target == null)) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ModTopicPage(
            topicId: topic.id,
            topicCode: code,
            store: widget.store,
            initialAppend: target,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  void _openHistory(Diary topic, String? code) {
    final current = _records
        .where((record) => record.id == topic.id)
        .firstOrNull;
    if (current == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LongRecordHistoryPage(
          topic: current,
          topicCode: code,
          repository: ModNativeMonthRepository(
            store: ModMonthStore(getIt<MoodiaryDatabase>()),
            diaries: ModDiary.repo,
          ),
        ),
      ),
    );
  }

  Future<void> _archive(Diary topic, {required bool archived}) async {
    final store = widget.store;
    if (store == null || _unavailable || _archiving.contains(topic.id)) return;
    setState(() => _archiving.add(topic.id));
    try {
      await commitLongRecordArchive(
        context,
        store,
        topic.id,
        archived: archived,
      );
    } finally {
      if (mounted) setState(() => _archiving.remove(topic.id));
    }
  }

  String _name(Diary topic) => topic.title.trim().isEmpty
      ? context.l10n.common.untitled
      : topic.title.trim();

  Widget _row(Diary topic, {bool showMore = false, String? code}) {
    final l10n = context.l10n;
    final colors = context.theme.colors;
    final archived = widget.archivedOnly;
    final request = _request;
    final name = _name(topic);
    final kind = l10n.dailynotes.diaryLongRecords;
    final created = code == null
        ? null
        : MaterialLocalizations.of(context).formatCompactDate(
            (ModDiary.createdAtOf(topic) ?? topic.time).toLocal(),
          );
    Future<void> open({required bool append}) =>
        _open(topic, append: append, code: code);
    // The three full-list actions otherwise compete with the title for
    // the same line. Archived rows have only the menu, so keep it inline.
    final stacked = showMore &&
        !archived &&
        MediaQuery.sizeOf(context).width <
            240 + MediaQuery.textScalerOf(context).scale(16) * 9;
    final appendLabel = code == null
        ? l10n.month.append
        : '${l10n.month.append} · $name #$code';
    final append = _unavailable ? null : () => open(append: true);
    final actions = <Widget>[
      if (stacked)
        Tooltip(
          message: appendLabel,
          child: TextButton.icon(
            onPressed: append,
            icon: const Icon(LucideIcons.plus),
            label: Text(l10n.month.append),
          ),
        )
      else if (!archived)
        IconButton(
          tooltip: appendLabel,
          icon: const Icon(LucideIcons.plus),
          onPressed: append,
        ),
      if (showMore && !archived)
        IconButton(
          tooltip: l10n.month.impactTitle,
          icon: const Icon(LucideIcons.shieldAlert),
          onPressed: _unavailable
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => LongRecordImpactPage(
                      topic: topic,
                      repository: ModNativeMonthRepository(
                        store: ModMonthStore(getIt<MoodiaryDatabase>()),
                        diaries: ModDiary.repo,
                      ),
                    ),
                  ),
                ),
        ),
      if (showMore)
        PopupMenuButton<_LongRecordAction>(
          key: ValueKey(request),
          tooltip: l10n.common.more,
          enabled: !_unavailable && !_archiving.contains(topic.id),
          onSelected: (action) {
            // A popup can outlive the row that opened it, even before
            // the next frame reflects a change in archive membership.
            if (!mounted ||
                _unavailable ||
                request != _request ||
                !_inThisView(topic.id)) {
              return;
            }
            switch (action) {
              case .history:
                _openHistory(topic, code);
              case .archive:
                _archive(topic, archived: !archived);
              case .read:
              case .append:
                open(append: action == .append);
            }
          },
          itemBuilder: (_) => [
            if (archived && code != null)
              PopupMenuItem(enabled: false, child: Text('$name · #$code')),
            PopupMenuItem(
              value: .read,
              child: Text(l10n.dailynotes.diaryLongRecordRead),
            ),
            if (!archived)
              PopupMenuItem(value: .append, child: Text(l10n.month.append)),
            PopupMenuItem(
              value: .history,
              child: Text(l10n.month.revisionHistory),
            ),
            if (widget.store != null)
              PopupMenuItem(
                value: .archive,
                child: Text(
                  archived
                      ? l10n.dailynotes.unarchiveNote
                      : l10n.dailynotes.archiveNote,
                ),
              ),
          ],
        ),
    ];
    final description = Text(
      code == null
          ? kind
          : '$kind · #$code\n${l10n.dailynotes.diaryLongRecordSortCreation} $created',
    );
    return ListTile(
      key: ValueKey('long-record-${topic.id}-${showMore ? 'all' : 'home'}'),
      minLeadingWidth: stacked || archived ? 4 : null,
      leading: Container(
        width: 3,
        height: 32,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      title: archived
          ? Tooltip(
              message: name,
              excludeFromSemantics: true,
              child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            )
          : Text(
              name,
              maxLines: stacked ? 2 : 1,
              overflow: TextOverflow.ellipsis,
            ),
      isThreeLine: code != null,
      subtitle: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (code != null) description,
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ],
            )
          : description,
      onTap: _unavailable ? null : () => open(append: false),
      trailing: stacked
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return store == null
        ? _buildLists(context, null)
        : ListenableBuilder(listenable: store, builder: _buildLists);
  }

  Widget _buildLists(BuildContext context, Widget? child) {
    final t = context.l10n.dailynotes;
    final sorted = _records.where((d) => _inThisView(d.id)).toList()
      ..sort(_compare);
    // Resolve names before limiting the home preview. A duplicate may be
    // outside the first three. Only the full topic ID is used for operations.
    final codes = topicDisplayCodes({for (final d in sorted) d.id: _name(d)});
    final failure = ListTile(
      title: Text(t.diaryLongRecordsLoadFailed),
      trailing: TextButton(
        onPressed: _loading ? null : _load,
        child: Text(t.retry),
      ),
    );
    return IndexedStack(
      index: widget.showAll ? 1 : 0,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              if (!widget.selecting && _failed) failure,
              if (!widget.selecting && sorted.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .48,
                  ),
                  child: ListView(
                    padding: EdgeInsets.zero,
                    primary: false,
                    shrinkWrap: true,
                    children: [
                      for (final record in sorted.take(3))
                        _row(record, code: codes[record.id]),
                    ],
                  ),
                ),
              Expanded(child: widget.home),
            ],
          ),
        ),
        Column(
          children: [
            if (widget.archivedOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  context.l10n.dailynotesNavigation.archiveLocalOnly,
                  style: context.theme.typography.labelSmall.onSurfaceVariant,
                ),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: PopupMenuButton<_LongRecordOrder>(
                  tooltip: context.l10n.diary.sortTitle,
                  icon: const Icon(LucideIcons.arrowDownUp),
                  onSelected: _selectOrder,
                  itemBuilder: (_) => [
                    CheckedPopupMenuItem(
                      checked: _order == _LongRecordOrder.recentAppend,
                      value: _LongRecordOrder.recentAppend,
                      child: Text(t.diaryLongRecordSortRecentAppend),
                    ),
                    CheckedPopupMenuItem(
                      checked: _order == _LongRecordOrder.creation,
                      value: _LongRecordOrder.creation,
                      child: Text(t.diaryLongRecordSortCreation),
                    ),
                    CheckedPopupMenuItem(
                      checked: _order == _LongRecordOrder.title,
                      value: _LongRecordOrder.title,
                      child: Text(t.diaryLongRecordSortTitle),
                    ),
                  ],
                ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed) failure,
            if (!_loading && !_failed && sorted.isEmpty)
              Expanded(
                child: Center(
                  child: Text(
                    widget.archivedOnly
                        ? context
                              .l10n
                              .dailynotesNavigation
                              .archiveLongRecordsEmpty
                        : t.diaryLongRecordsEmpty,
                  ),
                ),
              ),
            if (sorted.isNotEmpty)
              Expanded(
                child: ListView.builder(
                  key: widget.archivedOnly
                      ? const PageStorageKey('archive-long-records')
                      : null,
                  primary: false,
                  itemCount: sorted.length,
                  itemBuilder: (_, i) => _row(
                    sorted[i],
                    showMore: true,
                    code: codes[sorted[i].id],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
