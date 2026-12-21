import 'package:flutter/foundation.dart' show listEquals;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import 'mod_month_native.dart';
import 'mod_month_order.dart' show modValidArchiveDay;

typedef _Entry = ({
  ModAppendIdentity identity,
  String? revision,
  DateTime time,
  String? title,
});

typedef _Days = Map<String, List<_Entry>>;

String _label(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

/// Only the metadata already visible in the long-record recycle bin. Never
/// load active entries or revision bodies through the deleted parent.
class LongRecordRecycleScopePage extends StatefulWidget {
  const LongRecordRecycleScopePage({
    super.key,
    required this.topic,
    required this.repository,
    required this.expected,
  });

  final Diary topic;
  final ModNativeMonthRepository repository;
  final ModTopicImpact expected;

  @override
  State<LongRecordRecycleScopePage> createState() => _ScopeState();
}

class _ScopeState extends State<LongRecordRecycleScopePage> {
  late Future<_Days> _days = _read();

  Future<_Days> _read() {
    final repo = widget.repository;
    final topic = widget.topic;
    final expected = widget.expected;
    return repo.store.db.transaction(() async {
      final report = await repo.readDeletionImpact(
        topic.id,
        expectedTrashedTopic: topic,
      );
      if (report != expected) throw StateError('changed_impact');
      final days = <String, List<_Entry>>{};
      final seen = <ModAppendIdentity>{};
      void add(String day, _Entry entry) {
        if (!modValidArchiveDay(day) || !seen.add(entry.identity)) {
          throw StateError('invalid_recycle_scope');
        }
        (days[day] ??= []).add(entry);
      }

      for (final row in await repo.listTrashedAppends()) {
        if (row.topicId != topic.id) continue;
        final day = row.dayKey;
        if (day == null) throw StateError('missing_day');
        add(day, (
          identity: (id: row.blockId, legacy: false),
          revision: row.revisionId,
          time: DateTime.fromMillisecondsSinceEpoch(row.occurredAtMs),
          title: null,
        ));
      }
      for (final row in await repo.diaries.getRecycleBinDiaries()) {
        if (ModNativeMonthRepository.legacyAppendParentId(row) != topic.id) {
          continue;
        }
        add(ModNativeMonthRepository.legacyAppendDay(row), (
          identity: (id: row.id, legacy: true),
          revision: null,
          time: row.time.toLocal(),
          title: row.title,
        ));
      }
      // The impact total can also include deleted monthly summaries.
      if (seen.length > report.trashedItems) throw StateError('invalid_count');
      return days;
    });
  }

  void _reload() {
    setState(() {
      _days = _read();
    });
  }

  Future<void> _openDay(String day, List<_Entry> entries) async {
    final title = widget.topic.title;
    final check = _read().then<bool?>(
      (days) => listEquals(days[day], entries),
      onError: (Object _) => null,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _DayEntries(
          topicTitle: title,
          day: day,
          entries: entries,
          check: check,
        ),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(t.month.impactTrashedItems)),
      body: SafeArea(
        child: FutureBuilder<_Days>(
          future: _days,
          builder: (context, result) {
            if (result.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final days = result.data;
            if (days == null || result.hasError) {
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(t.month.impactUnknown),
                  TextButton(onPressed: _reload, child: Text(t.common.retry)),
                ],
              );
            }
            final dates = days.keys.toList()..sort((a, b) => b.compareTo(a));
            final count = days.values.fold<int>(
              0,
              (n, rows) => n + rows.length,
            );
            final other = widget.expected.trashedItems - count;
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: dates.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.topic.title.isEmpty
                            ? t.common.untitled
                            : widget.topic.title,
                        style: context.theme.typography.titleMedium.onSurface,
                      ),
                      Text(
                        _label(
                          '已删除的追加 · ${dates.length} 天，共 $count 条',
                          'Deleted entries · $count across ${dates.length} days',
                        ),
                      ),
                      if (other > 0)
                        Text(
                          _label(
                            '另有 $other 个关联项未列入追加明细。',
                            '$other other items are not included in the entry list.',
                          ),
                        ),
                      Text(
                        _label(
                          '恢复主题后，已删除的追加仍需单独恢复。',
                          'Deleted entries must be restored separately after restoring the topic.',
                        ),
                      ),
                      const Divider(),
                    ],
                  );
                }
                final day = dates[i - 1];
                final entries = days[day]!;
                final old = entries.where((e) => e.identity.legacy).length;
                final current = entries.length - old;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(day),
                  subtitle: Text(
                    _label(
                      '原生追加 $current 条 · 旧格式追加 $old 条',
                      'Native: $current · Legacy: $old',
                    ),
                  ),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => _openDay(day, entries),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _DayEntries extends StatelessWidget {
  const _DayEntries({
    required this.topicTitle,
    required this.day,
    required this.entries,
    required this.check,
  });

  final String topicTitle;
  final String day;
  final List<_Entry> entries;
  final Future<bool?> check;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(day)),
      body: SafeArea(
        child: FutureBuilder<bool?>(
          future: check,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.data != true) {
              return ListTile(
                title: Text(
                  snapshot.data == null
                      ? t.dailynotesNavigation.longRecycleLoadFailed
                      : t.dailynotesNavigation.recycleRevisionConflict,
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: entries.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return ListTile(
                    title: Text(
                      topicTitle.isEmpty ? t.common.untitled : topicTitle,
                    ),
                    subtitle: Text(
                      t.dailynotesNavigation.longRecycleNeedsParent,
                    ),
                  );
                }
                final item = entries[index - 1];
                final type = item.identity.legacy
                    ? _label('旧格式追加', 'Legacy entry')
                    : _label('原生追加', 'Native entry');
                return ListTile(
                  key: ValueKey(item.identity),
                  title: Text('$type · ${TimeFormat.listDateTime(item.time)}'),
                  subtitle: item.title == null
                      ? null
                      : Text(
                          item.title!.isEmpty ? t.common.untitled : item.title!,
                        ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
