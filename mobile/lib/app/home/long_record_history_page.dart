import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

import '../dailynotes/editor/document_recovery_view.dart';
import 'mod_month_document.dart';
import 'mod_month_native.dart';
import 'mod_month_order.dart';
import 'mod_month_store.dart';

class LongRecordHistoryPage extends StatefulWidget {
  const LongRecordHistoryPage({
    super.key,
    required this.topic,
    required this.repository,
    this.topicCode,
  });

  final Diary topic;
  final ModNativeMonthRepository repository;
  final String? topicCode;

  @override
  State<LongRecordHistoryPage> createState() => _LongRecordHistoryPageState();
}

class _LongRecordHistoryPageState extends State<LongRecordHistoryPage> {
  static const _pageSize = 50;
  int _limit = _pageSize;
  late Future<List<ModTopicRevision>> _history = _load();

  Future<List<ModTopicRevision>> _load() =>
      widget.repository.listTopicHistory(widget.topic.id, limit: _limit + 1);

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
      appBar: AppBar(title: Text(text.revisionHistory)),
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
                  title: Text(label),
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
                    if (revision.current) text.revisionCurrent,
                    if (revision.deleted) context.l10n.diary.recycleTitle,
                  ].join(' · '),
                ),
                trailing: const Icon(LucideIcons.chevronRight),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _VersionPage(
                      title: '$title · $date',
                      topicLabel: label,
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

class _VersionPage extends StatefulWidget {
  const _VersionPage({
    required this.title,
    required this.topicLabel,
    required this.load,
  });

  final String title;
  final String topicLabel;
  final Future<ModStoredBlock> Function() load;

  @override
  State<_VersionPage> createState() => _VersionPageState();
}

class _VersionPageState extends State<_VersionPage> {
  late Future<ModStoredBlock> _version = widget.load();

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<ModStoredBlock>(
        future: _version,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final block = snapshot.data;
          if (block == null) {
            return ListTile(
              title: Text(text.common.loadFailed),
              trailing: TextButton(
                onPressed: () => setState(() {
                  _version = widget.load();
                }),
                child: Text(text.common.retry),
              ),
            );
          }
          final raw = block.tiptapJson;
          final String body;
          try {
            validateModMonthDocument(raw);
            body = modBlockText(raw);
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
              Text(text.month.revisionPreviewScope),
              const SizedBox(height: 12),
              SelectableText(body.isEmpty ? text.month.empty : body),
            ],
          );
        },
      ),
    );
  }
}
