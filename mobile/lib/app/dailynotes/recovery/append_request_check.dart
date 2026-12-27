import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:moodiary_data/moodiary_data.dart';

import '../../home/long_record_identity.dart';
import '../../home/mod_month_document.dart';
import '../../home/mod_month_order.dart';
import '../../home/mod_month_store.dart';

/// Identifies the exact write-ahead copy, even if the same draft key is reused.
typedef AppendRequestRef = ({String key, String digest});

typedef AppendCheck = ({
  AppendRequestRef ref,
  String topicId,
  String title,
  String month,
  String? day,
  String? parentRevisionId,
  String operationId,
  String blockId,
  String revisionId,
  bool verified,
});

typedef AppendChecks = ({List<AppendCheck> items, bool incomplete});

final _id = RegExp(r'^[a-zA-Z0-9_-]{8,120}$');

/// Read the durable request and both pieces of commit evidence in one snapshot.
/// No store.open(), writes, retry, cleanup or inference from a matching title.
Future<AppendChecks> readAppendChecks(
  MoodiaryDatabase db, {
  bool changes = false,
}) => db.transaction(() => _checkRequests(db, changes: changes));

/// Recheck the exact request, topic visibility and receipt in the same
/// snapshot as the history read. Never fall back to the draft or latest head.
Future<ModStoredBlock?> readVerifiedRevision(
  MoodiaryDatabase db,
  AppendCheck selected,
) => db.transaction(() async {
  if (!selected.verified) return null;
  final current = await _checkRequests(
    db,
    changes: selected.day == null || selected.parentRevisionId != null,
  );
  if (!current.items.contains(selected)) return null;
  return ModMonthStore(db)
      .readRevision(selected.blockId, selected.revisionId, selected.topicId);
});

Future<AppendChecks> _checkRequests(
  MoodiaryDatabase db, {
  required bool changes,
}) async {
  final rows = await db
      .customSelect(
        "SELECT key, value FROM dn_metadata WHERE key GLOB 'draft:long-record:*:*:*:edit' "
        "AND instr(value, '\"attempt\"') > 0 ORDER BY key",
      )
      .get();
  final diaries = DiaryRepository(db);
  final titles = <String, String?>{};
  final checks = <String, AppendCheck>{};
  final seen = <String>{};
  var incomplete = false;
  for (final row in rows) {
    final key = row.read<String>('key');
    final value = row.read<String>('value');
    final parts = key.split(':');
    if (parts.length != 6 ||
        parts[3].startsWith('0000-') ||
        !RegExp(r'^[0-9]{4}-(0[1-9]|1[0-2])$').hasMatch(parts[3])) {
      incomplete = true;
      continue;
    }
    final topic = parts[2];
    if (!titles.containsKey(topic)) {
      final archived = await db
          .customSelect(
            'SELECT 1 FROM dn_metadata WHERE key = ?',
            variables: [Variable.withString('archive:long:$topic')],
          )
          .getSingleOrNull();
      final diary = archived == null
          ? await diaries.getDiaryByBusinessId(topic)
          : null;
      titles[topic] = diary != null && isVisibleLongRecord(diary)
          ? diary.title
          : null;
    }
    final title = titles[topic];
    if (title == null) continue;

    // The key month can predate the chosen append day. Only the recorded
    // operation determines the actual destination month.
    final Map<String, dynamic> op;
    try {
      final draft = jsonDecode(value) as Map<String, dynamic>;
      if (draft['attempt'] == null) continue;
      op = draft['attempt'] as Map<String, dynamic>;
      final day = op['dayKey'] as String?;
      final parent = op['parentRevisionId'] as String?;
      final summary = op['kind'] == 'summary';
      final block = op['blockId'] as String;
      // New entry keys carry a draft nonce. New summaries use a month
      // slot. Existing entries and summaries always use the source block.
      if (parent == null && !summary && modValidArchiveDay(parts[4])) continue;
      final validSlot = parent != null
          ? parts[4] == block &&
                _id.hasMatch(parent) &&
                parent != op['revisionId']
          : summary
          ? parts[4] == 'summary'
          : parts[4].startsWith('append-') && parts[4] != 'append-';
      final validDate = summary
          ? day == null && op['monthKey'] == parts[3]
          : day != null &&
                modValidArchiveDay(day) &&
                op['monthKey'] == day.substring(0, 7);
      final body = op['tiptapJson'] as String;
      if (draft['schemaVersion'] != 1 ||
          op['schemaVersion'] != 1 ||
          op['topicId'] != topic ||
          (!summary && op['kind'] != 'entry') ||
          !validSlot ||
          !validDate ||
          op['deleted'] != false ||
          !op.containsKey('parentRevisionId') ||
          !op.containsKey('dayKey') ||
          parent != draft['parentRevisionId'] ||
          !_id.hasMatch(op['operationId'] as String) ||
          !_id.hasMatch(op['revisionId'] as String) ||
          !_id.hasMatch(block) ||
          block != draft['blockId'] ||
          day != draft['dayKey'] ||
          (op['occurredAtMs'] as int) < 0 ||
          op['occurredAtMs'] != draft['occurredAtMs'] ||
          body != draft['body'] ||
          jsonEncode(op['document']) != jsonEncode(jsonDecode(body))) {
        throw const FormatException('inconsistent_append_request');
      }
      validateModMonthDocument(body);
    } catch (_) {
      incomplete = true;
      continue;
    }
    final operation = op['operationId'] as String;
    if (!seen.add(operation)) {
      checks.remove(operation);
      incomplete = true;
      continue;
    }
    final parent = op['parentRevisionId'] as String?;
    final kind = op['kind'] as String;
    if (changes != (parent != null || kind == 'summary')) continue;
    final block = op['blockId'] as String;
    final revision = op['revisionId'] as String;
    final day = op['dayKey'] as String?;
    final month = op['monthKey'] as String;
    final time = op['occurredAtMs'] as int;
    final body = op['tiptapJson'] as String;
    // Same ordered payload as ModMonthStore.appendRevision. A receipt alone
    // cannot prove that its corresponding saved revision is still readable.
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              block,
              revision,
              topic,
              month,
              kind,
              parent,
              day,
              time,
              body,
              false,
            ]),
          ),
        )
        .toString();
    final proof = await db
        .customSelect(
          '''SELECT 1 FROM mod_month_ops o
         JOIN mod_month_revisions r ON r.block_id=o.block_id AND r.revision_id=o.revision_id
         JOIN mod_month_blocks b ON b.block_id=r.block_id
         WHERE o.operation_id=? AND o.payload_sha256=? AND o.block_id=? AND o.revision_id=?
           AND b.topic_id=? AND b.kind=? AND r.parent_revision_id IS ?
           AND (b.kind!='summary' OR b.month_key=r.month_key)
           AND (r.parent_revision_id IS NULL OR EXISTS (
             SELECT 1 FROM mod_month_revisions p WHERE p.revision_id=r.parent_revision_id
               AND p.block_id=r.block_id AND p.month_key=? AND p.deleted=0))
           AND r.month_key=? AND r.day_key IS ? AND r.occurred_at_ms=? AND r.body_json=? AND r.deleted=0''',
          variables: [
            for (final id in [operation, digest, block, revision, topic, kind])
              Variable.withString(id),
            Variable<String>(parent),
            Variable.withString(parts[3]),
            Variable.withString(month),
            Variable<String>(day),
            Variable.withInt(time),
            Variable.withString(body),
          ],
        )
        .getSingleOrNull();
    checks[operation] = (
      ref: (key: key, digest: sha256.convert(utf8.encode(value)).toString()),
      topicId: topic,
      title: title,
      month: month,
      day: day,
      parentRevisionId: parent,
      operationId: operation,
      blockId: block,
      revisionId: revision,
      verified: proof != null,
    );
  }
  return (items: checks.values.toList(), incomplete: incomplete);
}
