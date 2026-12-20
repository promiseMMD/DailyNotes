import 'package:meta/meta.dart';
import 'package:moodiary_sync/src/application/sync_runner.dart';
import 'package:moodiary_sync/src/data/model/sync_event.dart';
import 'package:moodiary_sync/src/data/model/sync_provider.dart';
import 'package:moodiary_sync/src/data/sync.dart';

@internal
typedef ManualWebDavResult = ({
  SyncCounts? pull,
  SyncCounts? push,
  int failedRecords,
  int failedMedia,
  int? skippedOpen,
});

sealed class SyncLogEntry {
  const SyncLogEntry();

  DateTime get at;

  bool get hasProblem;
}

class SyncLogRun extends SyncLogEntry {
  final List<SyncEvent> events;
  final List<SyncEvent> starts;
  final List<SyncEvent> ends;

  final bool open;

  SyncLogRun({
    required this.events,
    required this.starts,
    required this.ends,
    required this.open,
  });

  @override
  DateTime get at => events.first.at;

  List<String> get directions => [
    for (final s in starts) ?_str(s.payload, 'direction'),
  ];

  bool get bidirectional =>
      directions.contains('pull') && directions.contains('push');

  String? get trigger =>
      starts.isEmpty ? null : _str(starts.first.payload, 'trigger');

  bool get neverStarted => starts.isEmpty;

  static bool _manualWebDav(SyncEvent e) =>
      e.payload?['backendId'] == SyncProviderIds.webdav &&
      e.payload?['trigger'] == SyncTrigger.manual.name;

  late final bool isManualWebDav = starts.followedBy(ends).any(_manualWebDav);

  List<SyncEvent> get manualKeyConflicts =>
      events.where((e) => e.kind == .keyConflict && _manualWebDav(e)).toList();

  late final ManualWebDavResult? manualResult = isManualWebDav
      ? _readManualResult()
      : null;

  // Only completed, matching phases from this log group can be combined.
  // Never join by timestamp to another log or to the live sync status.
  ManualWebDavResult? _readManualResult() {
    if (open ||
        starts.isEmpty ||
        starts.length != ends.length ||
        starts.length > 2) {
      return null;
    }
    SyncCounts? pull, push;
    int? skippedOpen;
    var failedRecords = 0;
    var failedMedia = 0;
    for (var i = 0; i < starts.length; i++) {
      final start = starts[i];
      final end = ends[i];
      final data = end.payload;
      if (data == null ||
          end.level != .info ||
          end.reason != null ||
          start.at.isAfter(end.at) ||
          (i > 0 && ends[i - 1].at.isAfter(start.at)) ||
          start.payload?['direction'] != data['direction'] ||
          !_manualWebDav(start) ||
          !_manualWebDav(end)) {
        return null;
      }
      // An empty remote has its own shorter pull receipt.
      if (data['direction'] == 'pull' &&
          i == 0 &&
          data['diaryCount'] == 0 &&
          data['categoryCount'] == 0 &&
          data['failed'] == 0 &&
          !data.containsKey('mediaCount') &&
          !data.containsKey('mediaFailed') &&
          !data.containsKey('placeCount') &&
          !data.containsKey('cancelled') &&
          events.any(
            (e) =>
                e.kind == .manifestRead &&
                e.reason == .remoteMissing &&
                !e.at.isBefore(start.at) &&
                !e.at.isAfter(end.at),
          )) {
        pull = SyncCounts.zero;
        continue;
      }
      if (data['cancelled'] != false) return null;
      final diaries = data['diaryCount'];
      final categories = data['categoryCount'];
      final places = data['placeCount'];
      final media = data['mediaCount'];
      final failed = data['failed'];
      if (diaries is! int ||
          diaries < 0 ||
          categories is! int ||
          categories < 0 ||
          places is! int ||
          places < 0 ||
          media is! int ||
          media < 0 ||
          failed is! int ||
          failed < 0) {
        return null;
      }
      final counts = SyncCounts(
        diaries: diaries,
        categories: categories,
        places: places,
        mediaFiles: media,
      );
      if (data['direction'] == 'pull' && i == 0) {
        final failedFiles = data['mediaFailed'];
        if (failedFiles is! int || failedFiles < 0) return null;
        failedMedia = failedFiles;
        pull = counts;
      } else if (data['direction'] == 'push' && push == null) {
        final skipped = data['skippedOpen'];
        // The engine never starts a push after an incomplete pull.
        if (skipped is! int ||
            skipped < 0 ||
            data.containsKey('mediaFailed') ||
            failedRecords != 0 ||
            failedMedia != 0) {
          return null;
        }
        skippedOpen = skipped;
        push = counts;
      } else {
        return null;
      }
      failedRecords += failed;
    }
    return (
      pull: pull,
      push: push,
      failedRecords: failedRecords,
      failedMedia: failedMedia,
      skippedOpen: skippedOpen,
    );
  }

  SyncOutcomeKind? get outcome {
    if (open) return null;
    if (neverStarted || ends.any((e) => e.level == .error)) return .failed;
    if (ends.any(
      (e) => e.reason == .stopped || e.payload?['cancelled'] == true,
    )) {
      return .stopped;
    }
    if (isManualWebDav) {
      final result = manualResult;
      if (result == null) return null;
      if (result.failedRecords + result.failedMedia > 0) return .partial;
      if ((result.skippedOpen ?? 0) > 0 ||
          events.any(
            (e) =>
                e.level == .error ||
                e.kind == .keyConflict ||
                e.reason == .openDiary,
          )) {
        return null;
      }
      if (mediaCount > 0) return .changed;
    }
    if (failedCount > 0) return .partial;
    return pushedCount + pulledCount == 0 ? .upToDate : .changed;
  }

  int _sum(String key, {bool Function(String? direction)? where}) {
    var n = 0;
    for (final e in ends) {
      if (where != null && !where(_str(e.payload, 'direction'))) continue;
      n += _int(e.payload, key);
    }
    return n;
  }

  int get pushedCount =>
      _sum('diaryCount', where: (d) => d == 'push') +
      _sum('categoryCount', where: (d) => d == 'push') +
      _sum('placeCount', where: (d) => d == 'push');

  int get pulledCount =>
      _sum('diaryCount', where: (d) => d != 'push') +
      _sum('categoryCount', where: (d) => d != 'push') +
      _sum('placeCount', where: (d) => d != 'push');

  int get mediaCount => _sum('mediaCount');
  int get failedCount =>
      _sum('failed') + (isManualWebDav ? _sum('mediaFailed') : 0);

  Duration get elapsed => events.last.at.difference(events.first.at);

  @override
  bool get hasProblem =>
      events.any((e) => e.level != .info) ||
      (!open && isManualWebDav && (failedCount > 0 || outcome == null));
}

class SyncLogSingle extends SyncLogEntry {
  final SyncEvent event;

  const SyncLogSingle(this.event);

  @override
  DateTime get at => event.at;

  @override
  bool get hasProblem => event.level != .info;
}

String? _str(Map<String, Object?>? payload, String key) {
  final v = payload?[key];
  return v is String && v.isNotEmpty ? v : null;
}

int _int(Map<String, Object?>? payload, String key) {
  final v = payload?[key];
  return v is int ? v : 0;
}

const Duration _acquireGap = Duration(seconds: 20);

List<SyncLogEntry> groupSyncRuns(Iterable<SyncEvent> events) {
  final sorted = events.toList()..sort((a, b) => a.at.compareTo(b.at));
  final out = <SyncLogEntry>[];

  List<SyncEvent>? session;
  var lockOpened = false;
  var starts = <SyncEvent>[];
  var ends = <SyncEvent>[];

  void open(SyncEvent e, {required bool byLock}) {
    session = [e];
    lockOpened = byLock;
    starts = byLock ? [] : [e];
    ends = [];
  }

  void close({required bool finished}) {
    final s = session;
    if (s == null) return;
    out.add(
      SyncLogRun(
        events: s,
        starts: starts,
        ends: ends,
        open: !finished || starts.length > ends.length,
      ),
    );
    session = null;
  }

  for (final e in sorted) {
    final s = session;
    if (s == null) {
      switch (e.kind) {
        case .lockAcquire:
          open(e, byLock: true);
        case .syncStart:
          open(e, byLock: false);
        default:
          out.add(SyncLogSingle(e));
      }
      continue;
    }
    if (e.kind == .lockAcquire &&
        lockOpened &&
        starts.isEmpty &&
        e.at.difference(s.last.at) > _acquireGap) {
      close(finished: true);
      open(e, byLock: true);
      continue;
    }
    s.add(e);
    switch (e.kind) {
      case .syncStart:
        starts.add(e);
      case .syncEnd:
        ends.add(e);
        if (!lockOpened) close(finished: true);
      case .lockRelease:
        close(finished: true);
      default:
        break;
    }
  }
  close(finished: starts.isEmpty);
  return out.reversed.toList();
}

List<Object> foldSameKind(List<SyncEvent> events) {
  final entries = <Object>[];
  var i = 0;
  while (i < events.length) {
    var j = i + 1;
    while (j < events.length && events[j].kind == events[i].kind) {
      j++;
    }
    final run = events.sublist(i, j);
    entries.add(run.length >= 2 ? run : run.first);
    i = j;
  }
  return entries;
}
