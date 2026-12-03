import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/src/application/sync_runner.dart';
import 'package:moodiary_sync/src/data/model/sync_event.dart';

import 'package:moodiary_sync/src/presentation/widget/backup_sync_overview.dart';

void main() {
  testWidgets('configuration, sync failure and backup validity stay separate', (
    tester,
  ) async {
    final at = DateTime(2026, 12, 3, 12);
    final status = SyncStatus(
      last: SyncOutcome(
        at: at,
        trigger: SyncTrigger.manual,
        direction: SyncDirection.sync,
        kind: SyncOutcomeKind.failed,
        elapsed: Duration.zero,
      ),
    );
    Future<void> mount(AsyncSnapshot<bool> config, SyncStatus status) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  BackupSyncOverview(
                    backendName: 'WebDAV',
                    configuration: config,
                    status: status,
                    lastSuccessMillis: at.millisecondsSinceEpoch,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount(const AsyncSnapshot.waiting(), status);
    expect(find.text(l10n.sync.overviewChecking), findsOneWidget);
    expect(find.textContaining(l10n.sync.statusFailed), findsNothing);

    await mount(
      const AsyncSnapshot.withData(ConnectionState.done, true),
      status,
    );
    expect(find.text(l10n.common.configured), findsOneWidget);
    expect(find.textContaining(l10n.sync.statusFailed), findsOneWidget);
    expect(find.text(l10n.sync.overviewBackupUnverified), findsOneWidget);

    await mount(
      const AsyncSnapshot.withData(ConnectionState.done, true),
      status.copyWith(clearLast: true),
    );
    expect(
      find.textContaining(l10n.sync.overviewNoCurrentResult),
      findsOneWidget,
    );
    expect(find.textContaining(l10n.sync.statusFailed), findsNothing);
  });
}
