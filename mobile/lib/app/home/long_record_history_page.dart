import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../dailynotes/editor/document_recovery_view.dart';
import 'mod_month_document.dart';
import 'mod_month_native.dart';
import 'mod_month_order.dart';
import 'mod_month_store.dart';
import 'mod_period_document.dart';

class LongRecordHistoryPage extends StatefulWidget {
  const LongRecordHistoryPage({
    super.key,
    required this.topic,
    required this.repository,
    this.topicCode,
    this.monthKey,
    this.source,
  }) : assert(monthKey == null || source == null);

  final Diary topic;
  final ModNativeMonthRepository repository;
  final String? topicCode;
  final String? monthKey;
  // Only a history preview supplies a previously viewed revision. An open
  // document can contain a draft, so it scopes the list by block alone.
  final ({String blockId, String? revisionId})? source;

  @override
  State<LongRecordHistoryPage> createState() => _LongRecordHistoryPageState();
}

class _LongRecordHistoryPageState extends State<LongRecordHistoryPage> {
  static const _pageSize = 50;
  int _limit = _pageSize;
  bool _picking = false;
  late Future<List<ModTopicRevision>> _history = _load();

  Future<List<ModTopicRevision>> _load() => widget.repository.listTopicHistory(
    widget.topic.id,
    limit: _limit + 1,
    monthKey: widget.monthKey,
    blockId: widget.source?.blockId,
  );

  // A separate route keeps the caller's loaded pages and scroll position.
  LongRecordHistoryPage _filtered({String? month, ModTopicRevision? source}) =>
      LongRecordHistoryPage(
        topic: widget.topic,
        repository: widget.repository,
        topicCode: widget.topicCode,
        monthKey: month,
        source: source == null
            ? null
            : (blockId: source.blockId, revisionId: source.revisionId),
      );

  Future<void> _pickMonth() async {
    if (_picking) return;
    setState(() => _picking = true);
    final route = ModalRoute.of(context);
    final List<String> months;
    try {
      months = await widget.repository.historyMonths(widget.topic.id);
    } catch (_) {
      if (mounted && route?.isCurrent == true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.common.loadFailed)));
      }
      return;
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (!mounted || route?.isCurrent != true) return;
    if (months.isEmpty) {
      _reload();
      return;
    }
    final picked = await MSheet.picker<String>(
      context,
      title: context.l10n.month.revisionMonth,
      options: [
        for (final month in months) MSheetOption(value: month, label: month),
      ],
    );
    if (picked == null || !mounted || route?.isCurrent != true) return;
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => _filtered(month: picked)));
  }

  void _reload({bool more = false}) {
    setState(() {
      if (more) _limit += _pageSize;
      _history = _load();
    });
  }

  String _revisionTime(ModTopicRevision revision) {
    try {
      return TimeFormat.listDateTime(
        DateTime.fromMillisecondsSinceEpoch(revision.editedAtMs, isUtc: true),
      );
    } on ArgumentError {
      return context.l10n.month.revisionTimeUnknown;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.month;
    final name = widget.topic.title.trim().isEmpty
        ? context.l10n.common.untitled
        : widget.topic.title.trim();
    final code = widget.topicCode;
    final label = code == null ? name : '$name · #$code';
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.source == null
              ? text.revisionHistory
              : text.revisionBlockTitle,
        ),
        actions: [
          if (widget.monthKey == null && widget.source == null)
            IconButton(
              tooltip: text.revisionMonth,
              icon: _picking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.calendarDays),
              onPressed: _picking ? null : _pickMonth,
            ),
        ],
      ),
      body: FutureBuilder<List<ModTopicRevision>>(
        future: _history,
        builder: (context, snapshot) {
          final waiting = snapshot.connectionState == ConnectionState.waiting;
          final versions = snapshot.data ?? const <ModTopicRevision>[];
          final shown = versions.length > _limit ? _limit : versions.length;
          return ListView.builder(
            padding: const .all(12),
            itemCount: shown + 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return ListTile(
                  title: Text(
                    widget.monthKey == null
                        ? label
                        : '$label · ${widget.monthKey}',
                  ),
                  subtitle: Text(text.revisionScope),
                );
              }
              if (index == shown + 1) {
                if (waiting) return const LinearProgressIndicator();
                if (snapshot.hasError) {
                  return ListTile(
                    title: Text(context.l10n.common.loadFailed),
                    trailing: TextButton(
                      onPressed: _reload,
                      child: Text(context.l10n.common.retry),
                    ),
                  );
                }
                if (shown == 0) {
                  return ListTile(title: Text(text.revisionEmpty));
                }
                if (versions.length > shown) {
                  return Center(
                    child: TextButton(
                      onPressed: () => _reload(more: true),
                      child: Text(text.revisionLoadMore),
                    ),
                  );
                }
                return const SizedBox.shrink();
              }
              final revision = versions[index - 1];
              final day = revision.dayKey;
              final date = day != null && modValidArchiveDay(day)
                  ? day
                  : revision.monthKey;
              final title = revision.kind == 'summary'
                  ? text.summary
                  : text.recoveryEntry;
              return ListTile(
                key: ValueKey(revision.revisionId),
                title: Text('$title · $date'),
                subtitle: Text(
                  [
                    _revisionTime(revision),
                    if (revision.revisionId == widget.source?.revisionId)
                      text.revisionOrigin,
                    if (revision.current) text.revisionCurrent,
                    if (revision.deleted) context.l10n.diary.recycleTitle,
                  ].join(' · '),
                ),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => LongRecordRevisionPreview(
                      title: '$title · $date',
                      topicLabel: label,
                      historyBuilder: widget.source == null
                          ? (_) => _filtered(source: revision)
                          : null,
                      load: () => widget.repository.readTopicRevision(
                        widget.topic.id,
                        revision,
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class LongRecordRevisionPreview extends StatefulWidget {
  const LongRecordRevisionPreview({
    super.key,
    this.unavailableText,
    required this.title,
    required this.topicLabel,
    this.historyBuilder,
    required this.load,
  });

  final String title;
  final String topicLabel;
  final WidgetBuilder? historyBuilder;
  final String? unavailableText;
  final Future<ModStoredBlock?> Function() load;

  @override
  State<LongRecordRevisionPreview> createState() =>
      _LongRecordRevisionPreviewState();
}

class _LongRecordRevisionPreviewState extends State<LongRecordRevisionPreview> {
  Future<ModStoredBlock?>? _version;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<ModStoredBlock?>(
        // Attach the error listener in the same frame as the load, even on retry.
        future: _version ??= Future.sync(widget.load),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final block = snapshot.data;
          if (block == null) {
            return ListTile(
              title: Text(
                snapshot.hasError
                    ? text.common.loadFailed
                    : widget.unavailableText ?? text.common.loadFailed,
              ),
              trailing: TextButton(
                onPressed: () => setState(() {
                  _version = null;
                }),
                child: Text(text.common.retry),
              ),
            );
          }
          final raw = block.tiptapJson;
          // Only the selected, verified revision may supply the preview.
          final native = isNativeModMonthDocument(raw);
          final Widget body;
          try {
            validateModMonthDocument(raw);
            if (native) {
              body = ModPeriodDocument(
                key: ValueKey((block.topicId, block.blockId, block.revisionId)),
                raw: raw,
              );
            } else {
              final plain = modBlockText(raw);
              body = SelectableText(plain.isEmpty ? text.month.empty : plain);
            }
          } catch (_) {
            return UnsupportedDocumentRecoveryView(
              raw: raw,
              format: DocumentRecoveryFormat.envelope,
            );
          }
          return ListView(
            padding: const .all(16),
            children: [
              Text(
                widget.topicLabel,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                !native
                    ? text.month.revisionPreviewScope
                    : LocaleSettings.currentLocale == AppLocale.zh
                    ? '只读预览，显示已支持的正文格式，不加载附件。'
                    : 'Read-only preview of supported formatting. Attachments are not loaded.',
              ),
              if (widget.historyBuilder case final builder?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    icon: const Icon(LucideIcons.history),
                    label: Text(text.month.revisionBlock),
                    onPressed: () =>
                        Navigator.of(context)
                            .push<void>(MaterialPageRoute(builder: builder)),
                  ),
                ),
              const SizedBox(height: 12),
              body,
            ],
          );
        },
      ),
    );
  }
}
