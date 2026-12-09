import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'local_attachment_inspection.dart';

typedef _DatabaseCheck = ({DateTime at, List<String> rows, Object? error});
typedef _BackupCheck = ({
  DateTime at,
  String name,
  BackupStructureInspection inspection,
});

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
  _BackupCheck? _backup;
  bool _checkingDatabase = false;
  bool _checkingAttachments = false;
  bool _checkingBackup = false;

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

  Future<void> _checkBackup() async {
    if (_checkingBackup) return;
    setState(() => _checkingBackup = true);
    try {
      final file = await getIt<IFilePicker>().pickFile(
        allowedExtensions: ['zip'],
      );
      if (file == null || !mounted) return;
      final inspection = await getIt<IBackupArchive>().inspectStructure(
        file.path,
      );
      if (!mounted) return;
      setState(() {
        _backup = (at: DateTime.now(), name: file.name, inspection: inspection);
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.dailynotesNavigation.backupOpenFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingBackup = false);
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

  Future<bool?> _showDetails(
    BuildContext context,
    String title,
    String message, {
    String? action,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common.close),
          ),
          if (action != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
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
    final backup = _backup;
    final backupIssue = backup?.inspection.status == .requiredEntriesMissing;
    final backupStatus = _checkingBackup
        ? text.checking
        : switch (backup?.inspection.status) {
            null => text.unverified,
            .directoryChecked => text.backupDirectoryChecked,
            .requiredEntriesMissing => text.backupEntriesMissing,
            .unverified => text.backupStructureUnverified,
          };
    DateTime? lastCheckAt;
    for (final at in [databaseAt, attachmentAt, backup?.at].nonNulls) {
      if (lastCheckAt == null || at.isAfter(lastCheckAt)) lastCheckAt = at;
    }
    String checkTime(DateTime? at) =>
        at == null ? text.notChecked : _formatTime(context, at.toLocal());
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
                  if (databaseVerified ||
                      attachments != null ||
                      backup?.inspection.entryCount != null)
                    Text(
                      text.healthIssues(
                        count:
                            (databaseIssue ? 1 : 0) +
                            (attachmentIssue ? 1 : 0) +
                            (backupIssue ? 1 : 0),
                      ),
                    ),
                  Text(
                    text.healthPending(
                      // Attachment contents, backup restore, and remote sync
                      // remain unverified by these local checks.
                      count: 3 + (databaseVerified ? 0 : 1),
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
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.archive),
              title: Text(text.backups),
              subtitle: Text(
                backup == null || _checkingBackup
                    ? backupStatus
                    : '$backupStatus\n${text.backupRestorePending}',
              ),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: () async {
                final picked = await _showDetails(
                  context,
                  text.backups,
                  [
                    backupStatus,
                    text.backupStructureScope,
                    if (backup != null && !_checkingBackup) ...[
                      text.backupCheckedFile(name: backup.name),
                      if (backup.inspection.entryCount case final count?)
                        text.backupZipEntryCount(count: count),
                      text.healthLastCheck(time: checkTime(backup.at)),
                    ],
                  ].join('\n\n'),
                  action: _checkingBackup ? null : text.chooseBackupZip,
                );
                if (picked == true && mounted) await _checkBackup();
              },
            ),
          ),
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.refreshCw),
              title: Text(text.syncConsistency),
              subtitle: Text(text.unverified),
              onTap: () => _showDetails(
                context,
                text.syncConsistency,
                text.unverifiedDetail,
              ),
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
