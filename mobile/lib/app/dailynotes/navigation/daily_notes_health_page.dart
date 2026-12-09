import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'local_attachment_inspection.dart';

typedef _DatabaseCheck = ({DateTime at, List<String> rows, Object? error});

/// Explicit, read-only local inspection.
class DailyNotesHealthPage extends StatefulWidget {
  final DailyNotesStore store;
  final String Function(String kind, String name) attachmentPath;

  const DailyNotesHealthPage({
    super.key,
    required this.store,
    this.attachmentPath = AppFiles.getRealPath,
  });

  @override
  State<DailyNotesHealthPage> createState() => _DailyNotesHealthPageState();
}

class _DailyNotesHealthPageState extends State<DailyNotesHealthPage> {
  _DatabaseCheck? _database;
  LocalAttachmentInspection? _attachments;
  DateTime? _attachmentCheckAt;
  bool _checkingDatabase = false;
  bool _checkingAttachments = false;

  Future<_DatabaseCheck> _readDatabase() async {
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

  Future<void> _checkDatabase() async {
    if (_checkingDatabase) return;
    setState(() => _checkingDatabase = true);
    final result = await _readDatabase();
    if (!mounted) return;
    setState(() {
      _database = result;
      _checkingDatabase = false;
    });
  }

  Future<void> _checkAttachments() async {
    if (_checkingAttachments) return;
    setState(() => _checkingAttachments = true);
    LocalAttachmentInspection? result;
    try {
      result = await LocalAttachmentInspection.run(
        widget.store.database,
        widget.attachmentPath,
      );
    } catch (_) {
      // A failed query provides no evidence about the files.
    }
    if (!mounted) return;
    setState(() {
      _attachments = result;
      _attachmentCheckAt = DateTime.now();
      _checkingAttachments = false;
    });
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
    final database = _database;
    final databaseVerified =
        !_checkingDatabase && database != null && database.rows.isNotEmpty;
    final databaseIssue =
        databaseVerified && database.rows.any((row) => row != 'ok');
    final databaseStatus = _checkingDatabase
        ? text.checking
        : database == null
        ? text.notChecked
        : databaseVerified && !databaseIssue
        ? text.quickCheckPassed
        : text.checkFailed;
    final attachments = _checkingAttachments ? null : _attachments;
    final attachmentIssue = attachments != null && attachments.missing > 0;
    final attachmentStatus = _checkingAttachments
        ? text.checking
        : attachments != null
        ? text.attachmentFileCounts(
            present: attachments.present,
            missing: attachments.missing,
            unverified: attachments.unverified,
          )
        : _attachmentCheckAt == null
        ? text.unverified
        : text.checkFailed;
    final databaseAt = database?.at;
    final attachmentAt = _attachmentCheckAt;
    final lastCheckAt =
        attachmentAt != null &&
            (databaseAt == null || attachmentAt.isAfter(databaseAt))
        ? attachmentAt
        : databaseAt;
    String checkTime(DateTime? at) =>
        at == null ? text.notChecked : _formatTime(context, at.toLocal());
    final unchecked = [
      (text.backups, LucideIcons.archive),
      (text.syncConsistency, LucideIcons.refreshCw),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(text.health)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card.filled(
            child: ListTile(
              title: Text(text.healthOverview),
              subtitle: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (databaseVerified || attachments != null)
                    Text(
                      text.healthIssues(
                        count:
                            (databaseIssue ? 1 : 0) + (attachmentIssue ? 1 : 0),
                      ),
                    ),
                  Text(
                    text.healthPending(
                      // Finding a file does not verify the attachment contents.
                      count: unchecked.length + 1 + (databaseVerified ? 0 : 1),
                    ),
                  ),
                  Text(text.healthLastCheck(time: checkTime(lastCheckAt))),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.database),
              title: Text(text.localDatabase),
              subtitle: Text(databaseStatus),
              onTap: () => _showDetails(
                context,
                text.localDatabase,
                [
                  databaseStatus,
                  text.databaseScope,
                  if (database != null && !_checkingDatabase) ...[
                    text.healthLastCheck(time: checkTime(databaseAt)),
                    if (database.error case final error?) error.toString(),
                    ...database.rows,
                  ],
                ].join('\n\n'),
              ),
            ),
          ),
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.paperclip),
              title: Text(text.attachments),
              subtitle: Text(
                attachments == null
                    ? attachmentStatus
                    : '$attachmentStatus\n${text.attachmentIntegrityPending}',
              ),
              onTap: () => _showDetails(
                context,
                text.attachments,
                [
                  attachmentStatus,
                  text.attachmentFileScope,
                  if (attachmentAt != null && !_checkingAttachments)
                    text.healthLastCheck(time: checkTime(attachmentAt)),
                  if (attachments != null &&
                      attachments.missingNames.isNotEmpty)
                    [
                      text.attachmentMissingNames(
                        count: attachments.missingNames.length,
                      ),
                      ...attachments.missingNames,
                    ].join('\n'),
                ].join('\n\n'),
              ),
            ),
          ),
          for (final (label, icon) in unchecked)
            Card.filled(
              child: ListTile(
                leading: Icon(icon),
                title: Text(label),
                subtitle: Text(text.unverified),
                onTap: () =>
                    _showDetails(context, label, text.unverifiedDetail),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _checkingDatabase ? null : _checkDatabase,
            icon: const Icon(LucideIcons.scanLine),
            label: Text(text.runLocalCheck),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _checkingAttachments ? null : _checkAttachments,
            icon: const Icon(LucideIcons.paperclip),
            label: Text(text.runAttachmentFileCheck),
          ),
          const SizedBox(height: 8),
          Text(
            '${text.readOnlyCheck}\n${text.healthLimits}',
            style: context.theme.typography.bodySmall.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
