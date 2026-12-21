part of 'sync_console_page.dart';

String _failureText(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

// Only project typed fields from the log. Never pass a raw diagnostic payload,
// remote key, title, path, exception or filename to the two read-only routes.
typedef _Failure = ({
  DateTime at,
  SyncEventKind kind,
  String? id,
  String? mismatchedId,
});

final _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

String? _recordId(Object? value) =>
    value is String && value.length == 36 && _uuid.hasMatch(value)
    ? value
    : null;

_Failure? _failureInPhase(SyncEvent event, String direction) {
  if (event.level != .error) return null;
  final data = event.payload;
  if (data != null &&
      (data.containsKey('backendId') &&
              data['backendId'] != SyncProviderIds.webdav ||
          data.containsKey('trigger') &&
              data['trigger'] != SyncTrigger.manual.name ||
          data.containsKey('direction') && data['direction'] != direction)) {
    return null;
  }
  String? id;
  String? mismatch;
  switch ((direction, event.kind)) {
    case ('pull', .diaryDownload || .categoryDownload || .placeDownload):
      final prefix = switch (event.kind) {
        .diaryDownload => SyncKeys.diaryPrefix,
        .categoryDownload => SyncKeys.categoryPrefix,
        _ => SyncKeys.placePrefix,
      };
      final key = data?['key'];
      if (key is String && key.startsWith(prefix)) {
        id = _recordId(key.substring(prefix.length));
      }
      // ArchiveApplier records objectId when a decoded object has a
      // different identity from the requested manifest entry.
      final actual = _recordId(data?['objectId']);
      if (id != null && actual != null && actual != id) mismatch = actual;
    case ('push', .diaryUpload || .categoryUpload || .placeUpload):
      id = _recordId(
        data?[switch (event.kind) {
          .diaryUpload => 'diaryId',
          .categoryUpload => 'categoryId',
          _ => 'placeId',
        }],
      );
    case ('pull', .mediaDownload):
    case ('push', .mediaUpload):
      break;
    default:
      return null;
  }
  return (at: event.at, kind: event.kind, id: id, mismatchedId: mismatch);
}

Widget? _failureIndexButton(BuildContext context, SyncLogRun run) {
  // The existing receipt validator rejects open runs and does not allow a
  // push after a partial pull. Inspect only the failing phase of this group.
  if (run.manualResult == null || run.outcome != SyncOutcomeKind.partial) {
    return null;
  }
  final start = run.starts.last.at;
  final end = run.ends.last.at;
  final direction = run.starts.last.payload?['direction'];
  if (direction is! String || start.millisecondsSinceEpoch <= 0) return null;
  final items = <_Failure>[];
  for (final event in run.events) {
    if (!event.at.isAfter(start) || !event.at.isBefore(end)) continue;
    final item = _failureInPhase(event, direction);
    if (item != null) items.add(item);
  }
  if (items.isEmpty) return null;
  return TextButton(
    onPressed: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _FailureIndex(start: start, items: items),
      ),
    ),
    child: Text(_failureText('按项核对失败', 'Review individual failures')),
  );
}

String _logTime(DateTime at) => at.toLocal().toString().split('.').first;

class _FailureIndex extends StatefulWidget {
  const _FailureIndex({required this.start, required this.items});
  final DateTime start;
  final List<_Failure> items;

  @override
  State<_FailureIndex> createState() => _FailureIndexState();
}

class _FailureIndexState extends State<_FailureIndex> {
  SyncEventKind? _filter;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final kinds = widget.items.map((e) => e.kind).toSet();
    final visible = widget.items.indexed.where(
      (row) => _filter == null || row.$2.kind == _filter,
    );
    return Scaffold(
      appBar: AppBar(title: Text(_failureText('本次失败明细', 'Recorded failures'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('WebDAV · ${t.sync.logBatchPartial}'),
            Text(
              '${_failureText("阶段开始", "Phase started")} · ${_logTime(widget.start)}',
            ),
            Text(
              _failureText(
                '仅列本机日志中该阶段可辨认的失败事件。一个对象可能有多条事件，不能据此推算待处理数量。',
                'Only identifiable failure events in this phase are listed. Events can repeat and do not establish the pending count.',
              ),
            ),
            if (kinds.length > 1)
              Wrap(
                spacing: 8,
                children: [
                  for (final kind in <SyncEventKind?>[null, ...kinds])
                    ChoiceChip(
                      label: Text(
                        kind == null
                            ? _failureText('全部', 'All')
                            : _kindLabel(t, kind),
                      ),
                      selected: _filter == kind,
                      onSelected: (_) => setState(() => _filter = kind),
                    ),
                ],
              ),
            for (final (index, item) in visible)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('#${index + 1} · ${_kindLabel(t, item.kind)}'),
                subtitle: Text(
                  [TimeFormat.timeHms(item.at.toLocal()), ?item.id].join('\n'),
                ),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        _FailureDetails(item: item, number: index + 1),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FailureDetails extends StatelessWidget {
  const _FailureDetails({required this.item, required this.number});
  final _Failure item;
  final int number;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(_failureText('失败事件详情', 'Failure details'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '#$number · ${_kindLabel(t, item.kind)}',
              style: context.theme.typography.titleMedium.onSurface,
            ),
            Text('WebDAV · ${_logTime(item.at)}'),
            const Divider(height: 32),
            Text(_failureText('当时状态：失败', 'Recorded status: failed')),
            if (item.id case final id?)
              Text('${_failureText("目标 ID", "Target ID")} · $id')
            else
              Text(_failureText('无法核实目标 ID', 'Target ID unavailable')),
            if (item.mismatchedId case final actual?) ...[
              Text(
                _failureText(
                  '下载对象与清单中的目标 ID 不一致。',
                  'Downloaded object ID differs from the manifest target.',
                ),
              ),
              Text('${_failureText("下载对象 ID", "Downloaded ID")} · $actual'),
            ] else
              Text(_failureText('具体失败原因未知。', 'Exact failure reason unknown.')),
            const SizedBox(height: 16),
            Text(
              _failureText(
                '这里只显示当时的本机日志。此后是否成功、远端当前状态均未知。',
                'Local log at the time of failure. Later success and current remote state are unknown.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
