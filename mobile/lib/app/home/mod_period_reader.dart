import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../dailynotes/editor/document_envelope.dart';
import 'mod_month_native.dart';

enum ModReadingScale { quarter, year }

int _quarter(DateTime date) => (date.month - 1) ~/ 3 + 1;
String _period(DateTime date, ModReadingScale scale) {
  final year = date.year.toString().padLeft(4, '0');
  return scale == ModReadingScale.year ? year : '$year Q${_quarter(date)}';
}

DateTime _date(String month) => DateTime.parse('$month-01');

/// A read-only view over the original records. Year uses only the month
/// index; quarter loads a month's entries when that month is expanded.
class ModPeriodReader extends StatefulWidget {
  const ModPeriodReader({
    super.key,
    required this.scale,
    required this.topicId,
    required this.anchorMonth,
    required this.snapshot,
    required this.repository,
    required this.showEntryTimes,
  });

  final ModReadingScale scale;
  final String topicId;
  final String anchorMonth;
  final ModNativeMonthSnapshot snapshot;
  final ModNativeMonthRepository repository;
  final bool showEntryTimes;

  @override
  State<ModPeriodReader> createState() => _ModPeriodReaderState();
}

class _ModPeriodReaderState extends State<ModPeriodReader> {
  late String _anchor = widget.anchorMonth;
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
    final periodOptions = _options.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    return Scaffold(
      appBar: AppBar(
        title: Text(isYear ? t.yearView : t.quarterView),
        actions: [
          if (!isYear)
            IconButton(
              tooltip: _showTimes ? t.hideEntryTimes : t.showEntryTimes,
              icon: Icon(_showTimes ? LucideIcons.timerOff : LucideIcons.clock),
              onPressed: () => setState(() => _showTimes = !_showTimes),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButton<String>(
              key: const ValueKey('long-record-period-select'),
              isExpanded: true,
              value: selected,
              items: [
                for (final option in periodOptions)
                  DropdownMenuItem(value: option, child: Text(option)),
              ],
              onChanged: (value) {
                if (value == null || value == selected) return;
                setState(() {
                  _anchor = _options[value]!;
                  _resetExpansion();
                });
              },
            ),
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
    required this.openMonth,
  });

  final String topicId;
  final String month;
  final ModNativeMonthRepository repository;
  final ModNativeMonthSnapshot? initial;
  final bool showTimes;
  final VoidCallback openMonth;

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
          return const LinearProgressIndicator();
        }
        final snapshot = result.data;
        if (snapshot == null || result.hasError) {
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
            <({String day, int time, int created, String id, Widget body})>[
              for (final block in snapshot.blocks)
                if (!block.deleted &&
                    block.kind == 'entry' &&
                    block.dayKey != null)
                  (
                    day: block.dayKey!,
                    time: block.occurredAtMs,
                    created: block.createdAtMs,
                    id: block.blockId,
                    body: _readingBody(block.tiptapJson),
                  ),
              for (final diary in snapshot.legacyAppends)
                (
                  day: ModNativeMonthRepository.legacyAppendDay(diary),
                  time: diary.time.millisecondsSinceEpoch,
                  created: diary.time.millisecondsSinceEpoch,
                  id: diary.id,
                  body: SelectableText(diary.contentText),
                ),
            ]..sort((a, b) {
              final byDay = a.day.compareTo(b.day);
              if (byDay != 0) return byDay;
              final byTime = a.time.compareTo(b.time);
              if (byTime != 0) return byTime;
              final byCreation = a.created.compareTo(b.created);
              return byCreation != 0 ? byCreation : a.id.compareTo(b.id);
            });
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (summary != null) ...[
                Text(t.summary, style: Theme.of(context).textTheme.titleSmall),
                _readingBody(summary.tiptapJson),
              ] else if (rows.isEmpty)
                Text(t.periodEmpty),
              for (var i = 0; i < rows.length; i++) ...[
                if (i == 0 || rows[i - 1].day != rows[i].day)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      rows[i].day,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                if (widget.showTimes)
                  Text(
                    TimeOfDay.fromDateTime(
                      DateTime.fromMillisecondsSinceEpoch(rows[i].time),
                    ).format(context),
                  ),
                rows[i].body,
              ],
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

Widget _readingBody(String raw) {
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
    return structured
        ? SelectableText.rich(body)
        : SelectableText(body.toPlainText().trim());
  } catch (_) {
    // Keep the readable projection if the native envelope is unsupported.
  }
  try {
    return SelectableText(modBlockText(raw));
  } on FormatException {
    return const SizedBox.shrink();
  }
}
