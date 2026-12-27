import 'dart:convert';
import 'dart:io';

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
  testWidgets('DN-325 local completed phases stay separate from live status', (
    tester,
  ) async {
    final (backend, engine) = await _mountSyncPage(tester);
    final log = getIt<SyncLogger>();
    final t = l10n.sync;
    final base = DateTime(2026, 12, 10, 12);
    const manual = {'trigger': 'manual', 'backendId': 'webdav'};
    final lines = <String>[];
    void emit(SyncEventKind kind, [Map<String, Object?>? payload]) {
      lines.add(
        jsonEncode(
          SyncEvent(
            at: base.add(Duration(seconds: lines.length)),
            level: .info,
            kind: kind,
            payload: payload,
          ).toJson(),
        ),
      );
    }

    emit(.lockAcquire);
    for (final pull in [true, false]) {
      final phase = {...manual, 'direction': pull ? 'pull' : 'push'};
      emit(.syncStart, phase);
      emit(pull ? .diaryDownload : .categoryUpload, {'detail': 'private-item'});
      emit(.syncEnd, {
        ...phase,
        'diaryCount': pull ? 2 : 0,
        'categoryCount': pull ? 0 : 1,
        'placeCount': 0,
        'mediaCount': 0,
        'failed': 0,
        if (pull) 'mediaFailed': 0 else 'skippedOpen': 0,
        'cancelled': false,
      });
    }
    emit(.lockRelease);
    final dir = Directory.systemTemp.createTempSync('dn-receipts-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/synthetic.jsonl')
      ..writeAsStringSync(lines.join('\n'));
    for (final event in SyncLogger.parseDayFile(file.path)) {
      log.log(event);
    }
    await tester.pumpAndSettle();
    final row = find.text('↑ 1 · ↓ 2');
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(row);
    await tap(find.text(t.logReceipt));
    expect(find.text(t.logReceiptScope), findsOneWidget);
    expect(find.textContaining('拉取 · 日记 2，分类 0'), findsOneWidget);
    expect(find.text(t.kindDiaryDownload), findsOneWidget);
    expect(find.text(t.kindCategoryUpload), findsNothing);
    expect(find.textContaining('private-item'), findsNothing);
    await tap(find.text(t.directionPush));
    expect(find.textContaining('推送 · 日记 0，分类 1'), findsOneWidget);
    expect(find.text(t.kindDiaryDownload), findsNothing);
    expect(find.text(t.kindCategoryUpload), findsOneWidget);
    expect(find.textContaining('private-item'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(t.logReceipt), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(log.recent, hasLength(lines.length));
    expect(engine.starts, 0);
    expect(backend.ops, isEmpty);
  });

  testWidgets('DN-325 missing phase counts cannot open completed details', (
    tester,
  ) async {
    final (backend, engine) = await _mountSyncPage(tester);
    final log = getIt<SyncLogger>();
    const pull = {
      'backendId': 'webdav',
      'trigger': 'manual',
      'direction': 'pull',
    };
    for (final kind in [SyncEventKind.syncStart, SyncEventKind.syncEnd]) {
      log.log(
        SyncEvent(
          kind: kind,
          level: .info,
          at: DateTime(2026, 12, 10, 12, 0, kind.index),
          payload: pull,
        ),
      );
    }
    await tester.pumpAndSettle();
    final unknown = find.text(l10n.sync.logBatchUnknown);
    await tester.ensureVisible(unknown);
    await tester.tap(unknown);
    await tester.pumpAndSettle();
    expect(find.text(l10n.sync.logReceipt), findsNothing);
    expect(engine.starts, 0);
    expect(backend.ops, isEmpty);
  });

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

  for (final pull in [true, false]) {
    testWidgets(
      'DN-139 inspect local failed items without a sync, pull=$pull',
      (tester) async {
        final (backend, engine) = await _mountSyncPage(tester);
        final log = getIt<SyncLogger>();
        final phase = {
          'backendId': 'webdav',
          'trigger': 'manual',
          'direction': pull ? 'pull' : 'push',
        };
        const target = '019d1963-61b0-7001-8277-9e3100000021';
        const other = '019d1963-61b0-7001-8277-9e3100000022';
        final start = DateTime(2026, 12, 5, 10);
        void emit(
          int second,
          SyncEventKind kind,
          Map<String, Object?> payload, {
          bool failed = false,
        }) {
          log.log(
            SyncEvent.fromJson(
              SyncEvent(
                at: start.add(Duration(seconds: second)),
                level: failed ? .error : .info,
                kind: kind,
                payload: payload,
              ).toJson(),
            ),
          );
        }

        emit(0, .lockAcquire, {});
        emit(1, .syncStart, phase);
        emit(2, pull ? .diaryDownload : .diaryUpload, {
          if (pull) ...{
            'key': SyncKeys.diary(target),
            'objectId': other,
          } else ...{
            'diaryId': target,
            'title': 'synthetic-private-title',
            'detail': 'synthetic-private-detail',
          },
        }, failed: true);
        emit(3, pull ? .categoryDownload : .categoryUpload, {
          if (pull)
            'key': 'c:synthetic-private-name'
          else
            'categoryId': 'synthetic-private-name',
          'detail': 'synthetic-private-detail',
        }, failed: true);
        // A different backend's event in the same log window is not an
        // item of this manual WebDAV phase.
        emit(4, pull ? .placeDownload : .placeUpload, {
          'backendId': 's3',
          if (pull) 'key': SyncKeys.place(other) else 'placeId': other,
        }, failed: true);
        emit(5, .syncEnd, {
          ...phase,
          'diaryCount': 1,
          'categoryCount': 0,
          'placeCount': 0,
          'mediaCount': 0,
          'failed': 2,
          if (pull) 'mediaFailed': 0 else 'skippedOpen': 0,
          'cancelled': false,
        });
        emit(6, .lockRelease, {});
        await tester.pumpAndSettle();

        Future<void> tap(String label) async {
          final f = find.text(label);
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f.hitTestable());
          await tester.pumpAndSettle();
        }

        Future<void> back() async {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }

        final diary = pull
            ? l10n.sync.kindDiaryDownload
            : l10n.sync.kindDiaryUpload;
        final category = pull
            ? l10n.sync.kindCategoryDownload
            : l10n.sync.kindCategoryUpload;
        await tap('部分完成 · 失败 2');
        await tap('查看失败事件');
        await tap('按项核对失败');
        expect(find.text('本次失败明细'), findsOneWidget);
        expect(find.textContaining('synthetic-private'), findsNothing);
        expect(find.textContaining(other), findsNothing);
        expect(find.byType(ChoiceChip), findsNWidgets(3));
        await tap(diary);
        expect(find.text('#2 · $category'), findsNothing);
        await tap('#1 · $diary');
        expect(find.text('失败事件详情'), findsOneWidget);
        expect(find.text('目标 ID · $target'), findsOneWidget);
        expect(
          find.text('下载对象 ID · $other'),
          pull ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('下载对象与清单中的目标 ID 不一致。'),
          pull ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining('synthetic-private'), findsNothing);
        await back();
        expect(find.text('#2 · $category'), findsNothing);
        await tap('全部');
        await tap('#2 · $category');
        expect(find.text('无法核实目标 ID'), findsOneWidget);
        expect(find.text('具体失败原因未知。'), findsOneWidget);
        expect(find.textContaining('synthetic-private'), findsNothing);
        await back();
        await back();
        expect(find.text('查看失败事件'), findsOneWidget);
        await back();
        expect(find.text('部分完成 · 失败 2'), findsOneWidget);
        expect(log.recent, hasLength(7));
        expect(backend.ops, isEmpty);
        expect(engine.starts, 0);
      },
    );
  }
}
