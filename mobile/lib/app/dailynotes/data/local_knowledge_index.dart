part of 'daily_notes_store.dart';

/// A store-session index. Only committed, visible local knowledge is eligible.
class LocalKnowledgeIndex extends ChangeNotifier {
  LocalKnowledgeIndex._(this._store) {
    _update();
  }

  final DailyNotesStore _store;
  _KnowledgeSnapshot? _current;
  bool _disposed = false;
  bool _busy = false;
  bool _failed = false;
  DateTime? _lastRebuild;

  bool get available => _current != null;
  bool get rebuilding => _busy;
  bool get rebuildFailed => _failed;
  DateTime? get lastRebuild => _lastRebuild;
  List<KnowledgeTopic> get topics => _current?.topics ?? const [];
  int get noteCount => _current?.notes.length ?? 0;
  int get linkCount => links.values.fold(0, (n, ids) => n + ids.length);
  Map<String, Set<String>> get links => _current?.links ?? const {};

  List<KnowledgeTopic> matchingTopics(String query) => [
    for (final topic in topics)
      if (_current!.titles[topic.id]!.contains(query)) topic,
  ];

  /// The UI keeps direct hits first and adds only directly linked matches.
  Iterable<({DailyNote note, Set<String> via})> matches(
    String query, {
    Set<String> matchingTopicIds = const {},
  }) sync* {
    final data = _current;
    if (data == null) return;
    final tag = query.startsWith('#') ? query.substring(1).trim() : query;
    final candidates = data.candidates(query);
    final tagCandidates = tag == query ? candidates : data.candidates(tag);
    for (final note in data.notes) {
      final text = data.texts[note.id]!;
      final direct =
          (candidates == null || candidates.contains(note.id) || text.scan) &&
          (text.title.contains(query) || text.body.contains(query));
      final tagged =
          tag.isNotEmpty &&
          (tagCandidates == null ||
              tagCandidates.contains(note.id) ||
              text.scan) &&
          text.tags.any((value) => value.contains(tag));
      if (direct || tagged) {
        yield (note: note, via: const <String>{});
      } else if (matchingTopicIds.isNotEmpty) {
        final ids = data.links[note.id]?.intersection(matchingTopicIds);
        if (ids != null && ids.isNotEmpty) yield (note: note, via: ids);
      }
    }
  }

  void _update() {
    try {
      (_current ??= _KnowledgeSnapshot()).update(_store);
    } catch (_) {
      // An older snapshot might include a revoked link or archived note.
      _current = null;
    }
    notifyListeners();
  }

  Future<void> rebuild() async {
    if (_busy || _disposed) return;
    _busy = true;
    _failed = false;
    notifyListeners();
    // Yield before reading. Capture and publish without an intervening await,
    // so a concurrent commit either participates or updates the new index.
    await Future<void>.delayed(Duration.zero);
    if (_disposed) return;
    try {
      final next = _KnowledgeSnapshot()..update(_store);
      _current = next;
      _lastRebuild = DateTime.now();
    } catch (_) {
      // A failed manual rebuild never replaces a usable, up-to-date index.
      _failed = true;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _current = null;
    super.dispose();
  }
}

// Two UTF-16 units narrow candidates even for two-character Chinese searches.
// Always verify the full substring in one field. Bound postings per note;
// very diverse documents and single-unit queries use exact scans instead.
int _pair(String text, int i) =>
    (text.codeUnitAt(i) << 16) | text.codeUnitAt(i + 1);

class _NoteText {
  _NoteText(DailyNote source)
    : title = source.title.toLowerCase(),
      body = source.body.toLowerCase(),
      tags = source.tags.map((t) => t.toLowerCase()).toList() {
    for (final field in [title, body, ...tags]) {
      for (var i = 0; i + 1 < field.length; i++) {
        pairs.add(_pair(field, i));
        if (pairs.length > 1024) {
          pairs.clear();
          scan = true;
          return;
        }
      }
    }
  }

  final String title, body;
  final List<String> tags;
  final pairs = <int>{};
  bool scan = false;
}

class _KnowledgeSnapshot {
  List<DailyNote> notes = const [];
  List<KnowledgeTopic> topics = const [];
  Map<String, Set<String>> links = const {};
  final titles = <String, String>{};
  final texts = <String, _NoteText>{};
  final postings = <int, Set<String>>{};

  Set<String>? candidates(String query) =>
      query.length < 2 ? null : postings[_pair(query, 0)] ?? const {};

  void _remove(String id) {
    final old = texts.remove(id);
    if (old == null) return;
    for (final key in old.pairs) {
      final ids = postings[key]!..remove(id);
      if (ids.isEmpty) postings.remove(key);
    }
  }

  void update(DailyNotesStore store) {
    if (!store.isOpen) throw StateError('dailynotes_not_open');
    final nextTopics = store.topics;
    final previous = {for (final t in topics) t.id: t.title};
    final active = {for (final t in nextTopics) t.id};
    titles.removeWhere((id, _) => !active.contains(id));
    for (final topic in nextTopics) {
      if (previous[topic.id] != topic.title) {
        titles[topic.id] = topic.title.toLowerCase();
      }
    }
    topics = nextTopics;
    final latest = store.unarchivedNoteTopicIds(active);
    links = Map.unmodifiable({
      for (final entry in latest.entries)
        entry.key: setEquals(links[entry.key], entry.value)
            ? links[entry.key]!
            : Set<String>.unmodifiable(entry.value),
    });
    final oldNotes = {for (final note in notes) note.id: note};
    notes = store.unarchivedNotes;
    final visible = {for (final note in notes) note.id};
    for (final id in texts.keys.where((id) => !visible.contains(id)).toList()) {
      _remove(id);
    }
    for (final note in notes) {
      final old = oldNotes[note.id];
      if (old != null &&
          old.title == note.title &&
          old.body == note.body &&
          listEquals(old.tags, note.tags)) {
        continue;
      }
      _remove(note.id);
      final text = texts[note.id] = _NoteText(note);
      for (final key in text.pairs) {
        (postings[key] ??= <String>{}).add(note.id);
      }
    }
  }
}
