import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/src/application/sync_runner.dart';
import 'package:moodiary_utils/moodiary_utils.dart';

class BackupSyncOverview extends StatelessWidget {
  const BackupSyncOverview({
    super.key,
    required this.backendName,
    required this.configuration,
    required this.status,
    required this.lastSuccessMillis,
  });

  final String backendName;
  final AsyncSnapshot<bool> configuration;
  final SyncStatus status;
  final int lastSuccessMillis;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.sync;
    final configured = configuration.data;
    final configLabel = switch (configuration) {
      _ when configuration.connectionState != ConnectionState.done =>
        t.overviewChecking,
      _ when configuration.hasError => t.overviewConfigurationUnknown,
      _ when configured == true => context.l10n.common.configured,
      _ => t.backupSyncWebdavNoOption,
    };
    final outcome = status.last;
    final String syncLabel;
    if (status.isRunning) {
      syncLabel = t.statusRunning;
    } else if (configuration.connectionState == ConnectionState.done &&
        configured == true &&
        outcome != null) {
      final result = switch (outcome.kind) {
        .upToDate || .changed => t.statusSynced,
        .partial => t.statusPartial,
        .stopped => t.overviewStopped,
        .failed => t.statusFailed,
      };
      syncLabel = '$result · ${TimeFormat.listDateTime(outcome.at)}';
    } else {
      syncLabel = t.overviewNoCurrentResult;
    }
    return MSliverSettingGroup(
      title: t.overviewTitle,
      children: [
        SettingListTile(
          title: backendName,
          subtitle: Text(configLabel),
          leading: const Icon(LucideIcons.cloud),
        ),
        SettingListTile(
          title: t.overviewLastResult,
          subtitle: Text(
            [
              syncLabel,
              if (lastSuccessMillis > 0)
                t.overviewDeviceLastSuccess(
                  time: TimeFormat.listDateTime(
                    DateTime.fromMillisecondsSinceEpoch(lastSuccessMillis),
                  ),
                ),
            ].join('\n'),
          ),
          leading: const Icon(LucideIcons.history),
        ),
        SettingListTile(
          title: t.overviewBackupVerification,
          subtitle: Text(t.overviewBackupUnverified),
          leading: const Icon(LucideIcons.archive),
        ),
      ],
    );
  }
}
