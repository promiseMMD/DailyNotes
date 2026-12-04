import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

typedef _DatabaseCheck = ({DateTime at, List<String> rows, Object? error});

/// Explicit, read-only local inspection.
class DailyNotesHealthPage extends StatefulWidget {
  final DailyNotesStore store;
  const DailyNotesHealthPage({super.key, required this.store});

  @override
  State<DailyNotesHealthPage> createState() => _DailyNotesHealthPageState();
}

class _DailyNotesHealthPageState extends State<DailyNotesHealthPage> {
  Future<_DatabaseCheck>? _check;

  Future<_DatabaseCheck> _run() async {
    try {
      final rows = await widget.store.database
          .customSelect('PRAGMA quick_check')
          .get();
      return (
        at: DateTime.now(),
        rows: rows.map((r) => r.data.values.first.toString()).toList(),
        error: null,
      );
    } catch (error) {
      return (at: DateTime.now(), rows: const <String>[], error: error);
    }
  }

  String _formatTime(BuildContext context, DateTime time) {
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(time);
    final clock = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '$date $clock';
  }

  void _showDetails(BuildContext context, String title, String message) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common.cancel),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final unchecked = [
      (text.attachments, LucideIcons.paperclip),
      (text.backups, LucideIcons.archive),
      (text.syncConsistency, LucideIcons.refreshCw),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(text.health)),
      body: FutureBuilder<_DatabaseCheck>(
        future: _check,
        builder: (context, snapshot) {
          final running = snapshot.connectionState == ConnectionState.waiting;
          final result = snapshot.data;
          final verified = !running && result != null && result.rows.isNotEmpty;
          final passed = verified && result.rows.every((row) => row == 'ok');
          final status = running
              ? text.checking
              : result == null
              ? text.notChecked
              : passed
              ? text.quickCheckPassed
              : text.checkFailed;
          final lastCheck = result == null
              ? text.notChecked
              : _formatTime(context, result.at.toLocal());
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card.filled(
                child: ListTile(
                  title: Text(text.healthOverview),
                  subtitle: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (verified)
                        Text(text.healthIssues(count: passed ? 0 : 1)),
                      Text(
                        text.healthPending(
                          count: unchecked.length + (verified ? 0 : 1),
                        ),
                      ),
                      Text(text.healthLastCheck(time: lastCheck)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              for (final (label, icon) in [
                (text.localDatabase, LucideIcons.database),
                ...unchecked,
              ])
                Card.filled(
                  child: ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    subtitle: Text(
                      icon == LucideIcons.database ? status : text.unverified,
                    ),
                    onTap: () => _showDetails(
                      context,
                      label,
                      icon == LucideIcons.database
                          ? [
                              status,
                              text.databaseScope,
                              if (result != null && !running) ...[
                                text.healthLastCheck(time: lastCheck),
                                if (result.error case final error?)
                                  error.toString(),
                                ...result.rows,
                              ],
                            ].join('\n\n')
                          : text.unverifiedDetail,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: running
                    ? null
                    : () {
                        final check = _run();
                        setState(() {
                          _check = check;
                        });
                      },
                icon: const Icon(LucideIcons.scanLine),
                label: Text(text.runLocalCheck),
              ),
              const SizedBox(height: 8),
              Text(
                '${text.readOnlyCheck}\n${text.healthLimits}',
                style: context.theme.typography.bodySmall.onSurfaceVariant,
              ),
            ],
          );
        },
      ),
    );
  }
}
