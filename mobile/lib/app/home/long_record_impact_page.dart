import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import 'long_record_recycle_scope_page.dart';
import 'mod_month_native.dart';

class LongRecordImpactPage extends StatefulWidget {
  const LongRecordImpactPage({
    super.key,
    required this.topic,
    required this.repository,
    this.fromRecycleBin = false,
  });

  final Diary topic;
  final ModNativeMonthRepository repository;
  final bool fromRecycleBin;

  @override
  State<LongRecordImpactPage> createState() => _LongRecordImpactPageState();
}

class _LongRecordImpactPageState extends State<LongRecordImpactPage> {
  late Future<ModTopicImpact> _report = _load();

  Future<ModTopicImpact> _load() async {
    try {
      return await widget.repository.readDeletionImpact(
        widget.topic.id,
        expectedTrashedTopic: widget.fromRecycleBin ? widget.topic : null,
      );
    } catch (error, stack) {
      logger.e(
        'Long record impact check failed',
        error: error,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  Future<void> _showTrashedItems(ModTopicImpact report) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LongRecordRecycleScopePage(
          topic: widget.topic,
          repository: widget.repository,
          expected: report,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _report = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final translations = context.l10n;
    final text = translations.month;
    return Scaffold(
      appBar: AppBar(title: Text(text.impactTitle)),
      body: FutureBuilder<ModTopicImpact>(
        future: _report,
        builder: (context, snapshot) {
          final waiting = snapshot.connectionState == ConnectionState.waiting;
          final report = waiting ? null : snapshot.data;
          final title = report?.title ?? widget.topic.title;
          return ListView(
            padding: const .all(12),
            children: [
              ListTile(
                title: Text(
                  title.trim().isEmpty ? translations.common.untitled : title,
                ),
              ),
              if (waiting)
                const LinearProgressIndicator()
              else if (report == null)
                ListTile(
                  title: Text(text.impactUnknown),
                  trailing: TextButton(
                    onPressed: () => setState(() {
                      _report = _load();
                    }),
                    child: Text(translations.common.retry),
                  ),
                )
              else ...[
                for (final (label, count) in [
                  (text.impactDays, report.days),
                  (text.impactActiveAppends, report.activeAppends),
                  (text.impactSummaries, report.summaries),
                  (text.impactHistory, report.historicalRevisions),
                ])
                  ListTile(
                    dense: true,
                    title: Text(label),
                    trailing: Text('$count'),
                  ),
                if (widget.fromRecycleBin &&
                    defaultTargetPlatform == TargetPlatform.android &&
                    report.trashedItems > 0)
                  ListTile(
                    dense: true,
                    title: Text(text.impactTrashedItems),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${report.trashedItems}'),
                        const Icon(LucideIcons.chevronRight),
                      ],
                    ),
                    onTap: () => _showTrashedItems(report),
                  )
                else
                  ListTile(
                    dense: true,
                    title: Text(text.impactTrashedItems),
                    trailing: Text('${report.trashedItems}'),
                  ),
              ],
              if (!widget.fromRecycleBin)
                ListTile(
                  title: Text(text.impactRecycleTitle),
                  subtitle: Text(text.impactRecycleHint),
                ),
              ListTile(
                title: Text(text.impactPermanentTitle),
                subtitle: Text(text.impactPermanentHint),
              ),
              ListTile(title: Text(text.impactUnverified)),
            ],
          );
        },
      ),
    );
  }
}
