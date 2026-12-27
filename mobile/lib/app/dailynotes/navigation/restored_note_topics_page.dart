import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart';
import '../notes/notes_page.dart';

/// Read current references by identity, never by the names in a restore notice.
class RestoredNoteTopicsPage extends StatefulWidget {
  final DailyNotesStore store;
  final String noteId;
  const RestoredNoteTopicsPage({
    super.key,
    required this.store,
    required this.noteId,
  });

  @override
  State<RestoredNoteTopicsPage> createState() => _RestoredNoteTopicsPageState();
}

class _RestoredNoteTopicsPageState extends State<RestoredNoteTopicsPage> {
  bool _opening = false;

  Future<void> _open(String topicId, (String, int) link) async {
    if (_opening) return;
    final store = widget.store;
    final t = context.l10n;
    setState(() => _opening = true);
    try {
      await store.refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(t.common.loadFailed)));
      }
      return;
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final live = {for (final topic in store.topics) topic.id: topic};
    if (store.restoredNoteLinks(widget.noteId)?[topicId] != link ||
        knowledgeTopicBranch(live, topicId).isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t.dailynotesNavigation.recycleRevisionConflict)),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DailyNotesNotesPage.manageTopics(
          store: store,
          initialTopicId: topicId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final text = t.dailynotesNavigation;
    final store = widget.store;
    final en = LocaleSettings.currentLocale == AppLocale.en;
    return Scaffold(
      appBar: AppBar(title: Text(en ? 'Linked topics' : '关联主题')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final refs = store.restoredNoteLinks(widget.noteId);
          if (refs == null) {
            return Center(child: Text(text.recycleRevisionConflict));
          }
          final note = store.unarchivedNotes.firstWhere(
            (n) => n.id == widget.noteId,
          );
          final live = {for (final topic in store.topics) topic.id: topic};
          final all = {
            ...live,
            for (final topic in store.deletedTopics) topic.id: topic,
          };
          final paths = <String, String>{};
          final available = <String>[];
          final suspended = <String>[];
          for (final id in refs.keys) {
            final topic = all[id];
            if (topic == null) continue;
            final branch = knowledgeTopicBranch(all, id);
            paths[id] = branch.isEmpty
                ? '… / ${topic.title}'
                : branch.map((item) => item.title).join(' / ');
            if (knowledgeTopicBranch(live, id).isNotEmpty) {
              available.add(id);
            } else {
              suspended.add(id);
            }
          }
          final codes = topicDisplayCodes(paths);
          final missing = refs.length - paths.length;
          String label(String id) =>
              codes[id] == null ? paths[id]! : '${paths[id]} · #${codes[id]}';
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                note.title.isEmpty ? text.untitled : note.title,
                style: context.theme.typography.titleMedium.onSurface,
              ),
              const SizedBox(height: 16),
              Text('${t.dailynotes.linked} (${available.length})'),
              for (final id in available)
                ListTile(
                  key: ValueKey('restored-note-topic/$id'),
                  title: Text(label(id)),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: _opening ? null : () => _open(id, refs[id]!),
                ),
              if (suspended.isNotEmpty) ...[
                Text(
                  en
                      ? 'Unavailable links (${suspended.length})'
                      : '暂不可用的关联 (${suspended.length})',
                ),
                for (final id in suspended)
                  ListTile(
                    enabled: false,
                    title: Text(label(id)),
                    subtitle: Text(
                      all[id]!.deletedAt != null
                          ? text.recycle
                          : en
                          ? 'Incomplete topic path'
                          : '主题路径不完整',
                    ),
                  ),
              ],
              if (missing > 0)
                Text(text.recycleRestoreMissingTopicLinks(count: missing)),
            ],
          );
        },
      ),
    );
  }
}
