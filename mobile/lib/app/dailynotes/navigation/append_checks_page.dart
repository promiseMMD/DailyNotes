import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../../home/long_record_history_page.dart';
import '../recovery/append_request_check.dart';

String _text(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

String get appendChecksTitle =>
    _text('长期记录追加核对', 'Check long record submissions');

String get changeChecksTitle =>
    _text('修订与月总结核对', 'Check revisions and monthly summaries');

String _changeType(AppendCheck item) => item.day != null
    ? _text('追加条目修订', 'Entry revision')
    : item.parentRevisionId == null
    ? _text('新建月总结', 'New monthly summary')
    : _text('月总结修订', 'Monthly summary revision');

String _status(AppendCheck item) => item.verified
    ? _text('已核实本机提交', 'Local commit verified')
    : _text('提交结果未知', 'Commit unknown');

class AppendChecksPage extends StatefulWidget {
  const AppendChecksPage({
    super.key,
    required this.database,
    this.request,
    this.changes = false,
  });

  final MoodiaryDatabase database;
  final AppendRequestRef? request;
  final bool changes;

  @override
  State<AppendChecksPage> createState() => _AppendChecksPageState();
}

class _AppendChecksPageState extends State<AppendChecksPage> {
  late Future<AppendChecks> _checks = readAppendChecks(
    widget.database,
    changes: widget.changes,
  );

  void _refresh() {
    final next = readAppendChecks(widget.database, changes: widget.changes);
    setState(() {
      _checks = next;
    });
  }

  Future<void> _open(AppendCheck item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AppendChecksPage(
          database: widget.database,
          request: item.ref,
          changes: widget.changes,
        ),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _preview(AppendCheck item) async {
    final kind = widget.changes ? _changeType(item) : _text('新追加', 'New entry');
    final label =
        '${_title(item)} · $kind · ${item.day ?? item.month}\n'
        '${_text('修订 ID', 'Revision ID')} · ${item.revisionId}';
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LongRecordRevisionPreview(
          title: _text('本次提交的正式修订', 'Committed revision'),
          topicLabel: label,
          unavailableText: _text(
            '已无法核实这次提交，请返回重新核对。',
            'This submission can no longer be verified. Return to check again.',
          ),
          load: () => readVerifiedRevision(widget.database, item),
        ),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.changes
            ? (widget.request == null
                  ? changeChecksTitle
                  : _text('修订与月总结详情', 'Revision or summary details'))
            : (widget.request == null
                  ? appendChecksTitle
                  : _text('追加请求详情', 'Submission details')),
      ),
      actions: [
        IconButton(
          tooltip: _text('重新核对', 'Check again'),
          icon: const Icon(LucideIcons.refreshCw),
          onPressed: _refresh,
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<AppendChecks>(
        future: _checks,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return ListView(
              children: [
                ListTile(
                  title: Text(
                    _text(
                      '无法读取本机核对信息，提交结果未知。',
                      'Local evidence unavailable. Commit unknown.',
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _refresh,
                  child: Text(context.l10n.common.retry),
                ),
              ],
            );
          }
          final checks = snapshot.requireData;
          final ref = widget.request;
          if (ref != null) {
            final item = checks.items.where((i) => i.ref == ref).firstOrNull;
            return ListView(
              children: [
                if (item == null)
                  ListTile(
                    title: Text(
                      _text(
                        '原请求已变化或不可用，请返回重新核对。',
                        'Request changed or unavailable. Return to check again.',
                      ),
                    ),
                  )
                else ...[
                  ListTile(
                    title: Text(_status(item)),
                    subtitle: Text(
                      item.verified
                          ? _text(
                              '本机操作回执与原修订一致。仅证明这次提交，不代表当前版本或同步状态。',
                              'The local receipt matches the original revision. This does not verify the current version or sync status.',
                            )
                          : _text(
                              widget.changes
                                  ? '未能同时核实本机操作回执和原修订。无法判断是否已提交，请勿重复提交。'
                                  : '未能同时核实本机操作回执和原修订。无法判断是否已提交，请勿重复追加。',
                              'The local receipt and revision could not both be verified. Do not submit a duplicate.',
                            ),
                    ),
                  ),
                  if (item.verified)
                    ListTile(
                      leading: const Icon(LucideIcons.history),
                      title: Text(_text('只读查看本次提交', 'View committed revision')),
                      trailing: const Icon(LucideIcons.chevronRight),
                      onTap: () => _preview(item),
                    ),
                  ListTile(
                    title: Text(_title(item)),
                    subtitle: Text(item.topicId),
                  ),
                  if (widget.changes)
                    ListTile(
                      title: Text(_text('请求类型', 'Request type')),
                      subtitle: Text(_changeType(item)),
                    ),
                  ListTile(
                    title: Text(
                      item.day == null
                          ? _text('总结月份', 'Summary month')
                          : _text('追加日期', 'Entry date'),
                    ),
                    subtitle: Text(item.day ?? item.month),
                  ),
                  ListTile(
                    title: Text(_text('操作 ID', 'Operation ID')),
                    subtitle: Text(item.operationId),
                  ),
                  ListTile(
                    title: Text(
                      item.day == null
                          ? _text('月总结 ID', 'Summary ID')
                          : _text('追加 ID', 'Entry ID'),
                    ),
                    subtitle: Text(item.blockId),
                  ),
                  if (item.parentRevisionId case final parent?)
                    ListTile(
                      title: Text(_text('父修订 ID', 'Parent revision ID')),
                      subtitle: Text(parent),
                    ),
                  ListTile(
                    title: Text(_text('请求修订 ID', 'Requested revision ID')),
                    subtitle: Text(item.revisionId),
                  ),
                ],
              ],
            );
          }
          final groups = <String, List<AppendCheck>>{};
          for (final item in checks.items) {
            (groups[item.topicId] ??= []).add(item);
          }
          return ListView(
            children: [
              ListTile(
                subtitle: Text(
                  widget.changes
                      ? _text(
                          '仅核对未归档长期记录中本机仍保留的条目修订及月总结请求。查看不会重新提交或清理请求。',
                          'Only retained entry revisions and monthly summary requests in active topics are checked. Viewing never retries or clears requests.',
                        )
                      : _text(
                          '仅核对未归档主题中本机仍保留的新追加请求。日期为追加日期。查看不会重试、清除请求或更改正文。',
                          'Only retained new submissions in active topics are checked. Dates are entry dates. Viewing never retries, clears requests or edits records.',
                        ),
                ),
              ),
              if (checks.incomplete)
                ListTile(
                  title: Text(
                    _text(
                      '部分请求无法辨认，核对结果不完整。',
                      'Some requests could not be identified. Results are incomplete.',
                    ),
                  ),
                )
              else if (groups.isEmpty)
                ListTile(
                  title: Text(
                    widget.changes
                        ? _text(
                            '未找到可核对的修订或月总结请求',
                            'No retained revision or summary requests found',
                          )
                        : _text(
                            '未找到可核对的新追加请求',
                            'No retained new submissions found',
                          ),
                  ),
                ),
              for (final group in groups.values) ...[
                ListTile(
                  title: Text(_title(group.first)),
                  subtitle: Text(group.first.topicId),
                ),
                for (final item in group)
                  ListTile(
                    key: ValueKey('check-append-${item.operationId}'),
                    title: Text(
                      widget.changes
                          ? '${_changeType(item)} · ${item.day ?? item.month} · ${_status(item)}'
                          : '${item.day} · ${_status(item)}',
                    ),
                    subtitle: Text(item.operationId),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => _open(item),
                  ),
              ],
            ],
          );
        },
      ),
    ),
  );

  String _title(AppendCheck item) =>
      item.title.trim().isEmpty ? context.l10n.common.untitled : item.title;
}
