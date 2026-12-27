import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

import '../../settings/storage/recovery_inventory_panel.dart';
import '../data/daily_notes_store.dart';
import 'append_checks_page.dart';
import 'attachment_issues_page.dart';
import 'backup_structure_page.dart';
import 'local_attachment_inspection.dart';
import 'local_database_inspection.dart';

typedef _CheckAction = (String label, Future<void> Function() run);
typedef _DatabaseCheck = ({DateTime at, List<String> rows, Object? error});
typedef _BackupCheck = ({
  DateTime at,
  String name,
  BackupStructureInspection inspection,
});

enum _SyncProbeStatus {
  metadataReceived,
  metadataUnknown,
  needsWebDav,
  authFailed,
  failed,
}

typedef _SyncCheck = ({DateTime? at, _SyncProbeStatus status});

/// Read-only inspections initiated from the health overview.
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
  LocalDatabaseInspection? _deep;
  DateTime? _deepAt;
  DateTime? _deepFailureAt;
  LocalAttachmentInspection? _attachments;
  DateTime? _attachmentCheckAt;
  _BackupCheck? _backup;
  _SyncCheck? _sync;
  bool _checkingDatabase = false;
  bool _checkingAttachments = false;
  bool _checkingBackup = false;
  bool _checkingSync = false;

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

  Future<void> _checkDeep() async {
    if (_checkingDatabase) return;
    setState(() => _checkingDatabase = true);
    LocalDatabaseInspection? result;
    try {
      result = await LocalDatabaseInspection.run(widget.store.database);
    } catch (_) {
      // An interrupted or unsupported scan is not evidence of corruption.
    }
    if (!mounted) return;
    setState(() {
      if (result == null) {
        _deepFailureAt = DateTime.now();
      } else {
        _deep = result;
        _deepAt = DateTime.now();
        _deepFailureAt = null;
        // A completed full check supersedes the narrower quick check.
        _database = null;
      }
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

  Future<void> _checkSync() async {
    if (_checkingSync) return;
    setState(() => _checkingSync = true);
    _SyncProbeStatus status;
    try {
      final hasMetadata = await getIt<SyncRunner>().inspectWebDavManifest();
      status = hasMetadata ? .metadataReceived : .metadataUnknown;
    } on SyncException catch (error) {
      status = switch (error.kind) {
        .notConfigured => .needsWebDav,
        .auth => .authFailed,
        _ => .failed,
      };
    } catch (_) {
      status = .failed;
    }
    if (!mounted) return;
    setState(() {
      _sync = (
        at: status == .needsWebDav ? null : DateTime.now(),
        status: status,
      );
      _checkingSync = false;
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

  Future<void> _showDetails(
    BuildContext context,
    String title,
    String message, {
    _CheckAction? action,
    _CheckAction? secondary,
    Widget? detailLink,
  }) async {
    final requested = await showDialog<Future<void> Function()>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: detailLink == null
              ? SelectableText(message)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [detailLink, SelectableText(message)],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.common.close),
          ),
          if (secondary != null)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, secondary.$2),
              child: Text(secondary.$1),
            ),
          if (action != null)
            FilledButton(
              onPressed: () => Navigator.pop(context, action.$2),
              child: Text(action.$1),
            ),
        ],
      ),
    );
    if (requested != null && mounted) await requested();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final database = _database;
    final deep = _deep;
    final quickIssue =
        database != null && database.rows.any((row) => row != 'ok');
    final quickVerified = database != null && database.rows.isNotEmpty;
    final databaseVerified =
        !_checkingDatabase &&
        _deepFailureAt == null &&
        (database == null ? deep != null : quickVerified);
    final databaseIssue = quickIssue || (deep?.hasIssues ?? false);
    final quickStatus = quickVerified && !quickIssue
        ? text.quickCheckPassed
        : text.checkFailed;
    final structure = deep?.structurePassed == true
        ? text.deepCheckStructureOk
        : text.deepCheckStructureIssue;
    final references = deep == null || deep.brokenReferences.isEmpty
        ? text.deepCheckReferencesOk
        : text.deepCheckReferencesIssue(count: deep.violationCount);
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
    final sync = _sync;
    final syncStatus = _checkingSync
        ? text.checking
        : switch (sync?.status) {
            null => text.unverified,
            .metadataReceived => text.syncManifestMetadataReceived,
            .metadataUnknown => text.syncManifestMetadataUnknown,
            .needsWebDav => text.syncManifestNeedsWebDav,
            .authFailed => text.syncManifestAuthFailed,
            .failed => text.syncManifestCheckFailed,
          };
    DateTime? lastCheckAt;
    for (final at in [
      databaseAt,
      _deepAt,
      _deepFailureAt,
      attachmentAt,
      backup?.at,
      sync?.at,
    ].nonNulls) {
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
                      databaseIssue ||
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
                      // Contents and consistency need evidence beyond the
                      // attachment, backup, and sync metadata checks.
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
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_checkingDatabase)
                    Text(text.checking)
                  else ...[
                    if (database != null &&
                        (_deepFailureAt == null || quickIssue))
                      Text(quickStatus),
                    if (_deepFailureAt != null)
                      Text(text.deepCheckFailed)
                    else if (deep == null)
                      Text(
                        database == null
                            ? text.notChecked
                            : text.deepCheckPending,
                      )
                    else if (!deep.hasIssues && database == null)
                      Text(text.deepCheckPassed)
                    else if (deep.hasIssues) ...[
                      if (!deep.structurePassed) Text(structure),
                      if (deep.brokenReferences.isNotEmpty) Text(references),
                    ],
                  ],
                ],
              ),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: _checkingDatabase
                  ? null
                  : () => _showDetails(
                      context,
                      text.localDatabase,
                      [
                        if (database == null &&
                            deep == null &&
                            _deepFailureAt == null)
                          text.notChecked,
                        if (_deepFailureAt != null) ...[
                          text.deepCheckFailed,
                          text.healthLastCheck(time: checkTime(_deepFailureAt)),
                        ],
                        if (database != null) ...[
                          quickStatus,
                          text.healthLastCheck(time: checkTime(databaseAt)),
                          if (deep == null && _deepFailureAt == null)
                            text.deepCheckPending,
                        ],
                        if (deep != null) ...[
                          text.deepCheckPrevious,
                          text.healthLastCheck(time: checkTime(_deepAt)),
                          structure,
                          references,
                          if (deep.brokenReferences.isNotEmpty)
                            [
                              text.deepCheckPairs,
                              for (final pair in deep.brokenReferences)
                                '${pair.child} → ${pair.parent} × ${pair.count}',
                            ].join('\n'),
                        ],
                        text.databaseScope,
                        if (database != null) ...[
                          if (database.error case final error?)
                            error.toString(),
                          ...database.rows,
                        ],
                        text.deepCheckScope,
                      ].join('\n\n'),
                      action: (text.runLocalCheck, _checkDatabase),
                      secondary: (text.runDeepCheck, _checkDeep),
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
              trailing: const Icon(LucideIcons.chevronRight),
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
                detailLink: attachments != null &&
                        attachments.issues.isNotEmpty &&
                        attachmentAt != null
                    ? TextButton.icon(
                        icon: const Icon(LucideIcons.list),
                        label: Text(text.attachmentIssues),
                        onPressed: () => Navigator.of(
                          context,
                          rootNavigator: true,
                        ).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AttachmentIssuesPage(
                              result: attachments,
                              checkedAt: checkTime(attachmentAt),
                            ),
                          ),
                        ),
                      )
                    : null,
                action: _checkingAttachments
                    ? null
                    : (text.runAttachmentFileCheck, _checkAttachments),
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
              onTap: () => _showDetails(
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
                detailLink: backup != null && !_checkingBackup
                    ? TextButton.icon(
                        icon: const Icon(LucideIcons.list),
                        label: Text(text.backupDetails),
                        onPressed: () => Navigator.of(
                          context,
                          rootNavigator: true,
                        ).push<void>(
                          MaterialPageRoute(
                            builder: (_) => BackupStructurePage(
                              inspection: backup.inspection,
                              name: backup.name,
                              checkedAt: checkTime(backup.at),
                            ),
                          ),
                        ),
                      )
                    : null,
                action: _checkingBackup
                    ? null
                    : (text.chooseBackupZip, _checkBackup),
              ),
            ),
          ),
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.refreshCw),
              title: Text(text.syncConsistency),
              subtitle: Text(
                sync == null || _checkingSync
                    ? syncStatus
                    : '$syncStatus\n${text.syncConsistencyPending}',
              ),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: () {
                final lastSuccess = getIt.isRegistered<IKVStorage>()
                    ? MoodiaryKVs.lastSyncTime.get() ?? 0
                    : 0;
                _showDetails(
                  context,
                  text.syncConsistency,
                  [
                    syncStatus,
                    text.syncManifestScope,
                    if (sync?.at case final at? when !_checkingSync)
                      text.healthLastCheck(time: checkTime(at)),
                    if (lastSuccess > 0)
                      context.l10n.sync.overviewDeviceLastSuccess(
                        time: checkTime(
                          DateTime.fromMillisecondsSinceEpoch(lastSuccess),
                        ),
                      )
                    else
                      text.syncNoRecordedSuccess,
                  ].join('\n\n'),
                  action: _checkingSync
                      ? null
                      : (text.runSyncManifestCheck, _checkSync),
                );
              },
            ),
          ),
          Card.filled(
            child: ListTile(
              leading: const Icon(LucideIcons.history),
              title: Text(_riskTitle),
              subtitle: Text(_riskStatus),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _RecoveryRisksPage(widget.store.database),
                ),
              ),
            ),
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

String _riskText(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

String get _riskTitle => _riskText('恢复风险中心', 'Recovery risks');
String get _riskStatus => _riskText('待处理风险数量未知', 'Pending risk count unknown');

class _RecoveryRisksPage extends StatefulWidget {
  const _RecoveryRisksPage(this.database);

  final MoodiaryDatabase database;

  @override
  State<_RecoveryRisksPage> createState() => _RecoveryRisksPageState();
}

class _RecoveryRisksPageState extends State<_RecoveryRisksPage> {
  bool _showCopies = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_riskTitle)),
    body: SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: ListTile(
              title: Text(_riskStatus),
              subtitle: Text(_riskText(
                '当前版本无法读取正式恢复事件报告，无法确认是否有未保存的更改、提交结果不明的操作或严重保护事件。健康检查结果不能排除这些风险。',
                'Recovery reports are unavailable in this version. Health checks cannot rule out unsaved changes, uncertain commits or serious protection events.',
              )),
            ),
          ),
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            for (final changes in [false, true])
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text(changes ? changeChecksTitle : appendChecksTitle),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AppendChecksPage(
                        database: widget.database,
                        changes: changes,
                      ),
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text(_riskText('隔离副本检查', 'Isolated copy inspection')),
                subtitle: Text(_riskText(
                  '仅查看本机隔离工作区。副本状态不代表原记录已恢复。',
                  'Only local isolated workspaces are inspected. A copy does not mean that the original record was restored.',
                )),
              ),
            ),
            if (!_showCopies)
              SliverToBoxAdapter(
                child: Center(
                  child: OutlinedButton(
                    onPressed: () => setState(() => _showCopies = true),
                    child: Text(_riskText('查看隔离恢复副本', 'View isolated recovery copies')),
                  ),
                ),
              )
            else
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: RecoveryInventoryPanel(),
              ),
          ],
        ],
      ),
    ),
  );
}
