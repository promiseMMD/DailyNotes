import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:moodiary_data/moodiary_data.dart';

import '../../home/long_record_identity.dart';
import '../todos/fixed_weekly.dart';
import 'folder_alias.dart';
import 'foreground_usage.dart';
import 'rich_document_guard.dart';

part 'local_knowledge_index.dart';

const _noteArchivePrefix = 'archive:note:';
const _longRecordArchivePrefix = 'archive:long:';
const _ordinaryFactPrefix = 'task:ordinary:completion:';
const _folderAliasKind = 'folderAlias';

DateTime _date(Map<String, dynamic> value, String key) =>
    DateTime.parse(value[key] as String);
DateTime? _optionalDate(Map<String, dynamic> value, String key) =>
    value[key] == null ? null : _date(value, key);

@immutable
class DailyNote {
  final String id, title, body;
  final String? folderId;
  final String? documentJson;
  final int? documentVersion;

  /// Database revision of this exact snapshot; never included in the payload.
  final int? storageRevision;
  final List<String> tags;
  final DateTime createdAt, updatedAt;
  final DateTime? deletedAt;

  DailyNote({
    required this.id,
    required this.title,
    required this.body,
    this.folderId,
    this.documentJson,
    this.documentVersion,
    this.storageRevision,
    List<String> tags = const [],
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  }) : tags = List.unmodifiable(tags);

  factory DailyNote.fromJson(
    Map<String, dynamic> value, {
    int? storageRevision,
  }) => DailyNote(
    id: value['id'] as String,
    title: value['title'] as String,
    body: value['body'] as String,
    folderId: value['folderId'] as String?,
    documentJson: value['documentJson'] as String?,
    documentVersion: value['documentVersion'] as int?,
    storageRevision: storageRevision,
    tags: (value['tags'] as List<dynamic>).cast<String>(),
    createdAt: _date(value, 'createdAt'),
    updatedAt: _date(value, 'updatedAt'),
    deletedAt: _optionalDate(value, 'deletedAt'),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'folderId': folderId,
    if (documentJson != null) 'documentJson': documentJson,
    if (documentVersion != null) 'documentVersion': documentVersion,
    'tags': tags,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
  };
}

class DailyTaskEditConflict implements Exception {
  const DailyTaskEditConflict();
}

/// The note changed after this editor obtained its snapshot.
class DailyNoteRevisionConflict implements Exception {
  const DailyNoteRevisionConflict();
}

typedef TopicRestoreResult = ({
  bool restored,
  bool movedToRoot,
  int skippedChildren,
  int pendingNotes,
  int missingNotes,
});

typedef NoteRestoreNotice = ({String title, List<String> trashed, int missing});

class DailyNoteRestoreFolderConflict implements Exception {
  const DailyNoteRestoreFolderConflict();
}

/// A confirmed destination was changed before the note could be committed.
class DailyFolderPathConflict implements Exception {
  const DailyFolderPathConflict();
}

@immutable
class DailyFolderPathSnapshot {
  final String? folderId;
  final List<String> _names;
  final String _fingerprint;

  const DailyFolderPathSnapshot._(this.folderId, this._names, this._fingerprint);

  String get path => _names.join(' / ');

  /// Quote literal separators within a name before joining the captured levels.
  /// This label is for display only. Moves still use the full snapshot.
  String locationLabel(String uncategorized) {
    if (folderId == null) return uncategorized;
    return _names.map((name) {
      if (name.contains(' / ') ||
          name.contains('「') ||
          name.contains('」') ||
          (_names.length == 1 && name == uncategorized)) {
        return '「${name.replaceAll('「', '「「').replaceAll('」', '」」')}」';
      }
      return name;
    }).join(' / ');
  }

  bool matches(DailyFolderPathSnapshot? other) =>
      other != null &&
      folderId == other.folderId &&
      _fingerprint == other._fingerprint;
}

@immutable
class DailyFolder {
  final String id, name;
  final String? parentId;
  final DateTime createdAt, updatedAt;
  const DailyFolder({
    required this.id,
    required this.name,
    this.parentId,
    required this.createdAt,
    required this.updatedAt,
  });
  String get title => name;
  factory DailyFolder.fromJson(Map<String, dynamic> value) => DailyFolder(
    id: value['id'] as String,
    name: value['name'] as String,
    parentId: value['parentId'] as String?,
    createdAt: _date(value, 'createdAt'),
    updatedAt: _date(value, 'updatedAt'),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'parentId': parentId,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };
}

/// A read-only preview of exactly which direct children a removal will affect.
/// The private fingerprint prevents confirming one impact and applying another.
class DailyFolderRemovalPlan {
  final String folderId, folderName;
  final String? parentId;
  final int noteCount, trashedNoteCount;
  // These identities and original names belong to the fingerprinted preview.
  // Only the committed state can tell us their final names and paths.
  final List<({String id, String name})> childFolders;
  int get childFolderCount => childFolders.length;
  final String _fingerprint;

  const DailyFolderRemovalPlan._({
    required this.folderId,
    required this.folderName,
    required this.parentId,
    required this.noteCount,
    required this.trashedNoteCount,
    required this.childFolders,
    required this._fingerprint,
  });
}

@immutable
class KnowledgeTopic {
  final String id, title;
  final String? parentId;
  final DateTime createdAt, updatedAt;
  final DateTime? deletedAt;
  final String? deletionGroup;
  // Only untouched promoted children may return to a restored parent.
  final String? promotedBy;
  const KnowledgeTopic({
    required this.id,
    required this.title,
    this.parentId,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deletionGroup,
    this.promotedBy,
  });
  String get name => title;
  factory KnowledgeTopic.fromJson(Map<String, dynamic> value) => KnowledgeTopic(
    id: value['id'] as String,
    title: value['title'] as String,
    parentId: value['parentId'] as String?,
    createdAt: _date(value, 'createdAt'),
    updatedAt: _date(value, 'updatedAt'),
    deletedAt: _optionalDate(value, 'deletedAt'),
    deletionGroup: value['deletionGroup'] as String?,
    promotedBy: value['promotedBy'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'parentId': parentId,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'deletedAt': deletedAt?.toIso8601String(),
    'deletionGroup': deletionGroup,
    'promotedBy': promotedBy,
  };
}

/// User-selected calendar fields only. No notification or instant is implied.
typedef TaskReminder = ({DateTime day, int hour, int minute});

TaskReminder? _readReminder(Map<String, dynamic> value) {
  final raw = value['reminder'];
  if (raw is! Map) return null;
  final date = raw['day'];
  final hour = raw['hour'];
  final minute = raw['minute'];
  if (date is! String || date.length != 10) return null;
  if (hour is! int || hour < 0 || hour > 23) return null;
  if (minute is! int || minute < 0 || minute > 59) return null;
  final day = DateTime.tryParse(date);
  // Parsing alone normalizes invalid dates such as February 30.
  if (day == null || day.toIso8601String().split('T').first != date) return null;
  return (day: day, hour: hour, minute: minute);
}

enum TaskRecurrence { fixedCalendar, afterCompletion }

TaskRecurrence? _recurrence(Object? value) => switch (value) {
  'fixedCalendar' => TaskRecurrence.fixedCalendar,
  'afterCompletion' => TaskRecurrence.afterCompletion,
  _ => null,
};

@immutable
class DailyTask {
  final String id, title, body, listName;
  final bool completed;
  final TaskReminder? reminder;
  final TaskRecurrence? recurrence;
  final String? weeklySeriesId;
  final int? storageRevision;
  bool get isWeekly => recurrence == TaskRecurrence.fixedCalendar &&
      weeklySeriesId?.trim().isNotEmpty == true;
  final DateTime createdAt, updatedAt;
  final DateTime? dueAt, deletedAt, completedAt;
  const DailyTask({
    required this.id,
    required this.title,
    this.body = '',
    this.listName = '默认清单',
    this.completed = false,
    required this.createdAt,
    required this.updatedAt,
    this.dueAt,
    this.reminder,
    this.recurrence,
    this.weeklySeriesId,
    this.storageRevision,
    this.deletedAt,
    this.completedAt,
  });
  String get details => body;
  factory DailyTask.fromJson(Map<String, dynamic> value, {int? storageRevision}) => DailyTask(
    storageRevision: storageRevision,
    id: value['id'] as String,
    title: value['title'] as String,
    body: value['body'] as String,
    listName: value['listName'] as String,
    completed: value['completed'] as bool,
    createdAt: _date(value, 'createdAt'),
    updatedAt: _date(value, 'updatedAt'),
    dueAt: _optionalDate(value, 'dueAt'),
    reminder: _readReminder(value),
    recurrence: _recurrence(value['recurrence']),
    weeklySeriesId: value['weeklySeriesId'] is String
        ? value['weeklySeriesId'] as String : null,
    deletedAt: _optionalDate(value, 'deletedAt'),
    completedAt: _optionalDate(value, 'completedAt'),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'listName': listName,
    'completed': completed,
    if (recurrence != null) 'recurrence': recurrence!.name,
    if (weeklySeriesId != null) 'weeklySeriesId': weeklySeriesId,
    if (completedAt != null) 'completedAt': completedAt!.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'dueAt': dueAt?.toIso8601String(),
    if (reminder case final r?) 'reminder': {
      'day': r.day.toIso8601String().split('T').first,
      'hour': r.hour,
      'minute': r.minute,
    },
    'deletedAt': deletedAt?.toIso8601String(),
  };
}

/// A local completion fact, identified by (task id, source revision).
/// The snapshot carries the completion time; legacy tasks have no recurrence discriminator.
typedef DailyTaskCompletion = ({
  String taskId,
  int sourceRevision,
  String? operationId,
  DailyTask snapshot,
  bool isOrdinary,
});

typedef TopicUnlinkSnapshot = ({
  String noteId,
  String topicId,
  String linkId,
  int noteRevision,
  int topicRevision,
  int linkRevision,
});

class _Stored {
  final String kind;
  final int revision;
  final Map<String, dynamic> value;
  const _Stored(this.kind, this.revision, this.value);
}

class _Link {
  final String id, noteId, topicId;
  final int revision;
  final DateTime? deletedAt;
  const _Link(
    this.id,
    this.noteId,
    this.topicId,
    this.deletedAt,
    this.revision,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'noteId': noteId,
    'topicId': topicId,
    'deletedAt': deletedAt?.toIso8601String(),
    'revision': revision,
  };
}

typedef NoteLinkSnapshot = ({
  String noteId,
  int noteRevision,
  String topicId,
  int? topicRevision,
  (String, int)? removedLink,
});

typedef LinkRetryAttempt = ({
  List<String> linked,
  List<String> failed,
  List<String> skipped,
});

/// "linked" holds successful IDs in the batch's direction, never retry targets.
typedef LinkRetryBatch = _RetryBatch<NoteLinkSnapshot>;
typedef UnlinkRetryBatch = _RetryBatch<TopicUnlinkSnapshot>;

typedef _RetryBatch<T> = ({
  String batchId,
  List<String> linked,
  List<String> failed,
  Map<String, T> eligible,
  List<LinkRetryAttempt> history,
});

class NoteLinkConflict implements Exception {
  const NoteLinkConflict();
}

class _State {
  final Map<String, _Stored> records;
  final Map<String, _Link> links;
  final Set<String> archivedNoteIds;
  final Set<String> archivedLongRecordIds;
  final Set<String> writes = {}, linkWrites = {};
  int pending;
  _State(
    this.records,
    this.links,
    this.pending, {
    Set<String>? archivedNoteIds,
    Set<String>? archivedLongRecordIds,
  }) : archivedNoteIds = archivedNoteIds ?? {},
       archivedLongRecordIds = archivedLongRecordIds ?? {};
  final Map<String, String?> completedTaskWrites = {};
  String? newOrdinaryTaskId;

  void putTask(Map<String, dynamic> value, {String? operationId}) {
    final id = value['id'] as String;
    final previous = records[id];
    if (previous != null &&
        previous.kind == 'task' &&
        previous.value['deletedAt'] == null &&
        previous.value['completed'] == false &&
        value['completed'] == true) {
      completedTaskWrites[id] = operationId;
    }
    put('task', value);
  }

  void put(String kind, Map<String, dynamic> value) {
    final id = value['id'] as String;
    final series = value['weeklySeriesId'];
    if (kind == 'task' && series is String && series.isNotEmpty &&
        value['deletedAt'] == null && value['completed'] == false &&
        records.entries.any((e) => e.key != id && e.value.kind == 'task' &&
            e.value.value['weeklySeriesId'] == series &&
            e.value.value['deletedAt'] == null && e.value.value['completed'] != true)) {
      throw StateError('weekly_series_conflict');
    }
    records[id] = _Stored(kind, (records[id]?.revision ?? 0) + 1, value);
    writes.add(id);
  }

  Map<String, dynamic> require(String id, String kind, {bool deleted = false}) {
    final row = records[id];
    if (row == null ||
        row.kind != kind ||
        (!deleted && row.value['deletedAt'] != null)) {
      throw StateError('entity_not_available:$kind:$id');
    }
    return row.value;
  }
}

/// Syncable mutations and their durable events commit in one SQLite transaction.
/// Local folder aliases have revisions and tombstones, but no WebDAV events.
///
/// The dn_* namespace is versioned independently of Moodiary's generated schema,
/// following the existing mod_month schema extension pattern. Existing diary
/// tables and schema migration history are never modified by this store.
class DailyNotesStore extends ChangeNotifier {
  final MoodiaryDatabase database;
  late final usage = ForegroundUsage(database);
  late final DiaryRepository _diaries = DiaryRepository(database);
  final DateTime Function() _clock;
  final Future<void> Function()? beforeOutboxWrite;
  final Random _random = Random.secure();
  Future<void> _tail = Future.value();
  _State _state = _State({}, {}, 0);
  bool _opened = false;

  // Invalidate the day view's completion read only after a committed fact or
  // a full reload. Draft notifications must not rescan the completion history.
  int _completionGeneration = 0;
  int get completionGeneration => _completionGeneration;
  final Map<String, Map<String, Object?>> _drafts = {};

  DailyNotesStore(
    this.database, {
    DateTime Function()? clock,
    @visibleForTesting this.beforeOutboxWrite,
  }) : _clock = clock ?? DateTime.now;

  // Lazily shared by assistant search and its status route for this store.
  LocalKnowledgeIndex? _index;
  LocalKnowledgeIndex get knowledgeIndex => _index ??= LocalKnowledgeIndex._(this);

  // Only published snapshots (including refresh and archive) enter the index.
  // Draft notifications keep using notifyListeners directly.
  void _publish() {
    _index?._update();
    notifyListeners();
  }

  @override
  void dispose() {
    _index?.dispose();
    super.dispose();
  }

  int get pendingOperationCount => _state.pending;
  bool get isOpen => _opened;
  // Keep all existing consumers' query semantics until their UI is migrated.
  List<DailyNote> get notes => _notes(deleted: false);
  List<DailyNote> get unarchivedNotes =>
      _notes(deleted: false, archived: false);
  List<DailyNote> get archivedNotes => _notes(deleted: false, archived: true);
  // Trashed notes remain available to the recycle bin regardless of whether
  // they had previously been archived.
  List<DailyNote> get deletedNotes => _notes(deleted: true);
  List<DailyTask> get tasks => _tasks(deleted: false);
  List<DailyTask> get deletedTasks => _tasks(deleted: true);
  List<KnowledgeTopic> get topics => _topics(deleted: false);
  List<KnowledgeTopic> get deletedTopics => _topics(deleted: true);
  List<DailyFolder> get folders => List.unmodifiable(
    _state.records.values
        .where((r) => r.kind == 'folder' && r.value['deletedAt'] == null)
        .map((r) => DailyFolder.fromJson(r.value)),
  );

  Iterable<FolderAlias> get folderAliases => _activeAliases(_state);

  Iterable<FolderAlias> _activeAliases(_State state) sync* {
    for (final row in state.records.values) {
      if (row.kind != _folderAliasKind || row.value['deletedAt'] != null) {
        continue;
      }
      final folderId = row.value['folderId'] as String;
      final folder = state.records[folderId];
      if (folder == null || folder.kind != 'folder' ||
          folder.value['deletedAt'] != null) {
        continue;
      }
      yield (
        id: row.value['id'] as String,
        folderId: folderId,
        name: row.value['name'] as String,
        revision: row.revision,
      );
    }
  }

  List<DailyNote> _notes({required bool deleted, bool? archived}) {
    final result = _state.records.values
        .where(
          (r) =>
              r.kind == 'note' &&
              (r.value['deletedAt'] != null) == deleted &&
              (archived == null ||
                  _state.archivedNoteIds.contains(r.value['id']) == archived),
        )
        .map((r) => DailyNote.fromJson(r.value, storageRevision: r.revision))
        .toList();
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List.unmodifiable(result);
  }

  List<DailyTask> _tasks({required bool deleted}) => List.unmodifiable(
    _state.records.values
        .where(
          (r) => r.kind == 'task' && (r.value['deletedAt'] != null) == deleted,
        )
        .map((r) => DailyTask.fromJson(r.value, storageRevision: r.revision)),
  );
  List<KnowledgeTopic> _topics({required bool deleted}) => List.unmodifiable(
    _state.records.values
        .where(
          (r) => r.kind == 'topic' && (r.value['deletedAt'] != null) == deleted,
        )
        .map((r) => KnowledgeTopic.fromJson(r.value)),
  );

  List<DailyNote> notesForTopic(String topicId) {
    if (!topics.any((t) => t.id == topicId)) return const [];
    final ids = _state.links.values
        .where((l) => l.topicId == topicId && l.deletedAt == null)
        .map((l) => l.noteId)
        .toSet();
    return List.unmodifiable(notes.where((n) => ids.contains(n.id)));
  }

  List<KnowledgeTopic> topicsForNote(String noteId) {
    if (!notes.any((n) => n.id == noteId)) return const [];
    final ids = _state.links.values
        .where((l) => l.noteId == noteId && l.deletedAt == null)
        .map((l) => l.topicId)
        .toSet();
    return List.unmodifiable(topics.where((t) => ids.contains(t.id)));
  }

  /// Retained local references, including suspended ones. A missing or
  /// archived source is not a note with zero references.
  Map<String, (String, int)>? restoredNoteLinks(String noteId) {
    final note = _state.records[noteId];
    if (note == null ||
        note.kind != 'note' ||
        note.value['deletedAt'] != null ||
        isNoteArchived(noteId)) {
      return null;
    }
    return {
      for (final link in _state.links.values)
        if (link.noteId == noteId && link.deletedAt == null)
          link.topicId: (link.id, link.revision),
    };
  }

  /// Archive state is an organizational property, not a replacement note,
  /// deleted record, user-content revision, or trigger for WebDAV.
  bool isNoteArchived(String noteId) => _state.archivedNoteIds.contains(noteId);

  bool isLongRecordArchived(String topicId) =>
      _state.archivedLongRecordIds.contains(topicId);

  /// Explicit filtered counterpart to the existing notesForTopic getter.
  List<DailyNote> unarchivedNotesForTopic(String topicId) {
    final archived = _state.archivedNoteIds;
    return List.unmodifiable(
      notesForTopic(topicId).where((note) => !archived.contains(note.id)),
    );
  }

  /// Active direct links only. Scan links once even when a search matches
  /// several topics, without rebuilding the full note list for each topic.
  Map<String, Set<String>> unarchivedNoteTopicIds(Set<String> topicIds) {
    if (topicIds.isEmpty) return const {};
    final matches = <String, Set<String>>{};
    for (final link in _state.links.values) {
      if (link.deletedAt != null || !topicIds.contains(link.topicId)) continue;
      final topic = _state.records[link.topicId];
      final note = _state.records[link.noteId];
      if (topic == null ||
          topic.kind != 'topic' ||
          topic.value['deletedAt'] != null ||
          note == null ||
          note.kind != 'note' ||
          note.value['deletedAt'] != null ||
          isNoteArchived(link.noteId)) {
        continue;
      }
      (matches[link.noteId] ??= <String>{}).add(link.topicId);
    }
    return matches;
  }

  List<DailyNote> archivedNotesForTopic(String topicId) {
    if (!topics.any((t) => t.id == topicId)) return const [];
    final ids = _state.links.values
        .where((link) => link.topicId == topicId && link.deletedAt == null)
        .map((link) => link.noteId)
        .toSet();
    return List.unmodifiable(
      archivedNotes.where((note) => ids.contains(note.id)),
    );
  }

  /// Retain the original ancestors of folders containing archived notes. This
  /// is only a filtered read model; it never modifies folders or relationships.
  List<DailyFolder> get foldersWithArchivedNotes {
    final all = folders;
    final byId = {for (final folder in all) folder.id: folder};
    final visible = <String>{};
    for (final note in archivedNotes) {
      var id = note.folderId;
      while (id != null && visible.add(id)) {
        id = byId[id]?.parentId;
      }
    }
    return List.unmodifiable(
      all.where((folder) => visible.contains(folder.id)),
    );
  }

  /// Retain all ancestors of topics directly linked to an archived note.
  List<KnowledgeTopic> get topicsWithArchivedNotes {
    final all = topics;
    final byId = {for (final topic in all) topic.id: topic};
    final archivedIds = archivedNotes.map((note) => note.id).toSet();
    final visible = <String>{};
    for (final link in _state.links.values) {
      if (link.deletedAt != null || !archivedIds.contains(link.noteId)) {
        continue;
      }
      String? id = link.topicId;
      while (id != null && visible.add(id)) {
        id = byId[id]?.parentId;
      }
    }
    return List.unmodifiable(all.where((topic) => visible.contains(topic.id)));
  }

  /// Persist a desired state, not a toggle: duplicate requests are idempotent.
  /// Callers must not expose this until an archive browser and failure feedback
  /// are available. Uncommitted metadata never changes the visible state.
  Future<void> setNoteArchived(String id, {required bool archived}) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        final next = await database.transaction(() async {
          final state = await _readState();
          state.require(id, 'note');
          await _writeArchive(
            _noteArchivePrefix,
            id,
            archived,
            state.archivedNoteIds,
          );
          return state;
        });
        _state = next;
        _publish();
      });

  Future<void> setLongRecordArchived(
    String topicId, {
    required bool archived,
  }) => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    final next = await database.transaction(() async {
      final topic = await _diaries.getDiaryByBusinessId(topicId);
      if (topic == null || !isVisibleLongRecord(topic)) {
        throw StateError('long_record_not_available');
      }
      final state = await _readState();
      await _writeArchive(
        _longRecordArchivePrefix,
        topicId,
        archived,
        state.archivedLongRecordIds,
      );
      return state;
    });
    _state = next;
    _publish();
  });

  Future<void> _writeArchive(
    String prefix,
    String id,
    bool archived,
    Set<String> ids,
  ) async {
    if (ids.contains(id) == archived) return;
    final key = '$prefix$id';
    if (archived) {
      await database.customStatement(
        'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
        [key, '1'],
      );
      ids.add(id);
    } else {
      await database.customStatement('DELETE FROM dn_metadata WHERE key = ?', [
        key,
      ]);
      ids.remove(id);
    }
  }

  /// Reload the database-backed read model when returning to a browser that
  /// may have been modified by another store instance.
  Future<void> refresh() => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    _state = await database.transaction(_readState);
    _completionGeneration++;
    _publish();
  });

  Future<void> open() => _serialize(() async {
    if (_opened) return;
    await database.transaction(() async {
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS dn_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      final version = await database
          .customSelect(
            "SELECT value FROM dn_metadata WHERE key = 'schema_version'",
          )
          .get();
      if (version.isNotEmpty && version.single.read<String>('value') != '1') {
        throw StateError('unsupported_dailynotes_schema');
      }
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS dn_records (id TEXT PRIMARY KEY, kind TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL)',
      );
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS dn_links (id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES dn_records(id), topic_id TEXT NOT NULL REFERENCES dn_records(id), deleted_at TEXT, revision INTEGER NOT NULL, UNIQUE(note_id, topic_id))',
      );
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS dn_outbox (sequence INTEGER PRIMARY KEY AUTOINCREMENT, event_id TEXT NOT NULL UNIQUE, entity_id TEXT NOT NULL, kind TEXT NOT NULL, revision INTEGER NOT NULL, operation TEXT NOT NULL, changed_at TEXT NOT NULL, payload TEXT NOT NULL)',
      );
      await database.customStatement(
        'CREATE TABLE IF NOT EXISTS dn_task_completions ('
        'task_id TEXT NOT NULL, source_revision INTEGER NOT NULL, '
        'snapshot TEXT NOT NULL, operation_id TEXT, PRIMARY KEY (task_id, source_revision), '
        'UNIQUE(task_id, operation_id))',
      );
      await database.customStatement(
        "INSERT OR IGNORE INTO dn_metadata (key, value) VALUES ('schema_version', '1')",
      );
    });
    _state = await _readState();
    final drafts = await database
        .customSelect(
          "SELECT key, value FROM dn_metadata WHERE key LIKE 'draft:%'",
        )
        .get();
    for (final row in drafts) {
      _drafts[row.read<String>('key').substring(6)] = (jsonDecode(
        row.read<String>('value'),
      ) as Map<String, dynamic>).cast<String, Object?>();
    }
    _opened = true;
    _completionGeneration++;
    _publish();
  });

  Future<_State> _readState() async {
    final rows = await database
        .customSelect('SELECT id, kind, revision, payload FROM dn_records')
        .get();
    final records = <String, _Stored>{};
    for (final row in rows) {
      final value =
          jsonDecode(row.read<String>('payload')) as Map<String, dynamic>;
      final id = row.read<String>('id');
      if (value['id'] != id) throw StateError('invalid_dailynotes_identity');
      records[id] = _Stored(
        row.read<String>('kind'),
        row.read<int>('revision'),
        value,
      );
    }
    final rowsLinks = await database
        .customSelect(
          'SELECT id, note_id, topic_id, deleted_at, revision FROM dn_links',
        )
        .get();
    final links = <String, _Link>{};
    for (final row in rowsLinks) {
      final id = row.read<String>('id');
      final deleted = row.readNullable<String>('deleted_at');
      links[id] = _Link(
        id,
        row.read<String>('note_id'),
        row.read<String>('topic_id'),
        deleted == null ? null : DateTime.parse(deleted),
        row.read<int>('revision'),
      );
    }
    final count = await database
        .customSelect('SELECT COUNT(*) AS count FROM dn_outbox')
        .getSingle();
    return _State(
      records,
      links,
      count.read<int>('count'),
      archivedNoteIds: await _readArchiveIds(_noteArchivePrefix),
      archivedLongRecordIds: await _readArchiveIds(_longRecordArchivePrefix),
    );
  }

  Future<Set<String>> _readArchiveIds(String prefix) async {
    final rows = await database
        .customSelect(
          'SELECT key, value FROM dn_metadata WHERE key LIKE ?',
          variables: [Variable.withString('$prefix%')],
        )
        .get();
    final ids = <String>{};
    for (final row in rows) {
      final key = row.read<String>('key');
      if (row.read<String>('value') != '1' || key.length <= prefix.length) {
        throw StateError('invalid_archive_metadata:$prefix');
      }
      ids.add(key.substring(prefix.length));
    }
    return ids;
  }

  Map<String, Object?>? draft(String key) {
    final value = _drafts[key];
    return value == null ? null : Map.unmodifiable(value);
  }

  /// A snapshot of draft keys and payloads for the caller's scoped prefix.
  Map<String, Map<String, Object?>> draftsWithPrefix(String prefix) {
    if (!_opened) throw StateError('dailynotes_not_open');
    return Map.unmodifiable({
      for (final entry in _drafts.entries)
        if (entry.key.startsWith(prefix))
          entry.key: Map<String, Object?>.unmodifiable(entry.value),
    });
  }

  Future<void> saveDraft(String key, Map<String, Object?> payload) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        final encoded = jsonEncode(payload);
        await database.customStatement(
          'INSERT INTO dn_metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
          ['draft:$key', encoded],
        );
        _drafts[key] = (jsonDecode(encoded) as Map<String, dynamic>)
            .cast<String, Object?>();
        notifyListeners();
      });

  Future<void> removeDraft(String key) => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    await database.customStatement('DELETE FROM dn_metadata WHERE key = ?', [
      'draft:$key',
    ]);
    _drafts.remove(key);
    notifyListeners();
  });

  Future<T> _serialize<T>(Future<T> Function() action) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await action());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  String _id() =>
      'dn_${_clock().microsecondsSinceEpoch}_${List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join()}';

  Future<T> _commit<T>(
    FutureOr<T> Function(_State state, DateTime now) mutate, {
    void Function()? checkAccess,
  }) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        late T result;
        final next = await database.transaction(() async {
          final state = await _readState();
          final now = _clock().toUtc();
          checkAccess?.call();
          result = await mutate(state, now);
          for (final id in state.writes) {
            final row = state.records[id]!;
            await database.customStatement(
              'INSERT INTO dn_records (id, kind, revision, payload) VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, revision=excluded.revision, payload=excluded.payload',
              [id, row.kind, row.revision, jsonEncode(row.value)],
            );
            // Alias sync has no transport yet. Keep these records local.
            if (row.kind == _folderAliasKind) continue;
            if (row.kind == 'task') {
              await _trackOrdinaryTask(state, id, row);
            }
            if (state.completedTaskWrites.containsKey(id)) {
              await database.customStatement(
                'INSERT INTO dn_task_completions (task_id, source_revision, snapshot, operation_id) '
                'VALUES (?, ?, ?, ?)',
                [id, row.revision, jsonEncode(row.value), state.completedTaskWrites[id]],
              );
            }
            await beforeOutboxWrite?.call();
            await _event(
              state,
              id,
              row.kind,
              row.revision,
              row.value['deletedAt'] == null ? 'upsert' : 'trash',
              row.value,
              now,
            );
          }
          for (final id in state.linkWrites) {
            final link = state.links[id]!;
            await database.customStatement(
              'INSERT INTO dn_links (id, note_id, topic_id, deleted_at, revision) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET deleted_at=excluded.deleted_at, revision=excluded.revision',
              [
                link.id,
                link.noteId,
                link.topicId,
                link.deletedAt?.toIso8601String(),
                link.revision,
              ],
            );
            await beforeOutboxWrite?.call();
            await _event(
              state,
              id,
              'link',
              link.revision,
              link.deletedAt == null ? 'upsert' : 'unlink',
              link.toJson(),
              now,
            );
          }
          checkAccess?.call();
          return state;
        });
        _state = next;
        if (next.completedTaskWrites.isNotEmpty) _completionGeneration++;
        _publish();
        return result;
      });

  Future<void> _event(
    _State state,
    String id,
    String kind,
    int revision,
    String operation,
    Map<String, dynamic> payload,
    DateTime now,
  ) async {
    await database.customStatement(
      'INSERT INTO dn_outbox (event_id, entity_id, kind, revision, operation, changed_at, payload) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        _id(),
        id,
        kind,
        revision,
        operation,
        now.toIso8601String(),
        jsonEncode(payload),
      ],
    );
    state.pending++;
  }

  Future<DailyNote> saveNote({
    String? id,
    required String title,
    required String body,
    String? folderId,
    List<String> tags = const [],
  }) => _commit((state, now) {
    if (title.trim().isEmpty && body.trim().isEmpty) {
      throw StateError('empty_note');
    }
    if (folderId != null) state.require(folderId, 'folder');
    final old = id == null ? null : state.require(id, 'note');
    if (old != null && old['documentJson'] != null) {
      throw StateError('rich_document_requires_compatible_editor');
    }
    final note = DailyNote(
      id: id ?? _id(),
      title: title,
      body: body,
      folderId: folderId,
      tags: tags
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toSet()
          .toList(),
      createdAt: old == null ? now : _date(old, 'createdAt'),
      updatedAt: now,
    );
    state.put('note', note.toJson());
    return DailyNote.fromJson(
      note.toJson(),
      storageRevision: state.records[note.id]!.revision,
    );
  });

  /// Returns false for a duplicate at the confirmed revision.
  Future<bool> appendNoteTag(
    String id,
    String input, {
    required int expectedRevision,
    void Function()? checkAccess,
  }) => _commit((state, now) {
    final row = state.records[id];
    if (row == null ||
        row.kind != 'note' ||
        row.value['deletedAt'] != null ||
        state.archivedNoteIds.contains(id) ||
        row.revision != expectedRevision) {
      throw const DailyNoteRevisionConflict();
    }
    final tag = input.trim();
    // The phone editor treats both commas as tag separators.
    if (tag.isEmpty || tag.contains(',') || tag.contains('，')) {
      throw ArgumentError('expected_single_tag');
    }
    final tags = (row.value['tags'] as List).cast<String>();
    if (tags.contains(tag)) return false;
    state.put('note', {
      ...row.value,
      'tags': [...tags, tag],
      'updatedAt': now.toIso8601String(),
    });
    return true;
  }, checkAccess: checkAccess);

  /// Moves only the stored metadata if the confirmed note and path still match.
  Future<DailyNote> moveNoteIfUnchanged(
    String id, {
    required int expectedRevision,
    required String? expectedSourceFolderId,
    required DailyFolderPathSnapshot destination,
  }) => _commit((state, now) {
    final row = state.records[id];
    if (row == null ||
        row.kind != 'note' ||
        row.value['deletedAt'] != null ||
        state.archivedNoteIds.contains(id) ||
        row.revision != expectedRevision ||
        row.value['folderId'] != expectedSourceFolderId) {
      throw const DailyNoteRevisionConflict();
    }
    if (!destination.matches(_folderPathSnapshot(state, destination.folderId))) {
      throw const DailyFolderPathConflict();
    }
    if (expectedSourceFolderId == destination.folderId) {
      return DailyNote.fromJson(row.value, storageRevision: row.revision);
    }
    final moved = {
      ...row.value,
      'folderId': destination.folderId,
      'updatedAt': now.toIso8601String(),
    };
    state.put('note', moved);
    return DailyNote.fromJson(
      moved,
      storageRevision: state.records[id]!.revision,
    );
  });

  /// Captures the destination and every ancestor at their current revisions.
  /// A null id denotes the stable, uncategorized destination.
  DailyFolderPathSnapshot? folderPathSnapshot(String? id) =>
      _folderPathSnapshot(_state, id);

  DailyFolderPathSnapshot? _folderPathSnapshot(_State state, String? id) {
    if (id == null) return const DailyFolderPathSnapshot._(null, [], '[]');
    final ancestors = <_Stored>[];
    final seen = <String>{};
    String? cursor = id;
    while (cursor != null && seen.add(cursor)) {
      final row = state.records[cursor];
      if (row == null ||
          row.kind != 'folder' ||
          row.value['deletedAt'] != null) {
        return null;
      }
      ancestors.add(row);
      cursor = row.value['parentId'] as String?;
    }
    if (cursor != null) return null;
    final path = ancestors.reversed.toList();
    return DailyFolderPathSnapshot._(
      id,
      List<String>.unmodifiable(path.map((row) => row.value['name'] as String)),
      jsonEncode([
        for (final row in path)
          [
            row.value['id'],
            row.revision,
            row.value['name'],
            row.value['parentId'],
          ],
      ]),
    );
  }

  /// Stores the versioned AppFlowy document and its derived text together
  /// with the local revision and outbox event. Unknown versions fail closed.
  Future<DailyNote> saveRichNote({
    String? id,
    required String title,
    required String plainText,
    required String documentJson,
    required int documentVersion,
    String? folderId,
    List<String> tags = const [],
    int? expectedRevision,
    DailyFolderPathSnapshot? expectedFolderPath,
  }) => _commit((state, now) {
    if (documentVersion != 1) throw StateError('unsupported_document_version');
    validateRichNoteDocument(documentJson, plainText);
    if (title.trim().isEmpty && plainText.trim().isEmpty) {
      throw StateError('empty_note');
    }
    if (expectedFolderPath != null &&
        (expectedFolderPath.folderId != folderId ||
            !expectedFolderPath.matches(
              _folderPathSnapshot(state, folderId),
            ))) {
      throw const DailyFolderPathConflict();
    }
    if (folderId != null) state.require(folderId, 'folder');
    if (id != null &&
        expectedRevision != null &&
        (state.records[id]?.kind != 'note' ||
            state.records[id]?.value['deletedAt'] != null ||
            state.records[id]?.revision != expectedRevision)) {
      throw const DailyNoteRevisionConflict();
    }
    final old = id == null ? null : state.require(id, 'note');
    if (old != null && old['documentJson'] != null) {
      if (old['documentVersion'] != 1) {
        throw StateError('unsupported_document_version');
      }
      validateRichNoteDocument(
        old['documentJson'] as String,
        old['body'] as String,
      );
    }
    final note = DailyNote(
      id: id ?? _id(),
      title: title,
      body: plainText,
      documentJson: documentJson,
      documentVersion: documentVersion,
      folderId: folderId,
      tags: tags
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toSet()
          .toList(),
      createdAt: old == null ? now : _date(old, 'createdAt'),
      updatedAt: now,
    );
    state.put('note', note.toJson());
    return DailyNote.fromJson(
      note.toJson(),
      storageRevision: state.records[note.id]!.revision,
    );
  });

  Future<void> saveFolderAlias(
    DailyFolderPathSnapshot path,
    String name, {
    FolderAlias? original,
  }) => _changeFolderAlias(path, original, name.trim());

  Future<void> removeFolderAlias(
    DailyFolderPathSnapshot path,
    FolderAlias original,
  ) => _changeFolderAlias(path, original, null);

  Future<void> _changeFolderAlias(
    DailyFolderPathSnapshot path,
    FolderAlias? original,
    String? name,
  ) => _commit((state, now) {
    final folderId = path.folderId;
    if (folderId == null || !path.matches(_folderPathSnapshot(state, folderId))) {
      throw const FolderAliasConflict();
    }
    final previous = original == null ? null : state.records[original.id];
    if (original != null &&
        (previous == null || previous.kind != _folderAliasKind ||
            previous.revision != original.revision ||
            previous.value['deletedAt'] != null ||
            previous.value['folderId'] != folderId ||
            original.folderId != folderId)) {
      throw const FolderAliasConflict();
    }
    if (name != null) {
      if (name.isEmpty || name.length > folderAliasMaxLength) {
        throw ArgumentError('invalid_folder_alias');
      }
      final key = name.toLowerCase();
      if (_activeAliases(state).any((alias) =>
          alias.folderId == folderId && alias.id != original?.id &&
          alias.name.toLowerCase() == key)) {
        throw const DuplicateFolderAlias();
      }
      if (previous?.value['name'] == name) return;
    }
    state.put(_folderAliasKind, {
      ...?previous?.value,
      'id': original?.id ?? _id(),
      'folderId': folderId,
      'name': name ?? previous!.value['name'],
      'createdAt': previous?.value['createdAt'] ?? now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      if (name == null) 'deletedAt': now.toIso8601String(),
    });
  });

  Future<DailyFolder> createFolder(String name, {String? parentId}) =>
      _commit((state, now) {
        if (name.trim().isEmpty) throw StateError('empty_folder_name');
        if (parentId != null) state.require(parentId, 'folder');
        final folder = DailyFolder(
          id: _id(),
          name: _uniqueFolderName(state, name.trim(), parentId),
          parentId: parentId,
          createdAt: now,
          updatedAt: now,
        );
        state.put('folder', folder.toJson());
        return folder;
      });

  Future<DailyFolder> renameFolder(String id, String name) =>
      _commit((state, now) {
        final old = state.require(id, 'folder');
        final trimmed = name.trim();
        if (trimmed.isEmpty) throw StateError('empty_folder_name');
        final updated = {
          ...old,
          'name': _uniqueFolderName(
            state,
            trimmed,
            old['parentId'] as String?,
            except: id,
          ),
          'updatedAt': now.toIso8601String(),
        };
        state.put('folder', updated);
        return DailyFolder.fromJson(updated);
      });

  DailyFolderRemovalPlan _folderRemovalPlan(_State state, String id) {
    final folder = state.require(id, 'folder');
    final parentId = folder['parentId'] as String?;
    if (parentId == id) throw StateError('invalid_folder_parent');
    if (parentId != null) state.require(parentId, 'folder');
    var noteCount = 0;
    var trashedNoteCount = 0;
    final children = <({String id, String name})>[];
    final fingerprint = <String>[];
    for (final entry in state.records.entries) {
      final row = entry.value;
      final value = row.value;
      var relevant = entry.key == id || entry.key == parentId;
      if (row.kind == 'folder' && value['deletedAt'] == null) {
        if (value['parentId'] == id) {
          children.add((id: entry.key, name: value['name'] as String));
        }
        relevant =
            relevant ||
            value['parentId'] == id ||
            value['parentId'] == parentId;
      }
      if (row.kind == 'note' && value['folderId'] == id) {
        if (value['deletedAt'] == null) {
          noteCount++;
        } else {
          trashedNoteCount++;
        }
        relevant = true;
      }
      if (relevant) fingerprint.add('${entry.key}:${row.kind}:${row.revision}');
    }
    fingerprint.sort();
    return DailyFolderRemovalPlan._(
      folderId: id,
      folderName: folder['name'] as String,
      parentId: parentId,
      noteCount: noteCount,
      trashedNoteCount: trashedNoteCount,
      childFolders: List.unmodifiable(children),
      fingerprint: jsonEncode(fingerprint),
    );
  }

  Future<DailyFolderRemovalPlan> planFolderRemoval(String id) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        return _folderRemovalPlan(await _readState(), id);
      });

  /// Soft-delete the folder and transfer its direct contents atomically.
  /// A stale impact preview is rejected rather than silently moving new data.
  Future<void> removeFolder(DailyFolderRemovalPlan plan) =>
      _commit((state, now) {
        final current = _folderRemovalPlan(state, plan.folderId);
        if (current._fingerprint != plan._fingerprint) {
          throw StateError('folder_removal_plan_changed');
        }
        final folder = state.require(plan.folderId, 'folder');
        final direct = state.records.entries.toList();
        state.put('folder', {
          ...folder,
          'deletedAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        });
        for (final entry in direct) {
          final row = entry.value;
          final value = row.value;
          if (row.kind == 'folder' &&
              value['deletedAt'] == null &&
              value['parentId'] == plan.folderId) {
            state.put('folder', {
              ...value,
              'name': _uniqueFolderName(
                state,
                value['name'] as String,
                plan.parentId,
                except: entry.key,
              ),
              'parentId': plan.parentId,
              'updatedAt': now.toIso8601String(),
            });
          } else if (row.kind == 'note' && value['folderId'] == plan.folderId) {
            state.put('note', {
              ...value,
              'folderId': plan.parentId,
              'updatedAt': now.toIso8601String(),
            });
          }
        }
      });

  String _uniqueFolderName(
    _State state,
    String proposed,
    String? parentId, {
    String? except,
  }) {
    final names = state.records.values
        .where(
          (r) =>
              r.kind == 'folder' &&
              r.value['deletedAt'] == null &&
              r.value['parentId'] == parentId &&
              r.value['id'] != except,
        )
        .map((r) => r.value['name'])
        .toSet();
    var name = proposed;
    var index = 2;
    while (names.contains(name)) {
      name = '$proposed ($index)';
      index++;
    }
    return name;
  }

  Future<KnowledgeTopic> createTopic(String title, {String? parentId}) =>
      _commit((state, now) {
        if (title.trim().isEmpty) throw StateError('empty_topic_title');
        if (parentId != null) state.require(parentId, 'topic');
        final topic = KnowledgeTopic(
          id: _id(),
          title: title.trim(),
          parentId: parentId,
          createdAt: now,
          updatedAt: now,
        );
        state.put('topic', topic.toJson());
        return topic;
      });

  // Capture once when the picker opens. A removed link is distinct from
  // no link, even though both are selectable.
  Map<String, NoteLinkSnapshot> linkCandidates(
    String topicId,
    Iterable<DailyNote> candidates,
  ) {
    final links = {
      for (final link in _state.links.values)
        if (link.topicId == topicId) link.noteId: link,
    };
    final result = <String, NoteLinkSnapshot>{};
    for (final note in candidates) {
      final link = links[note.id];
      if (note.storageRevision == null || (link != null && link.deletedAt == null)) continue;
      result[note.id] = (
        noteId: note.id,
        noteRevision: note.storageRevision!,
        topicId: topicId,
        topicRevision: _state.records[topicId]?.revision,
        removedLink: link == null ? null : (link.id, link.revision),
      );
    }
    return result;
  }

  // Local only. The operation and item identities are independent of titles.
  String newLinkBatchId() => _id();

  String _linkPrefix(String topicId, bool unlink) =>
      '${unlink ? "link-remove" : "link-add"}:${Uri.encodeComponent(topicId)}:';

  Future<void> recordLinkFailure(
    String topicId,
    String batchId,
    String noteId, {
    required bool conflict,
    bool unlink = false,
    NoteLinkSnapshot? original,
    TopicUnlinkSnapshot? originalUnlink,
  }) => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    final key = '${_linkPrefix(topicId, unlink)}$batchId:$noteId';
    Future<void> recordStatus() => database.customStatement(
      'INSERT INTO dn_metadata (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value '
      "WHERE dn_metadata.value = 'failed' AND excluded.value = 'conflict'",
      [key, conflict ? 'conflict' : 'failed'],
    );
    if (conflict || batchId.isEmpty || batchId.contains(':')) {
      return recordStatus();
    }
    final String evidence;
    if (unlink) {
      if (originalUnlink == null ||
          originalUnlink.topicId != topicId ||
          originalUnlink.noteId != noteId) {
        return recordStatus();
      }
      evidence = _unlinkEvidence(key, originalUnlink);
    } else {
      if (original == null ||
          original.topicId != topicId ||
          original.noteId != noteId ||
          original.topicRevision == null) {
        return recordStatus();
      }
      evidence = _linkEvidence(key, original);
    }
    // Only the first insert can carry evidence. Never upgrade a legacy row.
    await database.transaction(() async {
      await database.customStatement(
        'INSERT INTO dn_metadata (key, value) SELECT ?, ? '
        'WHERE NOT EXISTS (SELECT 1 FROM dn_metadata WHERE key = ?)',
        ['snapshot-v1:$key', evidence, key],
      );
      await recordStatus();
    });
  });

  String _linkEvidence(String key, NoteLinkSnapshot snapshot) {
    final removed = snapshot.removedLink;
    return jsonEncode([
      key,
      snapshot.noteRevision,
      snapshot.topicRevision,
      removed == null ? null : [removed.$1, removed.$2],
    ]);
  }

  // Never reconstruct an old failure from today's revisions. Match the exact
  // original proof, including a tombstone's identity and revision if present.
  Future<bool> _hasLinkEvidence(
    String batchId,
    NoteLinkSnapshot snapshot,
  ) async {
    if (batchId.isEmpty ||
        batchId.contains(':') ||
        snapshot.topicRevision == null) {
      return false;
    }
    final key =
        '${_linkPrefix(snapshot.topicId, false)}$batchId:${snapshot.noteId}';
    return _matchesEvidence(key, _linkEvidence(key, snapshot));
  }

  String _unlinkEvidence(String key, TopicUnlinkSnapshot snapshot) =>
      jsonEncode([
        key,
        snapshot.noteRevision,
        snapshot.topicRevision,
        snapshot.linkId,
        snapshot.linkRevision,
      ]);

  Future<bool> _hasUnlinkEvidence(String batchId, TopicUnlinkSnapshot snapshot) {
    final key =
        '${_linkPrefix(snapshot.topicId, true)}$batchId:${snapshot.noteId}';
    return _matchesEvidence(key, _unlinkEvidence(key, snapshot));
  }

  Future<bool> _matchesEvidence(String key, String evidence) async {
    final row = await database
        .customSelect(
          'SELECT 1 FROM dn_metadata f JOIN dn_metadata s ON s.key = ? '
          "WHERE f.key = ? AND f.value = 'failed' AND s.value = ?",
          variables: [
            Variable.withString('snapshot-v1:$key'),
            Variable.withString(key),
            Variable.withString(evidence),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  /// Expose only new batches in this direction. Inspect proofs lazily.
  Future<Set<String>> linkReviewIds(String topicId, {bool unlink = false}) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        final scope = 'review-v1:${_linkPrefix(topicId, unlink)}';
        final rows = await database
            .customSelect(
              'SELECT key FROM dn_metadata WHERE instr(key, ?) = 1',
              variables: [Variable.withString(scope)],
            )
            .get();
        return {
          for (final row in rows)
            if (row.read<String>('key').substring(scope.length)
                case final suffix when RegExp(r'^[^:]+:$').hasMatch(suffix))
              suffix.substring(0, suffix.length - 1),
        };
      });

  Future<LinkRetryBatch?> reviewLinkBatch(String topicId, String batchId) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        final candidates = linkCandidates(topicId, unarchivedNotes);
        return database.transaction(
          () => _readRetryBatch<NoteLinkSnapshot>(
            topicId,
            batchId,
            unlink: false,
            eligibleFor: (id) async {
              final snapshot = candidates[id];
              return snapshot != null &&
                      await _hasLinkEvidence(batchId, snapshot)
                  ? snapshot
                  : null;
            },
          ),
        );
      });

  Future<UnlinkRetryBatch?> reviewUnlinkBatch(String topicId, String batchId) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        return database.transaction(() async {
          final state = await _readState();
          return _readRetryBatch<TopicUnlinkSnapshot>(
            topicId,
            batchId,
            unlink: true,
            eligibleFor: (id) async {
              final snapshot = _topicUnlinkSnapshot(state, id, topicId);
              return snapshot != null &&
                      await _hasUnlinkEvidence(batchId, snapshot)
                  ? snapshot
                  : null;
            },
          );
        });
      });

  // Called inside the read transaction or the guarded retry transaction.
  Future<_RetryBatch<T>?> _readRetryBatch<T extends Object>(
    String topicId,
    String batchId, {
    required bool unlink,
    required Future<T?> Function(String) eligibleFor,
  }) async {
    if (batchId.isEmpty || batchId.contains(':')) return null;
    final prefix = '${_linkPrefix(topicId, unlink)}$batchId:';
    final manifest = await database
        .customSelect(
          'SELECT value FROM dn_metadata WHERE key = ?',
          variables: [Variable.withString('review-v1:$prefix')],
        )
        .getSingleOrNull();
    if (manifest == null) return null;
    try {
      final data = jsonDecode(manifest.read<String>('value'));
      if (data
          case [
            final String identity,
            final List successes,
            final List failures,
          ]
          when identity == prefix) {
        final linked = List<String>.from(successes);
        final original = List<String>.from(failures);
        final ids = {...linked, ...original};
        if (ids.contains('') ||
            ids.length != linked.length + original.length ||
            original.isEmpty) {
          return null;
        }
        final items = await _batchItems(prefix);
        if (items.length != original.length ||
            !original.every(items.containsKey) ||
            items.values.any(
              (v) => !const {'failed', 'resolved', 'conflict'}.contains(v),
            )) {
          return null;
        }
        final eligible = <String, T>{};
        final failed = <String>[];
        for (final id in original) {
          if (items[id] == 'resolved') {
            linked.add(id);
          } else {
            failed.add(id);
            if (items[id] == 'failed') {
              final snapshot = await eligibleFor(id);
              if (snapshot != null) eligible[id] = snapshot;
            }
          }
        }
        final attempts = await database
            .customSelect(
              'SELECT value FROM dn_metadata WHERE instr(key, ?) = 1 ORDER BY rowid',
              variables: [Variable.withString('attempt-v1:$prefix')],
            )
            .get();
        final history = <LinkRetryAttempt>[];
        for (final row in attempts) {
          final entry = jsonDecode(row.read<String>('value'));
          if (entry case [
            final List ok,
            final List errors,
            final List skipped,
          ]) {
            final all = [...ok, ...errors, ...skipped];
            if (all.isEmpty ||
                all.toSet().length != all.length ||
                !all.every(original.contains)) {
              throw const FormatException();
            }
            history.add((
              linked: List<String>.from(ok),
              failed: List<String>.from(errors),
              skipped: List<String>.from(skipped),
            ));
          } else {
            throw const FormatException();
          }
        }
        return (
          batchId: batchId,
          linked: linked,
          failed: failed,
          eligible: eligible,
          history: history,
        );
      }
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
    return null;
  }

  Future<void> recordLinkAttempt(
    String topicId,
    String batchId,
    LinkRetryAttempt attempt, {
    bool unlink = false,
  }) => _serialize(() async {
    final prefix = '${_linkPrefix(topicId, unlink)}$batchId:';
    await database.customStatement(
      'INSERT INTO dn_metadata (key, value) SELECT ?, ? '
      'WHERE EXISTS (SELECT 1 FROM dn_metadata WHERE key = ?)',
      [
        'attempt-v1:$prefix${_id()}',
        jsonEncode([attempt.linked, attempt.failed, attempt.skipped]),
        'review-v1:$prefix',
      ],
    );
  });

  bool _matchesLink(_State state, _Link? link, NoteLinkSnapshot expected) {
    final note = state.records[expected.noteId];
    final topic = state.records[expected.topicId];
    return note != null &&
        note.kind == 'note' &&
        note.value['deletedAt'] == null &&
        note.revision == expected.noteRevision &&
        !state.archivedNoteIds.contains(expected.noteId) &&
        topic != null &&
        topic.kind == 'topic' &&
        topic.value['deletedAt'] == null &&
        topic.revision == expected.topicRevision &&
        (link == null || link.deletedAt != null) &&
        (link == null ? null : (link.id, link.revision)) ==
            expected.removedLink;
  }

  Future<Map<String, Map<String, bool>>> pendingLinkBatches(
    String topicId, {
    bool unlink = false,
  }) =>
      _serialize(() async {
        if (!_opened) throw StateError('dailynotes_not_open');
        final prefix = _linkPrefix(topicId, unlink);
        final rows = await database.customSelect(
          "SELECT key, value FROM dn_metadata WHERE instr(key, ?) = 1 "
          "AND value IN ('failed', 'conflict') ORDER BY key DESC",
          variables: [Variable.withString(prefix)],
        ).get();
        final batches = <String, Map<String, bool>>{};
        for (final row in rows) {
          final item = row.read<String>('key').substring(prefix.length);
          final split = item.indexOf(':');
          if (split <= 0 || split == item.length - 1) throw const FormatException();
          final batch = batches.putIfAbsent(item.substring(0, split), () => {});
          batch[item.substring(split + 1)] = row.read<String>('value') == 'conflict';
        }
        return batches;
      });

  Future<void> linkNote(String noteId, String topicId) =>
      linkNoteToTopics(noteId, [topicId]);

  /// Adds only the requested relations, without changing the note or its
  /// existing relations. Membership is revalidated within the transaction.
  Future<void> linkNoteToTopics(
    String noteId,
    Iterable<String> topicIds, {
    bool requireUnarchived = false,
    NoteLinkSnapshot? expected,
    String? retryBatchId,
    bool fromPending = false,
  }) {
    final targets = topicIds.toSet();
    if (targets.isEmpty) return Future.value();
    return _commit<void>((state, now) async {
      if (fromPending &&
          (expected == null ||
              retryBatchId == null ||
              !await _hasLinkEvidence(retryBatchId, expected))) {
        throw const NoteLinkConflict();
      }
      final existingByTopic = {
        for (final link in state.links.values)
          if (link.noteId == noteId) link.topicId: link,
      };
      if (expected != null) {
        final link = existingByTopic[expected.topicId];
        if (expected.noteId != noteId ||
            targets.length != 1 ||
            targets.single != expected.topicId ||
            !_matchesLink(state, link, expected)) {
          throw const NoteLinkConflict();
        }
      }
      state.require(noteId, 'note');
      if (requireUnarchived && state.archivedNoteIds.contains(noteId)) {
        throw StateError('note_archived');
      }
      for (final topicId in targets) {
        state.require(topicId, 'topic');
      }
      for (final topicId in targets) {
        final existing = existingByTopic[topicId];
        if (existing != null && existing.deletedAt == null) continue;
        final link = _Link(
          existing?.id ?? _id(),
          noteId,
          topicId,
          null,
          (existing?.revision ?? 0) + 1,
        );
        state.links[link.id] = link;
        state.linkWrites.add(link.id);
      }
      // Only a guarded retry in the original batch can resolve this failure.
      // This update and the actual link/outbox writes commit or roll back together.
      if (retryBatchId != null && expected != null && state.linkWrites.isNotEmpty) {
        await _resolveLinkFailure(expected.topicId, retryBatchId, noteId, false, now);
      }
    });
  }

  TopicUnlinkSnapshot? topicUnlinkSnapshot(String noteId, String topicId) =>
      _topicUnlinkSnapshot(_state, noteId, topicId);

  TopicUnlinkSnapshot? _topicUnlinkSnapshot(
    _State state,
    String noteId,
    String topicId,
  ) {
    final note = state.records[noteId];
    final topic = state.records[topicId];
    if (note == null ||
        note.kind != 'note' ||
        note.value['deletedAt'] != null ||
        state.archivedNoteIds.contains(noteId) ||
        topic == null ||
        topic.kind != 'topic' ||
        topic.value['deletedAt'] != null) {
      return null;
    }
    final active = state.links.values
        .where((l) => l.noteId == noteId && l.topicId == topicId &&
            l.deletedAt == null)
        .take(2)
        .toList();
    if (active.length != 1) return null;
    final link = active.single;
    return (
      noteId: noteId,
      topicId: topicId,
      linkId: link.id,
      noteRevision: note.revision,
      topicRevision: topic.revision,
      linkRevision: link.revision,
    );
  }

  Future<List<({String batchId, String date, List<String> ids})>> settledLinkBatches(
    String topicId, {required bool unlink}
  ) => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    final scope = 'settled:${_linkPrefix(topicId, unlink)}';
    return database.transaction(() async {
      final rows = await database.customSelect(
        "SELECT s.key AS k, s.value AS stamp, r.value AS manifest "
        "FROM dn_metadata s JOIN dn_metadata r "
        "ON r.key = 'registered:' || substr(s.key, 9) "
        "WHERE instr(s.key, ?) = 1 ORDER BY s.value DESC, s.key",
        variables: [Variable.withString(scope)],
      ).get();
      final results = <({String batchId, String date, List<String> ids})>[];
      for (final row in rows) {
        final key = row.read<String>('k');
        final stamp = row.read<String>('stamp');
        final utc = DateTime.tryParse(stamp);
        if (!RegExp(r'^[^:]+:$').hasMatch(key.substring(scope.length)) ||
            utc == null || !utc.isUtc || utc.toIso8601String() != stamp) continue;
        final items = await _batchItems(key.substring('settled:'.length));
        final ids = items.keys.toList();
        if (ids.isEmpty || ids.contains('') ||
            items.values.any((v) => v != 'resolved') ||
            jsonEncode(ids) != row.read<String>('manifest')) continue;
        results.add((
          batchId: key.substring(scope.length, key.length - 1),
          date: stamp.split('T').first,
          ids: ids,
        ));
      }
      return results;
    });
  });

  Future<Map<String, String>> _batchItems(String prefix) async {
    final rows = await database.customSelect(
      'SELECT key, value FROM dn_metadata WHERE instr(key, ?) = 1 ORDER BY key',
      variables: [Variable.withString(prefix)],
    ).get();
    return {
      for (final row in rows)
        row.read<String>('key').substring(prefix.length): row.read<String>('value'),
    };
  }

  // Only called after the entire initial pass and all failure writes succeeded.
  Future<void> registerLinkBatch(
    String topicId, String batchId, Iterable<String> failures, {
    bool unlink = false,
    Iterable<String>? initiallyLinked,
    Iterable<String>? initiallyUnlinked,
  }) => _serialize(() async {
    if (!_opened) throw StateError('dailynotes_not_open');
    final prefix = '${_linkPrefix(topicId, unlink)}$batchId:';
    final ids = failures.toSet();
    if (ids.isEmpty) return;
    await database.transaction(() async {
      final items = await _batchItems(prefix);
      if (items.length != ids.length || !ids.containsAll(items.keys)) {
        throw StateError('incomplete_link_batch');
      }
      // Preserve only identities. The original success count cannot be
      // inferred later from the topic's current membership.
      final successes = unlink ? initiallyUnlinked : initiallyLinked;
      if (successes != null) {
        await database.customStatement(
          'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
          ['review-v1:$prefix', jsonEncode([prefix, successes.toList(), ids.toList()])],
        );
      }
      // Conflict or unknown status cannot qualify this batch for expiry.
      if (items.values.any((v) => v != 'failed')) return;
      await database.customStatement(
        'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
        ['registered:$prefix', jsonEncode(items.keys.toList())],
      );
    });
  });

  Future<void> _resolveLinkFailure(
    String topicId, String batchId, String noteId, bool unlink, DateTime now,
  ) async {
    final prefix = '${_linkPrefix(topicId, unlink)}$batchId:';
    final changed = await database.customUpdate(
      "UPDATE dn_metadata SET value = 'resolved' WHERE key = ? AND value = 'failed'",
      variables: [Variable.withString('$prefix$noteId')],
    );
    if (changed != 1) return;
    final registration = await database.customSelect(
      'SELECT value FROM dn_metadata WHERE key = ?',
      variables: [Variable.withString('registered:$prefix')],
    ).getSingleOrNull();
    if (registration == null) return;
    final items = await _batchItems(prefix);
    if (!items.containsKey(noteId) ||
        items.values.any((v) => v != 'resolved') ||
        registration.read<String>('value') != jsonEncode(items.keys.toList())) {
      return;
    }
    await database.customStatement(
      'INSERT INTO dn_metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO NOTHING',
      ['settled:$prefix', now.toUtc().toIso8601String()],
    );
  }

  /// Retry precisely the relation that failed, not a subsequently changed one.
  Future<bool> retryTopicUnlink(
    TopicUnlinkSnapshot expected, {
    String? batchId,
    bool fromPending = false,
  }) => _commit((state, now) async {
    // Recheck after confirmation, in the same transaction as the unlink.
    if (fromPending) {
      if (batchId == null) return false;
      final batch = await _readRetryBatch<TopicUnlinkSnapshot>(
        expected.topicId,
        batchId,
        unlink: true,
        eligibleFor: (id) async =>
            id == expected.noteId && await _hasUnlinkEvidence(batchId, expected)
            ? expected
            : null,
      );
      if (batch?.eligible[expected.noteId] != expected) return false;
    }
    if (_topicUnlinkSnapshot(state, expected.noteId, expected.topicId) !=
        expected) {
      // Only a verified, still pending row can become a conflict.
      if (fromPending) {
        final key =
            '${_linkPrefix(expected.topicId, true)}$batchId:${expected.noteId}';
        await database.customStatement(
          "UPDATE dn_metadata SET value = 'conflict' WHERE key = ? AND value = 'failed'",
          [key],
        );
      }
      return false;
    }
    final link = state.links[expected.linkId]!;
    state.links[link.id] = _Link(
      link.id,
      link.noteId,
      link.topicId,
      now,
      link.revision + 1,
    );
    state.linkWrites.add(link.id);
    if (batchId != null) {
      await _resolveLinkFailure(
        expected.topicId,
        batchId,
        expected.noteId,
        true,
        now,
      );
    }
    return true;
  });

  Future<void> unlinkNote(String noteId, String topicId) => _commit((
    state,
    now,
  ) {
    final links = state.links.values
        .where(
          (l) =>
              l.noteId == noteId && l.topicId == topicId && l.deletedAt == null,
        )
        .toList();
    for (final link in links) {
      state.links[link.id] = _Link(
        link.id,
        noteId,
        topicId,
        now,
        link.revision + 1,
      );
      state.linkWrites.add(link.id);
    }
  });

  // Local provenance travels only along uninterrupted revisions from the
  // mobile editor's explicit ordinary creation. Never infer it from a null
  // recurrence on a legacy task. Keep task, outbox and snapshot JSON unchanged.
  Future<void> _trackOrdinaryTask(_State state, String id, _Stored row) async {
    if (row.value.containsKey('recurrence') ||
        row.value.containsKey('weeklySeriesId')) {
      return;
    }
    final key = 'task:ordinary:revision:$id';
    if (state.newOrdinaryTaskId == id) {
      await database.customStatement(
        'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
        [key, row.revision.toString()],
      );
      return;
    }
    final advanced = await database.customUpdate(
      'UPDATE dn_metadata SET value = ? WHERE key = ? AND value = ?',
      variables: [
        Variable.withString(row.revision.toString()),
        Variable.withString(key),
        Variable.withString((row.revision - 1).toString()),
      ],
    );
    if (advanced != 1 || !state.completedTaskWrites.containsKey(id)) return;
    // This immutable marker commits or rolls back together with the fact.
    await database.customStatement(
      'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
      ['$_ordinaryFactPrefix$id:${row.revision}', row.value['completedAt']],
    );
  }

  /// Reads recorded transitions without reconstructing events from older tasks.
  /// Without a task id, reads across sources, independently of current task state.
  Future<List<DailyTaskCompletion>> taskCompletions([String? taskId]) async {
    final rows = await database
        .customSelect(
          'SELECT c.task_id, c.source_revision, c.operation_id, c.snapshot, '
          'm.value AS ordinary_at FROM dn_task_completions c '
          "LEFT JOIN dn_metadata m ON m.key = ? || c.task_id || ':' || c.source_revision "
          "${taskId == null ? '' : 'WHERE c.task_id = ? '}ORDER BY c.task_id, c.source_revision",
          variables: [
            Variable.withString(_ordinaryFactPrefix),
            if (taskId != null) Variable.withString(taskId),
          ],
        )
        .get();
    return rows.map((row) {
      final raw =
          jsonDecode(row.read<String>('snapshot')) as Map<String, dynamic>;
      final snapshot = DailyTask.fromJson(raw);
      final ordinaryAt = row.readNullable<String>('ordinary_at');
      return (
        taskId: row.read<String>('task_id'),
        sourceRevision: row.read<int>('source_revision'),
        operationId: row.readNullable<String>('operation_id'),
        snapshot: snapshot,
        isOrdinary:
            ordinaryAt != null &&
            snapshot.id == row.read<String>('task_id') &&
            snapshot.completed &&
            raw['completedAt'] == ordinaryAt &&
            !raw.containsKey('recurrence') &&
            !raw.containsKey('weeklySeriesId'),
      );
    }).toList();
  }

  DateTime get taskNow => _clock().toLocal();

  Future<DailyTask> saveTask({
    String? id,
    required String title,
    String body = '',
    DateTime? dueAt,
    TaskReminder? reminder,
    TaskRecurrence? recurrence,
    bool createWeekly = false,
    bool createOrdinary = false,
    bool clearReminder = false,
    String listName = '默认清单',
    bool completed = false,
    // Metadata-only edits must not replay the editor's stale completion state.
    bool preserveExistingCompletion = false,
    DailyTask? expectedEditable,
  }) => _commit((state, now) {
    if (title.trim().isEmpty) throw StateError('empty_task_title');
    final old = id == null ? null : state.require(id, 'task');
    if (expectedEditable != null) {
      if (old == null || id != expectedEditable.id) {
        throw const DailyTaskEditConflict();
      }
      final current = DailyTask.fromJson(old);
      if (current.title != expectedEditable.title ||
          current.body != expectedEditable.body ||
          current.dueAt != expectedEditable.dueAt ||
          current.listName != expectedEditable.listName ||
          current.reminder != expectedEditable.reminder) {
        throw const DailyTaskEditConflict();
      }
    }
    final isCompleted = preserveExistingCompletion && old != null
        ? old['completed'] == true
        : completed;
    final taskId = id ?? _id();
    if (createOrdinary) {
      if (id != null ||
          createWeekly ||
          recurrence != null ||
          completed ||
          state.records.containsKey(taskId)) {
        throw StateError('invalid_ordinary_creation');
      }
      state.newOrdinaryTaskId = taskId;
    }
    if (createWeekly && (id != null || completed || body.isNotEmpty ||
        reminder != null || listName.trim().isEmpty || dueAt == null ||
        dueAt.isUtc || dueAt != DateTime(dueAt.year, dueAt.month, dueAt.day) ||
        recurrence != null || state.records.containsKey(taskId))) {
      throw StateError('invalid_weekly_creation');
    }
    if (old != null && old['weeklySeriesId'] != null &&
        (old['completed'] != isCompleted || old['dueAt'] != dueAt?.toIso8601String() ||
         old['body'] != body || old['reminder'] != null || reminder != null ||
         recurrence != null || listName.trim().isEmpty)) {
      throw StateError('protected_weekly_instance');
    }
    final task = DailyTask(
      id: taskId,
      title: title.trim(),
      body: body,
      dueAt: dueAt,
      recurrence: createWeekly ? TaskRecurrence.fixedCalendar : recurrence ?? _recurrence(old?['recurrence']),
      weeklySeriesId: createWeekly ? taskId : old?['weeklySeriesId'] is String
          ? old!['weeklySeriesId'] as String : null,
      reminder: clearReminder
          ? null
          : reminder ?? (old == null ? null : _readReminder(old)),
      listName: listName,
      completed: isCompleted,
      completedAt: !isCompleted
          ? null
          : old?['completed'] == true
          ? _optionalDate(old!, 'completedAt')
          : now,
      createdAt: old == null ? now : _date(old, 'createdAt'),
      updatedAt: now,
    );
    final payload = task.toJson();
    // Preserve opaque values from newer clients on unrelated edits.
    if (task.recurrence == null && old != null && old.containsKey('recurrence')) {
      payload['recurrence'] = old['recurrence'];
    }
    state.putTask(payload);
    return task;
  });

  /// Only explicitly weekly, date-only instances without carry-over choices.
  Future<bool> completeFixedWeekly(
    String id, {
    required String seriesId,
    required int expectedRevision,
    required String operationId,
  }) => _commit((state, now) async {
    if (seriesId.trim().isEmpty || operationId.trim().isEmpty) {
      throw ArgumentError('missing_weekly_identity');
    }
    final raw = state.require(id, 'task');
    if (raw['weeklySeriesId'] != seriesId ||
        raw['recurrence'] != TaskRecurrence.fixedCalendar.name) {
      throw StateError('not_fixed_weekly');
    }
    final prior = await database.customSelect(
      'SELECT 1 FROM dn_task_completions WHERE task_id = ? OR operation_id = ? LIMIT 1',
      variables: [Variable.withString(id), Variable.withString(operationId)],
    ).getSingleOrNull();
    if (prior != null || raw['completed'] == true) return false;
    final source = DailyTask.fromJson(raw);
    final due = source.dueAt;
    final fields = source.toJson();
    final local = now.toLocal();
    final today = DateTime(local.year, local.month, local.day);
    if (state.records[id]!.revision != expectedRevision ||
        source.id != id || source.body.isNotEmpty || raw['reminder'] != null ||
        source.title.trim().isEmpty || source.listName.trim().isEmpty ||
        source.completedAt != null || due == null || due.isUtc ||
        due != DateTime(due.year, due.month, due.day) || due.isAfter(today) ||
        raw['dueAt'] != fields['dueAt'] || raw.keys.any((key) => !fields.containsKey(key))) {
      throw StateError('unsupported_weekly_instance');
    }
    if (state.records.values.any((r) => r.kind == 'task' &&
        r.value['weeklySeriesId'] == seriesId && r.value['id'] != id &&
        r.value['deletedAt'] == null && r.value['completed'] != true)) {
      throw StateError('weekly_series_conflict');
    }
    final next = due == today
        ? DateTime(due.year, due.month, due.day + 7)
        : nextWeeklyAfterCatchUp(due, today);
    final nextId = _id();
    if (state.records.containsKey(nextId)) throw StateError('weekly_id_conflict');
    _setTaskCompleted(state, raw, true, now, operationId: operationId, rollover: true);
    state.putTask(DailyTask(
      id: nextId, title: source.title, listName: source.listName,
      dueAt: next, createdAt: now, updatedAt: now,
      recurrence: TaskRecurrence.fixedCalendar, weeklySeriesId: seriesId,
    ).toJson());
    return true;
  });

  /// A caller retrying a completion must reuse its original operation id.
  Future<void> completeTaskOnce(String id, {required String operationId}) =>
      _commit((state, now) async {
        if (operationId.isEmpty) throw ArgumentError.value(operationId);
        final previous = await database.customSelect(
          'SELECT 1 FROM dn_task_completions WHERE task_id = ? AND operation_id = ?',
          variables: [Variable.withString(id), Variable.withString(operationId)],
        ).getSingleOrNull();
        if (previous != null) return;
        final task = state.require(id, 'task');
        if (task['completed'] == true) return;
        _setTaskCompleted(state, task, true, now, operationId: operationId);
      });

  Future<void> setTaskCompleted(String id, bool completed) =>
      _commit((state, now) {
        final task = state.require(id, 'task');
        if (task['completed'] == completed) return;
        _setTaskCompleted(state, task, completed, now);
      });

  Future<void> toggleTask(String id) => _commit((state, now) {
    final task = state.require(id, 'task');
    _setTaskCompleted(state, task, !(task['completed'] as bool), now);
  });

  void _setTaskCompleted(
    _State state,
    Map<String, dynamic> task,
    bool complete,
    DateTime now, {
    String? operationId,
    bool rollover = false,
  }) {
    if (!rollover && task['weeklySeriesId'] != null) {
      throw StateError('protected_weekly_completion');
    }
    final value = {...task, 'completed': complete};
    if (complete) {
      value['completedAt'] = now.toIso8601String();
    } else {
      value.remove('completedAt');
    }
    value['updatedAt'] = now.toIso8601String();
    state.putTask(value, operationId: operationId);
  }

  Future<void> deleteNote(String id, {int? expectedRevision}) =>
      _trash(id, 'note', expectedRevision: expectedRevision);
  Future<void> deleteTask(String id) => _trash(id, 'task');
  /// A selected revision must still be in the bin with a valid folder.
  Future<NoteRestoreNotice?> restoreNote(String id, {int? expectedRevision}) =>
      _restore(id, 'note', expectedRevision: expectedRevision);
  Future<void> restoreTask(String id) => _restore(id, 'task');

  Future<void> _trash(String id, String kind, {int? expectedRevision}) =>
      _commit((state, now) {
        if (expectedRevision != null &&
            (state.records[id]?.kind != kind ||
                state.records[id]?.value['deletedAt'] != null ||
                state.records[id]?.revision != expectedRevision)) {
          throw const DailyNoteRevisionConflict();
        }
        final value = {...state.require(id, kind, deleted: true)};
        if (value['deletedAt'] != null) return;
        value['deletedAt'] = now.toIso8601String();
        value['updatedAt'] = now.toIso8601String();
        state.put(kind, value);
      });

  Future<NoteRestoreNotice?> _restore(
    String id,
    String kind, {
    int? expectedRevision,
  }) =>
      _commit((state, now) {
        final record = state.records[id];
        if (expectedRevision != null &&
            (record?.kind != kind ||
                record?.value['deletedAt'] == null ||
                record?.revision != expectedRevision)) {
          throw const DailyNoteRevisionConflict();
        }
        final value = {...state.require(id, kind, deleted: true)};
        if (value['deletedAt'] == null) return null;
        if (kind == 'note' && value['folderId'] != null) {
          final folder = state.records[value['folderId']];
          if (folder == null || folder.value['deletedAt'] != null) {
            if (expectedRevision != null) {
              throw const DailyNoteRestoreFolderConflict();
            }
            value['folderId'] = null;
          }
        }
        value['deletedAt'] = null;
        value['updatedAt'] = now.toIso8601String();
        state.put(kind, value);
        if (kind != 'note') return null;
        final trashed = <String>[];
        var missing = 0;
        for (final link in state.links.values) {
          if (link.noteId != id || link.deletedAt != null) continue;
          final topic = state.records[link.topicId];
          if (topic == null || topic.kind != 'topic') {
            missing++;
          } else if (topic.value['deletedAt'] != null) {
            trashed.add(topic.value['title'] as String? ?? '');
          }
        }
        if (trashed.isEmpty && missing == 0) return null;
        return (
          title: value['title'] as String? ?? '',
          trashed: List<String>.unmodifiable(trashed),
          missing: missing,
        );
      });

  Future<void> deleteTopic(String id, {bool includeChildren = true}) =>
      _commit((state, now) {
        final root = state.require(id, 'topic');
        final ids = <String>{id};
        if (includeChildren) {
          var changed = true;
          while (changed) {
            changed = false;
            for (final entry in state.records.entries) {
              if (entry.value.kind == 'topic' &&
                  entry.value.value['deletedAt'] == null &&
                  ids.contains(entry.value.value['parentId']) &&
                  ids.add(entry.key)) {
                changed = true;
              }
            }
          }
        } else {
          for (final entry in state.records.entries.toList()) {
            if (entry.value.kind == 'topic' &&
                entry.value.value['deletedAt'] == null &&
                entry.value.value['parentId'] == id) {
              state.put('topic', {
                ...entry.value.value,
                'parentId': root['parentId'],
                'promotedBy': id,
                'updatedAt': now.toIso8601String(),
              });
            }
          }
        }
        final group = _id();
        for (final child in ids) {
          state.put('topic', {
            ...state.require(child, 'topic'),
            'deletedAt': now.toIso8601String(),
            'deletionGroup': group,
            'updatedAt': now.toIso8601String(),
          });
        }
      });

  /// True only when this restore moved the requested topic to the root.
  Future<bool> restoreTopic(String id) async =>
      (await restoreTopicWithResult(id)).movedToRoot;

  Future<TopicRestoreResult> restoreTopicWithResult(
    String id,
  ) => _commit((state, now) {
    final root = state.require(id, 'topic', deleted: true);
    if (root['deletedAt'] == null) {
      return (
        restored: false,
        movedToRoot: false,
        skippedChildren: 0,
        pendingNotes: 0,
        missingNotes: 0,
      );
    }
    var movedToRoot = false;
    final group = root['deletionGroup'];
    final restoreIds = <String>{id};
    // Restore descendants from the same deletion, never a separately trashed tree.
    var changed = true;
    while (changed) {
      changed = false;
      for (final entry in state.records.entries) {
        final value = entry.value.value;
        if (entry.value.kind == 'topic' &&
            value['deletedAt'] != null &&
            value['deletionGroup'] == group &&
            restoreIds.contains(value['parentId']) &&
            restoreIds.add(entry.key)) {
          changed = true;
        }
      }
    }
    for (final child in restoreIds) {
      final value = {...state.require(child, 'topic', deleted: true)};
      final parent = value['parentId'] as String?;
      if (parent != null &&
          !restoreIds.contains(parent) &&
          (state.records[parent] == null ||
              state.records[parent]!.value['deletedAt'] != null)) {
        value['parentId'] = null;
        if (child == id) movedToRoot = true;
      }
      value['deletedAt'] = null;
      value['deletionGroup'] = null;
      value['updatedAt'] = now.toIso8601String();
      state.put('topic', value);
    }
    var skippedChildren = 0;
    for (final entry in state.records.entries.toList()) {
      final value = entry.value.value;
      if (entry.value.kind == 'topic' &&
          value['deletedAt'] == null &&
          value['promotedBy'] == id) {
        if (value['updatedAt'] != root['deletedAt']) {
          skippedChildren++;
          continue;
        }
        state.put('topic', {
          ...value,
          'parentId': id,
          'promotedBy': null,
          'updatedAt': now.toIso8601String(),
        });
      }
    }
    final pending = <String>{};
    final missing = <String>{};
    for (final link in state.links.values) {
      if (link.deletedAt != null || !restoreIds.contains(link.topicId)) continue;
      final note = state.records[link.noteId];
      if (note == null || note.kind != 'note') {
        missing.add(link.noteId);
      } else if (note.value['deletedAt'] != null) {
        pending.add(link.noteId);
      }
    }
    return (
      restored: true,
      movedToRoot: movedToRoot,
      skippedChildren: skippedChildren,
      pendingNotes: pending.length,
      missingNotes: missing.length,
    );
  });
}
