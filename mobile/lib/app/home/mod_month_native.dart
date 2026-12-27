import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart' show uuidV7;

import 'mod_continuous.dart' show ModDiary;
import 'mod_month_document.dart';
import 'mod_month_order.dart' show modValidArchiveDay;
import 'mod_month_store.dart';

String modMonthKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}';
String modDayKey(DateTime value) =>
    '${modMonthKey(value)}-${value.day.toString().padLeft(2, '0')}';

/// One immutable operation. A retry must reuse this entire object, including IDs.
class ModMonthMutation {
  final String operationId;
  final String revisionId;
  final String blockId;
  final String topicId;
  final String monthKey;
  final String kind;
  final String? parentRevisionId;
  final String? dayKey;
  final int occurredAtMs;
  final String tiptapJson;
  final bool deleted;

  const ModMonthMutation({
    required this.operationId, required this.revisionId, required this.blockId,
    required this.topicId, required this.monthKey, required this.kind,
    required this.parentRevisionId, required this.dayKey,
    required this.occurredAtMs, required this.tiptapJson, this.deleted = false,
  });

  factory ModMonthMutation.fromBlock(ModStoredBlock block, {
    required String operationId, required String revisionId,
    required bool deleted,
  }) => ModMonthMutation(
    operationId: operationId, revisionId: revisionId, blockId: block.blockId,
    topicId: block.topicId, monthKey: block.monthKey, kind: block.kind,
    parentRevisionId: block.revisionId, dayKey: block.dayKey,
    occurredAtMs: block.occurredAtMs, tiptapJson: block.tiptapJson,
    deleted: deleted,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': 1, 'topicId': topicId, 'monthKey': monthKey,
    'operationId': operationId, 'revisionId': revisionId, 'blockId': blockId,
    'kind': kind, 'parentRevisionId': parentRevisionId, 'dayKey': dayKey,
    'occurredAtMs': occurredAtMs, 'document': jsonDecode(tiptapJson),
    'deleted': deleted,
  };
}

class ModNativeMonthSnapshot {
  final Diary topic;
  final String monthKey;
  final List<String> months;
  final List<String> readingMonths;
  final List<ModStoredBlock> blocks;
  final int legacyCount;
  final List<Diary> legacyAppends;
  ModNativeMonthSnapshot({required this.topic, required this.monthKey,
    required Iterable<String> months, required Iterable<ModStoredBlock> blocks,
    required this.legacyCount,
    Iterable<Diary> legacyAppends = const [],
    Iterable<String>? readingMonths,
  }) : months = List.unmodifiable(months),
      readingMonths = List.unmodifiable(readingMonths ?? months),
      blocks = List.unmodifiable(blocks),
      legacyAppends = List.unmodifiable(legacyAppends);
}

typedef ModTopicRevision = ({
  String blockId,
  String revisionId,
  String kind,
  String monthKey,
  String? dayKey,
  int editedAtMs,
  bool current,
  bool deleted,
});

typedef ModTopicImpact = ({
  String title,
  int days,
  int activeAppends,
  int summaries,
  int historicalRevisions,
  int trashedItems,
});

typedef ModTrashedAppend = ({
  String topicId,
  String blockId,
  String revisionId,
  String monthKey,
  String? dayKey,
  int occurredAtMs,
});

typedef ModDayRestoreFailure = ({
  ModAppendIdentity identity,
  int occurredAtMs,
  String? title,
  String code,
});

// Native blocks and legacy diaries have separate ID namespaces.
typedef ModAppendIdentity = ({String id, bool legacy});

typedef ModDayRestoreResult = ({
  int restored,
  Set<ModAppendIdentity> restoredEntries,
  List<ModDayRestoreFailure> failures,
});

/// Same DB connection and CAS store as the PC HTTP handler; never creates a
/// temporary Diary, projection, technical tag or cloud-sync acknowledgement.
class ModNativeMonthRepository {
  final ModMonthStore store;
  final DiaryRepository diaries;
  final void Function(String topicId)? onCommitted;
  ModNativeMonthRepository({required this.store, required this.diaries,
    this.onCommitted});

  Future<Diary> _topic(String id) async {
    final topic = await diaries.getDiaryByBusinessId(id);
    if (topic == null || !topic.show || !ModDiary.isTopic(topic)) {
      throw const ModMonthStoreException('topic_not_available');
    }
    return topic;
  }

  Future<ModNativeMonthSnapshot> load(String topicId, String monthKey) =>
      store.db.transaction(() async {
    final topic = await _topic(topicId);
    final blocks = await store.readMonth(topicId: topicId, monthKey: monthKey,
      includeDeleted: true);
    for (final block in blocks) {
      validateModMonthDocument(block.tiptapJson);
      // A corrupt/imported timestamp or date must fail this snapshot before
      // native date widgets can throw or normalize it into another archive day.
      if (block.occurredAtMs < 0) {
        throw const ModMonthStoreException('invalid_event_time');
      }
      try { DateTime.fromMillisecondsSinceEpoch(block.occurredAtMs); }
      catch (_) { throw const ModMonthStoreException('invalid_event_time'); }
      final day = block.dayKey;
      if (block.kind == 'entry') {
        final parsed = day == null ? null : DateTime.tryParse(day);
        if (parsed == null || modDayKey(parsed) != day ||
            !day!.startsWith('$monthKey-')) {
          throw const ModMonthStoreException('invalid_record_day');
        }
      } else if (block.kind != 'summary' || day != null) {
        throw const ModMonthStoreException('invalid_block_kind');
      }
    }
    final months = {...await store.monthKeysForTopic(topicId), monthKey}.toList()
      ..sort((a, b) => b.compareTo(a));
    for (final key in months) {
      final date = DateTime.tryParse('$key-01');
      if (!RegExp(r'^[0-9]{4}-(0[1-9]|1[0-2])$').hasMatch(key) ||
          date == null || date.year < 1 || modMonthKey(date) != key) {
        throw const ModMonthStoreException('invalid_month_index');
      }
    }
    final all = await diaries.getAllDiaries();
    return ModNativeMonthSnapshot(topic: topic, monthKey: monthKey,
      months: months, blocks: blocks,
      readingMonths: {
        ...months,
        for (final diary in all)
          if (diary.show && legacyAppendParentId(diary) == topicId)
            modMonthKey(diary.time.toLocal()),
      },
      legacyCount: all.where((d) => d.show &&
        ModDiary.topicIdOf(d) == topicId).length,
      legacyAppends: all.where(
        (diary) => diary.show &&
            legacyAppendParentId(diary) == topicId &&
            legacyAppendDay(diary).startsWith('$monthKey-'),
      ),
    );
  });

  /// Use the saved revision's month, not its edit timestamp or today's head.
  Future<List<String>> historyMonths(String topicId) =>
      store.db.transaction(() async {
        await _topic(topicId);
        final rows = await store.db.customSelect(
          '''
          SELECT DISTINCT r.month_key
          FROM mod_month_blocks b
          JOIN mod_month_revisions r ON r.block_id = b.block_id
          WHERE b.topic_id = ?
          ORDER BY r.month_key DESC
          ''',
          variables: [Variable.withString(topicId)],
        ).get();
        final months = rows.map((row) => row.read<String>('month_key')).toList();
        if (months.any((month) => !modValidArchiveDay('$month-01'))) {
          throw const ModMonthStoreException('invalid_month');
        }
        return months;
      });

  /// Reads saved revision metadata. The body is loaded only on selection.
  Future<List<ModTopicRevision>> listTopicHistory(String topicId, {
    required int limit,
    String? monthKey,
    String? blockId,
  }) => store.db.transaction(() async {
    await _topic(topicId);
    final rows = await store.db.customSelect(
      """
      SELECT b.block_id, b.kind, r.revision_id, r.edited_at_ms,
             r.month_key, r.day_key, r.deleted,
             CASE WHEN h.revision_id = r.revision_id AND
               (SELECT COUNT(*) FROM mod_month_heads WHERE block_id = b.block_id) = 1
               THEN 1 ELSE 0 END AS is_current
      FROM mod_month_revisions r
      JOIN mod_month_blocks b ON b.block_id = r.block_id
      LEFT JOIN mod_month_heads h
        ON h.block_id = b.block_id AND h.revision_id = r.revision_id
      WHERE b.topic_id = ?
        ${monthKey == null ? '' : 'AND r.month_key = ?'}
        ${blockId == null ? '' : 'AND b.block_id = ?'}
      ORDER BY r.edited_at_ms DESC, r.revision_id DESC
      LIMIT ?
      """,
      variables: [
        Variable.withString(topicId),
        if (monthKey != null) Variable.withString(monthKey),
        if (blockId != null) Variable.withString(blockId),
        Variable.withInt(limit),
      ],
    ).get();
    return [
      for (final row in rows)
        (
          blockId: row.read<String>('block_id'),
          revisionId: row.read<String>('revision_id'),
          kind: row.read<String>('kind'),
          monthKey: row.read<String>('month_key'),
          dayKey: row.readNullable<String>('day_key'),
          editedAtMs: row.read<int>('edited_at_ms'),
          current: row.read<int>('is_current') == 1,
          deleted: row.read<int>('deleted') != 0,
        ),
    ];
  });

  Future<ModStoredBlock> readTopicRevision(String topicId, ModTopicRevision selected) =>
      store.db.transaction(() async {
        await _topic(topicId);
        return store.readRevision(selected.blockId, selected.revisionId, topicId);
      });

  /// Counts the local records associated with a topic without changing them.
  Future<ModTopicImpact> readDeletionImpact(String topicId, {Diary? expectedTrashedTopic}) =>
      store.db.transaction(() async {
        // Only this read-only count may use a recycle-bin snapshot. Never
        // relax the visible-topic check for loading, editing or restoring.
        final Diary topic;
        if (expectedTrashedTopic == null) {
          topic = await _topic(topicId);
        } else {
          final current = await diaries.getDiaryByBusinessId(topicId);
          if (current == null || current.show || !ModDiary.isTopic(current) ||
              ModDiary.isChild(current) || current != expectedTrashedTopic) {
            throw const ModMonthStoreException('topic_not_available');
          }
          topic = current;
        }
        final rows = await store.db.customSelect(
          """
          SELECT b.block_id, b.kind, b.month_key, r.month_key AS revision_month,
                 r.day_key, r.deleted, r.block_id AS revision_block_id
          FROM mod_month_blocks b
          LEFT JOIN mod_month_heads h ON h.block_id = b.block_id
          LEFT JOIN mod_month_revisions r ON r.revision_id = h.revision_id
          WHERE b.topic_id = ?
          """,
          variables: [Variable.withString(topicId)],
        ).get();
        final blocks = <String>{};
        final days = <String>{};
        var activeAppends = 0;
        var summaries = 0;
        var trashedItems = 0;
        for (final row in rows) {
          final id = row.read<String>('block_id');
          final month = row.read<String>('month_key');
          if (!blocks.add(id) ||
              row.readNullable<String>('revision_block_id') != id ||
              row.readNullable<String>('revision_month') != month) {
            throw const ModMonthStoreException('invalid_recovery_head');
          }
          final day = row.readNullable<String>('day_key');
          final deleted = row.read<int>('deleted') != 0;
          switch (row.read<String>('kind')) {
            case 'entry' when day != null &&
                modValidArchiveDay(day) && day.startsWith('$month-'):
              days.add(day);
              if (!deleted) activeAppends++;
            case 'summary' when day == null:
              summaries++;
            default:
              throw const ModMonthStoreException('invalid_record_day');
          }
          if (deleted) trashedItems++;
        }

        for (final diary in await diaries.getAllDiaries()) {
          if (!diary.tags.contains('${ModDiary.entryPrefix}$topicId')) continue;
          if (legacyAppendParentId(diary) != topicId) {
            throw const ModMonthStoreException('invalid_legacy_parent');
          }
          days.add(legacyAppendDay(diary));
          if (diary.show) {
            activeAppends++;
          } else {
            trashedItems++;
          }
        }

        final versions = await store.db.customSelect(
          'SELECT COUNT(*) AS count FROM mod_month_revisions r '
          'JOIN mod_month_blocks b ON b.block_id = r.block_id WHERE b.topic_id = ?',
          variables: [Variable.withString(topicId)],
        ).getSingle();
        return (
          title: topic.title,
          days: days.length,
          activeAppends: activeAppends,
          summaries: summaries,
          historicalRevisions: versions.read<int>('count') - blocks.length,
          trashedItems: trashedItems,
        );
      });

  /// Read raw current heads for an explicit recovery screen after the normal
  /// snapshot fails validation. This never authorizes edits or treats any body
  /// as a valid document. Check ownership before exposing a head: a damaged
  /// index must not display a revision belonging to a different block.
  Future<List<ModStoredBlock>> readRecoveryMonth(
    String topicId,
    String monthKey,
  ) => store.db.transaction(() async {
    await _topic(topicId);
    final heads = await store.db.customSelect(
      'SELECT b.block_id AS owner_block_id, r.block_id AS revision_block_id '
      'FROM mod_month_blocks b '
      'LEFT JOIN mod_month_heads h ON b.block_id = h.block_id '
      'LEFT JOIN mod_month_revisions r ON h.revision_id = r.revision_id '
      'WHERE b.topic_id = ? AND b.month_key = ?',
      variables: [Variable.withString(topicId), Variable.withString(monthKey)],
    ).get();
    for (final row in heads) {
      if (row.readNullable<String>('revision_block_id') !=
          row.read<String>('owner_block_id')) {
        throw const ModMonthStoreException('invalid_recovery_head');
      }
    }
    final blocks = await store.readMonth(
      topicId: topicId,
      monthKey: monthKey,
      includeDeleted: true,
    );
    if (blocks.length != heads.length) {
      throw const ModMonthStoreException('invalid_recovery_head');
    }
    return List.unmodifiable(blocks);
  });

  /// Lists current deleted append revisions without loading document bodies.
  Future<List<ModTrashedAppend>> listTrashedAppends() async {
    final rows = await store.db.customSelect("""
      SELECT b.topic_id, b.block_id, b.month_key, r.revision_id,
             r.day_key, r.occurred_at_ms
      FROM mod_month_blocks b
      JOIN mod_month_heads h ON h.block_id = b.block_id
      JOIN mod_month_revisions r
        ON r.block_id = b.block_id AND r.revision_id = h.revision_id
      WHERE b.kind = 'entry' AND r.deleted = 1
        AND r.month_key = b.month_key
        AND (SELECT COUNT(*) FROM mod_month_heads WHERE block_id = b.block_id) = 1
      ORDER BY r.occurred_at_ms DESC, b.created_ms DESC, b.block_id DESC
    """).get();
    return [
      for (final row in rows)
        (
          topicId: row.read<String>('topic_id'),
          blockId: row.read<String>('block_id'),
          revisionId: row.read<String>('revision_id'),
          monthKey: row.read<String>('month_key'),
          dayKey: row.readNullable<String>('day_key'),
          occurredAtMs: row.read<int>('occurred_at_ms'),
        ),
    ];
  }

  Future<bool> restoreTopic(Diary selected) {
    if (selected.show || !ModDiary.isTopic(selected) || ModDiary.isChild(selected)) {
      return Future.value(false);
    }
    return diaries.updateADiaryIfCurrent(
      newDiary: touched(selected.copyWith(show: true)),
      expectedSnapshot: selected,
      index: .skip,
    );
  }

  static String? legacyAppendParentId(Diary diary) {
    if (ModDiary.isTopic(diary)) return null;
    final links = diary.tags.where((tag) => tag.startsWith(ModDiary.entryPrefix));
    final link = links.singleOrNull;
    if (link == null || link.length == ModDiary.entryPrefix.length) return null;
    return link.substring(ModDiary.entryPrefix.length);
  }

  static String legacyAppendDay(Diary diary) => modDayKey(diary.time.toLocal());

  Future<void> restoreLegacyAppend(Diary selected) async {
    final parentId = legacyAppendParentId(selected);
    if (parentId == null) {
      throw const ModMonthStoreException('invalid_legacy_parent');
    }
    final result = await diaries.restoreLinkedDiary(
      expectedSnapshot: selected,
      parentId: parentId,
      matchesParent: (diary) => ModDiary.isTopic(diary) && !ModDiary.isChild(diary),
    );
    switch (result) {
      case .updated:
        _notifyCommitted(parentId);
      case .stale:
        throw const ModMonthStoreException('stale_revision');
      case .parentUnavailable:
        throw const ModMonthStoreException('topic_not_available');
    }
  }

  Future<int> trashLegacyDay({
    required String topicId,
    required String dayKey,
    required List<Diary> expected,
  }) async {
    final selection = List<Diary>.of(expected);
    await _trashLegacyEntries(topicId: topicId, dayKey: dayKey, expected: selection);
    _notifyCommitted(topicId);
    return selection.length;
  }

  Future<void> _trashLegacyEntries({
    required String topicId,
    required String dayKey,
    required List<Diary> expected,
    Future<void> Function(MoodiaryDatabase)? writeRelated,
  }) async {
    if (!modValidArchiveDay(dayKey)) {
      throw const ModMonthStoreException('invalid_day_selection');
    }
    final start = DateTime.parse(dayKey);
    final next = DateTime(start.year, start.month, start.day + 1);
    final result = await diaries.trashLinkedDiaries(
      parentId: topicId,
      start: start,
      end: next.subtract(const Duration(microseconds: 1)),
      matchesParent: (diary) => ModDiary.isTopic(diary) && !ModDiary.isChild(diary),
      matchesEntry: (diary) =>
          legacyAppendParentId(diary) == topicId && legacyAppendDay(diary) == dayKey,
      expectedSnapshots: expected,
      writeRelated: writeRelated,
    );
    switch (result) {
      case .updated:
        return;
      case .stale:
        throw const ModMonthStoreException('stale_day');
      case .parentUnavailable:
        throw const ModMonthStoreException('topic_not_available');
    }
  }

  Future<ModStoredBlock> restoreAppend(ModTrashedAppend selected) async {
    await _topic(selected.topicId);
    final block = await store.readCurrentRevision(
      topicId: selected.topicId,
      blockId: selected.blockId,
      revisionId: selected.revisionId,
    );
    if (block.kind != 'entry' ||
        !block.deleted ||
        block.monthKey != selected.monthKey ||
        block.dayKey != selected.dayKey) {
      throw const ModMonthStoreException('stale_revision');
    }
    // Imported timestamps can be outside Dart's supported range.
    DateTime.fromMillisecondsSinceEpoch(block.occurredAtMs, isUtc: true);
    return commit(
      ModMonthMutation.fromBlock(
        block,
        operationId: uuidV7(),
        revisionId: uuidV7(),
        deleted: false,
      ),
    );
  }

  /// Restores only the exact entries shown in the day preview. Each entry
  /// commits independently, so a conflict cannot roll back successful entries.
  Future<ModDayRestoreResult> restoreDay({
    required String topicId,
    required String dayKey,
    required List<ModTrashedAppend> appends,
    List<Diary> legacyAppends = const [],
  }) async {
    final selection = <String, ModTrashedAppend>{};
    for (final append in appends) {
      if (append.topicId != topicId || append.dayKey != dayKey) {
        throw const ModMonthStoreException('invalid_day_selection');
      }
      selection.putIfAbsent(append.blockId, () => append);
    }
    final legacySelection = <String, Diary>{};
    for (final append in legacyAppends) {
      if (legacyAppendParentId(append) != topicId || legacyAppendDay(append) != dayKey) {
        throw const ModMonthStoreException('invalid_day_selection');
      }
      legacySelection.putIfAbsent(append.id, () => append);
    }

    final failures = <ModDayRestoreFailure>[];
    final restoredEntries = <ModAppendIdentity>{};
    Future<void> restore(
      ModAppendIdentity identity,
      Future<void> Function() action,
      int occurredAtMs, {
      String? title,
    }) async {
      try {
        await action();
        restoredEntries.add(identity);
      } on ModMonthStoreException catch (error) {
        failures.add((identity: identity, occurredAtMs: occurredAtMs, title: title, code: error.code));
      } catch (error, stack) {
        logger.e('Long record entry restore failed', error: error, stackTrace: stack);
        failures.add((identity: identity, occurredAtMs: occurredAtMs, title: title, code: 'write_failed'));
      }
    }

    for (final append in selection.values) {
      await restore((id: append.blockId, legacy: false), () async {
        await restoreAppend(append);
      }, append.occurredAtMs);
    }
    for (final append in legacySelection.values) {
      await restore(
        (id: append.id, legacy: true),
        () => restoreLegacyAppend(append),
        append.time.millisecondsSinceEpoch,
        title: append.title,
      );
    }
    return (
      restored: restoredEntries.length,
      restoredEntries: Set<ModAppendIdentity>.unmodifiable(restoredEntries),
      failures: List<ModDayRestoreFailure>.unmodifiable(failures),
    );
  }

  /// Moves the confirmed native and legacy entries together as one transaction.
  Future<int> trashDay({
    required String topicId,
    required String dayKey,
    required Map<String, String> expectedRevisions,
    List<Diary> expectedLegacy = const [],
  }) async {
    if (!modValidArchiveDay(dayKey) ||
        (expectedRevisions.isEmpty && expectedLegacy.isEmpty)) {
      throw const ModMonthStoreException('invalid_day_selection');
    }
    final revisions = Map<String, String>.of(expectedRevisions);
    final legacy = List<Diary>.of(expectedLegacy);
    final monthKey = dayKey.substring(0, 7);
    await _trashLegacyEntries(
      topicId: topicId,
      dayKey: dayKey,
      expected: legacy,
      writeRelated: (database) async {
        if (!identical(database, store.db)) {
          throw const ModMonthStoreException('database_mismatch');
        }
        final blocks = await readRecoveryMonth(topicId, monthKey);
        final entries = blocks
            .where((block) =>
                block.kind == 'entry' && block.dayKey == dayKey && !block.deleted)
            .toList();
        if (entries.length != revisions.length ||
            entries.any((entry) => revisions[entry.blockId] != entry.revisionId)) {
          throw const ModMonthStoreException('stale_day');
        }

        for (final entry in entries) {
          await _writeOperation(
            ModMonthMutation.fromBlock(
              entry,
              operationId: uuidV7(),
              revisionId: uuidV7(),
              deleted: true,
            ),
          );
        }
      },
    );
    _notifyCommitted(topicId);
    return revisions.length + legacy.length;
  }

  Future<ModStoredBlock> _writeOperation(ModMonthMutation operation) =>
      store.appendRevision(
        operationId: operation.operationId,
        blockId: operation.blockId,
        revisionId: operation.revisionId,
        topicId: operation.topicId,
        monthKey: operation.monthKey,
        kind: operation.kind,
        parentRevisionId: operation.parentRevisionId,
        dayKey: operation.dayKey,
        occurredAtMs: operation.occurredAtMs,
        tiptapJson: operation.tiptapJson,
        deleted: operation.deleted,
      );

  void _notifyCommitted(String topicId) {
    try {
      onCommitted?.call(topicId);
    } catch (_) {
      // A notification cannot invalidate a committed write.
    }
  }

  Future<ModStoredBlock> commit(ModMonthMutation operation) async {
    final saved = await store.db.transaction(() async {
      await _topic(operation.topicId);
      return _writeOperation(operation);
    });
    _notifyCommitted(operation.topicId);
    return saved;
  }
}

String modBlockText(String json) {
  final text = StringBuffer();
  void visit(Object? node) {
    if (node is! Map) return;
    if (node['type'] == 'text') text.write(node['text']);
    if (node['type'] == 'hardBreak') text.writeln();
    if (node['content'] case final List content) {
      for (final child in content) { visit(child); }
    }
    if (node['type'] == 'paragraph' || node['type'] == 'heading') text.writeln();
  }
  visit(jsonDecode(json));
  return text.toString().trim();
}
