import 'dart:async';
import 'dart:convert';

import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_storage/moodiary_storage.dart';

enum RecentRecordKind { diary, note, task }

class RecentVisit {
  const RecentVisit({required this.kind, required this.id, required this.at});

  final RecentRecordKind kind;
  final String id;
  final DateTime at;
}

/// Local navigation metadata. Stored separately from records and sync events.
class RecentVisits {
  const RecentVisits(this._storage);

  final IKVStorage _storage;
  static const _key = 'dailynotes.recent-visits.v1';
  static const _limit = 100;

  KVNotifier<String> get changes => _storage.getNotifier(_key, '[]');

  List<RecentVisit> read() {
    final raw = _storage.get<String>(_key);
    if (raw == null) return const [];
    late final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    final result = <RecentVisit>[];
    final seen = <(RecentRecordKind, String)>{};
    for (final item in decoded) {
      if (item case [final String type, final String id, final String timestamp]
          when id.isNotEmpty) {
        final kind = RecentRecordKind.values
            .where((k) => k.name == type)
            .firstOrNull;
        final at = DateTime.tryParse(timestamp);
        if (kind != null && at != null && seen.add((kind, id))) {
          result.add(RecentVisit(kind: kind, id: id, at: at));
        }
      }
      if (result.length == _limit) break;
    }
    return result;
  }

  void record(RecentRecordKind kind, String id, {DateTime? at}) {
    if (id.isEmpty) return;
    final visits = [
      RecentVisit(kind: kind, id: id, at: (at ?? DateTime.now()).toUtc()),
      ...read().where((visit) => visit.kind != kind || visit.id != id),
    ];
    _storage.set(
      _key,
      jsonEncode([
        for (final visit in visits.take(_limit))
          [visit.kind.name, visit.id, visit.at.toIso8601String()],
      ]),
    );
  }
}

void recordRecentVisit(RecentRecordKind kind, String id) {
  // The opening widget may be in its initial build while an older history
  // route is still mounted. Wait until that build is no longer active.
  scheduleMicrotask(() {
    try {
      if (getIt.isRegistered<IKVStorage>()) {
        RecentVisits(getIt<IKVStorage>()).record(kind, id);
      }
    } catch (_) {
      // History must not prevent the original document from opening.
    }
  });
}
