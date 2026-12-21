import 'dart:async';

import 'package:drift/drift.dart' show Variable;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../../home/mod_continuous.dart' show ModDiary;
import '../../home/mod_month_native.dart';
import '../../home/mod_month_store.dart';
import '../../home/mod_month_updates.dart';
import '../../home/mod_period_reader.dart' show modReadingBody;
import '../data/daily_notes_store.dart';

typedef _Identity = ({String? topic, String id, bool block});
typedef _Entry = ({
  _Identity identity,
  DateTime time,
  String title,
  String body,
});

/// Local text only. Resolve the tapped identity again before showing its body.
class FootprintDayPage extends StatefulWidget {
  const FootprintDayPage({super.key, required this.store, required this.day});
  final DailyNotesStore store;
  final DateTime day;

  @override
  State<FootprintDayPage> createState() => _FootprintDayPageState();
}

class _FootprintDayPageState extends State<FootprintDayPage>
    with WidgetsBindingObserver {
  final _repo = getIt<DiaryRepository>();
  late final List<StreamSubscription<dynamic>> _changes;
  late Future<List<_Entry>?> _entries;
  _Identity? _selected;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_reload);
    _changes = [
      _repo.diaryEvents.listen((_) => _reload()),
      _repo.diaryArchiveChanges.listen((_) => _reload()),
      ModMonthUpdates.changes.listen((_) => _reload()),
    ];
    _entries = _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(_reload);
    for (final sub in _changes) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _entries = _read();
      });
    }
  }

  void _select(_Identity? id) {
    _selected = id;
    _reload();
  }

  Future<List<_Entry>?> _read() async {
    final day = widget.day;
    final store = widget.store;
    final next = DateTime(day.year, day.month, day.day + 1);
    final db = store.database;
    try {
      final entries = <_Entry>[];
      final archived = await _repo.archivedDiaryIds();
      final titles = <String, String?>{};
      Future<String?> titleFor(String id) async {
        if (!titles.containsKey(id)) {
          final parent = await _repo.getDiaryByBusinessId(id);
          titles[id] =
              parent != null &&
                  parent.id == id &&
                  parent.show &&
                  ModDiary.isTopic(parent) &&
                  !ModDiary.isChild(parent) &&
                  !archived.contains(id) &&
                  !store.isLongRecordArchived(id)
              ? parent.title
              : null;
        }
        return titles[id];
      }

      final diaries = await _repo.getDiariesByDateRange(
        day,
        next.subtract(const Duration(microseconds: 1)),
      );
      for (final diary in diaries) {
        if (!diary.show ||
            archived.contains(diary.id) ||
            ModDiary.isTopic(diary)) {
          continue;
        }
        final topic = ModNativeMonthRepository.legacyAppendParentId(diary);
        if (topic == null && ModDiary.isChild(diary)) continue;
        final title = topic == null ? diary.title : await titleFor(topic);
        if (title == null) continue;
        entries.add((
          identity: (topic: topic, id: diary.id, block: false),
          time: diary.time.toLocal(),
          title: title,
          body: diary.contentText,
        ));
      }
      // Match the heatmap's local instant, even if the stored month differs.
      final groups = await db
          .customSelect(
            """
SELECT DISTINCT b.topic_id, b.month_key FROM mod_month_blocks b
JOIN mod_month_heads h ON h.block_id = b.block_id
JOIN mod_month_revisions r ON r.revision_id = h.revision_id AND r.block_id = b.block_id
WHERE b.kind = 'entry' AND r.deleted = 0 AND r.occurred_at_ms >= ? AND r.occurred_at_ms < ?
""",
            variables: [
              Variable.withInt(day.millisecondsSinceEpoch),
              Variable.withInt(next.millisecondsSinceEpoch),
            ],
          )
          .get();
      final months = ModMonthStore(db);
      final visibility = ModDayMap(db);
      for (final group in groups) {
        final topic = group.read<String>('topic_id');
        final title = await titleFor(topic);
        if (title == null) continue;
        final blocks = await months.readMonth(
          topicId: topic,
          monthKey: group.read<String>('month_key'),
        );
        for (final block in blocks) {
          if (block.deleted || block.kind != 'entry' || block.dayKey == null) {
            continue;
          }
          final time = DateTime.fromMillisecondsSinceEpoch(block.occurredAtMs);
          if (!DateUtils.isSameDay(time, day)) continue;
          final status = await visibility.readDay(
            topicId: topic,
            dayKey: block.dayKey!,
          );
          if (status != null &&
              (!status.visibleLocal || status.diaryId != null)) {
            continue;
          }
          entries.add((
            identity: (topic: topic, id: block.blockId, block: true),
            time: time,
            title: title,
            body: block.tiptapJson,
          ));
        }
      }
      return entries..sort((a, b) => a.time.compareTo(b.time));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final reading = _selected != null;
    String label(_Entry entry) =>
        entry.identity.topic == null ? text.diaries : text.longRecords;
    String time(_Entry entry) =>
        TimeOfDay.fromDateTime(entry.time).format(context);
    final date = MaterialLocalizations.of(context).formatFullDate(widget.day);
    // Reserve the back button and both title margins. Localized full dates
    // can require more than two lines at accessibility text sizes.
    const spacing = 8.0;
    const leadingWidth = 56.0;
    final available = MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        leadingWidth -
        2 * spacing;
    final style = Theme.of(context).textTheme.titleMedium;
    final measure = TextPainter(
      text: TextSpan(text: date, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.localeOf(context),
    )..layout(maxWidth: available.clamp(1.0, double.infinity));
    final height = measure.height + 12;
    measure.dispose();
    return PopScope(
      canPop: !reading,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && reading) _select(null);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: reading ? BackButton(onPressed: () => _select(null)) : null,
          titleSpacing: spacing,
          leadingWidth: leadingWidth,
          toolbarHeight: height > kToolbarHeight ? height : kToolbarHeight,
          title: Text(
            date,
            style: style,
            softWrap: true,
            overflow: TextOverflow.visible,
          ),
        ),
        body: FutureBuilder<List<_Entry>?>(
          future: _entries,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = snapshot.data;
            if (rows == null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(text.footprintError),
                    TextButton(onPressed: _reload, child: Text(text.refresh)),
                  ],
                ),
              );
            }
            if (reading) {
              final item = rows
                  .where((e) => e.identity == _selected)
                  .singleOrNull;
              if (item == null) return Center(child: Text(text.footprintGone));
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Wrap(
                    spacing: 12,
                    children: [
                      Text('${label(item)} · ${text.footprintRead}'),
                      Text(time(item)),
                    ],
                  ),
                  Text(
                    item.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  if (item.identity.block)
                    modReadingBody(item.body)
                  else if (item.body.isEmpty)
                    Text(text.footprintNoText)
                  else
                    SelectableText(item.body),
                ],
              );
            }
            if (rows.isEmpty) return Center(child: Text(text.footprintEmpty));
            return ListView.builder(
              key: PageStorageKey(widget.day),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final item = rows[i];
                return ListTile(
                  key: ValueKey(item.identity),
                  title: Text(item.title.isEmpty ? label(item) : item.title),
                  subtitle: Text(
                    '${i + 1} · ${label(item)} · ${time(item)}',
                  ),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => _select(item.identity),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
