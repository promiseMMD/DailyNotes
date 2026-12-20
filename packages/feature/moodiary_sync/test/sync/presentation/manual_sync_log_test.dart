import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/src/application/auto_sync_watcher.dart';
import 'package:moodiary_sync/src/application/sync_runner.dart';
import 'package:moodiary_sync/src/application/sync_stats_controller.dart';
import 'package:moodiary_sync/src/application/user_key_controller.dart';
import 'package:moodiary_sync/src/data/incremental_engine.dart';
import 'package:moodiary_sync/src/data/model/manifest.dart';
import 'package:moodiary_sync/src/data/model/sync_event.dart';
import 'package:moodiary_sync/src/data/sync.dart';
import 'package:moodiary_sync/src/data/sync_cancellation.dart';
import 'package:moodiary_sync/src/data/sync_logger.dart';
import 'package:moodiary_sync/src/presentation/backup_sync_page.dart';
import 'package:moodiary_sync/src/presentation/sync_console_page.dart';
import 'package:mui/mui.dart';

import '../sync_test_harness.dart';

class _IdleWatcher extends Fake implements AutoSyncWatcher {
  @override
  final ValueNotifier<DateTime?> nextPollAt = ValueNotifier<DateTime?>(null);
}

class _NoKey extends SyncDekController {
  @override
  Future<String?> build() async => null;
}

class _CountingEngine extends Fake implements IncrementalSyncEngine {
  int starts = 0;

  @override
  Future<SyncReport> sync() async {
    starts++;
    return const SyncReport(elapsed: Duration.zero);
  }
}

Future<(FakeRemoteBackend, _CountingEngine)> _mountSyncPage(
  WidgetTester tester, {
  Widget home = const SyncConsolePage(),
}) async {
  final engine = _CountingEngine();
  await LocaleSettings.setLocale(AppLocale.zh);
  final log = (await setUpSyncEnv()).logger;
  final backend = FakeRemoteBackend();
  final watcher = _IdleWatcher();
  getIt.registerSingleton<IRemoteSyncBackend>(backend);
  getIt.registerSingleton<AutoSyncWatcher>(watcher);
  getIt.registerSingleton<SyncRunner>(
    SyncRunner.withEngine(
      getIt<SyncCancellation>(),
      log,
      (remote, {trigger}) async => engine,
    ),
  );
  await tester.binding.setSurfaceSize(const Size(370, 790));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    watcher.nextPollAt.dispose();
    await tester.binding.setSurfaceSize(null);
    await tearDownSyncEnv();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        syncStatsProvider.overrideWith(
          (ref) async => const SyncStats(
            localDiaries: 0,
            localCategories: 0,
            localMedia: 0,
          ),
        ),
        syncDekControllerProvider.overrideWith(_NoKey.new),
      ],
      child: TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: home,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (backend, engine);
}

void main() {
  testWidgets('DN-128 WebDAV preflight waits for a manual retry', (
    tester,
  ) async {
    final (backend, engine) = await _mountSyncPage(tester);
    final runner = getIt<SyncRunner>();
    const read = 'read ${SyncKeys.manifestPath}';
    backend.beforeOp = (op, key) {
      throw const SyncException('synthetic-private-detail', kind: .network);
    };
    final sync = find.text(l10n.sync.syncNow);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    expect(backend.ops, [read]);
    expect(engine.starts, 0);
    expect(runner.status.value.last, isNull);
    expect(find.textContaining('synthetic-private-detail'), findsNothing);
    final retry = find.text('重新检查并同步');
    expect(retry, findsOneWidget);
    await tester.tap(find.text(tester.element(retry).muiL10n.cancel));
    await tester.pumpAndSettle();
    expect(backend.ops, [read]);
    expect(runner.status.value.last, isNull);

    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(backend.ops, [read, read]);
    backend.beforeOp = null;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(backend.ops, [read, read, read]);
    expect(engine.starts, 1);
    expect(runner.status.value.last?.trigger, SyncTrigger.manual);
    expect(runner.status.value.last?.direction, SyncDirection.sync);
    expect(runner.status.value.last?.kind, SyncOutcomeKind.upToDate);
    expect(retry, findsNothing);
  });

  testWidgets('DN-128 backup page retry cannot follow a changed backend', (
    tester,
  ) async {
    final (backend, engine) = await _mountSyncPage(
      tester,
      home: const BackupSyncPage(),
    );
    backend.beforeOp = (op, key) {
      throw SyncException.wrap('[network] synthetic disconnect', (d) => d);
    };
    await tester.tap(find.text(l10n.sync.syncNow));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sync.webdavCheckNetwork), findsOneWidget);
    final other = FakeRemoteBackend(backendId: 's3');
    await getIt.unregister<IRemoteSyncBackend>();
    getIt.registerSingleton<IRemoteSyncBackend>(other);
    await tester.tap(find.text(l10n.sync.webdavCheckRetry));
    await tester.pumpAndSettle();
    expect(backend.ops, ['read ${SyncKeys.manifestPath}']);
    expect(other.ops, isEmpty);
    expect(engine.starts, 0);
  });

  testWidgets(
    'DN-139 manual WebDAV media failure stays visible in Problems and opens a local result',
    (tester) async {
      final (backend, _) = await _mountSyncPage(tester);
      final log = getIt<SyncLogger>();
      const pull = {
        'backendId': 'webdav',
        'trigger': 'manual',
        'direction': 'pull',
      };
      final at = DateTime(2026, 12, 10, 12);
      void emit(
        int n,
        SyncEventKind kind, {
        SyncEventLevel level = .info,
        Map<String, Object?>? payload,
      }) => log.log(
        SyncEvent(
          at: at.add(Duration(seconds: n)),
          level: level,
          kind: kind,
          payload: payload,
        ),
      );
      emit(0, .lockAcquire);
      emit(1, .syncStart, payload: pull);
      emit(
        2,
        .mediaDownload,
        level: .error,
        payload: {'detail': 'synthetic-private-detail'},
      );
      emit(
        3,
        .syncEnd,
        payload: {
          ...pull,
          'diaryCount': 2,
          'categoryCount': 1,
          'placeCount': 0,
          'mediaCount': 1,
          'failed': 0,
          'mediaFailed': 1,
          'cancelled': false,
        },
      );
      emit(4, .lockRelease);
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅问题'));
      await tester.pumpAndSettle();
      final partial = find.text('部分完成 · 失败 1');
      expect(partial, findsOneWidget);
      await tester.ensureVisible(partial);
      await tester.tap(partial);
      await tester.pumpAndSettle();
      expect(find.text('已确认变更 3 项，媒体传输 1 个'), findsOneWidget);
      expect(find.text('记录失败 0 项，媒体失败 1 个'), findsOneWidget);
      expect(find.textContaining('未处理总数未知'), findsOneWidget);
      expect(find.textContaining('下载媒体'), findsNothing);
      await tester.tap(find.text('查看失败事件'));
      await tester.pumpAndSettle();
      expect(find.textContaining('下载媒体'), findsOneWidget);
      expect(find.textContaining('synthetic-private-detail'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('查看失败事件'), findsNothing);
      expect(partial, findsOneWidget);
      expect(log.recent, hasLength(5));
      // A key conflict can abort a different run before its first syncStart.
      // It must not be attributed to this run's failed media.
      const manual = {'backendId': 'webdav', 'trigger': 'manual'};
      emit(5, .lockAcquire);
      emit(6, .keyConflict, level: .error, payload: manual);
      emit(7, .syncEnd, level: .error, payload: manual);
      emit(8, .lockRelease);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.sync.logRunFailed));
      await tester.pumpAndSettle();
      expect(find.text('查看失败事件'), findsNothing);
      await tester.tap(find.text('查看冲突事件'));
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.sync.kindKeyConflict), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(partial, findsOneWidget);
      expect(log.recent, hasLength(9));
      expect(backend.ops, isEmpty);
    },
  );
}
