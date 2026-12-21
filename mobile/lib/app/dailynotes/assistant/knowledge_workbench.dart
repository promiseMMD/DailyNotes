import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../notes/knowledge_topic_path.dart';

String _label(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

enum _Section {
  review,
  history;

  String get title => switch (this) {
    review => _label('变更建议审核', 'Review suggestions'),
    history => _label('历史整理记录', 'Organization history'),
  };
}

class KnowledgeWorkbenchActions extends StatelessWidget {
  const KnowledgeWorkbenchActions({super.key, required this.store});

  final DailyNotesStore store;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final section in _Section.values)
          OutlinedButton.icon(
            icon: Icon(
              section == _Section.review
                  ? Icons.fact_check_outlined
                  : Icons.history,
            ),
            label: Text(section.title),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _WorkbenchPage(store: store, section: section),
              ),
            ),
          ),
      ],
    ),
  );
}

class _WorkbenchPage extends StatelessWidget {
  const _WorkbenchPage({required this.store, required this.section});

  final DailyNotesStore store;
  final _Section section;

  @override
  Widget build(BuildContext context) {
    final review = section == _Section.review;
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            // The active graph is only a reference. It provides neither a
            // proposal baseline nor evidence of any assistant operation.
            final topics = {for (final topic in store.topics) topic.id: topic};
            final paths = knowledgeTopicPaths(topics);
            final codes = topicDisplayCodes(paths);
            String path(String id) => [paths[id]!, ?codes[id]].join(' · ');
            final links = store.unarchivedNoteTopicIds(paths.keys.toSet());
            final notes = [
              for (final note in store.unarchivedNotes)
                if (links.containsKey(note.id)) note,
            ];
            final byTopic = <String, List<DailyNote>>{};
            if (review) {
              for (final note in notes) {
                for (final id in links[note.id]!) {
                  (byTopic[id] ??= []).add(note);
                }
              }
            }
            final topicIds = paths.keys.toList(growable: false);
            final labels = context.l10n.dailynotes;
            String name(DailyNote note) =>
                note.title.trim().isEmpty ? labels.untitledNote : note.title;
            String folder(DailyNote note) =>
                store
                    .folderPathSnapshot(note.folderId)
                    ?.locationLabel(labels.uncategorized) ??
                _label('目录未知', 'Folder unknown');
            final count = review ? topicIds.length : notes.length;
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
              itemCount: 1 + count,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _EvidenceStatus(review: review),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          review
                              ? _label(
                                  '本机主题与直接关联的笔记',
                                  'Local topics and directly linked notes',
                                )
                              : _label(
                                  '本机笔记与当前关联',
                                  'Local notes and current links',
                                ),
                          style: context.theme.typography.titleMedium.onSurface,
                        ),
                      ),
                      if (count == 0)
                        ListTile(
                          title: Text(
                            review ? labels.noTopics : labels.noLinkedNotes,
                          ),
                        ),
                    ],
                  );
                }
                if (review) {
                  final id = topicIds[index - 1];
                  final linked = byTopic[id] ?? const <DailyNote>[];
                  return ExpansionTile(
                    key: ValueKey(id),
                    title: Text(path(id)),
                    children: [
                      if (linked.isEmpty)
                        ListTile(title: Text(labels.noLinkedNotes)),
                      for (final note in linked)
                        ListTile(
                          key: ValueKey(note.id),
                          title: Text(name(note)),
                          subtitle: Text(folder(note)),
                        ),
                    ],
                  );
                }
                final note = notes[index - 1];
                return ExpansionTile(
                  key: ValueKey(note.id),
                  title: Text(name(note)),
                  subtitle: Text(folder(note)),
                  children: [
                    ListTile(
                      title: Text(_label('当前笔记版本', 'Current note revision')),
                      subtitle: Text(
                        note.storageRevision?.toString() ??
                            _label('未知', 'Unknown'),
                      ),
                    ),
                    for (final id in links[note.id]!)
                      ListTile(key: ValueKey(id), title: Text(path(id))),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _EvidenceStatus extends StatelessWidget {
  const _EvidenceStatus({required this.review});
  final bool review;

  @override
  Widget build(BuildContext context) => Card.filled(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(
            review
                ? _label('变更建议未接入', 'Suggestions unavailable')
                : _label('整理执行记录未接入', 'Execution records unavailable'),
          ),
          subtitle: Text(
            review
                ? _label(
                    '下方仅供核对本机关联，不代表建议修改的范围。',
                    'Local links below do not indicate proposed changes.',
                  )
                : _label(
                    '下方仅显示当前关联，无法据此判断助手曾做过哪些更改。',
                    'Current links cannot establish past assistant actions.',
                  ),
          ),
        ),
        ExpansionTile(
          title: Text(
            review
                ? _label('前后对比与影响范围', 'Compare changes and impact')
                : _label('撤销详情', 'Undo details'),
          ),
          children: [
            if (review) ...[
              ListTile(
                title: Text(_label('修改前与修改后', 'Before and after')),
                subtitle: Text(
                  _label(
                    '缺少建议生成时的原始版本和拟修改内容，无法对比。',
                    'The original version and proposed content are unavailable.',
                  ),
                ),
              ),
              ListTile(
                title: Text(_label('影响范围', 'Impact')),
                subtitle: Text(
                  _label(
                    '涉及的笔记、主题和关联尚无法确定。',
                    'Affected notes, topics and links are unknown.',
                  ),
                ),
              ),
            ] else ...[
              ListTile(
                title: Text(_label('实际变更', 'Applied changes')),
                subtitle: Text(
                  _label(
                    '无法核实执行时的目标记录、变更内容和版本。',
                    'The affected records, changes and revisions cannot be verified.',
                  ),
                ),
              ),
              ListTile(
                title: Text(_label('撤销条件', 'Undo eligibility')),
                subtitle: Text(
                  _label(
                    '无法排除后续编辑或版本冲突，保留当前内容。',
                    'Later edits or conflicts cannot be ruled out. Current content is preserved.',
                  ),
                ),
              ),
            ],
          ],
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            onPressed: null,
            child: Text(
              review
                  ? _label('执行所选变更', 'Apply selected changes')
                  : _label('撤销整理', 'Undo organization'),
            ),
          ),
        ),
      ],
    ),
  );
}
