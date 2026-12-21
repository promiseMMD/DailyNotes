import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'knowledge_topic_path.dart';
import 'note_card.dart';

/// Both routes are read-only. The ordinal is just the label in the open
/// dialog. Only the original operation, topic and batch identify the ledger.
class PendingLinkConflictsPage extends StatefulWidget {
  const PendingLinkConflictsPage({
    super.key,
    required this.store,
    required this.topicId,
    required this.unlink,
    required this.batchId,
    required this.batchNumber,
    this.noteId,
  });

  final DailyNotesStore store;
  final String topicId;
  final bool unlink;
  final String batchId;
  final int batchNumber;
  final String? noteId;

  @override
  State<PendingLinkConflictsPage> createState() => _PendingLinkConflictsState();
}

class _PendingLinkConflictsState extends State<PendingLinkConflictsPage> {
  late Future<List<String>> _result = _read();

  Future<List<String>> _read() async {
    final store = widget.store;
    await store.refresh();
    final batches = await store.pendingLinkBatches(
      widget.topicId,
      unlink: widget.unlink,
    );
    final batch = batches[widget.batchId];
    return [
      if (batch != null)
        for (final entry in batch.entries)
          if (entry.value &&
              (widget.noteId == null || widget.noteId == entry.key))
            entry.key,
    ];
  }

  void _reload() {
    final read = _read();
    setState(() {
      _result = read;
    });
  }

  Future<void> _open(String noteId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PendingLinkConflictsPage(
          store: widget.store,
          topicId: widget.topicId,
          unlink: widget.unlink,
          batchId: widget.batchId,
          batchNumber: widget.batchNumber,
          noteId: noteId,
        ),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final detail = widget.noteId != null;
    final en = LocaleSettings.currentLocale == AppLocale.en;
    final store = widget.store;
    final batch = en
        ? 'Batch ${widget.batchNumber}'
        : '批次 ${widget.batchNumber}';
    final operation = widget.unlink ? t.unlink : t.linkNotes;
    return Scaffold(
      appBar: AppBar(
        title: Text(detail ? t.batchMoveDetails : t.batchMoveConflicts),
      ),
      body: SafeArea(
        child: FutureBuilder<List<String>>(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Align(
                alignment: Alignment.topCenter,
                child: LinearProgressIndicator(),
              );
            }
            if (snapshot.hasError || !store.isOpen) {
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(t.storeOpenFailed),
                  TextButton(
                    onPressed: _reload,
                    child: Text(t.retry),
                  ),
                ],
              );
            }
            final ids = snapshot.requireData;
            final paths = knowledgeTopicPaths({
              for (final topic in store.topics) topic.id: topic,
            });
            final path = paths[widget.topicId];
            final code = topicDisplayCodes(paths)[widget.topicId];
            final notes = {
              for (final note in store.unarchivedNotes) note.id: note,
            };
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: path == null ? 1 : ids.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$operation · $batch',
                        style: context.theme.typography.titleMedium.onSurface,
                      ),
                      if (path == null)
                        Text(t.topicPathUnavailable)
                      else ...[
                        Text([path, if (code != null) '#$code'].join(' · ')),
                        const Divider(),
                        if (ids.isEmpty)
                          Text(
                            en
                                ? 'No matching pending conflict found. Return to review the batch.'
                                : '未查到对应的待处理冲突，请返回核对批次。',
                          )
                        else if (detail) ...[
                          Text(en ? 'Recorded conflict' : '当时的冲突'),
                          Text(
                            en
                                ? 'The state changed. The exact change was not recorded.'
                                : '状态已变化，未记录具体变化项。',
                          ),
                          const SizedBox(height: 16),
                          Text(en ? 'Current local state' : '本机当前状态'),
                        ],
                      ],
                    ],
                  );
                }
                final id = ids[index - 1];
                final note = notes[id];
                final folder = note?.folderId;
                final folderPath = folder == null
                    ? t.uncategorized
                    : store.folderPathSnapshot(folder)?.path ??
                          t.batchMoveLocationUnknown;
                return ListTile(
                  key: ValueKey('pending-conflict-note-$id'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    note == null
                        ? t.linkNoteUnavailable
                        : noteCardTitle(note, t.untitledNote),
                  ),
                  subtitle: note == null
                      ? null
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(folderPath),
                            if (detail) ...[
                              if (note.body.trim().isNotEmpty)
                                Text(
                                  note.body.trim().characters.take(80).join(),
                                ),
                              Text(
                                store
                                        .unarchivedNotesForTopic(widget.topicId)
                                        .any((n) => n.id == id)
                                    ? t.linked
                                    : context
                                          .l10n
                                          .dailynotesNavigation
                                          .linkCurrentlyAbsent,
                              ),
                            ],
                          ],
                        ),
                  onTap: detail ? null : () => _open(id),
                  trailing: detail
                      ? null
                      : const Icon(LucideIcons.chevronRight),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
