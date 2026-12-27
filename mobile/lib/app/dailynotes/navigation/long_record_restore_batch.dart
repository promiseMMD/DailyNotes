part of 'long_record_recycle_page.dart';

// The day checkbox is a projection of the selected entries, never another
// operation. IDs from the three storage namespaces can have the same value.
String _parentKey(String id) => 'parent/$id';
String _entryKey(ModAppendIdentity id) =>
    id.legacy ? 'legacy/${id.id}' : 'native/${id.id}';

typedef _RestoreDaySelection = ({
  Diary parent,
  String day,
  Map<String, _BlockedEntry> entries,
});

class _LongRestoreManager extends StatefulWidget {
  const _LongRestoreManager({
    required this.repository,
    required this.topics,
    required this.labels,
    required this.groups,
  });

  final ModNativeMonthRepository repository;
  final Map<String, Diary> topics;
  final Map<String, String> labels;
  final List<_DayGroup> groups;

  @override
  State<_LongRestoreManager> createState() => _LongRestoreManagerState();
}

class _LongRestoreManagerState extends State<_LongRestoreManager> {
  final _selected = <String>{};
  final _parents = <String, Diary>{};
  final _days = <_RestoreDaySelection>[];
  final _unavailable = <_DayGroup>[];
  final _positions = <String, int>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (final topic in widget.topics.values.where((t) => !t.show)) {
      _parents[_parentKey(topic.id)] = topic;
    }
    // Pin the same snapshot as the bin. Never re-enumerate a day on submit.
    for (final group in widget.groups) {
      final (topicId, day) = group.key;
      final parent = widget.topics[topicId];
      if (parent == null || day == null || !modValidArchiveDay(day)) {
        _unavailable.add(group);
        continue;
      }
      final entries = <String, _BlockedEntry>{};
      void add(ModAppendIdentity id, _BlockedEntry item) {
        final key = _entryKey(id);
        if (_positions.containsKey(key)) return;
        _positions[key] = _positions.length + 1;
        entries[key] = item;
      }

      for (final item in group.value.appends) {
        add((id: item.blockId, legacy: false), (native: item, legacy: null));
      }
      for (final item in group.value.legacyAppends) {
        add((id: item.id, legacy: true), (native: null, legacy: item));
      }
      if (entries.isNotEmpty) {
        _days.add((parent: parent, day: day, entries: entries));
      }
    }
  }

  String _entryLabel(String key, _BlockedEntry item) {
    final legacy = item.legacy;
    final en = LocaleSettings.currentLocale == AppLocale.en;
    return [
      '#${_positions[key]}',
      if (legacy != null) ...[
        en ? 'Legacy entry' : '旧格式追加',
        if (legacy.title.isNotEmpty) legacy.title,
        TimeFormat.listDateTime(legacy.time),
      ] else ...[
        en ? 'Native entry' : '原生追加',
        _when(item.native!.occurredAtMs, item.native!.dayKey!),
      ],
    ].join(' · ');
  }

  bool _ready(Diary parent) =>
      parent.show || _selected.contains(_parentKey(parent.id));

  void _toggle(Iterable<String> keys) {
    if (_busy) return;
    setState(() {
      if (keys.every(_selected.contains)) {
        _selected.removeAll(keys);
      } else {
        _selected.addAll(keys);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final all = [..._parents.keys, ..._positions.keys];
    final allSelected = all.isNotEmpty && _selected.length == all.length;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(text.longRecycle)),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (_parents.isNotEmpty) Text(text.longRecycleTopics),
            for (final parent in _parents.entries)
              CheckboxListTile(
                key: ValueKey(parent.key),
                value: _selected.contains(parent.key),
                title: Text(widget.labels[parent.value.id]!),
                onChanged: _busy ? null : (_) => _toggle([parent.key]),
              ),
            if (_days.isNotEmpty) Text(text.longRecycleAppends),
            for (final group in _days) ..._dayRows(group, t),
            for (final group in _unavailable)
              ListTile(
                title: Text(
                  widget.labels[group.key.$1] ?? text.longRecycleMissingParent,
                ),
                subtitle: Text(
                  [
                    ?group.key.$2,
                    if (widget.topics.containsKey(group.key.$1))
                      text.recycleRevisionConflict,
                  ].join(' · '),
                ),
              ),
            if (all.isEmpty && _unavailable.isEmpty)
              Text(text.longRecycleEmpty),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            children: [
              TextButton(
                onPressed: _busy || all.isEmpty ? null : () => _toggle(all),
                child: Text(
                  allSelected ? text.recycleDeselectAll : text.recycleSelectAll,
                ),
              ),
              FilledButton(
                key: const Key('long-batch-preview'),
                onPressed: _busy || _selected.isEmpty ? null : _preview,
                child: Text(
                  _busy
                      ? text.recycleRestoring
                      : '${t.editor.toolbar.preview} (${_selected.length})',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Iterable<Widget> _dayRows(_RestoreDaySelection group, Translations t) sync* {
    final keys = group.entries.keys;
    final count = keys.where(_selected.contains).length;
    final text = t.dailynotesNavigation;
    yield CheckboxListTile(
      key: ValueKey((group.parent.id, group.day)),
      tristate: true,
      value: count == 0
          ? false
          : count == keys.length
          ? true
          : null,
      title: Text(widget.labels[group.parent.id]!),
      subtitle: Text(
        [
          text.longRecycleDayPreview(day: group.day, count: keys.length),
          if (!_ready(group.parent)) text.longRecycleNeedsParent,
        ].join('\n'),
      ),
      onChanged: _busy ? null : (_) => _toggle(keys),
    );
    for (final entry in group.entries.entries) {
      yield CheckboxListTile(
        key: ValueKey(entry.key),
        contentPadding: const EdgeInsetsDirectional.only(start: 32, end: 16),
        title: Text(_entryLabel(entry.key, entry.value)),
        value: _selected.contains(entry.key),
        onChanged: _busy ? null : (_) => _toggle([entry.key]),
      );
    }
  }

  Future<void> _preview() async {
    if (_busy || _selected.isEmpty) return;
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final parents = _parents.entries
        .where((e) => _selected.contains(e.key))
        .toList();
    final days = <_RestoreDaySelection>[];
    for (final group in _days) {
      final entries = Map.fromEntries(
        group.entries.entries.where((e) => _selected.contains(e.key)),
      );
      if (entries.isNotEmpty) {
        days.add((parent: group.parent, day: group.day, entries: entries));
      }
    }
    final ready = days.where((g) => _ready(g.parent)).toList();
    final entries = ready.expand((g) => g.entries.keys).length;
    final excluded = LocaleSettings.currentLocale == AppLocale.en
        ? 'Excluded from this restore'
        : '不在本次恢复范围';
    final count = parents.length + entries;
    var submitted = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text('${text.restore} · ${t.editor.toolbar.preview}'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${text.longRecycleTopics} (${parents.length})'),
            for (final parent in parents) Text(widget.labels[parent.value.id]!),
            Text('${text.longRecycleAppends} ($entries)'),
            for (final group in days) ...[
              const Divider(),
              Text(widget.labels[group.parent.id]!),
              if (_ready(group.parent))
                Text(
                  text.longRecycleDayPreview(
                    day: group.day,
                    count: group.entries.length,
                  ),
                )
              else
                Text(
                  '${group.day} · $excluded · ${text.longRecycleNeedsParent}',
                ),
              for (final item in group.entries.entries)
                Text(
                  _entryLabel(item.key, item.value),
                  key: ValueKey('preview/${item.key}'),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.common.cancel),
          ),
          if (count > 0)
            FilledButton(
              onPressed: () {
                if (submitted) return;
                submitted = true;
                Navigator.pop(dialog, true);
              },
              child: Text(text.recycleRestoreSelected(count: count)),
            ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() => _busy = true);
    await _restore(parents, ready, t);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _restore(
    List<MapEntry<String, Diary>> parents,
    List<_RestoreDaySelection> days,
    Translations t,
  ) async {
    final repository = widget.repository;
    final text = t.dailynotesNavigation;
    final failures = <String, RestoreBatchIssue<String>>{};
    final restored = <String>{};
    Set<String>? retry;
    void fail(
      String id,
      String label,
      String reason, {
      bool retryable = false,
    }) {
      failures[id] = (
        id: id,
        label: label,
        reason: reason,
        retryable: retryable,
      );
    }

    void success(String id) {
      failures.remove(id);
      restored.add(id);
    }

    do {
      final chosen = retry;
      bool included(String key) =>
          chosen == null ||
          (chosen.contains(key) && failures[key]?.retryable == true);

      // The parent's own CAS changes visibility only. A stale or failed
      // parent blocks its children even if a different view restored it.
      for (final parent in parents) {
        if (!included(parent.key)) continue;
        final label = widget.labels[parent.value.id]!;
        try {
          if (await repository.restoreTopic(parent.value)) {
            success(parent.key);
          } else {
            fail(parent.key, label, text.recycleRevisionConflict);
          }
        } catch (_) {
          fail(parent.key, label, text.restoreFailed, retryable: true);
        }
      }

      for (final group in days) {
        final parent = group.parent;
        final items = Map.fromEntries(
          group.entries.entries.where((e) => included(e.key)),
        );
        if (items.isEmpty) continue;
        String label(String id) =>
            '${widget.labels[parent.id]} · ${group.day}\n${_entryLabel(id, items[id]!)}';
        void skip(String reason) {
          for (final id in items.keys) {
            fail(id, label(id), reason);
          }
        }

        if (!parent.show && !restored.contains(_parentKey(parent.id))) {
          skip(text.longRecycleNeedsParent);
          continue;
        }
        try {
          final live = await repository.diaries.getDiaryByBusinessId(parent.id);
          if (live == null || !isVisibleLongRecord(live)) {
            skip(text.longRecycleNeedsParent);
            continue;
          }
          if (parent.show && parent != live) {
            skip(text.recycleRevisionConflict);
            continue;
          }
          final result = await repository.restoreDay(
            topicId: parent.id,
            dayKey: group.day,
            appends: [for (final item in items.values) ?item.native],
            legacyAppends: [for (final item in items.values) ?item.legacy],
          );
          for (final id in result.restoredEntries) {
            success(_entryKey(id));
          }
          for (final failure in result.failures) {
            final id = _entryKey(failure.identity);
            fail(
              id,
              label(id),
              _failureText(failure.code, t),
              retryable: failure.code == 'write_failed',
            );
          }
        } on ModMonthStoreException catch (error) {
          skip(_failureText(error.code, t));
        } catch (_) {
          skip(text.restoreFailed);
        }
      }
      if (!mounted) return;
      final action = await showRestoreBatchResult<String>(
        context,
        restored: restored.length,
        failures: failures.values.toList(),
        allowRetry: chosen == null,
      );
      if (!mounted ||
          chosen != null ||
          action == null ||
          action.retry.isEmpty) {
        return;
      }
      retry = action.retry;
    } while (true);
  }
}
