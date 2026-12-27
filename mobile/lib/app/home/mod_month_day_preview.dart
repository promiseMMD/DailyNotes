// W9.5.1: read-only per-day previews for the native month workspace.
// No Diary writes, no WebDAV sync/backup status, no migration.
import 'package:moodiary_models/moodiary_models.dart' show Diary;

import 'mod_month_native.dart' show ModNativeMonthRepository, modBlockText;
import 'mod_month_order.dart';
import 'mod_month_store.dart';

class ModDayPreview {
  final String topicId;
  final String monthKey;
  final String dayKey;
  final int count;
  final List<ModStoredBlock> recent;

  ModDayPreview({
    required this.topicId,
    required this.monthKey,
    required this.dayKey,
    required this.count,
    required Iterable<ModStoredBlock> recent,
  }) : recent = List<ModStoredBlock>.unmodifiable(recent);

  /// Display-only text. Never persist this truncated/flattened representation.
  String get previewText => recent
      .map((block) => modBlockText(block.tiptapJson))
      .where((text) => text.isNotEmpty)
      .join(' · ');
}

/// One row per logical day. The last 3 entries in event-time ordering are
/// displayed in ascending order. editedAt never changes their ordering.
/// Deletions and monthly summaries are excluded; corrupt/mixed snapshots fail
/// closed instead of silently generating misleading preview cards.
List<ModDayPreview> buildModDayPreviews({
  required String topicId,
  required String monthKey,
  required Iterable<ModStoredBlock> blocks,
}) {
  validateModPreviewBlocks(topicId, monthKey, blocks);
  final grouped = <String, List<ModStoredBlock>>{};
  for (final block in blocks) {
    if (block.deleted || block.kind != 'entry') continue;
    grouped.putIfAbsent(block.dayKey!, () => <ModStoredBlock>[]).add(block);
  }
  final days = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
  return List<ModDayPreview>.unmodifiable(
    days.map((day) {
      final ordered = grouped[day]!..sort(modCompareBlocks);
      return ModDayPreview(
        topicId: topicId,
        monthKey: monthKey,
        dayKey: day,
        count: ordered.length,
        recent: ordered.skip(ordered.length > 3 ? ordered.length - 3 : 0),
      );
    }),
  );
}

void validateModPreviewBlocks(
  String topicId,
  String monthKey,
  Iterable<ModStoredBlock> blocks,
) {
  if (!RegExp(r'^[0-9]{4}-(0[1-9]|1[0-2])$').hasMatch(monthKey)) {
    throw StateError('invalid_preview_month');
  }
  final ids = <String>{};
  for (final block in blocks) {
    if (block.topicId != topicId || block.monthKey != monthKey) {
      throw StateError('mixed_preview_snapshot');
    }
    if (!ids.add(block.blockId)) {
      throw StateError('duplicate_preview_block');
    }
    if (block.kind == 'summary') {
      if (block.dayKey != null) throw StateError('invalid_summary_day');
      continue;
    }
    if (block.kind != 'entry') throw StateError('unknown_preview_kind');
    final day = block.dayKey;
    if (day == null ||
        !RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(day) ||
        !day.startsWith('$monthKey-')) {
      throw StateError('invalid_preview_day');
    }
    final y = int.parse(day.substring(0, 4));
    final m = int.parse(day.substring(5, 7));
    final d = int.parse(day.substring(8, 10));
    final canonical = DateTime.utc(y, m, d);
    if (canonical.year != y || canonical.month != m || canonical.day != d) {
      throw StateError('invalid_preview_day');
    }
  }
}

/// A read projection only. Legacy IDs must never become native edit targets.
class ModTimelineRow {
  ModTimelineRow.native(ModStoredBlock source)
    : block = source,
      dayKey = source.dayKey,
      time = source.occurredAtMs,
      id = source.blockId,
      _legacyText = null;

  ModTimelineRow.old(Diary source)
    : block = null,
      dayKey = ModNativeMonthRepository.legacyAppendDay(source),
      time = source.time.millisecondsSinceEpoch,
      id = source.id,
      _legacyText = source.contentText;

  final ModStoredBlock? block;
  final String? dayKey;
  final int time;
  final String id;
  final String? _legacyText;
  bool get legacy => block == null;
  int get _created => block?.createdAtMs ?? time;
  late final String text = _legacyText ?? modBlockText(block!.tiptapJson);

  static int compare(ModTimelineRow a, ModTimelineRow b) {
    final day = (a.dayKey ?? '').compareTo(b.dayKey ?? '');
    if (day != 0) return day;
    final time = a.time.compareTo(b.time);
    if (time != 0) return time;
    final created = a._created.compareTo(b._created);
    if (created != 0) return created;
    final id = a.id.compareTo(b.id);
    if (id != 0 || a.legacy == b.legacy) return id;
    return a.legacy ? 1 : -1;
  }
}

List<ModTimelineRow> modTimelineRows(
  Iterable<ModStoredBlock> blocks,
  Iterable<Diary> legacyAppends, {
  bool recycle = false,
}) => [
  for (final block in blocks)
    if (block.deleted == recycle &&
        (recycle || block.kind == 'entry' && block.dayKey != null))
      ModTimelineRow.native(block),
  if (!recycle)
    for (final diary in legacyAppends) ModTimelineRow.old(diary),
]..sort(ModTimelineRow.compare);
