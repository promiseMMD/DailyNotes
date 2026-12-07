import 'dart:async';

import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import 'long_record_history_page.dart';
import 'long_record_impact_page.dart';
import 'mod_continuous.dart';
import 'mod_month_native.dart';
import 'mod_month_store.dart';

enum _LongRecordOrder { creation, title }

enum _LongRecordAction { read, append, history }

class DiaryLongRecords extends StatefulWidget {
  const DiaryLongRecords({
    super.key,
    required this.showAll,
    required this.selecting,
    required this.home,
  });

  final bool showAll;
  final bool selecting;
  final Widget home;

  @override
  State<DiaryLongRecords> createState() => _DiaryLongRecordsState();
}

class _DiaryLongRecordsState extends State<DiaryLongRecords> {
  late final StreamSubscription<DiaryEvent> _changes;
  List<Diary> _records = [];
  var _order = _LongRecordOrder.creation;
  var _loading = true;
  var _failed = false;
  var _opening = false;
  var _request = 0;

  @override
  void initState() {
    super.initState();
    _changes = ModDiary.repo.diaryEvents.listen((_) => _load());
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() => _loading = true);
    try {
      final diaries = await ModDiary.repo.getAllDiaries();
      if (!mounted || request != _request) return;
      setState(() {
        _records = diaries
            .where((d) => d.show && ModDiary.isTopic(d) && !ModDiary.isChild(d))
            .toList();
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _records = [];
        _loading = false;
        _failed = true;
      });
    }
  }

  int _compare(Diary a, Diary b) {
    final order = switch (_order) {
      _LongRecordOrder.creation =>
        (ModDiary.createdAtOf(b) ?? b.time).compareTo(
          ModDiary.createdAtOf(a) ?? a.time,
        ),
      _LongRecordOrder.title => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
    };
    return order == 0 ? a.id.compareTo(b.id) : order;
  }

  Future<void> _open(Diary topic, {required bool append}) async {
    if (_opening || _loading || !_records.any((d) => d.id == topic.id)) return;
    _opening = true;
    try {
      if (append) {
        await openLongRecordAppend(context, topic);
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => ModTopicPage(topicId: topic.id)),
        );
      }
    } finally {
      _opening = false;
    }
  }

  void _openHistory(Diary topic) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LongRecordHistoryPage(
          topic: topic,
          repository: ModNativeMonthRepository(
            store: ModMonthStore(getIt<MoodiaryDatabase>()),
            diaries: ModDiary.repo,
          ),
        ),
      ),
    );
  }

  Widget _row(Diary topic, {bool showMore = false}) {
    final l10n = context.l10n;
    final colors = context.theme.colors;
    return ListTile(
      key: ValueKey('long-record-${topic.id}-${showMore ? 'all' : 'home'}'),
      leading: Container(
        width: 3,
        height: 32,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      title: Text(
        topic.title.trim().isEmpty ? l10n.common.untitled : topic.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(l10n.dailynotes.diaryLongRecords),
      onTap: _loading ? null : () => _open(topic, append: false),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.month.append,
            icon: const Icon(LucideIcons.plus),
            onPressed: _loading ? null : () => _open(topic, append: true),
          ),
          if (showMore)
            IconButton(
              tooltip: l10n.month.impactTitle,
              icon: const Icon(LucideIcons.shieldAlert),
              onPressed: _loading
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
              tooltip: l10n.common.more,
              enabled: !_loading,
              onSelected: (action) {
                switch (action) {
                  case .history:
                    _openHistory(topic);
                  case .read:
                  case .append:
                    _open(topic, append: action == .append);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: .read,
                  child: Text(l10n.dailynotes.diaryLongRecordRead),
                ),
                PopupMenuItem(value: .append, child: Text(l10n.month.append)),
                PopupMenuItem(
                  value: .history,
                  child: Text(l10n.month.revisionHistory),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final sorted = _records.toList()..sort(_compare);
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
                      for (final record in sorted.take(3)) _row(record),
                    ],
                  ),
                ),
              Expanded(child: widget.home),
            ],
          ),
        ),
        Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: PopupMenuButton<_LongRecordOrder>(
                tooltip: context.l10n.diary.sortTitle,
                icon: const Icon(LucideIcons.arrowDownUp),
                onSelected: (order) => setState(() => _order = order),
                itemBuilder: (_) => [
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
              Expanded(child: Center(child: Text(t.diaryLongRecordsEmpty))),
            if (sorted.isNotEmpty)
              Expanded(
                child: ListView.builder(
                  primary: false,
                  itemCount: sorted.length,
                  itemBuilder: (_, i) => _row(sorted[i], showMore: true),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
