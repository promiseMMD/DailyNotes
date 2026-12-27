import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:moodiary_data/moodiary_data.dart';

import '../../home/long_record_identity.dart';
import '../../home/mod_month_document.dart';
import '../../home/mod_month_order.dart';

/// Identifies the exact write-ahead copy, even if the same draft key is reused.
typedef AppendRequestRef = ({String key, String digest});

typedef AppendCheck = ({
  AppendRequestRef ref,
  String topicId,
  String title,
  String day,
  String operationId,
  String blockId,
  String revisionId,
  bool verified,
});

typedef AppendChecks = ({List<AppendCheck> items, bool incomplete});

final _id = RegExp(r'^[a-zA-Z0-9_-]{8,120}$');

/// Read the durable request and both pieces of commit evidence in one snapshot.
/// No store.open(), writes, retry, cleanup or inference from a matching title.
Future<AppendChecks> readAppendChecks(MoodiaryDatabase db) => db.transaction(
  () async {
    final rows = await db
        .customSelect(
          "SELECT key, value FROM dn_metadata WHERE key GLOB 'draft:long-record:*:*:append-*:edit' "
          "AND instr(value, '\"attempt\"') > 0 ORDER BY key",
        )
        .get();
    final diaries = DiaryRepository(db);
    final titles = <String, String?>{};
    final checks = <String, AppendCheck>{};
    final duplicates = <String>{};
    var incomplete = false;
    for (final row in rows) {
      final key = row.read<String>('key');
      final value = row.read<String>('value');
      final parts = key.split(':');
      if (parts.length != 6 ||
          parts[4] == 'append-' ||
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
        final day = op['dayKey'] as String;
        final body = op['tiptapJson'] as String;
        if (draft['schemaVersion'] != 1 ||
            op['schemaVersion'] != 1 ||
            op['topicId'] != topic ||
            op['kind'] != 'entry' ||
            op['deleted'] != false ||
            op['parentRevisionId'] != null ||
            draft['parentRevisionId'] != null ||
            !_id.hasMatch(op['operationId'] as String) ||
            !_id.hasMatch(op['revisionId'] as String) ||
            !_id.hasMatch(op['blockId'] as String) ||
            op['blockId'] != draft['blockId'] ||
            !modValidArchiveDay(day) ||
            day != draft['dayKey'] ||
            op['monthKey'] != day.substring(0, 7) ||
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
      if (checks.containsKey(operation) || duplicates.contains(operation)) {
        checks.remove(operation);
        duplicates.add(operation);
        incomplete = true;
        continue;
      }
      final block = op['blockId'] as String;
      final revision = op['revisionId'] as String;
      final day = op['dayKey'] as String;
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
                'entry',
                null,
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
           AND b.topic_id=? AND b.kind='entry' AND r.parent_revision_id IS NULL
           AND r.month_key=? AND r.day_key=? AND r.occurred_at_ms=? AND r.body_json=? AND r.deleted=0''',
            variables: [
              for (final id in [
                operation,
                digest,
                block,
                revision,
                topic,
                month,
                day,
              ])
                Variable.withString(id),
              Variable.withInt(time),
              Variable.withString(body),
            ],
          )
          .getSingleOrNull();
      checks[operation] = (
        ref: (key: key, digest: sha256.convert(utf8.encode(value)).toString()),
        topicId: topic,
        title: title,
        day: day,
        operationId: operation,
        blockId: block,
        revisionId: revision,
        verified: proof != null,
      );
    }
    return (items: checks.values.toList(), incomplete: incomplete);
  },
);
