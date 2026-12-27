part of 'sync_console_page.dart';

typedef _PhaseEvent = ({
  DateTime at,
  SyncEventKind kind,
  SyncEventReason? reason,
});
typedef _CompletedPhase = ({
  bool pull,
  SyncCounts counts,
  List<_PhaseEvent> events,
});

// Use the same validated manual receipts as the log. Keep raw payloads out
// of the route and never infer a missing direction from the other phase.
List<_CompletedPhase>? _completedPhases(SyncLogRun run) {
  final result = run.manualResult;
  if (result == null || (run.outcome != .changed && run.outcome != .upToDate)) {
    return null;
  }
  final phases = <_CompletedPhase>[];
  var cursor = 0;
  for (var i = 0; i < run.starts.length; i++) {
    final start = run.events.indexOf(run.starts[i], cursor);
    final end = run.events.indexOf(run.ends[i], start + 1);
    if (start < 0 || end < 0) return null;
    final pull = run.starts[i].payload?['direction'] == 'pull';
    final counts = pull ? result.pull : result.push;
    if (counts == null) return null;
    final events = <_PhaseEvent>[];
    for (var j = start; j <= end; j++) {
      final e = run.events[j];
      if (e.kind == .error ||
          e.at.millisecondsSinceEpoch <= 0 ||
          (j != start && e.kind == .syncStart) ||
          (j != end && e.kind == .syncEnd) ||
          (e.payload?['backendId'] != null &&
              e.payload?['backendId'] != SyncProviderIds.webdav) ||
          (e.payload?['trigger'] != null &&
              e.payload?['trigger'] != 'manual')) {
        return null;
      }
      events.add((at: e.at.toLocal(), kind: e.kind, reason: e.reason));
    }
    phases.add((pull: pull, counts: counts, events: events));
    cursor = end + 1;
  }
  return phases;
}

class _ManualReceiptPage extends StatefulWidget {
  const _ManualReceiptPage({required this.phases});

  final List<_CompletedPhase> phases;

  @override
  State<_ManualReceiptPage> createState() => _ManualReceiptPageState();
}

class _ManualReceiptPageState extends State<_ManualReceiptPage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final t = l10n.sync;
    final phase = widget.phases[_index];
    final counts = phase.counts;
    String direction(_CompletedPhase item) =>
        item.pull ? t.directionPull : t.directionPush;
    String stamp(DateTime time) =>
        '${TimeFormat.isoDate(time)} ${TimeFormat.timeHms(time)}';

    return Scaffold(
      appBar: AppBar(title: Text(t.logReceipt)),
      body: SafeArea(
        child: ListView.builder(
          key: ValueKey(_index),
          padding: const EdgeInsets.all(16),
          itemCount: phase.events.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.logReceiptScope),
                  if (widget.phases.length > 1)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (var i = 0; i < widget.phases.length; i++)
                          ChoiceChip(
                            label: Text(direction(widget.phases[i])),
                            selected: _index == i,
                            onSelected: (_) => setState(() => _index = i),
                          ),
                      ],
                    ),
                  const Divider(),
                  Text(
                    t.logBatchDirection(
                      direction: direction(phase),
                      diaries: counts.diaries,
                      categories: counts.categories,
                      places: counts.places,
                      media: counts.mediaFiles,
                    ),
                    style: context.theme.typography.titleSmall.onSurface,
                  ),
                  Text(
                    '${stamp(phase.events.first.at)} → ${stamp(phase.events.last.at)}',
                  ),
                  Text(t.logBatchPending),
                  const Divider(),
                  Text(t.logPhaseEvents),
                ],
              );
            }
            final event = phase.events[index - 1];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_kindLabel(l10n, event.kind)),
              subtitle: Text(
                [
                  TimeFormat.timeHms(event.at),
                  ?_reasonLabel(l10n, event.reason),
                ].join(' · '),
              ),
            );
          },
        ),
      ),
    );
  }
}
