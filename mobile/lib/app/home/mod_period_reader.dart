import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../dailynotes/editor/document_envelope.dart';
import 'mod_month_native.dart';
import 'mod_month_updates.dart';

enum ModReadingScale { month, quarter, year }

typedef ModReadingTarget = ({String day, Set<ModAppendIdentity> entries});

int _quarter(DateTime date) => (date.month - 1) ~/ 3 + 1;
String _period(DateTime date, ModReadingScale scale) {
  final year = date.year.toString().padLeft(4, '0');
  return switch (scale) {
    .month => modMonthKey(date),
    .quarter => '$year Q${_quarter(date)}',
    .year => year,
  };
}

DateTime _date(String month) => DateTime.parse('$month-01');

Widget _periodSelector(
  Iterable<String> options,
  String selected,
  ValueChanged<String> onSelected,
) => DropdownButton<String>(
  key: const ValueKey('long-record-period-select'),
  isExpanded: true,
  value: selected,
  items: [
    for (final option in options.toList()..sort((a, b) => b.compareTo(a)))
      DropdownMenuItem(value: option, child: Text(option)),
  ],
  onChanged: (value) {
    if (value != null && value != selected) onSelected(value);
  },
);

/// Read submitted entries without accessing the suspended editor, its local
/// drafts or its pending request. A matching entry is not a save receipt.
class ModCommittedMonthPage extends StatefulWidget {
  const ModCommittedMonthPage({
    super.key,
    required this.repository,
    required this.topicId,
    required this.anchorMonth,
  });

  final ModNativeMonthRepository repository;
  final String topicId;
  final String anchorMonth;

  @override
  State<ModCommittedMonthPage> createState() => _ModCommittedMonthPageState();
}

class _ModCommittedMonthPageState extends State<ModCommittedMonthPage>
    with WidgetsBindingObserver {
  late String _month = widget.anchorMonth;
  int _generation = 0;
  late final StreamSubscription<String> _changes;
  late final StreamSubscription<Object?> _diaries;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes = ModMonthUpdates.changes.listen((id) {
      if (id == widget.topicId) _reload();
    });
    _diaries = widget.repository.diaries.diaryEvents.listen((_) => _reload());
  }

  void _reload() {
    if (mounted) setState(() => _generation++);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _diaries.cancel();
    _changes.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(t.month.readCommitted),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t.dailynotes.returnToNoteDraft),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(t.month.committedHint),
            ),
            Expanded(
              child: _PeriodMonthEntries(
                key: ValueKey((_month, _generation)),
                topicId: widget.topicId,
                month: _month,
                repository: widget.repository,
                initial: null,
                showTimes: true,
                selectMonth: (month) => setState(() => _month = month),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A read-only view over the original records. Year uses only the month
/// index; quarter loads a month's entries when that month is expanded.
/// Month reads the selected month, including months with only legacy appends.
class ModPeriodReader extends StatefulWidget {
  const ModPeriodReader({
    super.key,
    required this.scale,
    required this.topicId,
    required this.anchorMonth,
    required this.snapshot,
    required this.repository,
    required this.showEntryTimes,
    this.initialTarget,
  });

  final ModReadingScale scale;
  final String topicId;
  final String anchorMonth;
  final ModNativeMonthSnapshot snapshot;
  final ModNativeMonthRepository repository;
  final bool showEntryTimes;
  final ModReadingTarget? initialTarget;

  @override
  State<ModPeriodReader> createState() => _ModPeriodReaderState();
}

class _ModPeriodReaderState extends State<ModPeriodReader> {
  late String _anchor = widget.anchorMonth;
  late ModReadingTarget? _target = widget.initialTarget;
  late bool _showTimes = widget.showEntryTimes;
  late final Map<String, String> _options;
  final Set<String> _expandedMonths = {};
  final Set<String> _expandedQuarters = {};

  @override
  void initState() {
    super.initState();
    final months = {...widget.snapshot.readingMonths, _anchor}.toList()..sort();
    _options = {
      for (final month in months) _period(_date(month), widget.scale): month,
      _period(_date(_anchor), widget.scale): _anchor,
    };
    _resetExpansion();
  }

  void _resetExpansion() {
    _expandedMonths
      ..clear()
      ..add(_anchor);
    _expandedQuarters
      ..clear()
      ..add(_period(_date(_anchor), ModReadingScale.quarter));
  }

  List<String> _months(int year, int quarter) => [
    for (var offset = 1; offset <= 3; offset++)
      modMonthKey(DateTime(year, (quarter - 1) * 3 + offset)),
  ];

  Future<void> _openQuarter(String month) async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ModPeriodReader(
          scale: ModReadingScale.quarter,
          topicId: widget.topicId,
          anchorMonth: month,
          snapshot: widget.snapshot,
          repository: widget.repository,
          showEntryTimes: _showTimes,
        ),
      ),
    );
    if (mounted && selected != null) Navigator.of(context).pop(selected);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.month;
    final date = _date(_anchor);
    final selected = _period(date, widget.scale);
    final isYear = widget.scale == ModReadingScale.year;
    final isMonth = widget.scale == ModReadingScale.month;
    final selector = _periodSelector(_options.keys, selected, (value) {
      setState(() {
        _anchor = _options[value]!;
        _target = null;
        _resetExpansion();
      });
    });
    final appBar = AppBar(
      title: isMonth ? selector : Text(isYear ? t.yearView : t.quarterView),
      actions: [
        if (!isYear)
          IconButton(
            tooltip: _showTimes ? t.hideEntryTimes : t.showEntryTimes,
            icon: Icon(_showTimes ? LucideIcons.timerOff : LucideIcons.clock),
            onPressed: () => setState(() => _showTimes = !_showTimes),
          ),
      ],
    );
    if (isMonth) {
      return Scaffold(
        appBar: appBar,
        body: _PeriodMonthEntries(
          key: ValueKey(_anchor),
          topicId: widget.topicId,
          month: _anchor,
          // A restore opens with the snapshot just checked by the caller.
          // Subsequent month selections always perform a new read.
          initial: _target == null ? null : widget.snapshot,
          target: _target,
          repository: widget.repository,
          showTimes: _showTimes,
        ),
      );
    }
    return Scaffold(
      appBar: appBar,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: selector,
          ),
          Expanded(
            child: ListView(
              key: ValueKey(selected),
              children: isYear
                  ? [for (var q = 1; q <= 4; q++) _quarterTile(date.year, q)]
                  : [
                      for (final month in _months(date.year, _quarter(date)))
                        ExpansionTile(
                          key: ValueKey('long-record-period-month-$month'),
                          title: Text(month),
                          initiallyExpanded: _expandedMonths.contains(month),
                          onExpansionChanged: (shown) => setState(() {
                            if (shown) {
                              _expandedMonths.add(month);
                            } else {
                              _expandedMonths.remove(month);
                            }
                          }),
                          children: [
                            if (_expandedMonths.contains(month))
                              _PeriodMonthEntries(
                                key: ValueKey(month),
                                topicId: widget.topicId,
                                month: month,
                                initial: widget.snapshot.monthKey == month
                                    ? widget.snapshot
                                    : null,
                                repository: widget.repository,
                                showTimes: _showTimes,
                                openMonth: () =>
                                    Navigator.of(context).pop(month),
                              ),
                          ],
                        ),
                    ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quarterTile(int year, int quarter) {
    final t = context.l10n.month;
    final key = _period(
      DateTime(year, 1 + 3 * (quarter - 1)),
      ModReadingScale.quarter,
    );
    final months = _months(year, quarter)
        .where(
          (month) =>
              widget.snapshot.readingMonths.contains(month) || month == _anchor,
        )
        .toList();
    return ExpansionTile(
      key: ValueKey('long-record-period-quarter-$key'),
      title: Text(key),
      initiallyExpanded: _expandedQuarters.contains(key),
      onExpansionChanged: (shown) {
        if (shown) {
          _expandedQuarters.add(key);
        } else {
          _expandedQuarters.remove(key);
        }
      },
      children: [
        if (months.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(t.periodEmpty),
          ),
        for (final month in months)
          ListTile(title: Text(month), onTap: () => _openQuarter(month)),
      ],
    );
  }
}

class _PeriodMonthEntries extends StatefulWidget {
  const _PeriodMonthEntries({
    super.key,
    required this.topicId,
    required this.month,
    required this.repository,
    required this.initial,
    required this.showTimes,
    this.openMonth,
    this.selectMonth,
    this.target,
  });

  final String topicId;
  final String month;
  final ModNativeMonthRepository repository;
  final ModNativeMonthSnapshot? initial;
  final bool showTimes;
  final ModReadingTarget? target;
  // Quarter sections link back to the workspace. In the standalone month
  // reader the same entries instead have an index and a scrollable timeline.
  final VoidCallback? openMonth;
  final ValueChanged<String>? selectMonth;

  @override
  State<_PeriodMonthEntries> createState() => _PeriodMonthEntriesState();
}

class _PeriodMonthEntriesState extends State<_PeriodMonthEntries> {
  late Future<ModNativeMonthSnapshot> _load = widget.initial != null
      ? Future.value(widget.initial!)
      : widget.repository.load(widget.topicId, widget.month);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.month;
    return FutureBuilder<ModNativeMonthSnapshot>(
      future: _load,
      builder: (context, result) {
        if (result.connectionState != ConnectionState.done) {
          return const Align(
            alignment: Alignment.topCenter,
            heightFactor: 1,
            child: LinearProgressIndicator(),
          );
        }
        final snapshot = result.data;
        if (snapshot == null ||
            result.hasError ||
            snapshot.topic.id != widget.topicId ||
            snapshot.monthKey != widget.month) {
          return Column(
            children: [
              Text(t.recoveryFailed),
              TextButton(
                onPressed: () => setState(() {
                  _load = widget.repository.load(widget.topicId, widget.month);
                }),
                child: Text(t.refresh),
              ),
            ],
          );
        }
        // A month summary has no day or entry time. Keep it out of the timeline.
        final summary = snapshot.blocks
            .where((block) => block.kind == 'summary' && !block.deleted)
            .singleOrNull;
        final rows =
            <
                ({
                  String day,
                  int time,
                  int created,
                  String id,
                  bool legacy,
                  Widget Function() body,
                })
              >[
                for (final block in snapshot.blocks)
                  if (!block.deleted &&
                      block.kind == 'entry' &&
                      block.dayKey != null)
                    (
                      day: block.dayKey!,
                      time: block.occurredAtMs,
                      created: block.createdAtMs,
                      id: block.blockId,
                      legacy: false,
                      body: () => modReadingBody(block.tiptapJson),
                    ),
                for (final diary in snapshot.legacyAppends)
                  (
                    day: ModNativeMonthRepository.legacyAppendDay(diary),
                    time: diary.time.millisecondsSinceEpoch,
                    created: diary.time.millisecondsSinceEpoch,
                    id: diary.id,
                    legacy: true,
                    body: () => SelectableText(diary.contentText),
                  ),
              ]
              ..sort((a, b) {
                final byDay = a.day.compareTo(b.day);
                if (byDay != 0) return byDay;
                final byTime = a.time.compareTo(b.time);
                if (byTime != 0) return byTime;
                final byCreation = a.created.compareTo(b.created);
                return byCreation != 0 ? byCreation : a.id.compareTo(b.id);
              });
        final offset = summary == null ? 0 : 1;
        final target = widget.target;
        int? restoredIndex;
        if (target != null) {
          final index = rows.indexWhere(
            (row) =>
                row.day == target.day &&
                target.entries.contains((id: row.id, legacy: row.legacy)),
          );
          if (index < 0) {
            return Center(
              child: Text(
                context.l10n.dailynotesNavigation.recycleRevisionConflict,
              ),
            );
          }
          restoredIndex = index + offset;
        }
        final count = rows.length + offset;
        final headings = <int, String>{
          if (summary != null) 0: t.summary,
          for (var i = 0; i < rows.length; i++)
            if (i == 0 || rows[i - 1].day != rows[i].day)
              i + offset: rows[i].day,
        };
        Widget entry(int index) {
          final row = index < offset ? null : rows[index - offset];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (headings[index] case final heading?)
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Text(
                    heading,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              if (row == null)
                modReadingBody(summary!.tiptapJson)
              else ...[
                // Mid-day jumps can land below the date heading. Show the
                // date with the result marker without adding an index entry.
                if (index == restoredIndex)
                  Wrap(
                    spacing: 8,
                    children: [
                      if (!headings.containsKey(index))
                        Text(
                          row.day,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      Text(
                        context.l10n.dailynotesNavigation.longRecycleRestored,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                if (widget.showTimes)
                  Text(
                    TimeOfDay.fromDateTime(
                      DateTime.fromMillisecondsSinceEpoch(row.time),
                    ).format(context),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                row.body(),
              ],
            ],
          );
        }

        if (widget.openMonth == null) {
          final timeline = _MonthTimeline(
            initialIndex: restoredIndex ?? 0,
            title: snapshot.topic.title,
            headings: headings,
            count: count,
            entry: entry,
          );
          final selectMonth = widget.selectMonth;
          if (selectMonth == null) return timeline;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _periodSelector(
                  {...snapshot.readingMonths, widget.month},
                  widget.month,
                  selectMonth,
                ),
              ),
              Expanded(child: timeline),
            ],
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (count == 0) Text(t.periodEmpty),
              for (var index = 0; index < count; index++) entry(index),
              TextButton(
                onPressed: widget.openMonth,
                child: Text(t.openOriginalMonth),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MonthTimeline extends StatefulWidget {
  const _MonthTimeline({
    required this.initialIndex,
    required this.title,
    required this.headings,
    required this.count,
    required this.entry,
  });

  final int initialIndex;
  final String title;
  final Map<int, String> headings;
  final int count;
  final Widget Function(int) entry;

  @override
  State<_MonthTimeline> createState() => _MonthTimelineState();
}

class _MonthTimelineState extends State<_MonthTimeline> {
  late int _anchor = widget.initialIndex;
  Key _position = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.month;
    const forward = ValueKey('long-record-month-forward');
    Widget item(int index) => IndexedSemantics(
      index: index,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: widget.entry(index),
      ),
    );

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.headings.isNotEmpty)
                PopupMenuButton<int>(
                  key: const ValueKey('long-record-day-index'),
                  tooltip: t.dayIndex,
                  onSelected: (index) => setState(() {
                    _anchor = index;
                    _position = UniqueKey();
                  }),
                  itemBuilder: (context) => [
                    for (final heading in widget.headings.entries)
                      PopupMenuItem(
                        value: heading.key,
                        child: Text(heading.value),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 14,
                      horizontal: 8,
                    ),
                    child: Row(
                      children: [
                        const Icon(LucideIcons.calendar, size: 18),
                        const SizedBox(width: 6),
                        Text(t.dayIndex),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: widget.count == 0
                ? Center(child: Text(t.periodEmpty))
                // Start at the chosen heading even with variable-height text.
                // Earlier entries grow upwards and remain reachable by scroll.
                : CustomScrollView(
                    key: _position,
                    primary: false,
                    center: forward,
                    semanticChildCount: widget.count,
                    slivers: [
                      if (_anchor > 0)
                        SliverList.builder(
                          addSemanticIndexes: false,
                          itemCount: _anchor,
                          itemBuilder: (_, i) => item(_anchor - 1 - i),
                        ),
                      SliverList.builder(
                        key: forward,
                        addSemanticIndexes: false,
                        itemCount: widget.count - _anchor,
                        itemBuilder: (_, i) => item(_anchor + i),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

Widget modReadingBody(String raw) {
  final spans = <TextSpan>[];
  var structured = false;
  void line(String text, {bool heading = false, String prefix = ''}) {
    if (spans.isNotEmpty) spans.add(const TextSpan(text: '\n'));
    if (heading || prefix.isNotEmpty) structured = true;
    spans.add(TextSpan(
      text: '$prefix$text',
      style: heading ? const TextStyle(fontWeight: FontWeight.bold) : null,
    ));
  }

  try {
    if (DailyNotesDocumentEnvelope.hasNativeDocument(raw)) {
      void visit(af.Node node) {
        final delta = node.delta;
        if (delta != null) {
          // Keep checklist state selectable without adding an editable control.
          final prefix = switch (node.type) {
            af.BulletedListBlockKeys.type => '• ',
            af.TodoListBlockKeys.type =>
              switch (node.attributes[af.TodoListBlockKeys.checked]) {
                true => '[x] ',
                false => '[ ] ',
                _ => '',
              },
            _ => '',
          };
          line(
            delta.toPlainText(),
            heading: node.type == af.HeadingBlockKeys.type,
            prefix: prefix,
          );
        }
        for (final child in node.children) {
          visit(child);
        }
      }
      visit(DailyNotesDocumentEnvelope.decode(raw).root);
    } else {
      final root = jsonDecode(raw) as Map;
      for (final block in root['content'] as List) {
        final type = block['type'];
        if (type != 'heading' && type != 'paragraph') {
          return SelectableText(modBlockText(raw));
        }
        final text = StringBuffer();
        for (final part in block['content'] as List? ?? const []) {
          if (part['type'] == 'hardBreak') {
            text.writeln();
          } else if (part['type'] == 'text') {
            text.write(part['text'] as String);
          } else {
            return SelectableText(modBlockText(raw));
          }
        }
        line(text.toString(), heading: type == 'heading');
      }
    }
    final body = TextSpan(children: spans);
    // line() inserts separators only between blocks. Leading spaces and
    // trailing empty paragraphs belong to the user's selectable text.
    return structured
        ? SelectableText.rich(body)
        : SelectableText(body.toPlainText());
  } catch (_) {
    // Keep the readable projection if the native envelope is unsupported.
  }
  try {
    return SelectableText(modBlockText(raw));
  } on FormatException {
    return const SizedBox.shrink();
  }
}
