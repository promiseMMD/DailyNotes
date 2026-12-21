import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

String _label(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

class KnowledgeIndexPage extends StatelessWidget {
  const KnowledgeIndexPage({super.key, required this.index});

  final LocalKnowledgeIndex index;

  static String get title => _label('本机索引状态', 'Local index status');
  static String get unavailable =>
      _label('本机索引不可用，请尝试重建。', 'Local index unavailable. Try rebuilding.');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: index,
        builder: (context, _) {
          final last = index.lastRebuild;
          final date = last?.toLocal().toString().split('.').first;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                index.rebuilding
                    ? _label('正在重建本机索引…', 'Rebuilding local index…')
                    : index.available
                    ? _label('索引可用', 'Index ready')
                    : unavailable,
                style: context.theme.typography.titleMedium.onSurface,
              ),
              if (index.rebuilding) const LinearProgressIndicator(),
              if (index.rebuildFailed)
                Text(
                  index.available
                      ? _label(
                          '本次重建失败，仍在使用原索引。',
                          'Rebuild failed. The existing index is still in use.',
                        )
                      : _label('本次重建失败。', 'Rebuild failed.'),
                ),
              if (index.available) ...[
                const SizedBox(height: 12),
                Text(
                  _label(
                    '普通笔记 ${index.noteCount} 篇',
                    'Notes: ${index.noteCount}',
                  ),
                ),
                Text(
                  _label(
                    '知识主题 ${index.topics.length} 个',
                    'Topics: ${index.topics.length}',
                  ),
                ),
                Text(
                  _label(
                    '有效直接关联 ${index.linkCount} 条',
                    'Active direct links: ${index.linkCount}',
                  ),
                ),
              ],
              const Divider(height: 32),
              Text(
                _label(
                  '仅检索本机已保存且未归档的普通笔记、知识主题及有效直接关联。不含草稿、回收站、日记、长期记录或待办。',
                  'Search covers saved, unarchived local notes, topics and active direct links. Drafts, trash, diaries, long records and tasks are excluded.',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _label(
                  '索引随本机已提交的数据更新，仅在本次会话内保留。重建只重新读取当前数据，不修改原记录。',
                  'The index updates on local commits and lasts for this session only. Rebuilding reads current data without changing records.',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _label(
                  '本次会话最近一次成功手动重建',
                  'Last successful manual rebuild this session',
                ),
              ),
              Text(date ?? _label('暂无成功记录', 'None yet')),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: index.rebuilding ? null : index.rebuild,
                child: Text(_label('重建本机索引', 'Rebuild local index')),
              ),
            ],
          );
        },
      ),
    ),
  );
}
