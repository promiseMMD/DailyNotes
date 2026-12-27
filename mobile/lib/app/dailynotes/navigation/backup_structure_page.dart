import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

/// Snapshot only. No file path or archive service is passed to this route.
class BackupStructurePage extends StatelessWidget {
  const BackupStructurePage({
    super.key,
    required this.inspection,
    required this.name,
    required this.checkedAt,
  });

  final BackupStructureInspection inspection;
  final String name;
  final String checkedAt;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final markers = inspection.status == BackupStructureStatus.unverified
        ? null
        : inspection.markers;
    final history =
        markers != null && (markers.historyManifest || markers.graph);

    Widget entry(String path, bool? present) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(path),
      subtitle: Text(switch (present) {
        true => text.backupMarkerFound,
        false => text.backupMarkerMissing,
        null => text.backupMarkerUnknown,
      }),
    );

    return Scaffold(
      appBar: AppBar(title: Text(text.backupDetails)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(text.backupCheckedFile(name: name)),
            Text(text.healthLastCheck(time: checkedAt)),
            if (inspection.entryCount case final count?)
              Text(text.backupZipEntryCount(count: count)),
            const Divider(),
            Text(
              markers == null
                  ? text.backupUnknownScope
                  : history
                  ? text.backupHistoryScope
                  : text.backupOrdinaryScope,
            ),
            entry('manifest.json', markers?.manifest),
            if (history || markers == null) ...[
              entry('verified-day-bundle-v2.json', markers?.historyManifest),
              entry(SyncBackupArchive.historyGraphPath, markers?.graph),
            ],
            const Divider(),
            Text(text.backupRestorePending),
            Text(text.backupStructureScope),
          ],
        ),
      ),
    );
  }
}
