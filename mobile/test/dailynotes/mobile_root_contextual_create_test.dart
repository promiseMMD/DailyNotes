import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
// The locked device plugin exposes its test override through this interface.
// ignore: depend_on_referenced_packages
import 'package:device_info_plus_platform_interface/device_info_plus_platform_interface.dart'
    show DeviceInfoPlatform;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_assistant/src/data/chat_repository.dart';
import 'package:moodiary_assistant/src/data/llm_provider_repository.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/moodiary_diary.dart' show DiaryDateLayout;
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/assistant/assistant_knowledge_actions.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_archive_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_style_theme.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/recent_visits.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/theme_style_preference.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/knowledge_topic_path.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/task_groups.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_completion_history_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_mobile/app/home/long_record_identity.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart'
    show ModDiary, ModHubPage;
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_mobile/app/settings/storage/recovery_inventory_controller.dart';
import 'package:moodiary_mobile/app/shell/root_shell.dart';
import 'package:moodiary_platform/moodiary_platform.dart'
    show LinuxDeviceInfo, PackageInfo;
import 'package:moodiary_preferences/moodiary_preferences.dart'
    show appSettingsControllerProvider;
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:moodiary_sync/src/data/mod_month_restore_inventory_v2.dart';
import 'package:moodiary_theme/moodiary_theme.dart'
    show ThemeAccentMode, ThemeManager;
import 'package:mui/mui.dart';

class _SelectedFiles implements IFilePicker, IBackupArchive {
  final files = <XFile?>[
    XFile.fromData(Uint8List(12), path: '/synthetic/a/same.zip'),
    null,
    XFile.fromData(Uint8List(34), path: '/synthetic/b/same.zip'),
    XFile.fromData(Uint8List(56), path: '/synthetic/c/unknown.zip'),
    XFile.fromData(Uint8List(78), path: '/synthetic/d/partial.zip'),
  ];
  final filters = <List<String>?>[];
  final inspected = <String>[];
  final unexpected = <Symbol>[];

  @override
  Future<XFile?> pickFile({List<String>? allowedExtensions}) async {
    filters.add(allowedExtensions);
    return files.removeAt(0);
  }

  @override
  Future<BackupStructureInspection> inspectStructure(String zipPath) async {
    inspected.add(zipPath);
    if (zipPath.endsWith('unknown.zip')) throw StateError(zipPath);
    if (zipPath.endsWith('partial.zip')) {
      return (status: BackupStructureStatus.requiredEntriesMissing, markers: null, entryCount: 2);
    }
    return (status: BackupStructureStatus.directoryChecked, markers: null, entryCount: 4);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpected.add(invocation.memberName);
    return super.noSuchMethod(invocation);
  }
}

class _AboutDevice extends DeviceInfoPlatform {
  @override
  Future<LinuxDeviceInfo> deviceInfo() async => LinuxDeviceInfo(
    name: 'Test',
    id: 'test',
    prettyName: 'Android 15',
    machineId: null,
  );
}

class _HistoryReads extends ChatRepository {
  _HistoryReads(this.db) : super(db);
  final MoodiaryDatabase db;
  bool failNext = true;
  int reads = 0;

  @override
  Future<List<ChatSession>> getAllSessions() async {
    reads++;
    if (failNext) {
      failNext = false;
      await db.customSelect('SELECT * FROM missing_history_fixture').get();
    }
    return super.getAllSessions();
  }
}

class _OfflineAssistantProbe implements AssistantService {
  int calls = 0;

  @override
  Stream<AssistantStreamEvent> chat(AssistantChatRequest request) {
    calls++;
    return const Stream<AssistantStreamEvent>.empty();
  }
}

class _RejectFirstSend extends ChatRepository {
  _RejectFirstSend(MoodiaryDatabase db, this.failSession) : super(db);
  final bool failSession;
  final release = Completer<void>();
  bool armed = true;

  Future<void> reject() async {
    armed = false;
    await release.future;
    throw StateError('synthetic write refusal');
  }

  @override
  Future<void> upsertSession(ChatSession session) =>
      armed && failSession ? reject() : super.upsertSession(session);

  @override
  Future<void> addMessage(ChatMessage message) =>
      armed && !failSession ? reject() : super.addMessage(message);
}

class _LocalReply implements AssistantService {
  final requests = <AssistantChatRequest>[];

  @override
  Stream<AssistantStreamEvent> chat(AssistantChatRequest request) {
    requests.add(request);
    return Stream.value(const AssistantStreamEvent.text('Synthetic reply'));
  }
}

class _ConfigurationProbe extends Fake implements IRemoteSyncBackend {
  final result = Completer<bool>();

  @override
  String get persistentBackendId => 'webdav';

  @override
  Future<bool> isReady() => result.future;
}

class _IdleSyncRunner implements SyncRunner {
  @override
  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnlinkReviewStore extends DailyNotesStore {
  _UnlinkReviewStore(super.database, {super.beforeOutboxWrite});

  bool failCheck = false;

  @override
  Future<void> refresh() async {
    if (failCheck) throw StateError('synthetic read failure');
    await super.refresh();
  }
}

class _PausedUnlinkStore extends DailyNotesStore {
  _PausedUnlinkStore(super.database);

  final release = Completer<void>();
  final calls = <(String, String)>[];

  @override
  Future<void> unlinkNote(String noteId, String topicId) async {
    calls.add((noteId, topicId));
    await release.future;
    await super.unlinkNote(noteId, topicId);
  }
}

class _CategoryReadProbe extends DiaryRepository {
  _CategoryReadProbe(super.database);

  var unavailable = true;
  final reads = <String>[];

  @override
  Future<List<Diary>> getDiaryByCategory({
    String? categoryId,
    bool uncategorized = false,
    int? offset,
    int? limit,
    DiarySort sort = .timeDesc,
    bool? archived,
  }) {
    if (archived == false && categoryId != null && offset == 0) {
      reads.add(categoryId);
      if (unavailable) throw StateError('synthetic category read failure');
    }
    return super.getDiaryByCategory(
      categoryId: categoryId,
      uncategorized: uncategorized,
      offset: offset,
      limit: limit,
      sort: sort,
      archived: archived,
    );
  }
}

class _FailOneDiaryDeletion extends DiaryRepository {
  _FailOneDiaryDeletion(super.database);

  String? failOnce;
  final attempted = <String>[];
  int refreshes = 0;

  @override
  Future<List<Diary>> getDiaryByCategory({
    String? categoryId,
    bool uncategorized = false,
    int? offset,
    int? limit,
    DiarySort sort = .timeDesc,
    bool? archived,
  }) async {
    final rows = await super.getDiaryByCategory(
      categoryId: categoryId,
      uncategorized: uncategorized,
      offset: offset,
      limit: limit,
      sort: sort,
      archived: archived,
    );
    if (archived == false && offset == 0) refreshes++;
    return rows;
  }

  @override
  Future<void> setVisibility(Diary diary, {required bool show}) async {
    if (!show) {
      attempted.add(diary.id);
      if (diary.id == failOnce) {
        failOnce = null;
        throw StateError('synthetic diary trash failure');
      }
    }
    await super.setVisibility(diary, show: show);
  }
}

class _DiaryDraftProbe extends DiaryRepository {
  _DiaryDraftProbe(super.database);

  final writes = <String>[];
  bool refuseWrites = true;
  String? failReadOnce;

  @override
  Future<Diary?> getDiaryByBusinessId(String id) async {
    if (id == failReadOnce) {
      failReadOnce = null;
      throw StateError('synthetic reference read failure');
    }
    return super.getDiaryByBusinessId(id);
  }

  @override
  Future<bool> updateADiaryIfCurrent({
    required Diary newDiary,
    required Diary expectedSnapshot,
    IndexMode index = .inline,
  }) async {
    writes.add(newDiary.id);
    if (refuseWrites) throw StateError('synthetic diary write failure');
    return super.updateADiaryIfCurrent(
      newDiary: newDiary,
      expectedSnapshot: expectedSnapshot,
      index: index,
    );
  }
}

class _PausedHistoryDelete extends ChatRepository {
  _PausedHistoryDelete(MoodiaryDatabase db) : super(db);
  final release = Completer<void>();
  final attempts = <String>[];

  @override
  Future<void> deleteSession(String id) async {
    attempts.add(id);
    await release.future;
    await super.deleteSession(id);
  }
}

void main() {
  late MoodiaryDatabase database;
  late DiaryRepository diaries;

  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  setUp(() {
    database = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    diaries = DiaryRepository(database);
    final secure = MemorySecureKVStorage();
    getIt.registerSingleton<MoodiaryDatabase>(database);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<ISecureKVStorage>(secure);
    getIt.registerSingleton<DiaryRepository>(diaries);
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(database));
    getIt.registerSingleton<PlaceRepository>(PlaceRepository(database));
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    getIt.registerSingleton<SyncPendingTracker>(SyncPendingTracker());
    getIt.registerSingleton<SyncDirtyTracker>(SyncDirtyTracker());
    final sync = _IdleSyncRunner();
    getIt.registerSingleton<SyncRunner>(
      sync,
      dispose: (_) => sync.status.dispose(),
    );
    getIt.registerSingleton<LlmProviderRepository>(
      LlmProviderRepository(database, secure),
    );
    MoodiaryKVs.assistantDisclaimerAccepted.set(true);
  });

  tearDown(() async {
    await getIt.reset();
    await database.close();
  });

  Finder navItem(Finder child) =>
      find.descendant(of: find.byType(MNavBar), matching: child);

  Future<GoRouter> mount(
    WidgetTester tester, {
    Size size = const Size(430, 900),
    bool initDialogs = false,
    bool watchTheme = false,
    Future<ModRestoreInventorySnapshotV2> Function()? recoveryCopies,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = createMobileRouter(
      navigatorKey: GlobalKey<NavigatorState>(),
    );
    addTearDown(router.dispose);
    Widget app(ThemeData theme) => MaterialApp.router(
      routerConfig: router,
      theme: theme,
      localizationsDelegates: const [
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      builder: (context, child) => DailyNotesAppTheme(
        child: initDialogs
            ? FlutterSmartDialog.init()(context, child!)
            : child!,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (recoveryCopies != null)
            recoveryInventoryProvider.overrideWith((_) => recoveryCopies()),
        ],
        child: TranslationProvider(
          child: watchTheme
              ? Consumer(
                  builder: (_, ref, _) =>
                      app(ref.watch(appSettingsControllerProvider).lightTheme),
                )
              : app(buildMuiTheme(brightness: Brightness.light)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(tester.takeException(), isNull);
    return router;
  }

  Future<void> tapTab(WidgetTester tester, String label, int index) async {
    await tester.tap(navItem(find.text(label)));
    await tester.pumpAndSettle();
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, index);
    expect(tester.takeException(), isNull);
  }

  Future<void> tapAction(WidgetTester tester, String tooltip) async {
    final action = navItem(find.byTooltip(tooltip));
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> expectTabAndUnmount(
    WidgetTester tester,
    int index,
    String tooltip,
  ) async {
    expect(find.text(l10n.dailynotes.unsavedChanges), findsNothing);
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, index);
    expect(navItem(find.byTooltip(tooltip)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  Future<void> backToTab(
    WidgetTester tester,
    int index,
    String tooltip, {
    bool useToolbar = false,
  }) async {
    if (useToolbar) {
      await tester.tap(find.byType(BackButton));
    } else {
      await tester.binding.handlePopRoute();
    }
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, index, tooltip);
  }

  testWidgets(
    'DN-306 narrow list keeps the topic readable through reading and append',
    (tester) async {
      final topics = List.generate(
        14,
        (i) => Diary.empty(type: DiaryType.tiptap).copyWith(
          id: 'trip-$i',
          title: '旅行观察笔记$i',
          time: DateTime(2026, 3, 20 - i).toUtc(),
          tags: [longRecordTopicTag],
        ),
      );
      await tester.runAsync(() => diaries.insertDiaries(topics, index: .skip));
      await mount(tester, size: const Size(320, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final target = topics[9];
      final row = find.byKey(ValueKey('long-record-${target.id}-all'));
      final title = find.descendant(of: row, matching: find.text(target.title));
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, l10n.dailynotes.diaryLongRecords));
      // A lazy list can dispose of its first row while we scroll.
      final listElement = tester.element(
        find
            .ancestor(
              of: find.byKey(ValueKey('long-record-${topics.first.id}-all')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final list = find.byElementPredicate((e) => identical(e, listElement));
      await tester.scrollUntilVisible(row, 220, scrollable: list);
      await Scrollable.ensureVisible(tester.element(row), alignment: .4);
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(row).dy;
      final clipped = tester
          .renderObject<RenderParagraph>(title)
          .didExceedMaxLines;
      debugPrint(
        'list title width=${tester.getSize(title).width}, clipped=$clipped',
      );
      expect(
        find
            .descendant(of: row, matching: find.text(l10n.month.append))
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        find
            .descendant(
              of: row,
              matching: find.byTooltip(l10n.month.impactTitle),
            )
            .hitTestable(),
        findsOneWidget,
      );
      await tap(
        find.descendant(of: row, matching: find.byTooltip(l10n.common.more)),
      );
      expect(find.text(l10n.month.revisionHistory), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(title);
      final detail = find.byType(ModMonthPage);
      expect(tester.widget<ModMonthPage>(detail).topicId, target.id);
      final heading = find.descendant(
        of: detail,
        matching: find.text(target.title),
      );
      final clippedHeading = tester
          .renderObject<RenderParagraph>(heading)
          .didExceedMaxLines;
      debugPrint(
        'topic title width=${tester.getSize(heading).width}, clipped=$clippedHeading',
      );
      await tap(find.byKey(const ValueKey('long-record-reading-scale')));
      await tap(find.text(l10n.month.monthView));
      expect(detail, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(detail, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row).dy, closeTo(top, 1));
      await tap(
        find.descendant(of: row, matching: find.byTooltip(l10n.month.append)),
      );
      expect(
        tester.widget<ModMonthComposer>(find.byType(ModMonthComposer)).topicId,
        target.id,
      );
      await tap(find.byTooltip(l10n.common.close));
      expect(tester.getTopLeft(row).dy, closeTo(top, 1));
      expect(
        clipped,
        isFalse,
        reason: 'the task buttons must not crowd out the topic',
      );
      expect(clippedHeading, isFalse);
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-008 distinguish namesakes through quick append, draft and submission',
    (tester) async {
      Diary topic(String id, String title) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            id: id,
            title: title,
            time: DateTime(2026, 3, 9, 8, 30).toUtc(),
            tags: [longRecordTopicTag],
          );
      final other = topic('walk-100001', '散步');
      final target = topic('walk-200002', '散步');
      final unique = topic('walk-300003', '读书');
      await tester.runAsync(
        () => diaries.insertDiaries([target, unique, other], index: .skip),
      );
      await mount(tester, size: const Size(360, 820));
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(finder, findsOneWidget);
      }

      Future<void> tap(Finder finder) async {
        await waitFor(finder);
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder row(Diary item) =>
          find.byKey(ValueKey('long-record-${item.id}-home'));
      Finder marker(String code) => find.textContaining('#$code');
      await waitFor(row(target));
      expect(find.text(target.title), findsNWidgets(2));
      expect(
        find.descendant(of: row(target), matching: marker('200002')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(other), matching: marker('100001')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(unique), matching: find.textContaining('#')),
        findsNothing,
      );
      final append = l10n.month.append;
      await tap(find.byTooltip('$append · 散步 #200002'));
      final composer = find.byType(ModMonthComposer);
      final page = find.byType(ModMonthPage);
      expect(page, findsNothing);
      final first = tester.widget<ModMonthComposer>(composer);
      expect(first.topicId, target.id);
      expect(first.topicTitle, target.title);
      expect(marker('200002'), findsOneWidget);
      final key = first.draftKey!;
      final store = ModMonthStore(database);
      Future<List<ModStoredBlock>> saved(Diary item) =>
          store.readMonth(topicId: item.id, monthKey: first.monthKey);
      af.EditorState editor() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor().insertText(0, '河畔', path: [0]);
      await tester.pumpAndSettle();
      await tap(find.byTooltip(l10n.common.close));
      await tap(find.text(l10n.month.retainAndLeave));
      expect(await saved(target), isEmpty);
      expect(find.textContaining('河畔'), findsNothing);

      await tap(row(other));
      await waitFor(marker('100001'));
      expect(tester.widget<ModMonthPage>(page).topicId, other.id);
      expect(find.byKey(ValueKey(key)), findsNothing);
      expect(find.textContaining('河畔'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(row(target));
      await waitFor(marker('200002'));
      await tap(find.byKey(ValueKey(key)));
      final resumed = tester.widget<ModMonthComposer>(composer);
      expect(resumed.topicId, target.id);
      expect(resumed.draftKey, key);
      expect(marker('200002'), findsOneWidget);
      expect(DailyNotesDocumentEnvelope.plainText(editor().document), '河畔');
      await editor().insertText(2, '看花', path: [0]);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, l10n.common.save));
      await waitFor(find.text('河畔看花'));
      expect(tester.widget<ModMonthPage>(page).topicId, target.id);
      expect(marker('200002'), findsOneWidget);
      expect(find.byKey(ValueKey(key)), findsNothing);
      final block = (await saved(target)).single;
      expect(block.blockId, resumed.initialDraft!['blockId']);
      expect(modBlockText(block.tiptapJson), '河畔看花');
      expect(await saved(other), isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-070/294 open a pinned diary or topic by ID and return to the same row',
    (tester) async {
      final source = _DiaryDraftProbe(database);
      await getIt.unregister<DiaryRepository>();
      getIt.registerSingleton<DiaryRepository>(source);
      Diary pin(int rank, String title, {bool topic = false}) {
        final doc = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: '正文 $rank')]),
        );
        final body = DailyNotesDocumentEnvelope.encode(doc);
        doc.dispose();
        return Diary.empty(type: DiaryType.tiptap).copyWith(
          title: title,
          time: DateTime(2026, 3, 1 + rank, 8, 30).toUtc(),
          content: body,
          tags: [
            ModDiary.pinTag,
            '${ModDiary.rankPrefix}$rank',
            if (topic) longRecordTopicTag,
          ],
        );
      }

      final original = pin(8, '河岸散步');
      final other = pin(9, original.title);
      final topic = pin(10, '饮食', topic: true);
      final archived = pin(7, '已归档');
      final records = [
        for (var i = 0; i < 7; i++) pin(i, '旅行 $i'),
        archived,
        other,
        original,
        topic,
        pin(11, '已删除').copyWith(show: false),
        for (var i = 12; i < 19; i++) pin(i, '日常 $i'),
      ];
      await tester.runAsync(() async {
        await source.insertDiaries(records, index: .skip);
        await source.setDiaryArchived(archived.id, archived: true);
      });
      final before = await tester.runAsync(source.getAllDiaries);
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
      }

      MoodiaryKVs.homeSortMode.set(DiarySort.timeDesc.number);
      await mount(tester, size: const Size(360, 760));
      await tester.tap(find.byTooltip('常用日记与长期记录'));
      await waitFor(find.text('旅行 0'));
      final hub = find.byType(ModHubPage);
      final list = find
          .descendant(of: hub, matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(find.text('旅行 6'), 180, scrollable: list);
      await tester.pumpAndSettle();
      expect(find.text(original.title), findsNWidgets(2));
      final row = find.text(original.title).first;
      expect(find.text(archived.title), findsNothing);
      expect(find.text('已删除'), findsNothing);
      final position = tester.getTopLeft(row);
      await tester.tap(row);
      final reader = find.byType(RichDiaryPage);
      await waitFor(reader);
      expect(tester.widget<RichDiaryPage>(reader).diary!.id, original.id);
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row), position);
      expect(find.textContaining('2026-03-09 08:30'), findsOneWidget);
      expect(find.textContaining('2026-03-10 08:30'), findsOneWidget);

      // A failed lookup must never open the cached row or a namesake.
      source.failReadOnce = other.id;
      final second = find.text(other.title).at(1);
      await tester.tap(second);
      await waitFor(find.text(l10n.common.loadFailed));
      expect(reader, findsNothing);
      await tester.tap(second);
      await waitFor(reader);
      expect(tester.widget<RichDiaryPage>(reader).diary!.id, other.id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final topicRow = find.byKey(ValueKey('pinned-${topic.id}'));
      await tester.ensureVisible(topicRow);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: topicRow, matching: find.text(topic.title)),
      );
      await waitFor(find.byType(ModMonthPage));
      final month = tester.widget<ModMonthPage>(find.byType(ModMonthPage));
      expect(month.topicId, topic.id);
      expect(month.appendOnOpen, isFalse);
      expect(reader, findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(topicRow.hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(MoodiaryKVs.homeSortMode.get(), DiarySort.timeDesc.number);
      expect(await tester.runAsync(source.getAllDiaries), before);
      expect(source.writes, isEmpty);
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-018/197/198 write from home then select a locked diary title without saving',
    (tester) async {
      final source = _DiaryDraftProbe(database)..refuseWrites = false;
      await getIt.unregister<DiaryRepository>();
      getIt.registerSingleton<DiaryRepository>(source);
      final action = l10n.app.homePageAddDiaryButton;
      final t = l10n.dailynotes;
      final page = find.byType(RichDiaryPage);
      final title = find.descendant(
        of: find.byKey(const ValueKey('diary-document-header')),
        matching: find.byType(TextField),
      );
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
      }

      Future<Diary> readAfterAutosave() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await waitFor(find.byTooltip(t.savedLocally));
        return (await tester.runAsync(source.getAllDiaries))!.single;
      }

      await mount(tester, size: const Size(360, 780));
      await tapAction(tester, action);
      final editor = tester.widget<af.AppFlowyEditor>(
        find.byType(af.AppFlowyEditor),
      );
      expect(editor.focusNode!.hasFocus, isTrue);
      expect(
        editor.editorState.selection,
        af.Selection.single(path: [0], startOffset: 0),
      );
      expect(tester.testTextInput.isVisible, isTrue);
      expect(await tester.runAsync(source.getAllDiaries), isEmpty);

      // Send the first input through the connection opened by the page itself.
      const body = '今晨看到了海鸥🌊';
      final initial = TextEditingValue.fromJSON(
        tester.testTextInput.editingState!,
      );
      tester.testTextInput.updateEditingValue(
        initial.replaced(initial.selection, body),
      );
      final created = await readAfterAutosave();
      expect(created.contentText, body);
      expect(created.title, isEmpty);
      expect(created.categoryId, isNull);
      await tester.enterText(title, 'Morning walk by the sea');
      final saved = await readAfterAutosave();
      expect(saved.id, created.id);
      expect(saved.time, created.time);
      expect(saved.title, 'Morning walk by the sea');
      expect(source.writes, [created.id]);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey(created.id));
      await waitFor(card);
      await tester.tap(card);
      await waitFor(page);
      expect(tester.widget<RichDiaryPage>(page).diary, saved);
      TextField field() => tester.widget<TextField>(title);
      expect(field().readOnly, isTrue);
      await tester.longPressAt(tester.getCenter(title) - const Offset(90, 0));
      await tester.pumpAndSettle();
      expect(field().controller!.selection.isCollapsed, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(await readAfterAutosave(), saved);
      expect(source.writes, [created.id]);

      tester.testTextInput.log.clear();
      await tester.tap(find.byTooltip(t.unlockEditing));
      await tester.pumpAndSettle();
      expect(field().readOnly, isFalse);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        isNot(contains('TextInput.show')),
      );
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(await readAfterAutosave(), saved);
      expect(source.writes, [created.id]);

      await tester.enterText(title, '晨间海边散步');
      final renamed = await readAfterAutosave();
      expect(
        renamed,
        saved.copyWith(title: '晨间海边散步', lastModified: renamed.lastModified),
      );
      await tester.tap(find.byTooltip(t.lockEditing));
      await tester.pumpAndSettle();
      expect(field().readOnly, isTrue);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(await readAfterAutosave(), renamed);
      expect(source.writes, [created.id, created.id]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await waitFor(find.text(renamed.title));
      await expectTabAndUnmount(tester, 0, action);
    },
  );

  testWidgets('DN-217 manually selected ZIPs stay separate and read only', (
    tester,
  ) async {
    final probe = _SelectedFiles();
    getIt.registerSingleton<IFilePicker>(probe);
    getIt.registerSingleton<IBackupArchive>(probe);
    await mount(tester, size: const Size(360, 760));
    final t = l10n.dailynotesNavigation;
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(t.importExport));
    final entry = find.text('历史应急包与备份');
    await tester.scrollUntilVisible(
      entry,
      160,
      scrollable: find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    await tap(entry);
    expect(find.text('本次还没有选择文件'), findsOneWidget);
    await tap(find.text('选择应急 ZIP'));
    final backup = find.text('选择日记备份 ZIP');
    await tap(backup); // Cancel.
    expect(find.text('same.zip'), findsOneWidget);
    expect(probe.inspected, isEmpty);
    await tap(backup);
    expect(find.text('same.zip'), findsNWidgets(2));
    await tap(find.textContaining('12 字节'));
    expect(find.text('文件详情'), findsOneWidget);
    expect(find.text('仅查看文件信息，包内容未核验'), findsOneWidget);
    expect(find.text(t.backupDirectoryChecked), findsNothing);
    await back();
    await tap(find.textContaining('34 字节'));
    expect(find.text(t.backupDirectoryChecked), findsOneWidget);
    expect(find.text(t.backupZipEntryCount(count: 4)), findsOneWidget);
    expect(find.textContaining('能否恢复、是否含独有记录均未知'), findsOneWidget);
    await back();
    await tap(backup);
    await tap(find.text('unknown.zip'));
    expect(find.text(t.backupStructureUnverified), findsOneWidget);
    expect(find.textContaining('/synthetic/'), findsNothing);
    expect(find.text(t.backupDirectoryChecked), findsNothing);
    await back();
    await tap(backup);
    await tap(find.text('partial.zip'));
    expect(find.text(t.backupEntriesMissing), findsOneWidget);
    expect(find.text(t.backupZipEntryCount(count: 2)), findsOneWidget);
    await back();
    await back();
    expect(find.text(l10n.export.pageTitle), findsOneWidget);
    await tap(entry);
    expect(find.text('本次还没有选择文件'), findsOneWidget);
    expect(find.text('same.zip'), findsNothing);
    await back();
    await back();
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(probe.filters, List.filled(5, ['zip']));
    expect(probe.inspected, [
      '/synthetic/b/same.zip',
      '/synthetic/c/unknown.zip',
      '/synthetic/d/partial.zip',
    ]);
    expect(probe.unexpected, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final failed in [true, false]) {
    testWidgets(
      'DN-325 diary tools distinguish configuration read failure=$failed',
      (tester) async {
        final probe = _ConfigurationProbe();
        getIt.registerSingleton<IRemoteSyncBackend>(probe);
        await mount(tester, size: const Size(320, 720));
        tester.platformDispatcher.textScaleFactorTestValue = 1.8;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        Future<void> tap(Finder target) async {
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        await tap(find.byTooltip(l10n.diary.allCategories));
        await tap(find.text(l10n.dailynotesNavigation.sync));
        final t = l10n.sync;
        expect(find.text(t.overviewChecking), findsWidgets);
        expect(find.text(t.overviewBackupUnverified), findsOneWidget);
        final scroll = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        );
        final config = find.widgetWithText(
          SettingListTile,
          t.methodConfig(name: 'WebDAV'),
        );
        await tester.scrollUntilVisible(config, 150, scrollable: scroll);
        await tester.pumpAndSettle();
        Finder subtitle(String text) =>
            find.descendant(of: config, matching: find.text(text));
        expect(subtitle(t.overviewChecking), findsOneWidget);
        if (failed) {
          probe.result.completeError(StateError('synthetic read failure'));
        } else {
          probe.result.complete(false);
        }
        await tester.pumpAndSettle();
        expect(
          subtitle(
            failed ? t.overviewConfigurationUnknown : t.notConfiguredTap,
          ),
          findsOneWidget,
        );
        final tools = find.text(t.diaryBackupTools);
        await tester.scrollUntilVisible(tools, 150, scrollable: scroll);
        await tester.pumpAndSettle();
        expect(find.text(t.diaryBackupToolsScope), findsOneWidget);
        final y = tester.getTopLeft(tools).dy;
        await tap(tools);
        expect(find.text(l10n.export.pageTitle), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(tools).dy, closeTo(y, 1));
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 2400));
        await tester.pumpAndSettle();
        expect(
          find.text(
            failed
                ? t.overviewConfigurationUnknown
                : t.backupSyncWebdavNoOption,
          ),
          findsWidgets,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(MobileRootShell), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('bottom diary action opens the real new diary route', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.app.homePageAddDiaryButton;
    await tapAction(tester, action);
    expect(
      GoRouterState.of(tester.element(find.byType(RichDiaryPage))).uri.path,
      NewDiaryRoute.path,
    );
    final page = tester.widget<RichDiaryPage>(find.byType(RichDiaryPage));
    expect(page.diary, isNull);
    expect(page.categoryId, isNull);
    await backToTab(tester, 0, action);
    expect(await diaries.getAllDiaries(), isEmpty);
  });

  testWidgets('diary plus autosaves two independent entries on one local day', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.app.homePageAddDiaryButton;
    final page = find.byType(RichDiaryPage);
    final created = <Diary>[];

    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
    }

    for (final suffix in ['Alpha', 'Beta']) {
      final title = 'Diary $suffix';
      final body = 'Body marker $suffix';
      await tapAction(tester, action);
      expect(tester.widget<RichDiaryPage>(page).diary, isNull);
      await tester.enterText(find.descendant(
        of: find.byKey(const ValueKey('diary-document-header')),
        matching: find.byType(TextField),
      ), title);
      final editor = tester.widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor));
      await editor.editorState.insertText(0, body, path: [0]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await waitFor(find.byTooltip(l10n.dailynotes.savedLocally));

      // Read before leaving so the exit-time save cannot mask a missed autosave.
      final rows = (await tester.runAsync(diaries.getAllDiaries))!;
      expect(rows, hasLength(created.length + 1));
      final row = rows.singleWhere((d) => d.title == title);
      expect(row.contentText, body);
      created.add(row);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await waitFor(navItem(find.byTooltip(action)));
      await waitFor(find.text(title));
    }
    expect(created.first.id, isNot(created.last.id));
    expect(DateUtils.isSameDay(
      created.first.time.toLocal(),
      created.last.time.toLocal(),
    ), isTrue);

    for (final row in created) {
      final card = find.text(row.title);
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await waitFor(page);
      final opened = tester.widget<RichDiaryPage>(page).diary!;
      expect(opened.id, row.id);
      expect(opened.contentText, row.contentText);
      expect(DailyNotesDocumentEnvelope.plainText(
        DailyNotesDocumentEnvelope.decode(opened.content),
      ), row.contentText);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await waitFor(navItem(find.byTooltip(action)));
    }
    await expectTabAndUnmount(tester, 0, action);
  });

  testWidgets(
    'DN-237 a failed diary can read another entry and retry the same draft',
    (tester) async {
      final source = _DiaryDraftProbe(database);
      await getIt.unregister<DiaryRepository>();
      getIt.registerSingleton<DiaryRepository>(source);
      Diary entry(String title, String text) {
        final document = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: text)]),
        );
        final content = DailyNotesDocumentEnvelope.encode(document);
        document.dispose();
        return Diary.empty(type: DiaryType.tiptap)
            .copyWith(title: title, content: content);
      }

      final original = entry('行程草稿', '原始计划');
      final east = entry('路线', '东岸步道');
      final west = entry('路线', '西岸码头');
      final archived = entry('旧路线', '归档步道');
      await tester.runAsync(() async {
        await source.insertDiaries([
          west,
          east,
          archived,
          entry('已删除路线', '回收站步道').copyWith(show: false),
          entry('长期主题', '长期步道').copyWith(tags: [longRecordTopicTag]),
          original.copyWith(
            time: original.time.add(const Duration(minutes: 1)),
          ),
        ], index: .skip);
        await source.setDiaryArchived(archived.id, archived: true);
      });
      await mount(tester, size: const Size(360, 820));
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(target, findsOneWidget);
        await tester.pumpAndSettle();
      }

      await waitFor(find.text(original.title));
      await tester.tap(find.text(original.title));
      await waitFor(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
      await tester.pumpAndSettle();
      final editor = tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await editor.insertText(0, '尚未写入', path: [0]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final failure = find.text(l10n.dailynotes.saveFailed);
      await waitFor(failure);
      final draft = DailyNotesDocumentEnvelope.encode(editor.document);
      final browse = find.text('只读查阅其他日记');
      expect(browse, findsOneWidget);
      await tester.tap(browse);
      await waitFor(find.text('东岸步道'));
      expect(find.text('路线'), findsNWidgets(2));
      expect(find.text('西岸码头'), findsOneWidget);
      expect(find.text(original.title), findsNothing);
      expect(find.text('归档步道'), findsNothing);
      expect(find.text('回收站步道'), findsNothing);
      expect(find.text('长期步道'), findsNothing);
      await tester.enterText(find.byType(TextField), '东岸');
      await tester.pumpAndSettle();
      expect(find.text('西岸码头'), findsNothing);
      source.failReadOnce = east.id;
      await tester.tap(find.text('东岸步道'));
      await waitFor(find.text(l10n.dailynotes.diaryReferenceReadFailed));
      expect(find.text('东岸步道'), findsNothing);
      await tester.tap(find.text(l10n.dailynotes.retry));
      await waitFor(find.byKey(PageStorageKey('diary-reference-${east.id}')));
      expect(find.text('东岸步道'), findsOneWidget);
      expect(
        find.byType(af.AppFlowyEditor, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsNothing);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.byType(BackButton));
      await waitFor(find.text('东岸步道'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '东岸',
      );
      expect(find.text('西岸码头'), findsNothing);
      await tester.tap(find.text('东岸步道'));
      await waitFor(find.byKey(PageStorageKey('diary-reference-${east.id}')));

      // The same title must never substitute for a now-ineligible source.
      await tester.runAsync(
        () => source.setDiaryArchived(east.id, archived: true),
      );
      await waitFor(find.text('这篇日记已不在普通日记列表中。'));
      expect(find.text('东岸步道'), findsNothing);
      expect(find.text('西岸码头'), findsNothing);
      await tester.tap(find.text('返回原稿'));
      await waitFor(failure);
      expect(source.writes, [original.id]);
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState,
        same(editor),
      );
      expect(DailyNotesDocumentEnvelope.encode(editor.document), draft);
      expect(
        (await tester.runAsync(() => source.getDiaryByBusinessId(original.id)))
            ?.content,
        original.content,
      );
      source.refuseWrites = false;
      await tester.tap(find.text(l10n.dailynotes.retry));
      await waitFor(find.byTooltip(l10n.dailynotes.savedLocally));
      expect(source.writes, [original.id, original.id]);
      expect(browse, findsNothing);
      expect(
        (await tester.runAsync(() => source.getDiaryByBusinessId(original.id)))
            ?.content,
        draft,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-004 classify a saved ordinary diary and find its tags after reopening',
    (tester) async {
      final categories = getIt<CategoryRepository>();
      final field = Category.create(categoryName: '河岸春季候鸟野外调查记录西岸');
      final other = Category.create(categoryName: '河岸春季候鸟野外调查记录东岸');
      final ordered = [
        for (var i = 0; i < 10; i++) Category.create(categoryName: '观测点 $i'),
        other,
        field,
      ];
      MoodiaryKVs.categoryOrder.set([for (final item in ordered) item.id]);
      await tester.runAsync(() async {
        for (final item in ordered) {
          await categories.insertACategory(item);
        }
      });
      await mount(tester, size: const Size(360, 780));
      final labels = l10n.dailynotes;
      const title = '河岸观测';
      final more = find.byKey(const ValueKey('diary-document-more'));
      final category = find.byKey(
        const ValueKey('diary-classification-category'),
      );
      final tag = find.byKey(const ValueKey('diary-classification-tag'));
      final save = find.byKey(const ValueKey('diary-classification-save'));
      final diaryTitle = find.descendant(
        of: find.byKey(const ValueKey('diary-document-header')),
        matching: find.byType(TextField),
      );
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(target, findsOneWidget);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> organize() async {
        await tap(more);
        final entry = find.widgetWithText(SimpleDialogOption, '分类与标签');
        expect(entry, findsOneWidget);
        await tap(entry);
        await waitFor(category);
      }

      Future<void> addTag(String value) async {
        await tester.enterText(tag, value);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      Future<Diary> read() async =>
          (await tester.runAsync(diaries.getAllDiaries))!.single;

      await tapAction(tester, l10n.app.homePageAddDiaryButton);
      await tester.enterText(diaryTitle, title);
      final editor = tester.widget<af.AppFlowyEditor>(
        find.byType(af.AppFlowyEditor),
      );
      await editor.editorState.insertText(0, '雨后的水位', path: [0]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await waitFor(find.byTooltip(labels.savedLocally));
      final before = await read();
      expect(before.categoryId, isNull);
      await organize();
      await tap(category);
      await waitFor(find.text(field.categoryName));
      await tester.ensureVisible(find.text(field.categoryName));
      await tester.pumpAndSettle();
      await tap(find.text(field.categoryName));
      await addTag('__moodiary_mod_topic_v1');
      expect(find.text(labels.diaryClassificationReserved), findsOneWidget);
      await addTag('水位');
      await addTag('水位');
      expect(find.text(labels.diaryClassificationDuplicate), findsOneWidget);
      await addTag('雨后');
      const longTag = '河岸春季候鸟迁徙路线调查记录西岸';
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await addTag(longTag);
      final remove = find.byKey(const ValueKey('diary-classification-remove-2'));
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      expect(
        tester
            .renderObject<RenderParagraph>(find.text(longTag))
            .didExceedMaxLines,
        isFalse,
      );
      await tap(remove);
      expect(find.text(longTag), findsNothing);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await waitFor(find.text(labels.keepEditing));
      await tap(find.text(labels.keepEditing));
      expect(await read(), before);
      expect(find.text('水位'), findsOneWidget);
      await tap(save);
      await waitFor(more);
      final classified = await read();
      expect(
        classified,
        before.copyWith(
          categoryId: field.id,
          tags: ['水位', '雨后'],
          lastModified: classified.lastModified,
        ),
      );
      expect(classified.lastModified.isAfter(before.lastModified), isTrue);

      // The open document must now save against the new snapshot.
      await tester.enterText(diaryTitle, '河岸观测二');
      await tester.pump(const Duration(milliseconds: 600));
      await waitFor(find.byTooltip(labels.savedLocally));
      await tester.binding.handlePopRoute();
      await waitFor(find.text('河岸观测二'));
      await tap(find.text('河岸观测二'));
      await waitFor(more);
      expect(
        tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary!.id,
        before.id,
      );
      await organize();
      expect(find.text(field.categoryName), findsOneWidget);
      expect(find.text('水位'), findsOneWidget);
      expect(find.text('雨后'), findsOneWidget);
      expect(tag, findsNothing);
      expect(save, findsNothing);
      await tester.binding.handlePopRoute();
      await waitFor(more);
      await tap(find.byTooltip(labels.unlockEditing));
      await organize();
      await tap(category);
      await waitFor(find.text(other.categoryName));
      final selected = find.byWidgetPredicate(
        (w) => w is MSheetOptionTile<String?> && w.selected,
      );
      expect(tester.widget<MSheetOptionTile<String?>>(selected).option.value, field.id);
      final check = find.descendant(
        of: selected,
        matching: find.byIcon(LucideIcons.check),
      );
      expect(check.hitTestable(), findsOneWidget);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.view.physicalSize = const Size(480, 260);
      await tester.pumpAndSettle();
      expect(check.hitTestable(), findsOneWidget);
      final name = find.descendant(of: selected, matching: find.text(field.categoryName));
      expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines, isFalse);
      await tap(find.text(l10n.common.cancel));
      tester.view.physicalSize = const Size(360, 780);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      expect(find.text(field.categoryName), findsOneWidget);
      expect((await read()).categoryId, field.id);
      await tap(category);
      await waitFor(find.text(other.categoryName));
      await tester.ensureVisible(find.text(other.categoryName));
      await tester.pumpAndSettle();
      await tap(find.text(other.categoryName));
      await tap(find.byKey(const ValueKey('diary-classification-remove-0')));
      final prior = await read();
      expect(
        await tester.runAsync(() => categories.deleteACategory(other.id)),
        isTrue,
      );
      await tap(save);
      await waitFor(find.byKey(const ValueKey('diary-classification-error')));
      expect(await read(), prior);
      expect(find.text('雨后'), findsOneWidget);
      expect(find.text('水位'), findsNothing);
      await tap(category);
      await waitFor(find.text(l10n.editor.noCategory));
      await tap(find.text(l10n.editor.noCategory));
      await tap(save);
      await waitFor(more);
      final after = await read();
      expect(
        after,
        prior.copyWith(
          categoryId: null,
          tags: ['雨后'],
          lastModified: after.lastModified,
        ),
      );
      expect(after.id, before.id);
      expect(after.content, before.content);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('DN-164 rebuild updates the active filtered diary search', (
    tester,
  ) async {
    MoodiaryKVs.searchIndexBackfilled.set(false);
    final year = DateTime.now().year;
    final doc = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: '苹果 观察')]),
    );
    final content = DailyNotesDocumentEnvelope.encode(doc);
    doc.dispose();
    Diary entry(String title, int year) => Diary.create(
      title: title,
      content: content,
      contentText: '苹果 观察',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: .tiptap,
    ).copyWith(time: DateTime(year, 1, 1));
    final missing = entry('果园笔记', year);
    final excluded = entry('去年笔记', year - 1);
    final recent = entry('采摘计划', year);
    await tester.runAsync(() async {
      await diaries.insertDiaries([missing, excluded], index: .skip);
      // Simulate pre-backfill rows in this in-memory FTS index only.
      await database.customStatement(
        "INSERT INTO diary_fts(diary_fts) VALUES('delete-all')",
      );
      await diaries.insertDiaries([recent], index: .skip);
    });
    await mount(tester);
    Future<void> waitUntil(bool Function() ready) async {
      for (var i = 0; i < 70 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ready(), isTrue);
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(Finder target) async {
      await waitUntil(() => target.evaluate().isNotEmpty);
      expect(target, findsOneWidget);
    }

    final labels = l10n.diary;
    final search = find.byTooltip(labels.search);
    expect(
      tester.getCenter(find.byTooltip('常用日记与长期记录')).dx,
      lessThan(tester.getCenter(search).dx),
    );
    await tester.tap(search);
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.rangeAll));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.rangeThisYear).hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '苹果');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await waitFor(find.text(labels.searchResult(count: 1)));
    Finder result(Diary diary) => find.text(diary.title, findRichText: true);
    expect(result(recent), findsOneWidget);
    expect(result(missing), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, labels.searchReindex));
    await waitUntil(() => MoodiaryKVs.searchIndexBackfilled.get() == true);
    final hits = await tester.runAsync(
      () => diaries.searchDiaries(query: '苹果', start: DateTime(year)),
    );
    expect(
      hits!.map((hit) => hit.diary.id),
      unorderedEquals([recent.id, missing.id]),
    );
    final count = find.text(labels.searchResult(count: 2));
    await waitFor(count);
    expect(find.text(labels.searchReindexHint), findsNothing);
    expect(find.text(labels.rangeThisYear), findsOneWidget);
    expect(result(recent), findsOneWidget);
    expect(result(excluded), findsNothing);
    await tester.tap(result(missing));
    final page = find.byType(RichDiaryPage);
    await waitFor(page);
    expect(tester.widget<RichDiaryPage>(page).diary?.id, missing.id);
    await tester.tap(find.byTooltip(l10n.common.close));
    await tester.pumpAndSettle();
    await waitFor(count);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '苹果',
    );
    expect(result(missing), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('diary search drops a saved non-match and keeps its date filter', (
    tester,
  ) async {
    MoodiaryKVs.searchIndexBackfilled.set(true);
    final year = DateTime.now().year;
    final doc = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: '今日记录')]),
    );
    final content = DailyNotesDocumentEnvelope.encode(doc);
    doc.dispose();
    Diary entry(String title, int year) => Diary.create(
      title: title,
      content: content,
      contentText: '今日记录',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: .tiptap,
    ).copyWith(time: DateTime(year, 1, 1));
    final edited = entry('苹果 采购', year);
    final other = entry('苹果 种植', year);
    final older = entry('苹果 去年', year - 1);
    await tester.runAsync(
      () => diaries.insertDiaries([edited, other, older], index: .skip),
    );
    await mount(tester);
    Future<void> waitFor(Finder target) async {
      for (var i = 0; i < 70 && target.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(target, findsOneWidget);
      await tester.pumpAndSettle();
    }

    final labels = l10n.diary;
    await tester.tap(find.byTooltip(labels.search));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.rangeAll));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.rangeThisYear).hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '苹果');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await waitFor(find.text(labels.searchResult(count: 2)));
    Finder result(Diary diary) => find.text(diary.title, findRichText: true);
    expect(result(other), findsOneWidget);
    expect(result(older), findsNothing);
    await tester.tap(result(edited));
    final page = find.byType(RichDiaryPage);
    await waitFor(page);
    expect(tester.widget<RichDiaryPage>(page).diary?.id, edited.id);
    await tester.tap(find.byTooltip(l10n.dailynotes.unlockEditing));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('diary-document-header')),
        matching: find.byType(TextField),
      ),
      '香蕉 采购',
    );
    await tester.pump(const Duration(milliseconds: 600));
    await waitFor(find.byTooltip(l10n.dailynotes.savedLocally));
    final hits = await tester.runAsync(
      () => diaries.searchDiaries(query: '苹果', start: DateTime(year)),
    );
    expect(hits!.map((hit) => hit.diary.id), [other.id]);
    await tester.tap(find.byTooltip(l10n.common.close));
    await tester.pumpAndSettle();
    await waitFor(find.text(labels.searchResult(count: 1)));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '苹果');
    expect(find.text(labels.rangeThisYear), findsOneWidget);
    expect(result(edited), findsNothing);
    expect(result(older), findsNothing);
    await tester.tap(result(other));
    await waitFor(page);
    expect(tester.widget<RichDiaryPage>(page).diary?.id, other.id);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'DN-154 retry local open before switching tabs and creating a dated task',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final note = await seed.saveNote(title: '已有笔记', body: '保留原记录');
      final pending = seed.pendingOperationCount;
      seed.dispose();
      // Fail only the local store's open transaction on this in-memory DB.
      await database.customStatement(
        'CREATE TEMP TRIGGER unavailable_store BEFORE INSERT ON dn_metadata '
        "WHEN NEW.key = 'schema_version' BEGIN SELECT RAISE(ABORT, 'busy'); END",
      );
      await mount(tester);
      final t = l10n.dailynotes;
      final retry = find.widgetWithText(TextButton, t.retry);
      expect(find.text(t.storeOpenFailed), findsOneWidget);
      expect(find.byType(MNavBar), findsNothing);
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.text(t.storeOpenFailed), findsOneWidget);
      expect(find.byType(MNavBar), findsNothing);
      expect(retry.hitTestable(), findsOneWidget);

      await database.customStatement('DROP TRIGGER unavailable_store');
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.text(t.storeOpenFailed), findsNothing);
      expect(
        navItem(find.byTooltip(l10n.app.homePageAddDiaryButton)),
        findsOneWidget,
      );
      await tapTab(tester, t.todosTitle, 1);
      final now = DateTime.now();
      final day = now.day == 15 ? 14 : 15;
      final selected = DateTime(now.year, now.month, day);
      final chooser = find.byTooltip(t.chooseDate);
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text(day.toString()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tapTab(tester, t.notesTitle, 2);
      expect(find.text(note.title), findsOneWidget);
      expect(navItem(find.byTooltip(t.create)), findsOneWidget);
      await tapTab(tester, t.todosTitle, 1);
      await tapAction(tester, t.addTask);
      final editor = find.byType(DailyNotesTodoEditorPage);
      final page = tester.widget<DailyNotesTodoEditorPage>(editor);
      expect(page.task, isNull);
      expect(page.initialDueDate, selected);
      expect(page.store.pendingOperationCount, pending);
      const title = '恢复后新建待办';
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(TextField)).first,
        title,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.widgetWithText(TextButton, t.save),
        ),
      );
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, 1);
      final saved = page.store.tasks.single;
      expect(saved.title, title);
      expect(taskCalendarDay(saved.dueAt!), selected);
      expect(page.store.notes.single.id, note.id);
      expect(page.store.pendingOperationCount, pending + 1);
      await tester.tap(find.text(title).hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<DailyNotesTodoEditorPage>(editor).task?.id,
        saved.id,
      );
      await backToTab(tester, 1, t.addTask);
    },
  );

  testWidgets('bottom todo action opens a new task for the selected day', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.dailynotes.addTask;
    await tapTab(tester, l10n.dailynotes.todosTitle, 1);
    expect(find.byKey(const ValueKey('todo-upcoming-shortcut')), findsNothing);
    final today = DateTime.now();
    final day = today.day == 15 ? 14 : 15;
    final chosenDay = DateTime(today.year, today.month, day);
    await tester.tap(find.byTooltip(l10n.dailynotes.chooseDate));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarDatePicker),
        matching: find.text(day.toString()),
      ),
    );
    await tester.pumpAndSettle();
    await tapAction(tester, action);
    final page = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(page.task, isNull);
    expect(page.initialDueDate, taskCalendarDay(chosenDay));
    expect(page.store.tasks, isEmpty);
    await backToTab(tester, 1, action, useToolbar: true);
    expect(page.store.tasks, isEmpty);
  });

  testWidgets('bottom todo saves one visible task on the selected day', (
    tester,
  ) async {
    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);

    final today = DateTime.now();
    final day = today.day == 15 ? 14 : 15;
    final chosenDay = DateTime(today.year, today.month, day);
    final chooser = find.byTooltip(text.chooseDate);
    Future<void> selectChosenDay() async {
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CalendarDatePicker),
          matching: find.text(day.toString()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(chooser);
      await tester.pumpAndSettle();
    }

    await selectChosenDay();

    await tapAction(tester, text.addTask);
    final editor = find.byType(DailyNotesTodoEditorPage);
    expect(editor, findsOneWidget);
    final page = tester.widget<DailyNotesTodoEditorPage>(editor);
    expect(page.task, isNull);
    expect(page.initialDueDate, taskCalendarDay(chosenDay));
    expect(page.store.tasks, isEmpty);

    const title = 'R11 synthetic alternate-day todo';
    await tester.enterText(
      find.descendant(of: editor, matching: find.byType(TextField)).first,
      title,
    );
    final editorAppBar = find.descendant(
      of: editor,
      matching: find.byType(AppBar),
    );
    final save = find.descendant(
      of: editorAppBar,
      matching: find.widgetWithText(TextButton, text.save),
    );
    expect(save, findsOneWidget);
    await tester.tap(save);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(editor, findsNothing);
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, 1);
    expect(navItem(find.byTooltip(text.addTask)), findsOneWidget);
    final chosenDateLabel = MaterialLocalizations.of(tester.element(chooser))
        .formatFullDate(chosenDay);
    expect(find.text(chosenDateLabel), findsOneWidget);
    final savedTask = find.text(title).hitTestable();
    expect(savedTask, findsOneWidget);
    expect(page.store.tasks, hasLength(1));
    final task = page.store.tasks.single;
    expect(task.title, title);
    expect(taskCalendarDay(task.dueAt!), taskCalendarDay(chosenDay));
    expect(page.store.pendingOperationCount, 1);

    // The Today tab may show an overdue shortcut, but never the task tile
    // for this non-today date. Revisiting the date shows the same task.
    final id = task.id;
    await tester.tap(find.widgetWithText(TextButton, text.today));
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
    await selectChosenDay();
    expect(find.text(chosenDateLabel), findsOneWidget);
    expect(savedTask, findsOneWidget);
    expect(page.store.tasks.single.id, id);
    expect(page.store.pendingOperationCount, 1);
    await expectTabAndUnmount(tester, 1, text.addTask);
  });


  testWidgets(
    'DN-172 all folders returns from deep search to the actual parent',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final north = await seed.createFolder('北线');
      final parent = await seed.createFolder('资料', parentId: north.id);
      final branch = await seed.createFolder('采集', parentId: parent.id);
      await seed.createFolder('照片', parentId: branch.id);
      final south = await seed.createFolder('南线');
      final other = await seed.createFolder('资料', parentId: south.id);
      final original = await seed.saveNote(
        title: '样本',
        body: '北线观察',
        folderId: parent.id,
      );
      await seed.saveNote(
        title: original.title,
        body: '南线观察',
        folderId: other.id,
      );
      final pending = seed.pendingOperationCount;
      seed.dispose();

      await mount(tester, size: const Size(390, 900));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      expect(find.byType(ActionChip), findsNWidgets(4));
      await tap(find.text(t.allFolders));
      for (final folder in [north, parent, branch]) {
        await tap(
          find
              .descendant(
                of: find.byKey(ValueKey(folder.id)),
                matching: find.byIcon(LucideIcons.chevronDown),
              )
              .first,
        );
      }
      await tap(find.text(t.enterFolderBranch));
      expect(
        find.byKey(ValueKey('current-folder-${branch.id}')),
        findsOneWidget,
      );
      await tap(find.byTooltip(t.searchFolders));
      await tester.enterText(find.byType(TextField), '资料');
      await tester.pumpAndSettle();
      expect(find.text('${t.folderTree} / 南线 / 资料'), findsOneWidget);
      expect(find.text('${t.folderTree} / 北线 / 资料'), findsOneWidget);

      await tap(find.byType(BackButton));
      final current = find.byKey(ValueKey('current-folder-${parent.id}'));
      expect(current.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: current, matching: find.text('北线 / 资料')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('folder-search-${other.id}')), findsNothing);
      await tap(
        find.descendant(of: current, matching: find.text(t.viewFolderNotes)),
      );

      final card = find.byType(DailyNoteCard);
      expect(
        tester.widgetList<DailyNoteCard>(card).single.note.id,
        original.id,
      );
      final top = tester.getTopLeft(card).dy;
      await tap(card);
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, original.id);
      expect(editor.note!.folderId, parent.id);
      expect(editor.note!.body, original.body);
      expect(editor.store.pendingOperationCount, pending);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(
        tester.widgetList<DailyNoteCard>(card).single.note.id,
        original.id,
      );
      expect(tester.getTopLeft(card).dy, closeTo(top, 1));
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets(
    'DN-071/077 folder, tag results and topic keep independent places',
    (tester) async {
      var tick = 0;
      final seed = DailyNotesStore(
        database,
        clock: () => DateTime.utc(2026, 6, 1, 12, tick++),
      );
      await seed.open();
      final east = await seed.createFolder('东岸');
      final west = await seed.createFolder('西岸');
      final topic = await seed.createTopic('沿岸调查');
      final linked = await seed.saveNote(
        title: '观察笔记',
        body: '西岸样本',
        folderId: west.id,
      );
      await seed.linkNote(linked.id, topic.id);
      final entries = <DailyNote>[];
      for (var i = 0; i < 18; i++) {
        final note = await seed.saveNote(
          title: linked.title,
          body: '东岸样本 $i',
          folderId: east.id,
          tags: i.isEven ? ['潮汐'] : [],
        );
        entries.add(note);
        await seed.linkNote(note.id, topic.id);
      }
      final pending = seed.pendingOperationCount;
      seed.dispose();
      await mount(tester, size: const Size(360, 740));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      final ordinary = find.widgetWithText(Tab, t.ordinaryNotes);
      final knowledge = find.widgetWithText(Tab, t.knowledgeBase);
      Finder card(DailyNote n) => find.byWidgetPredicate(
        (w) => w is DailyNoteCard && w.note.id == n.id,
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<double> readAt(DailyNote n) async {
        final list = find
            .ancestor(
              of: find.byType(DailyNoteCard).hitTestable().first,
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        await tester.scrollUntilVisible(card(n), 260, scrollable: list);
        await tester.pumpAndSettle();
        expect(card(n).hitTestable(), findsOneWidget);
        return tester.getTopLeft(card(n)).dy;
      }

      Future<void> openAt(DailyNote n, double y) async {
        expect(card(n).hitTestable(), findsOneWidget, reason: n.body);
        expect(tester.getTopLeft(card(n)).dy, closeTo(y, 1));
        await tap(card(n));
        final editor = tester.widget<RichNoteEditorPage>(
          find.byType(RichNoteEditorPage),
        );
        expect(editor.note!.id, n.id);
        expect(editor.note!.folderId, n.folderId);
        expect(editor.note!.body, n.body);
        expect(editor.store.pendingOperationCount, pending);
        await tap(find.byIcon(LucideIcons.arrowLeft));
        expect(card(n).hitTestable(), findsOneWidget);
      }

      expect(find.byType(TextField), findsNothing);
      await tap(find.widgetWithText(ActionChip, east.name));
      expect(find.text(t.allNotes), findsOneWidget);
      final folderY = await readAt(entries[5]);
      await tap(knowledge);
      await tap(find.widgetWithText(ListTile, topic.title));
      final topicY = await readAt(linked);
      await tap(ordinary);
      await openAt(entries[5], folderY);
      await tap(find.byTooltip(t.searchNotes));
      await tester.enterText(find.byType(TextField), '#潮汐');
      await tester.pumpAndSettle();
      expect(card(entries.last), findsNothing);
      expect(card(entries[16]).hitTestable(), findsOneWidget);
      final searchY = await readAt(entries.first);
      await tap(knowledge);
      expect(find.byTooltip(t.closeNotesSearch), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      await openAt(linked, topicY);
      await tap(ordinary);
      expect(find.byTooltip(t.closeNotesSearch), findsOneWidget);
      expect(
        tester
            .widgetList<DailyNoteCard>(find.byType(DailyNoteCard).hitTestable())
            .every((card) => card.note.tags.contains('潮汐')),
        isTrue,
      );
      await openAt(entries.first, searchY);
      await tap(find.byTooltip(t.closeNotesSearch));
      expect(find.byType(TextField), findsNothing);
      await openAt(entries[5], folderY);
      await tap(find.byTooltip(t.searchNotes));
      final field = find.byType(TextField).hitTestable();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('DN-197 narrow locked note shows both ends of the title', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final note = await seed.saveNote(title: '春季海鸟观察笔记东岸', body: '合成笔记正文');
    final pending = seed.pendingOperationCount;
    seed.dispose();
    await mount(tester, size: const Size(320, 680));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    final card = find.byKey(ValueKey(note.id));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(card).dy;
    Future<void> tap(Finder item) async {
      await tester.tap(item.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(card);
    final title = find.descendant(
      of: find.byKey(const ValueKey('note-document-header')),
      matching: find.byType(TextField),
    );
    TextField field() => tester.widget<TextField>(title);
    void checkReading() {
      expect(field().readOnly, isTrue);
      expect(field().controller!.text, note.title);
      expect(find.byTooltip(t.savedLocally).hitTestable(), findsOneWidget);
      expect(find.byTooltip(t.unlockEditing).hitTestable(), findsOneWidget);
      final text = tester
          .state<EditableTextState>(
            find.descendant(of: title, matching: find.byType(EditableText)),
          )
          .renderEditable;
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: note.title.length),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.left, greaterThanOrEqualTo(-1));
        expect(box.right, lessThanOrEqualTo(text.size.width + 1));
        expect(box.bottom, lessThanOrEqualTo(text.size.height + 1));
      }
    }

    checkReading();
    final controller = field().controller;
    await tap(find.byTooltip(t.unlockEditing));
    expect(field().readOnly, isFalse);
    expect(field().maxLines, 1);
    expect(field().controller, same(controller));
    expect(tester.testTextInput.isVisible, isFalse);
    await tap(find.byTooltip(t.lockEditing));
    checkReading();
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.store.notes.single.storageRevision, note.storageRevision);
    expect(editor.store.pendingOperationCount, pending);
    await tap(find.byIcon(LucideIcons.arrowLeft));
    expect(tester.getTopLeft(card).dy, closeTo(y, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DN-171 narrow recent cards keep their identity on return', (
    tester,
  ) async {
    var tick = 0;
    final seed = DailyNotesStore(
      database,
      clock: () => DateTime(2026, 6, 17, 12, tick++),
    );
    await seed.open();
    final folder = await seed.createFolder('东岸');
    const title = '沿岸采样记录';
    await seed.saveNote(title: title, body: '另一份原文');
    final target = await seed.saveNote(
      title: title,
      body: '贝壳样本\n现场记录',
      folderId: folder.id,
      tags: ['海', '沙', '滩', '岸'],
    );
    for (var i = 0; i < 8; i++) {
      await seed.saveNote(title: '其他记录 $i', body: '合成内容');
    }
    final pending = seed.pendingOperationCount;
    seed.dispose();
    await mount(tester, size: const Size(320, 680));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    final card = find.byKey(ValueKey(target.id));
    Finder inside(Finder child) => find.descendant(of: card, matching: child);
    final scrollable = find
        .descendant(
          of: find.widgetWithText(ListView, t.recentNotes),
          matching: find.byType(Scrollable),
        )
        .first;
    final list = find.byWidget(tester.widget<Scrollable>(scrollable));
    await tester.scrollUntilVisible(card, 200, scrollable: list);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(card), alignment: .25);
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(card).dy;
    final heading = inside(find.text(title));
    for (final text in [
      title,
      '06/17',
      folder.name,
      '贝壳样本 现场记录',
      '#海  #沙',
      '+2',
    ]) {
      final label = inside(find.text(text));
      expect(label.hitTestable(), findsOneWidget, reason: text);
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
        reason: text,
      );
    }
    expect(
      inside(find.byTooltip(t.viewFolderNotes)).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(heading);
    await tester.pumpAndSettle();
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.note!.id, target.id);
    expect(editor.note!.body, target.body);
    expect(editor.note!.folderId, folder.id);
    expect(editor.store.pendingOperationCount, pending);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card).dy, closeTo(y, 1));
    expect(heading.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'DN-039 recent notes open the exact folder behind a matching title',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final north = await seed.createFolder('北线');
      final target = await seed.createFolder('资料', parentId: north.id);
      final literal = await seed.createFolder('北线 / 资料');
      Future<DailyNote> create(String? folderId) => seed.saveNote(
        title: '沿线手记',
        body: '相同摘要',
        folderId: folderId,
      );
      final other = await create(literal.id);
      final entry = await create(target.id);
      final loose = await create(null);
      final pending = seed.pendingOperationCount;
      seed.dispose();
      await mount(tester, size: const Size(360, 800));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      Finder onCard(DailyNote note, Finder child) =>
          find.descendant(of: find.byKey(ValueKey(note.id)), matching: child);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.text(t.recentNotes), findsOneWidget);
      expect(onCard(entry, find.text('北线 / 资料')), findsOneWidget);
      expect(onCard(other, find.text('「北线 / 资料」')), findsOneWidget);
      expect(onCard(loose, find.text(t.uncategorized)), findsOneWidget);
      expect(find.widgetWithText(ActionChip, '「北线 / 资料」'), findsOneWidget);
      for (final note in [entry, loose]) {
        await tap(onCard(note, find.byTooltip(t.viewFolderNotes)));
        final cards = tester.widgetList<DailyNoteCard>(
          find.byType(DailyNoteCard),
        );
        expect(
          find.text(note.id == entry.id ? '北线 / 资料' : t.uncategorized),
          findsOneWidget,
        );
        expect(cards.single.note.id, note.id);
        await tap(onCard(note, find.text(note.title)));
        final editor = tester.widget<RichNoteEditorPage>(
          find.byType(RichNoteEditorPage),
        );
        expect(editor.note!.id, note.id);
        expect(editor.note!.folderId, note.folderId);
        expect(editor.store.pendingOperationCount, pending);
        await tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
        await tap(find.text(t.allNotes));
        expect(find.text(t.recentNotes), findsOneWidget);
        expect(onCard(other, find.text('「北线 / 资料」')), findsOneWidget);
      }

      // Rename the parent after layout, before the old button gets its tap.
      final live = tester
          .widget<DailyNotesNotesPage>(find.byType(DailyNotesNotesPage))
          .store;
      final button = onCard(entry, find.byTooltip(t.viewFolderNotes));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await live.renameFolder(north.id, '南线');
      final afterRename = live.pendingOperationCount;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(t.promotedFolderUnavailable), findsOneWidget);
      expect(find.text(t.recentNotes), findsOneWidget);
      expect(onCard(entry, find.text('南线 / 资料')), findsOneWidget);
      expect(live.pendingOperationCount, afterRename);
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets('ordinary note search distinguishes matching titles by path', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createFolder('East');
    final west = await seed.createFolder('West');
    final first = await seed.saveNote(
      title: 'Inspection', body: 'Same result', folderId: east.id,
    );
    final second = await seed.saveNote(
      title: 'Inspection', body: 'Same result', folderId: west.id,
    );
    final distinct = await seed.saveNote(
      title: 'Inspection checklist', body: 'Unique', folderId: east.id,
    );
    final pending = seed.pendingOperationCount;
    seed.dispose();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, size: const Size(320, 800));
    await tapTab(tester, l10n.dailynotes.notesTitle, 2);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchNotes));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Inspection');
    await tester.pumpAndSettle();
    final unique = find.byKey(ValueKey(distinct.id));
    expect(
      find.descendant(of: unique, matching: find.text('East')),
      findsNothing,
    );
    for (final entry in [(first, 'East'), (second, 'West')]) {
      final (note, path) = entry;
      final card = find.byKey(ValueKey(note.id));
      await tester.ensureVisible(card);
      expect(find.descendant(of: card, matching: find.text(path)), findsOneWidget);
      await tester.tap(find.descendant(of: card, matching: find.text(path)));
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
      expect(editor.note!.id, note.id);
      expect(editor.store.pendingOperationCount, pending);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(RichNoteEditorPage), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('DN-106 choosing a folder leaves global note search, cancelling keeps it', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    Future<DailyNote> addNote(String name) async {
      final parent = await seed.createFolder(name);
      final folder = await seed.createFolder('Logs', parentId: parent.id);
      return seed.saveNote(
        title: 'Inspection',
        body: 'Same text',
        tags: [name],
        folderId: folder.id,
      );
    }

    final east = await addNote('East');
    final west = await addNote('West');
    final pending = seed.pendingOperationCount;
    seed.dispose();
    await mount(tester, size: const Size(360, 800));
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(t.searchNotes));
    await tester.enterText(find.byType(TextField), '#East');
    await tester.pumpAndSettle();
    final cards = find.byType(DailyNoteCard);
    String visibleId() => tester.widgetList<DailyNoteCard>(cards).single.note.id;
    expect(visibleId(), east.id);

    await tap(find.byTooltip(t.folderTree));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '#East');
    expect(visibleId(), east.id);

    await tap(find.byTooltip(t.folderTree));
    await tap(find.byTooltip(t.searchFolders));
    await tester.enterText(find.byType(TextField), 'Logs');
    await tester.pumpAndSettle();
    expect(find.textContaining('East / Logs'), findsOneWidget);
    await tap(find.textContaining('West / Logs'));
    expect(visibleId(), west.id);
    expect(find.byTooltip(t.searchNotes), findsOneWidget);
    await tap(find.widgetWithText(DailyNoteCard, 'Inspection'));
    final editor = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(editor.note!.id, west.id);
    expect(editor.note!.folderId, west.folderId);
    expect(editor.store.pendingOperationCount, pending);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    await tester.pumpAndSettle();
    expect(visibleId(), west.id);
    await tap(find.byTooltip(t.searchNotes));
    await tester.enterText(find.byType(TextField), '#East');
    await tester.pumpAndSettle();
    expect(visibleId(), east.id);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip(t.searchNotes), findsOneWidget);
    expect(visibleId(), west.id);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(t.recentNotes), findsOneWidget);
    expect(tester.widgetList<DailyNoteCard>(cards).map((c) => c.note.id),
        unorderedEquals([east.id, west.id]));
    expect(editor.store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-085 DN-088 open the promoted folder by ID from the removal result',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final root = await seed.createFolder('项目');
      final removed = await seed.createFolder('旧目录', parentId: root.id);
      final existing = await seed.createFolder('资料', parentId: root.id);
      final promoted = await seed.createFolder('资料', parentId: removed.id);
      final other = await seed.createFolder('图纸', parentId: removed.id);
      final nested = await seed.createFolder('现场', parentId: promoted.id);
      final direct = await seed.saveNote(
        title: '概览',
        body: '转入上一级',
        folderId: removed.id,
      );
      final original = await seed.saveNote(
        title: '记录',
        body: '原件',
        folderId: promoted.id,
      );
      final sibling = await seed.saveNote(
        title: '记录',
        body: '另一份',
        folderId: existing.id,
      );
      seed.dispose();

      await mount(tester, size: const Size(360, 740));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      final store = tester
          .widget<DailyNotesNotesPage>(find.byType(DailyNotesNotesPage))
          .store;
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(t.folderTree));
      await tap(find.byTooltip(t.searchFolders));
      await tester.enterText(find.byType(TextField), '旧目录');
      await tester.pumpAndSettle();
      await tap(
        find.descendant(
          of: find.byKey(ValueKey('folder-search-${removed.id}')),
          matching: find.byTooltip(t.folderMore),
        ),
      );
      await tap(find.text(t.delete));
      expect(
        find.text(t.removeFolderTitle(name: removed.name)),
        findsOneWidget,
      );
      await tap(find.widgetWithText(TextButton, t.delete));

      DailyFolder current(DailyFolder f) =>
          store.folders.singleWhere((item) => item.id == f.id);
      DailyNote note(DailyNote n) =>
          store.notes.singleWhere((item) => item.id == n.id);
      expect(store.folders.any((item) => item.id == removed.id), isFalse);
      final renamed = current(promoted);
      expect(renamed.parentId, root.id);
      expect(renamed.name, isNot(existing.name));
      expect(current(existing).name, existing.name);
      expect(current(nested).parentId, promoted.id);
      expect(note(direct).folderId, root.id);
      expect(note(direct).body, direct.body);
      expect(note(sibling).folderId, existing.id);
      expect(note(sibling).body, sibling.body);
      final pending = store.pendingOperationCount;
      final result = find.byKey(ValueKey('promoted-folder-${promoted.id}'));
      expect(result, findsOneWidget);
      expect(
        find.descendant(
          of: result,
          matching: find.text('项目 / ${renamed.name}'),
        ),
        findsOneWidget,
      );
      expect(find.text('原名“资料”'), findsOneWidget);
      expect(find.text('项目 / 图纸'), findsOneWidget);
      expect(current(other).parentId, root.id);
      expect(
        find.byKey(ValueKey('promoted-folder-${nested.id}')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('promoted-folder-${existing.id}')),
        findsNothing,
      );
      await tap(result);
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        original.id,
      );
      await tap(find.widgetWithText(DailyNoteCard, original.title));
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, original.id);
      expect(editor.note!.folderId, promoted.id);
      expect(editor.note!.body, original.body);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(store.pendingOperationCount, pending);
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets('frequent folders distinguish matching names by path', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    for (final name in ['East', 'West']) {
      final parent = await seed.createFolder(name);
      final child = await seed.createFolder('Logs', parentId: parent.id);
      await seed.saveNote(title: '$name note', body: 'x', folderId: child.id);
    }
    seed.dispose();
    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tapTab(tester, l10n.dailynotes.notesTitle, 2);
    for (final name in ['East', 'West']) {
      expect(find.widgetWithText(ActionChip, name), findsOneWidget);
      final chip = find.widgetWithText(ActionChip, '$name / Logs');
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.text('$name note'), findsOneWidget);
      expect(find.text(name == 'East' ? 'West note' : 'East note'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'DN-327 open one list from categories and explicitly create in it',
    (tester) async {
      const list = '本月采购';
      const title = '整理清单';
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final source = await reader.saveTask(title: '核对库存', listName: list);
      final other = await reader.saveTask(title: title, listName: '其他');
      final pending = reader.pendingOperationCount;
      await mount(tester, size: const Size(360, 800));
      final nav = l10n.dailynotesNavigation;
      final t = l10n.dailynotes;
      final editor = find.byType(DailyNotesTodoEditorPage);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.categories));
      await tap(find.text(nav.manageTaskLists));
      await tap(find.text(list));
      final open = find.byKey(const ValueKey(('open-task-list', list)));
      await tap(open);
      expect(find.text(source.title), findsOneWidget);
      expect(find.text(title), findsNothing);
      await tap(find.text(t.newTodo));
      expect(find.text(list), findsOneWidget);
      await back();
      expect(editor, findsNothing);
      final today = taskCalendarDay(reader.taskNow);
      await tap(find.text(t.newTodo));
      await tester.enterText(find.byType(TextField).first, title);
      final store = tester.widget<DailyNotesTodoEditorPage>(editor).store;
      expect(store.pendingOperationCount, pending);
      await tap(find.widgetWithText(TextButton, t.save));
      expect(find.text(title), findsOneWidget);
      await reader.refresh();
      final saved = reader.tasks.singleWhere(
        (task) => task.title == title && task.listName == list,
      );
      expect(saved.dueAt, today);
      expect(saved.reminder, isNull);
      expect(reader.pendingOperationCount, pending + 1);
      expect(reader.tasks, hasLength(3));
      for (final original in [source, other]) {
        expect(
          reader.tasks.singleWhere((t) => t.id == original.id).toJson(),
          original.toJson(),
        );
      }
      await back();
      expect(find.text(source.title), findsOneWidget);
      expect(find.text('${t.todosTitle} · 2'), findsOneWidget);
      await tap(open);
      await tap(find.text(title));
      expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, saved.id);
      await back();
      await back();
      await back();
      expect(find.text(nav.categories), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('DN-327 narrow drawer categories show names and list totals', (
    tester,
  ) async {
    const name = '秋季户外观察记录分类';
    final category = Category.create(categoryName: name);
    await tester.runAsync(() async {
      await getIt<CategoryRepository>().insertACategory(category);
    });
    final seed = DailyNotesStore(database);
    await seed.open();
    const list = '周末出发前需要准备的材料';
    final task = await seed.saveTask(title: '整理观测资料', listName: list);
    await seed.saveTask(title: '准备电池', listName: list);
    await seed.saveTask(title: '洗衣服', listName: '家务');
    seed.dispose();
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotesNavigation;
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(t.categories));
    await tap(find.text(t.manageDiaryCategories));
    for (var i = 0; i < 40 && find.text(name).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pumpAndSettle();
    }
    final clipped = tester
        .renderObject<RenderParagraph>(find.text(name))
        .didExceedMaxLines;
    expect(find.byTooltip(l10n.common.more).hitTestable(), findsWidgets);
    await back();
    await tap(find.text(t.manageTaskLists));
    final count = find.text('${l10n.dailynotes.todosTitle} · 2');
    final visible = count.hitTestable().evaluate().length;
    await tap(find.text(list));
    await tap(find.text(task.title));
    expect(
      tester
          .widget<DailyNotesTodoEditorPage>(
            find.byType(DailyNotesTodoEditorPage),
          )
          .task!
          .id,
      task.id,
    );
    await back();
    expect(find.text(task.title).hitTestable(), findsOneWidget);
    await back();
    expect(find.text(t.categories), findsOneWidget);
    expect((clipped, visible), (false, 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('DN-170 narrow task views retain list count and edit controls', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    const listName = '暑期旅行出发前准备事项';
    final today = taskCalendarDay(DateTime.now());
    final tasks = <DailyTask>[];
    for (var i = 0; i < 12; i++) {
      tasks.add(
        await seed.saveTask(title: '准备材料$i', listName: listName, dueAt: today),
      );
    }
    seed.dispose();
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    final chip = find.byKey(const ValueKey(listName)).hitTestable();
    expect(chip, findsOneWidget);
    bool clipped(Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      debugPrint(
        '${paragraph.text.toPlainText()} width=${paragraph.size.width} clipped=${paragraph.didExceedMaxLines}',
      );
      return paragraph.didExceedMaxLines;
    }

    final countClipped = clipped(
      find.descendant(of: chip, matching: find.textContaining('12')),
    );
    await tester.tap(chip);
    await tester.pumpAndSettle();
    final listTitleClipped = clipped(find.text(listName));
    final firstTitle = tester
        .widget<Text>(find.textContaining('准备材料').hitTestable().first)
        .data!;
    final first = tasks.singleWhere((task) => task.title == firstTitle);
    await tester.tap(find.text(firstTitle));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DailyNotesTodoEditorPage>(
            find.byType(DailyNotesTodoEditorPage),
          )
          .task!
          .id,
      first.id,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(listName), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final target = tasks[6];
    for (final index in [0, 1]) {
      if (index == 1) {
        await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
        await tester.pumpAndSettle();
      }
      final row = find.text(target.title);
      await Scrollable.ensureVisible(tester.element(row), alignment: .4);
      await tester.pumpAndSettle();
      final y = tester.getTopLeft(row).dy;
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      final editor = tester.widget<DailyNotesTodoEditorPage>(
        find.byType(DailyNotesTodoEditorPage),
      );
      expect(editor.task!.id, target.id);
      expect(find.text(t.save).hitTestable(), findsOneWidget);
      final titleClipped = clipped(find.text(t.editTodo));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
        index,
      );
      expect(tester.getTopLeft(row).dy, closeTo(y, 1));
      expect(titleClipped, isFalse);
    }
    expect(countClipped, isFalse);
    expect(listTitleClipped, isFalse);
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets(
    'DN-054 and DN-169 open a named list from Today and follow a moved task',
    (tester) async {
      const from = '行前准备';
      const to = '工作';
      const title = '检查清单';
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final today = taskCalendarDay(DateTime.now());
      DateTime day(int n) => DateTime(today.year, today.month, today.day + n);
      final target = await reader.saveTask(
        title: title,
        listName: from,
        dueAt: day(2),
      );
      final other = await reader.saveTask(
        title: title,
        listName: to,
        dueAt: day(1),
      );
      final pending = reader.pendingOperationCount;
      await mount(tester, size: const Size(360, 800));
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(TabBar)),
      );
      final originalDate = dates.formatShortDate(target.dueAt!);
      final otherDate = dates.formatShortDate(other.dueAt!);
      final editor = find.byType(DailyNotesTodoEditorPage);
      Finder shortcut(String name, int count) => find.descendant(
        of: find.widgetWithText(ActionChip, name),
        matching: find.text(' · $count'),
      );
      Future<void> tap(Finder finder) async {
        expect(finder, findsOneWidget);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      // Neither task is on today's agenda. Go straight to one existing list.
      expect(find.text(title), findsNothing);
      expect(
        find.byKey(const ValueKey('todo-upcoming-shortcut')),
        findsOneWidget,
      );
      await tap(shortcut(from, 1));
      expect(find.text(from), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      expect(find.text(otherDate), findsNothing);
      await tap(find.text(originalDate));
      final opened = tester.widget<DailyNotesTodoEditorPage>(editor);
      expect(opened.task!.id, target.id);
      expect(opened.store.pendingOperationCount, pending);
      await tap(find.byKey(const ValueKey('todo-list-membership')));
      await tap(find.byKey(const ValueKey(('todo-list-choice', to))));
      await tap(find.widgetWithText(TextButton, t.save));

      // Moving the last task must not show the other list under the old name.
      expect(find.text(from), findsOneWidget);
      expect(find.text(t.noTodos), findsOneWidget);
      expect(find.text(title), findsNothing);
      await back();
      expect(shortcut(from, 1), findsNothing);
      await tap(shortcut(to, 2));
      expect(find.text(title), findsNWidgets(2));
      expect(find.text(otherDate), findsOneWidget);
      await tap(find.text(originalDate));
      final moved = tester.widget<DailyNotesTodoEditorPage>(editor).task!;
      expect((moved.id, moved.listName), (target.id, to));
      await back();
      await back();

      await tap(find.widgetWithText(Tab, t.groupedTodos));
      expect(find.text(title), findsNWidgets(2));
      await tap(find.text(originalDate));
      expect(
        tester.widget<DailyNotesTodoEditorPage>(editor).task!.id,
        target.id,
      );
      await back();
      await reader.refresh();
      expect(reader.tasks, hasLength(2));
      expect(reader.pendingOperationCount, pending + 1);
      expect(
        reader.tasks.singleWhere((task) => task.id == other.id).toJson(),
        other.toJson(),
      );
      final saved = reader.tasks.singleWhere((task) => task.id == target.id);
      expect((saved.title, saved.listName, saved.dueAt), (title, to, day(2)));
      await expectTabAndUnmount(tester, 1, t.addTask);
    },
  );

  testWidgets('today opens only unfinished tasks in the next seven days', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final today = taskCalendarDay(DateTime.now());
    DateTime day(int offset) =>
        DateTime(today.year, today.month, today.day + offset);
    for (final offset in [-1, 0, 1, 8]) {
      await seed.saveTask(title: 'Day $offset', dueAt: day(offset));
    }
    await seed.saveTask(title: 'Done', dueAt: day(2), completed: true);
    await seed.saveTask(title: 'Undated');
    final target = await seed.saveTask(title: 'Day 7', dueAt: day(7));
    final pending = seed.pendingOperationCount;
    seed.dispose();

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, size: const Size(320, 1000));
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    final shortcut = find.byKey(const ValueKey('todo-upcoming-shortcut'));
    final count = find.text('${t.nextSevenDays} · 2');
    expect(count.hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('todo-overdue-shortcut')), findsOneWidget);
    expect(find.text('Day 0'), findsOneWidget);
    expect(find.text('Undated'), findsOneWidget);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.text('Day 1'), findsOneWidget);
    for (final title in ['Day -1', 'Day 0', 'Day 8', 'Done', 'Undated']) {
      expect(find.text(title), findsNothing);
    }
    expect(find.byType(Checkbox), findsNothing);
    await tester.tap(find.text('Day 7').hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(editor.task!.id, target.id);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byType(BackButton).hitTestable());
      await tester.pumpAndSettle();
    }
    expect(count.hitTestable(), findsOneWidget);
    expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
    await tester.tap(find.byTooltip(t.chooseDate));
    await tester.pumpAndSettle();
    final picker = find.byType(CalendarDatePicker);
    expect(tester.widget<CalendarDatePicker>(picker).initialDate, today);
    final other = today.day == 10 ? 11 : 10;
    final date = find.descendant(of: picker, matching: find.text('$other'));
    await tester.ensureVisible(date);
    await tester.pumpAndSettle();
    await tester.tap(date.hitTestable());
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    expect(editor.store.pendingOperationCount, pending);
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('DN-054/055 upcoming opens the right list to disable a reminder', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    addTearDown(seed.dispose);
    await seed.open();
    final now = seed.taskNow;
    final due = DateTime(now.year, now.month, now.day + 3, 15, 30);
    final reminder = (day: DateTime(due.year, due.month, due.day - 1), hour: 9, minute: 5);
    final tasks = [
      for (final name in ['Work', 'Home'])
        await seed.saveTask(
          title: 'Review',
          listName: name,
          dueAt: due,
          reminder: reminder,
          createOrdinary: true,
        ),
    ];
    final pending = seed.pendingOperationCount;
    await mount(tester, size: const Size(320, 850));
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    final shortcut = find.byKey(const ValueKey('todo-upcoming-shortcut'));
    await tap(shortcut);
    expect(find.text('Review'), findsNWidgets(2));
    for (final task in tasks) {
      expect(find.text(task.listName), findsOneWidget);
    }
    final editor = find.byType(DailyNotesTodoEditorPage);
    final toggle = find.byKey(const ValueKey('todo-reminder'));
    await tap(find.text(tasks.last.listName));
    expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, tasks.last.id);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tap(toggle);
    await tap(find.widgetWithText(TextButton, t.save));
    await seed.refresh();
    expect(seed.tasks.singleWhere((e) => e.id == tasks.first.id).reminder, reminder);
    expect(seed.tasks.singleWhere((e) => e.id == tasks.last.id).reminder, isNull);
    expect(seed.pendingOperationCount, pending + 1);
    await tap(find.text(tasks.last.listName));
    final reopened = tester.widget<DailyNotesTodoEditorPage>(editor).task!;
    expect(reopened.id, tasks.last.id);
    expect(reopened.dueAt, due);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('upcoming dates distinguish identical long task titles', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final now = DateTime.now();
    const title = 'Review the monthly project plan with the whole team';
    final tasks = [
      for (final offset in [1, 7])
        await seed.saveTask(
          title: title,
          body: 'Same details',
          dueAt: DateTime(now.year, now.month, now.day + offset),
        ),
    ];
    final pending = seed.pendingOperationCount;
    seed.dispose();

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, size: const Size(320, 1000));
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    final shortcut = find.byKey(const ValueKey('todo-upcoming-shortcut'));
    await tester.tap(shortcut.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(title), findsNWidgets(2));
    final dates = MaterialLocalizations.of(tester.element(find.text(title).first));
    final yearEnd = DateTime(2026, 12, 30);
    for (final date in [DateTime(2026, 12, 31), DateTime(2027, 1, 1)]) {
      expect(taskDateGroup(date, yearEnd), TaskDateGroup.nextSevenDays);
      final sameDayNextYear = DateTime(date.year + 1, date.month, date.day);
      expect(dates.formatShortDate(date), isNot(dates.formatShortDate(sameDayNextYear)));
    }
    for (final task in tasks) {
      final date = find.text(dates.formatShortDate(task.dueAt!));
      expect(date, findsOneWidget);
      await tester.ensureVisible(date);
      await tester.pumpAndSettle();
      await tester.tap(date.hitTestable());
      await tester.pumpAndSettle();
      final editor = tester.widget<DailyNotesTodoEditorPage>(
        find.byType(DailyNotesTodoEditorPage),
      );
      expect(editor.task!.id, task.id);
      await tester.tap(find.byType(BackButton).hitTestable());
      await tester.pumpAndSettle();
      expect(editor.store.pendingOperationCount, pending);
      expect(tester.takeException(), isNull);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('grouped todo creation uses today without replacing the selected day', (
    tester,
  ) async {
    await mount(tester, size: const Size(320, 800));
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);
    final now = DateTime.now();
    final day = now.day == 10 ? 9 : 10;
    final selected = DateTime(now.year, now.month, day);
    await tester.tap(find.byTooltip(text.chooseDate));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(CalendarDatePicker),
      matching: find.text(day.toString()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, text.groupedTodos));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDatePicker), findsNothing);
    await tapAction(tester, text.addTask);
    final grouped = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(grouped.task, isNull);
    expect(grouped.initialDueDate, taskCalendarDay(now));
    expect(grouped.initialDueDate, isNot(taskCalendarDay(selected)));
    expect(grouped.store.tasks, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, text.todayTodos));
    await tester.pumpAndSettle();
    await tapAction(tester, text.addTask);
    final today = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(today.initialDueDate, taskCalendarDay(selected));
    await backToTab(tester, 1, text.addTask, useToolbar: true);
    expect(today.store.tasks, isEmpty);
  });

  testWidgets(
    'existing todo may select a real list without writing until save',
    (tester) async {
      final seed = DailyNotesStore(database);
      final day = taskCalendarDay(DateTime.now());
      const from = 'Field work';
      const dest = 'Office / planning checklists and long follow-up notes';
      await seed.open();
      final target = await seed.saveTask(
        title: 'Move this task',
        body: 'Keep this body',
        listName: from,
        dueAt: day,
      );
      final untouched = await seed.saveTask(
        title: 'Other task',
        listName: dest,
        dueAt: day,
      );
      final pending = seed.pendingOperationCount;
      seed.dispose();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await mount(tester, size: const Size(320, 900));
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      final page = find.byType(DailyNotesTodoEditorPage);
      Future<void> openTask() async {
        await tester.tap(find.text(target.title).hitTestable());
        await tester.pumpAndSettle();
        expect(
          tester.widget<DailyNotesTodoEditorPage>(page).task!.id,
          target.id,
        );
      }

      final row = find.byKey(const ValueKey('todo-list-membership'));
      final choice = find.byKey(const ValueKey(('todo-list-choice', dest)));
      Future<void> choose() async {
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(
          row.hitTestable(),
          findsOneWidget,
          reason: 'Missing existing-list picker',
        );
        await tester.tap(row.hitTestable());
        await tester.pumpAndSettle();
        expect(choice.hitTestable(), findsOneWidget);
        await tester.tap(choice.hitTestable());
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: row, matching: find.text(dest)),
          findsOneWidget,
        );
      }

      await openTask();
      var editor = tester.widget<DailyNotesTodoEditorPage>(page);
      await choose();
      // Reopen before saving. The draft selection can differ from the task.
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(480, 260);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(choice).selected, isTrue);
      final mark = find.descendant(of: choice, matching: find.byIcon(LucideIcons.check));
      expect(mark.hitTestable(), findsOneWidget);
      final selectedName = find.descendant(of: choice, matching: find.text(dest));
      expect(tester.renderObject<RenderParagraph>(selectedName).didExceedMaxLines, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(choice, findsNothing);
      tester.view.physicalSize = const Size(320, 900);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text(dest)), findsOneWidget);
      expect(editor.store.pendingOperationCount, pending);
      expect(
        editor.store.tasks.singleWhere((task) => task.id == target.id).listName,
        from,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.discardChanges));
      await tester.pumpAndSettle();
      await openTask();
      editor = tester.widget<DailyNotesTodoEditorPage>(page);
      expect(editor.task!.listName, from);
      await choose();
      await tester.tap(find.widgetWithText(TextButton, t.save).hitTestable());
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      final verify = DailyNotesStore(database);
      await verify.open();
      try {
        final moved = verify.tasks.singleWhere((task) => task.id == target.id);
        expect(
          (moved.title, moved.body, moved.dueAt, moved.listName),
          (target.title, target.body, target.dueAt, dest),
        );
        final other = verify.tasks.singleWhere(
          (task) => task.id == untouched.id,
        );
        expect((other.listName, other.title), (dest, untouched.title));
        expect(verify.tasks, hasLength(2));
        expect(verify.pendingOperationCount, pending + 1);
      } finally {
        verify.dispose();
      }
      await openTask();
      editor = tester.widget<DailyNotesTodoEditorPage>(page);
      expect(editor.task!.listName, dest);
      final titleInput = find
          .descendant(of: page, matching: find.byType(TextField))
          .first;
      await tester.enterText(titleInput, 'Task title edited after moving');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, t.save).hitTestable());
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      final finalRead = DailyNotesStore(database);
      await finalRead.open();
      try {
        final edited = finalRead.tasks.singleWhere(
          (task) => task.id == target.id,
        );
        expect(
          (edited.title, edited.listName),
          ('Task title edited after moving', dest),
        );
        expect(finalRead.pendingOperationCount, pending + 2);
      } finally {
        finalRead.dispose();
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-312 one ordinary task from the home shell through list, date and history',
    (tester) async {
      // Existing lists come from other tasks. Only this unrelated task is seeded.
      const list = '出行准备';
      const marker = 'DN-249-7F19';
      const title = '核对车票 $marker';
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final other = await reader.saveTask(title: '准备行李', listName: list);
      final pending = reader.pendingOperationCount;
      await mount(tester);
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      final editor = find.byType(DailyNotesTodoEditorPage);
      final save = find.widgetWithText(TextButton, t.save);
      final membership = find.byKey(const ValueKey('todo-list-membership'));
      final dates = MaterialLocalizations.of(
        tester.element(find.byType(TabBar)),
      );
      final today = taskCalendarDay(DateTime.now());
      // A different month makes grouping by due date instead of completion visible.
      final planned = DateTime(today.year, today.month - 1, 15);

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> pickPlannedDay() async {
        final calendar = find.byType(CalendarDatePicker);
        await tap(
          find.descendant(
            of: calendar,
            matching: find.byTooltip(dates.previousMonthTooltip),
          ),
        );
        await tap(
          find.descendant(of: calendar, matching: find.text('${planned.day}')),
        );
      }

      Future<DailyTask> readTask(int writes) async {
        await reader.refresh();
        expect(reader.pendingOperationCount, pending + writes);
        expect(reader.tasks, hasLength(2));
        expect(
          reader.tasks.singleWhere((task) => task.id == other.id).toJson(),
          other.toJson(),
        );
        return reader.tasks.singleWhere((task) => task.title == title);
      }

      await tapAction(tester, t.addTask);
      expect(tester.widget<DailyNotesTodoEditorPage>(editor).task, isNull);
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(TextField)).first,
        title,
      );
      await tap(save);
      final created = await readTask(1);
      final id = created.id;
      expect(id, isNotEmpty);
      expect(
        (created.listName, created.dueAt, created.recurrence),
        (t.defaultTaskList, today, null),
      );

      await tap(find.text(title));
      expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, id);
      await tester.ensureVisible(membership);
      await tap(membership);
      await tap(find.byKey(const ValueKey(('todo-list-choice', list))));
      await tap(save);
      final moved = await readTask(2);
      expect((moved.id, moved.listName, moved.dueAt), (id, list, today));

      await tap(find.text(title));
      expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, id);
      expect(
        find.descendant(of: membership, matching: find.text(list)),
        findsOneWidget,
      );
      await tap(find.text(t.dueDate));
      await pickPlannedDay();
      await tap(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text(dates.okButtonLabel),
        ),
      );
      await tap(save);
      final rescheduled = await readTask(3);
      expect(
        (rescheduled.id, rescheduled.listName, rescheduled.dueAt),
        (id, list, planned),
      );
      expect(rescheduled.completed, isFalse);
      expect(await reader.taskCompletions(), isEmpty);
      expect(find.text(title), findsNothing);

      await tap(find.byTooltip(t.chooseDate));
      await pickPlannedDay();
      await tap(find.byTooltip(t.chooseDate));
      expect(find.text(dates.formatFullDate(planned)), findsOneWidget);
      final row = find
          .ancestor(of: find.text(title), matching: find.byType(Row))
          .first;
      await tap(find.descendant(of: row, matching: find.byType(Checkbox)));
      final done = await readTask(4);
      expect(
        (done.id, done.listName, done.dueAt, done.completed),
        (id, list, planned, true),
      );
      expect(taskCalendarDay(done.completedAt!.toLocal()), today);
      expect(find.text(title), findsNothing);

      await tap(find.byTooltip(t.todoHistory));
      final history = find.byType(TodoCompletionHistoryPage);
      final search = find.descendant(
        of: history,
        matching: find.byType(TextField),
      );
      final ordinary = find.widgetWithText(ChoiceChip, '普通任务');
      expect(ordinary.hitTestable(), findsOneWidget);
      await tap(ordinary);
      await tap(find.byTooltip(t.todoHistoryAllMonths));
      final month = dates.formatMonthYear(today);
      await tap(find.widgetWithText(CheckedPopupMenuItem<DateTime>, month));
      await tester.enterText(search, other.title);
      await tester.pumpAndSettle();
      expect(find.text(t.todoHistoryNoMatches).hitTestable(), findsOneWidget);
      expect(find.widgetWithText(ListTile, title), findsNothing);
      await tester.enterText(search, marker);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, title).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.text(dates.formatMonthYear(today)).hitTestable(),
        findsOneWidget,
      );
      expect(find.text(dates.formatMonthYear(planned)), findsNothing);
      expect(tester.widget<ChoiceChip>(ordinary).selected, isTrue);
      expect(find.byTooltip(month), findsOneWidget);
      await tap(find.widgetWithText(ListTile, title));
      final details = find.byType(AlertDialog);
      expect(find.descendant(of: details, matching: find.text(list)), findsOneWidget);
      expect(
        find.text('${t.dueDate} · ${dates.formatFullDate(planned)}'),
        findsOneWidget,
      );
      expect(
        find.textContaining('${t.completed} · ${dates.formatFullDate(today)}'),
        findsOneWidget,
      );
      expect(editor, findsNothing);
      await tap(find.text(l10n.common.close));
      expect(tester.widget<TextField>(search).controller!.text, marker);
      expect(tester.widget<ChoiceChip>(ordinary).selected, isTrue);
      expect(find.byTooltip(month), findsOneWidget);
      // Ordinary history rows use the current task. Cross-check the separately
      // persisted completion fact too, since the row does not expose its ID.
      final source = tester.widget<TodoCompletionHistoryPage>(history).store;
      final visible = source.tasks.singleWhere((task) => task.title == title);
      expect(visible.toJson(), done.toJson());
      final fact = (await reader.taskCompletions(id)).single;
      expect(await reader.taskCompletions(other.id), isEmpty);
      expect(fact.sourceRevision, done.storageRevision);
      expect(fact.snapshot.toJson(), done.toJson());
      debugPrint(
        'DN-312 $marker id=$id list=${done.listName} due=${done.dueAt} '
        'completed=${done.completedAt} revision=${fact.sourceRevision}',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(dates.formatFullDate(planned)), findsOneWidget);
      expect((await readTask(4)).toJson(), done.toJson());
      await expectTabAndUnmount(tester, 1, t.addTask);
    },
  );

  testWidgets(
    'new todo can select an existing list without changing its date',
    (tester) async {
      final seed = DailyNotesStore(database);
      const name = 'Work';
      await seed.open();
      await seed.saveTask(title: 'Already in Work', listName: name);
      final pending = seed.pendingOperationCount;
      seed.dispose();
      await mount(tester, size: const Size(320, 900));
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
      await tester.pumpAndSettle();
      await tapAction(tester, t.addTask);
      final page = find.byType(DailyNotesTodoEditorPage);
      final editor = tester.widget<DailyNotesTodoEditorPage>(page);
      final row = find.byKey(const ValueKey('todo-list-membership'));
      final choice = find.byKey(const ValueKey(('todo-list-choice', name)));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.ensureVisible(row);
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(choice.hitTestable());
      await tester.pumpAndSettle();
      expect(editor.store.pendingOperationCount, pending);
      await tester.enterText(
        find.descendant(of: page, matching: find.byType(TextField)).first,
        'New Work task',
      );
      await tester.tap(find.widgetWithText(TextButton, t.save).hitTestable());
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      final verify = DailyNotesStore(database);
      await verify.open();
      try {
        final created = verify.tasks.singleWhere(
          (task) => task.title == 'New Work task',
        );
        expect(created.listName, name);
        expect(created.dueAt, editor.initialDueDate);
        expect(verify.pendingOperationCount, pending + 1);
      } finally {
        verify.dispose();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final completionOnly in [false, true]) {
    testWidgets('grouped todo concurrent edit completionOnly=$completionOnly', (
      tester,
    ) async {
      final writer = DailyNotesStore(database);
      addTearDown(writer.dispose);
      await writer.open();
      final day = taskCalendarDay(DateTime.now());
      final next = DateTime(day.year, day.month, day.day + 1);
      final task = await writer.saveTask(
        title: 'Concurrent task',
        body: 'Original body',
        dueAt: day,
        listName: 'Office',
        reminder: (day: day, hour: 9, minute: 15),
      );
      await mount(tester);
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
      await tester.pumpAndSettle();
      await tester.tap(find.text(task.body).hitTestable());
      await tester.pumpAndSettle();
      final page = find.byType(DailyNotesTodoEditorPage);
      expect(tester.widget<DailyNotesTodoEditorPage>(page).task!.id, task.id);
      if (completionOnly) {
        await writer.toggleTask(task.id);
      } else {
        await writer.saveTask(
          id: task.id,
          title: task.title,
          body: task.body,
          listName: task.listName,
          dueAt: next,
        );
      }
      final pending = writer.pendingOperationCount;
      final before = writer.tasks.single;
      final history = await writer.taskCompletions(task.id);
      final body = find.descendant(of: page, matching: find.byType(TextField)).last;
      await tester.enterText(body, 'Local draft');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, t.save).hitTestable());
      await tester.pumpAndSettle();
      if (completionOnly) {
        expect(page, findsNothing);
        expect(find.text(t.savedLocally), findsOneWidget);
      } else {
        expect(page, findsOneWidget);
        expect(find.textContaining('待办已在别处修改'), findsOneWidget);
        expect(find.text(t.savedLocally), findsNothing);
        expect(tester.widget<TextField>(body).controller!.text, 'Local draft');
      }
      final fresh = DailyNotesStore(database);
      addTearDown(fresh.dispose);
      await fresh.open();
      final saved = fresh.tasks.single;
      expect(saved.id, task.id);
      expect(saved.body, completionOnly ? 'Local draft' : task.body);
      expect(saved.dueAt, completionOnly ? day : next);
      expect(saved.reminder, task.reminder);
      expect(saved.listName, task.listName);
      expect(saved.completed, completionOnly);
      expect(saved.completedAt, before.completedAt);
      expect(fresh.pendingOperationCount, pending + (completionOnly ? 1 : 0));
      final facts = await fresh.taskCompletions(task.id);
      if (completionOnly) {
        expect(facts.single.sourceRevision, history.single.sourceRevision);
        expect(facts.single.snapshot.toJson(), history.single.snapshot.toJson());
      } else {
        expect(facts, isEmpty);
        expect(saved.toJson(), before.toJson());
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  for (final grouped in [false, true]) {
    testWidgets(
      'DN-170 identify a same-day task by list before completing (grouped=$grouped)',
      (tester) async {
        final seed = DailyNotesStore(database);
        await seed.open();
        final today = taskCalendarDay(DateTime.now());
        const title = '提交材料';
        final home = await seed.saveTask(
          title: title,
          listName: '家庭',
          dueAt: today,
        );
        final work = await seed.saveTask(
          title: title,
          listName: '办公室',
          dueAt: today,
        );
        await seed.saveTask(title: '晨跑', listName: '运动', dueAt: today);
        final pending = seed.pendingOperationCount;
        seed.dispose();

        await mount(tester);
        final t = l10n.dailynotes;
        await tapTab(tester, t.todosTitle, 1);
        final tab = find.widgetWithText(
          Tab,
          grouped ? t.groupedTodos : t.todayTodos,
        );
        if (grouped) {
          await tester.tap(tab);
          await tester.pumpAndSettle();
        }
        expect(find.text(title), findsNWidgets(2));
        // Today also shows the list names in its shortcuts. Check only the
        // date/list hints within task rows, including the completed section.
        Finder hint(String name) => find.descendant(
          of: find.byType(Wrap),
          matching: find.text(name),
        );
        expect(hint('运动'), findsNothing);
        Finder checkbox(DailyTask task) {
          final label = hint(task.listName).hitTestable();
          expect(label, findsOneWidget);
          final row = find
              .ancestor(of: label, matching: find.byType(Row))
              .first;
          final box = find.descendant(of: row, matching: find.byType(Checkbox));
          expect(
            tester.widget<Checkbox>(box).semanticLabel,
            contains(task.listName),
          );
          return box;
        }

        expect(tester.widget<Checkbox>(checkbox(home)).value, isFalse);
        await tester.tap(checkbox(work));
        await tester.pumpAndSettle();
        await tester.tap(find.text('${t.completed} · 1').hitTestable());
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(checkbox(home)).value, isFalse);
        expect(tester.widget<Checkbox>(checkbox(work)).value, isTrue);
        await tester.tap(hint(work.listName).hitTestable());
        await tester.pumpAndSettle();
        final editor = tester.widget<DailyNotesTodoEditorPage>(
          find.byType(DailyNotesTodoEditorPage),
        );
        expect(editor.task!.id, work.id);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
          grouped ? 1 : 0,
        );
        final saved = DailyNotesStore(database);
        addTearDown(saved.dispose);
        await saved.open();
        expect(saved.tasks.where((task) => task.completed).single.id, work.id);
        expect(
          saved.tasks.singleWhere((task) => task.id == home.id).toJson(),
          home.toJson(),
        );
        expect(saved.pendingOperationCount, pending + 1);
        expect(await saved.taskCompletions(home.id), isEmpty);
        expect(await saved.taskCompletions(work.id), hasLength(1));
        await expectTabAndUnmount(tester, 1, t.addTask);
      },
    );
  }

  testWidgets('grouped todo discard then rename its same-title sibling', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final day = taskCalendarDay(DateTime.now());
    final legacy = await seed.saveTask(
      title: 'Shared title',
      body: 'Legacy body',
      listName: '   ',
      dueAt: day,
    );
    final target = await seed.saveTask(
      title: legacy.title,
      body: 'Target body',
      listName: 'Office',
      dueAt: day,
    );
    final pending = seed.pendingOperationCount;
    seed.dispose();

    Future<void> verify({required bool saved}) async {
      final fresh = DailyNotesStore(database);
      try {
        await fresh.open();
        expect(fresh.tasks, hasLength(2));
        for (final original in [legacy, target]) {
          final task = fresh.tasks.singleWhere((e) => e.id == original.id);
          expect(
            task.title,
            saved && original.id == target.id ? 'Renamed' : original.title,
          );
          expect(task.body, original.body);
          expect(task.dueAt, original.dueAt);
          expect(task.listName, original.listName);
        }
        expect(fresh.pendingOperationCount, pending + (saved ? 1 : 0));
      } finally {
        fresh.dispose();
      }
    }

    await mount(tester);
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
    await tester.pumpAndSettle();
    final page = find.byType(DailyNotesTodoEditorPage);
    Future<void> edit(DailyTask task, String title) async {
      await tester.tap(find.text(task.body).hitTestable());
      await tester.pumpAndSettle();
      final editor = tester.widget<DailyNotesTodoEditorPage>(page);
      expect(editor.task!.id, task.id);
      final fields = find.descendant(of: page, matching: find.byType(TextField));
      await tester.enterText(fields.first, title);
      await tester.pumpAndSettle();
    }

    await edit(legacy, 'Discard me');
    await tester.tap(find.byType(BackButton).hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.discardChanges).hitTestable());
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.text(t.savedLocally), findsNothing);
    await verify(saved: false);

    await edit(target, 'Renamed');
    await tester.tap(find.widgetWithText(TextButton, t.save).hitTestable());
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SnackBar, t.savedLocally), findsOneWidget);
    expect(page, findsNothing);
    expect(find.text('Renamed').hitTestable(), findsOneWidget);
    await verify(saved: true);
    final last = await database.customSelect(
      'SELECT entity_id FROM dn_outbox ORDER BY sequence DESC LIMIT 1',
    ).getSingle();
    expect(last.read<String>('entity_id'), target.id);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-057 open the plan including tasks completed another day', (
    tester,
  ) async {
    final reader = DailyNotesStore(database);
    addTearDown(reader.dispose);
    await reader.open();
    final now = reader.taskNow;
    final day = DateTime(now.year, now.month, now.day == 15 ? 14 : 15);
    final done = await reader.saveTask(
      title: 'Review',
      listName: 'Home',
      dueAt: day,
      completed: true,
    );
    final active = await reader.saveTask(
      title: 'Review',
      listName: 'Work',
      dueAt: day,
    );
    await reader.saveTask(title: 'Elsewhere', dueAt: now);
    final pending = reader.pendingOperationCount;
    await mount(tester, size: const Size(380, 920));
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(t.chooseDate));
    final picker = find.byType(CalendarDatePicker);
    await tap(find.descendant(of: picker, matching: find.text('${day.day}')));
    final plan = find.byKey(const ValueKey('todo-selected-plan'));
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('${t.completed} · 1'), findsNothing);
    await tap(plan);
    expect(find.text('Review'), findsNWidgets(2));
    expect(find.text('Elsewhere'), findsNothing);
    expect(find.text(t.completed), findsOneWidget);
    final editor = find.byType(DailyNotesTodoEditorPage);
    await tap(find.text('Home'));
    expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, done.id);
    await back();
    await tap(find.text('Work'));
    expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, active.id);
    await tester.enterText(find.byType(TextField).first, 'Revised');
    await tap(find.widgetWithText(TextButton, t.save));
    expect(find.text('Revised'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);
    await back();
    expect(tester.widget<CalendarDatePicker>(picker).initialDate, day);
    expect(find.text('Revised'), findsOneWidget);
    expect(find.text('Review'), findsNothing);
    await tap(plan);
    await tap(find.text('Review'));
    expect(tester.widget<DailyNotesTodoEditorPage>(editor).task!.id, done.id);
    await back();
    await back();
    await reader.refresh();
    expect(reader.pendingOperationCount, pending + 1);
    expect(reader.tasks.singleWhere((t) => t.id == done.id).toJson(), done.toJson());
    expect(reader.tasks.singleWhere((t) => t.id == active.id).title, 'Revised');
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('DN-057 reselecting the original day keeps task time and order', (
    tester,
  ) async {
    final now = DateTime.now();
    final day = now.day == 15 ? 14 : 15;
    final seed = DailyNotesStore(database);
    await seed.open();
    final morning = await seed.saveTask(
      title: 'Morning',
      dueAt: DateTime(now.year, now.month, day, 9),
    );
    final task = await seed.saveTask(
      title: 'Afternoon',
      dueAt: DateTime(now.year, now.month, day, 14, 37, 11, 17),
    );
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(360, 850));
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(t.chooseDate));
    await tap(find.descendant(
      of: find.byType(CalendarDatePicker),
      matching: find.text('$day'),
    ));
    await tap(find.byTooltip(t.chooseDate));
    bool followsMorning(String title) =>
        tester.getTopLeft(find.text(title)).dy >
        tester.getTopLeft(find.text(morning.title)).dy;
    expect(followsMorning(task.title), isTrue);
    await tap(find.text(task.title));
    final page = find.byType(DailyNotesTodoEditorPage);
    final editor = tester.widget<DailyNotesTodoEditorPage>(page);
    expect(editor.task!.id, task.id);
    final dialog = find.byType(DatePickerDialog);
    final labels = MaterialLocalizations.of(tester.element(page));
    final dateRow = find.text(t.dueDate);
    final origin = tester.getTopLeft(dateRow);
    await tap(dateRow);
    tester.view.physicalSize = const Size(480, 260);
    const insets = FakeViewPadding(top: 24, bottom: 16);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Future<void> pick(Finder control) async {
      final target = find.descendant(of: dialog, matching: control);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tap(target);
    }

    await pick(find.byTooltip(labels.nextMonthTooltip));
    final nextMonth = DateTime(now.year, now.month + 1);
    final month = '${nextMonth.year}-${nextMonth.month.toString().padLeft(2, '0')}';
    final heading = find.descendant(of: dialog, matching: find.text(month));
    final paragraph = tester.renderObject<RenderParagraph>(heading);
    expect(paragraph.didExceedMaxLines, isFalse,
        reason: '$month ${paragraph.size} ${paragraph.text.style}');
    await pick(find.text('21'));
    await pick(find.text(labels.cancelButtonLabel));
    expect(dialog, findsNothing);
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    tester.view.physicalSize = const Size(360, 850);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    expect(find.text(labels.formatFullDate(task.dueAt!)), findsOneWidget);
    expect(tester.getTopLeft(dateRow), origin);
    expect(editor.store.pendingOperationCount, pending);
    for (final choice in [day + 1, day]) {
      await tap(find.text(t.dueDate));
      if (choice != day) {
        tester.view.physicalSize = const Size(480, 260);
        tester.view.padding = insets;
        tester.view.viewPadding = insets;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pumpAndSettle();
      }
      await pick(find.text('$choice'));
      await pick(find.text(labels.okButtonLabel));
      tester.view.resetPadding();
      tester.view.resetViewPadding();
      tester.view.physicalSize = const Size(360, 850);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      expect(
        find.text(labels.formatFullDate(DateTime(now.year, now.month, choice))),
        findsOneWidget,
      );
    }
    expect(editor.store.pendingOperationCount, pending);
    const renamed = 'Afternoon meeting';
    await tester.enterText(
      find.descendant(of: page, matching: find.byType(TextField)).first,
      renamed,
    );
    await tap(find.widgetWithText(TextButton, t.save));
    expect(page, findsNothing);
    final verify = DailyNotesStore(database);
    addTearDown(verify.dispose);
    await verify.open();
    final saved = verify.tasks.singleWhere((item) => item.id == task.id);
    expect(saved.title, renamed);
    expect((saved.dueAt, followsMorning(renamed)), (task.dueAt, true));
    expect(saved.reminder, isNull);
    expect(verify.pendingOperationCount, pending + 1);
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('todo reminder requires both choices and preserves due date', (
    tester,
  ) async {
    await mount(tester);
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    await tapAction(tester, t.addTask);
    final page = find.byType(DailyNotesTodoEditorPage);
    final toggle = find.byKey(const ValueKey('todo-reminder'));
    final store = tester.widget<DailyNotesTodoEditorPage>(page).store;
    bool enabled() => tester.widget<Switch>(toggle).value;
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }
    Future<void> accept(Type type, {bool cancel = false}) async {
      final dialog = find.byType(type);
      final labels = MaterialLocalizations.of(tester.element(dialog));
      await tap(find.descendant(
        of: dialog,
        matching: find.text(cancel ? labels.cancelButtonLabel : labels.okButtonLabel),
      ));
    }

    await tester.enterText(
      find.descendant(of: page, matching: find.byType(TextField)).first,
      'Reminder sample',
    );
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    await tap(find.byTooltip(t.clearDate));
    await tap(find.text(t.dueDate));
    final dialog = find.byType(DatePickerDialog);
    final due = tester.widget<DatePickerDialog>(dialog).initialDate!;
    await accept(DatePickerDialog);
    expect(enabled(), isFalse);
    await tap(toggle);
    await accept(DatePickerDialog);
    await accept(TimePickerDialog, cancel: true);
    expect(enabled(), isFalse);
    expect(store.tasks, isEmpty);
    await tap(toggle);
    final day = due.day == 15 ? 16 : 15;
    await tap(find.descendant(of: dialog, matching: find.text('$day')));
    await accept(DatePickerDialog);
    final time = tester
        .widget<TimePickerDialog>(find.byType(TimePickerDialog))
        .initialTime;
    await accept(TimePickerDialog);
    expect(enabled(), isTrue);
    final save = find.widgetWithText(TextButton, t.save);
    await tap(save);
    expect(find.widgetWithText(SnackBar, t.savedLocally), findsOneWidget);
    await store.refresh();
    await tester.pumpAndSettle();
    final saved = store.tasks.single;
    expect(saved.dueAt, due);
    expect(saved.reminder, (
      day: DateTime(due.year, due.month, day),
      hour: time.hour,
      minute: time.minute,
    ));
    await tap(find.text('Reminder sample'));
    expect(tester.widget<DailyNotesTodoEditorPage>(page).task!.id, saved.id);
    expect(enabled(), isTrue);
    expect(find.text('仅保存设置，不发送通知'), findsOneWidget);
    await tap(toggle);
    expect(enabled(), isFalse);
    await tap(save);
    await store.refresh();
    expect(store.tasks.single.id, saved.id);
    expect(store.tasks.single.reminder, isNull);
    expect(store.tasks.single.dueAt, due);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final target in [true, false]) {
    testWidgets('grouped checkbox honors stale target=$target', (tester) async {
      final writer = DailyNotesStore(database);
      addTearDown(writer.dispose);
      await writer.open();
      final task = await writer.saveTask(title: 'Return map', body: 'Shelf A');
      if (!target) await writer.toggleTask(task.id);
      await mount(tester);
      final t = l10n.dailynotes;
      await tapTab(tester, t.todosTitle, 1);
      await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
      await tester.pumpAndSettle();
      final box = find.byType(Checkbox).hitTestable();
      Future<void> reveal(bool completed) async {
        if (completed && box.evaluate().isEmpty) {
          await tester.tap(find.text('${t.completed} · 1').hitTestable());
          await tester.pumpAndSettle();
        }
        expect(tester.widget<Checkbox>(box).value, completed);
      }

      await reveal(!target);
      await writer.toggleTask(task.id);
      final current = writer.tasks.single;
      final pending = writer.pendingOperationCount;
      final fact = (await writer.taskCompletions(task.id)).single;
      expect(current.completed, target);
      expect(tester.widget<Checkbox>(box).value, !target);
      await tester.tap(box);
      await tester.pumpAndSettle();

      Future<void> unchanged() async {
        await writer.refresh();
        expect(writer.tasks.single.toJson(), current.toJson());
        expect(writer.pendingOperationCount, pending);
        final saved = (await writer.taskCompletions(task.id)).single;
        expect(saved.sourceRevision, fact.sourceRevision);
        expect(saved.snapshot.toJson(), fact.snapshot.toJson());
      }

      await unchanged();
      await reveal(target);
      await database.customStatement(
        'CREATE TEMP TRIGGER reject_completion BEFORE UPDATE ON dn_records '
        "WHEN OLD.kind = 'task' BEGIN SELECT RAISE(ABORT, 'test'); END",
      );
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(find.text(t.saveFailed), findsOneWidget);
      await unchanged();
      expect(tester.widget<Checkbox>(box).value, target);
      await database.customStatement('DROP TRIGGER reject_completion');
      await tester.tap(box);
      await tester.pumpAndSettle();
      await writer.refresh();
      final saved = writer.tasks.single;
      expect(saved.id, task.id);
      expect(saved.body, task.body);
      expect(saved.completed, !target);
      expect(saved.completedAt, target ? isNull : isNotNull);
      expect(writer.pendingOperationCount, pending + 1);
      final facts = await writer.taskCompletions(task.id);
      expect(facts, hasLength(target ? 1 : 2));
      expect(facts.first.snapshot.toJson(), fact.snapshot.toJson());
      if (!target) expect(facts.last.snapshot.toJson(), saved.toJson());
      await reveal(!target);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('grouped todo saves once through commit and route exit', (
    tester,
  ) async {
    await mount(tester);
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    await tester.tap(find.widgetWithText(Tab, t.groupedTodos));
    await tester.pumpAndSettle();
    await tapAction(tester, t.addTask);
    final page = find.byType(DailyNotesTodoEditorPage);
    final editor = tester.widget<DailyNotesTodoEditorPage>(page);
    final store = editor.store;
    final pending = store.pendingOperationCount;
    await tester.enterText(
      find.descendant(of: page, matching: find.byType(TextField)).first,
      'Return book',
    );
    await tester.pumpAndSettle();
    final save = find.widgetWithText(TextButton, t.save).hitTestable();
    final submit = tester.widget<TextButton>(save).onPressed!;
    final entered = Completer<void>();
    final release = Completer<void>();
    final lock = database.transaction(() async {
      entered.complete();
      await release.future;
    });
    await entered.future;
    try {
      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      expect(page, findsOneWidget);
      expect(find.text(t.savedLocally), findsNothing);
      expect(store.tasks, isEmpty);
      expect(store.pendingOperationCount, pending);
    } finally {
      release.complete();
      await lock;
    }
    // Drain queued writes without pumping the frame that pops the editor.
    await store.refresh();
    expect(store.tasks.single.title, 'Return book');
    submit(); // A late activation of the original button.
    await store.refresh();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(store.tasks.single.dueAt, editor.initialDueDate);
    expect(store.pendingOperationCount, pending + 1);
  });

  testWidgets('untouched todo returns without an alert after focus moves', (
    tester,
  ) async {
    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);
    await tapAction(tester, text.addTask);
    final store = tester
        .widget<DailyNotesTodoEditorPage>(find.byType(DailyNotesTodoEditorPage))
        .store;
    await tester.tap(find.widgetWithText(TextField, text.todoDetails));
    await tester.pumpAndSettle();

    await backToTab(tester, 1, text.addTask);
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);
  });

  testWidgets('invalid todo save reveals title without losing a long draft', (
    tester,
  ) async {
    await mount(tester);
    tester.view.physicalSize = const Size(320, 760);
    await tester.pumpAndSettle();
    final l = l10n.dailynotes;
    await tapTab(tester, l.todosTitle, 1);
    await tapAction(tester, l.addTask);
    final page = find.byType(DailyNotesTodoEditorPage);
    final store = tester.widget<DailyNotesTodoEditorPage>(page).store;
    final fields = find.descendant(of: page, matching: find.byType(TextField));
    final title = fields.first;
    final body = fields.last;
    final draft = List.generate(28, (i) => 'Test draft line $i').join('\n');
    await tester.enterText(body, draft);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(ListView).hitTestable().last,
      const Offset(0, -620),
    );
    await tester.pumpAndSettle();
    final save = find.descendant(
      of: find.byType(AppBar),
      matching: find.text(l.save),
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    final visibleTitle = find
        .widgetWithText(TextField, l.titleRequired)
        .hitTestable();
    expect(visibleTitle, findsOneWidget);
    expect(tester.widget<TextField>(title).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(body).controller!.text, draft);
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);

    await tester.enterText(title, 'New task title');
    await tester.pumpAndSettle();
    expect(find.text(l.titleRequired), findsNothing);
    expect(tester.widget<TextField>(body).controller!.text, draft);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(store.tasks, hasLength(1));
    expect(store.tasks.single.title, 'New task title');
    expect(store.tasks.single.body, draft);
    await expectTabAndUnmount(tester, 1, l.addTask);
  });

  testWidgets('todo delete prompt on short screens keeps the original task', (
    tester,
  ) async {
    const name = '整理出差返程需要提交的交通和住宿票据第二批';
    final seed = DailyNotesStore(database);
    await seed.open();
    final task = await seed.saveTask(title: name, dueAt: DateTime.now());
    seed.dispose();

    await mount(tester);
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    await tester.tap(find.text(name).hitTestable());
    await tester.pumpAndSettle();
    final page = find.byType(DailyNotesTodoEditorPage);
    final store = tester.widget<DailyNotesTodoEditorPage>(page).store;
    final pending = store.pendingOperationCount;
    final title = find
        .descendant(of: page, matching: find.byType(TextField))
        .first;
    await tester.enterText(title, '尚未保存的新标题');
    tester.view.physicalSize = const Size(480, 240);
    const bars = FakeViewPadding(top: 24, bottom: 16);
    tester.view.padding = bars;
    tester.view.viewPadding = bars;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip(t.delete).hitTestable());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final dialog = find.byType(AlertDialog);
    for (final label in [t.deleteTodo, name, t.deleteTodoHint]) {
      final line = find.descendant(of: dialog, matching: find.text(label));
      await Scrollable.ensureVisible(tester.element(line), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines, isFalse);
      expect(line.hitTestable(), findsOneWidget);
    }
    expect(find.text(t.delete).hitTestable(), findsOneWidget);
    await tester.tap(find.text(t.cancel).hitTestable());
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(tester.widget<DailyNotesTodoEditorPage>(page).task!.id, task.id);
    expect(tester.widget<TextField>(title).controller!.text, '尚未保存的新标题');
    expect(store.tasks.single.id, task.id);
    expect(store.tasks.single.title, name);
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('rapid todo back presses show only one discard prompt', (
    tester,
  ) async {
    await mount(tester);
    final t = l10n.dailynotes;
    await tapTab(tester, t.todosTitle, 1);
    await tapAction(tester, t.addTask);
    final editor = find.byType(DailyNotesTodoEditorPage);
    final store = tester.widget<DailyNotesTodoEditorPage>(editor).store;
    final fields = find.descendant(
      of: editor,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, 'Unsaved heading');
    await tester.enterText(fields.last, 'Unsaved content');
    await tester.pumpAndSettle();
    final position = tester.getCenter(find.byType(BackButton));
    await tester.tapAt(position);
    await tester.tapAt(position);
    await tester.pumpAndSettle();
    expect(find.text(t.unsavedChanges).hitTestable(), findsOneWidget);
    await tester.tap(find.text(t.keepEditing));
    await tester.pumpAndSettle();
    expect(find.text(t.unsavedChanges), findsNothing);
    expect(
      tester.widget<TextField>(fields.first).controller!.text,
      'Unsaved heading',
    );
    expect(
      tester.widget<TextField>(fields.last).controller!.text,
      'Unsaved content',
    );
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text(t.unsavedChanges), findsOneWidget);
    await tester.tap(find.text(t.discardChanges));
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, 1, t.addTask);
  });

  testWidgets('todo text and date edits retain the discard confirmation', (
    tester,
  ) async {
    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);
    await tapAction(tester, text.addTask);
    final store = tester
        .widget<DailyNotesTodoEditorPage>(find.byType(DailyNotesTodoEditorPage))
        .store;
    final title = find
        .descendant(
          of: find.byType(DailyNotesTodoEditorPage),
          matching: find.byType(TextField),
        )
        .first;
    tester.view.physicalSize = const Size(480, 240);
    const bars = FakeViewPadding(top: 24, bottom: 16);
    tester.view.padding = bars;
    tester.view.viewPadding = bars;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.enterText(title, 'R10 unsaved task');
    await tester.pumpAndSettle();
    final origin = tester.getTopLeft(title);

    Future<void> choose(String label) async {
      expect(find.text(text.unsavedChanges), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final item in [text.unsavedChangesHint, label]) {
        final target = find.text(item);
        expect(
          tester.renderObject<RenderParagraph>(target).didExceedMaxLines,
          isFalse,
          reason: item,
        );
        await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await choose(text.keepEditing);
    expect(tester.getTopLeft(title), origin);
    expect(
      tester.widget<TextField>(title).controller!.text,
      'R10 unsaved task',
    );

    await tester.enterText(title, '');
    await tester.dragUntilVisible(
      find.byTooltip(text.clearDate).hitTestable(),
      find.descendant(
        of: find.byType(DailyNotesTodoEditorPage),
        matching: find.byType(ListView),
      ),
      const Offset(0, -80),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(text.clearDate));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await choose(text.discardChanges);
    await expectTabAndUnmount(tester, 1, text.addTask);
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);
  });

  testWidgets(
    'bottom notes action opens the editor in the selected nested folder',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final parent = await seed.createFolder('R10 parent');
      final child = await seed.createFolder('R10 nested', parentId: parent.id);
      seed.dispose();
      await mount(tester);
      final action = l10n.dailynotes.create;
      await tapTab(tester, l10n.dailynotes.notesTitle, 2);
      await tester.tap(find.text(l10n.dailynotes.allFolders));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(parent.id)),
          matching: find.byIcon(LucideIcons.chevronDown),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(child.id)),
          matching: find.text('R10 nested'),
        ),
      );
      await tester.pumpAndSettle();
      await tapAction(tester, action);
      final page = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(page.note, isNull);
      expect(page.folderId, child.id);
      expect(page.store.notes, isEmpty);
      await backToTab(tester, 2, action);
      expect(page.store.notes, isEmpty);
    },
  );

  testWidgets('DN-006 create a note directly from diary home and reopen it', (
    tester,
  ) async {
    final labels = l10n.dailynotes;
    final shortcut = find.byTooltip(labels.newNote);
    final diaryAction = navItem(find.byTooltip(l10n.app.homePageAddDiaryButton));
    await mount(tester, size: const Size(390, 840));
    expect(diaryAction, findsOneWidget);
    expect(shortcut.hitTestable(), findsOneWidget);
    expect(find.text(labels.newNote), findsOneWidget);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(page.note, isNull);
    expect(page.folderId, isNull);
    expect(page.store.notes, isEmpty);
    expect(tester.testTextInput.isVisible, isTrue);
    const body = '山路记录与路线图';
    final initial = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
    tester.testTextInput.updateEditingValue(
      initial.replaced(initial.selection, body),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byTooltip(labels.savedLocally), findsOneWidget);
    final saved = page.store.notes.single;
    expect(saved.body, body);
    expect(saved.folderId, isNull);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(diaryAction, findsOneWidget);
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, 0);

    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, labels.diaryLongRecords));
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    await tester.tap(find.widgetWithText(Tab, labels.diaryHomeTab));
    await tester.pumpAndSettle();
    await tester.tap(shortcut.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(page.store.notes.single.id, saved.id);
    expect(await tester.runAsync(diaries.getAllDiaries), isEmpty);

    final reloaded = DailyNotesStore(database);
    await reloaded.open();
    expect(reloaded.notes.single.id, saved.id);
    expect(reloaded.notes.single.body, body);
    reloaded.dispose();
    await tapTab(tester, labels.notesTitle, 2);
    await tester.tap(find.text(body));
    await tester.pumpAndSettle();
    final reopened = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(reopened.note!.id, saved.id);
    expect(reopened.note!.body, body);
    expect(find.byTooltip(labels.unlockEditing), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('body-only note can be found by its displayed card title', (
    tester,
  ) async {
    const body = 'R065 synthetic body';
    final labels = l10n.dailynotes;
    await mount(tester);
    await tapTab(tester, labels.notesTitle, 2);
    expect(find.text(labels.noNotes), findsOneWidget);
    await tapAction(tester, labels.create);
    final editor = tester.widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor));
    await editor.editorState.insertText(0, body, path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byTooltip(labels.savedLocally), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(find.text(labels.untitledNote), findsOneWidget);
    await tester.tap(find.byTooltip(labels.searchNotes));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), labels.untitledNote);
    await tester.pumpAndSettle();
    expect(find.text(body), findsOneWidget);
    await tester.tap(find.text(body));
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(page.note!.id, page.store.notes.single.id);
    expect(page.note!.title.trim(), isEmpty);
    expect(page.note!.body, body);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-171 find a newly filed note by the visible phrase across paragraphs',
    (tester) async {
      const folder = '行程资料';
      const title = '周末安排';
      const first = '车站集合';
      const second = '北门出发';
      const excerpt = '$first $second';
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final other = await reader.saveNote(title: title, body: '$first，南门出发');
      final t = l10n.dailynotes;
      await mount(tester);
      await tapTab(tester, t.notesTitle, 2);

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.text(t.newFolder));
      await tester.enterText(find.byType(TextFormField), folder);
      await tap(find.widgetWithText(TextButton, t.confirm));
      await tap(find.widgetWithText(ActionChip, folder));
      await tapAction(tester, t.create);
      final header = find.descendant(
        of: find.byKey(const ValueKey('note-document-header')),
        matching: find.byType(TextField),
      );
      af.EditorState editor() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await tester.enterText(header, title);
      await editor().insertText(0, first, path: [0]);
      await editor().apply(
        editor().transaction..insertNode([1], af.paragraphNode(text: second)),
      );
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byTooltip(t.savedLocally), findsOneWidget);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      await reader.refresh();
      final saved = reader.notes.singleWhere((note) => note.id != other.id);
      final pending = reader.pendingOperationCount;
      expect(saved.folderId, reader.folders.single.id);
      expect(saved.title, title);
      expect(saved.body, '$first\n$second');
      final card = find.byKey(ValueKey(saved.id));
      final preview = find.descendant(of: card, matching: find.text(excerpt));
      expect(preview.hitTestable(), findsOneWidget);
      final phrase = tester.widget<Text>(preview).data!;

      await tap(find.text(t.allNotes));
      expect(find.text(title), findsNWidgets(2));
      await tap(find.byTooltip(t.searchNotes));
      await tester.enterText(find.byType(TextField), phrase);
      await tester.pumpAndSettle();
      expect(find.text(t.noMatches), findsNothing);
      expect(find.byKey(ValueKey(other.id)), findsNothing);
      await tap(preview);
      final page = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(page.note!.id, saved.id);
      expect(page.note!.folderId, saved.folderId);
      expect(
        DailyNotesDocumentEnvelope.plainText(editor().document),
        saved.body,
      );
      expect(editor().editable, isFalse);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(preview.hitTestable(), findsOneWidget);
      await reader.refresh();
      expect(reader.pendingOperationCount, pending);
      expect(reader.notes, hasLength(2));
      for (final original in [saved, other]) {
        final current = reader.notes.singleWhere((n) => n.id == original.id);
        expect(current.toJson(), original.toJson());
        expect(current.storageRevision, original.storageRevision);
      }
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  for (final size in [const Size(320, 720), const Size(568, 320)]) {
    testWidgets('DN-175 health details show pending status and scope $size', (
      tester,
    ) async {
      await mount(tester, size: size);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final nav = l10n.dailynotesNavigation;
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tester.scrollUntilVisible(
        find.text(nav.health),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tap(find.text(nav.health));
      final clipped = tester
          .renderObject<RenderParagraph>(find.text(nav.health))
          .didExceedMaxLines;
      final db = find.text(nav.localDatabase);
      await Scrollable.ensureVisible(tester.element(db), alignment: .35);
      await tester.pumpAndSettle();
      final y = tester.getTopLeft(db).dy;
      await tap(db);
      final details = find.byType(SelectableText);
      final message = tester.widget<SelectableText>(details).data!;
      expect(message, contains(nav.databaseScope));
      expect(message, contains(nav.deepCheckScope));
      expect(message, startsWith(nav.notChecked));
      expect(message, isNot(contains(nav.checkFailed)));
      expect(message, isNot(contains(nav.quickCheckPassed)));
      expect(details.hitTestable(at: const Alignment(0, -.98)), findsOneWidget);
      for (final label in [nav.runLocalCheck, nav.runDeepCheck]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await tap(find.text(l10n.common.close));
      expect(tester.getTopLeft(db).dy, closeTo(y, 1));
      expect(find.text(nav.healthPending(count: 4)), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
      expect(clipped, isFalse);
    });
  }

  Future<void> previewSubmission(
    WidgetTester tester,
    ModMonthMutation request,
    String expected,
  ) async {
    await tester.tap(find.text('只读查看本次提交').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining(request.revisionId), findsOneWidget);
    expect(find.text('只读预览，显示已支持的正文格式，不加载附件。'), findsOneWidget);
    final body = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(body.textSpan?.toPlainText() ?? body.data, expected);
    if (request.revisionId == 'revision-updated') {
      expect(body.textSpan!.children!.first.style?.fontWeight, FontWeight.bold);
    }
    expect(find.byType(af.AppFlowyEditor), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(request.operationId), findsOneWidget);
    expect(find.text('已核实本机提交'), findsOneWidget);
  }

  testWidgets(
    'DN-248 retained append checks verify only matching local commits',
    (tester) async {
      final store = DailyNotesStore(database);
      addTearDown(store.dispose);
      Diary topic() =>
          Diary.empty(type: DiaryType.tiptap)
              .copyWith(title: '散步', tags: [longRecordTopicTag]);
      final a = topic(), b = topic(), hidden = topic();
      final day = DateTime(2026, 11, 7, 12);
      final doc = af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: '私有合成正文')]),
      );
      final body = DailyNotesDocumentEnvelope.encode(doc);
      doc.dispose();
      ModMonthMutation op(Diary owner, String suffix) => ModMonthMutation(
        operationId: 'operation-$suffix',
        revisionId: 'revision-$suffix',
        blockId: 'append-block-$suffix',
        topicId: owner.id,
        monthKey: modMonthKey(day),
        dayKey: modDayKey(day),
        kind: 'entry',
        parentRevisionId: null,
        occurredAtMs: day.millisecondsSinceEpoch,
        tiptapJson: body,
      );
      String key(ModMonthMutation m) =>
          'long-record:${m.topicId}:2026-11:append-${m.operationId}:edit';
      final first = op(a, 'first'),
          second = op(b, 'second'),
          archived = op(hidden, 'archived');
      Future<void> seed(ModMonthMutation m) => store.saveDraft(key(m), {
        'schemaVersion': 1,
        'blockId': m.blockId,
        'parentRevisionId': null,
        'body': body,
        'baselineBody': body,
        'baselineEventMs': m.occurredAtMs,
        'baselineDay': m.dayKey,
        'occurredAtMs': m.occurredAtMs,
        'dayKey': m.dayKey,
        'attempt': {...m.toJson(), 'tiptapJson': body},
      });
      await tester.runAsync(() async {
        await store.open();
        await diaries.insertDiaries([a, b, hidden], index: .skip);
        await seed(first);
        await seed(second);
        await seed(archived);
        await store.setLongRecordArchived(hidden.id, archived: true);
        await ModNativeMonthRepository(
          store: ModMonthStore(database),
          diaries: diaries,
        ).commit(first);
      });
      await mount(tester);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(l10n.dailynotesNavigation.health));
      final risks = find.text('恢复风险中心');
      await tester.scrollUntilVisible(
        risks,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tap(risks);
      Future<int> writes() async =>
          (await database
                  .customSelect('SELECT total_changes() AS n')
                  .getSingle())
              .read<int>('n');
      final before = await writes();
      await tap(find.text('长期记录追加核对'));
      expect(find.text('散步'), findsNWidgets(2));
      expect(find.text(hidden.id), findsNothing);
      expect(find.text('2026-11-07 · 已核实本机提交'), findsOneWidget);
      expect(find.text('2026-11-07 · 提交结果未知'), findsOneWidget);
      await tap(find.text(first.operationId));
      expect(find.text('已核实本机提交'), findsOneWidget);
      expect(find.text(a.id), findsOneWidget);
      expect(find.text(first.blockId), findsOneWidget);
      expect(find.text(first.revisionId), findsOneWidget);
      expect(find.textContaining('私有合成正文'), findsNothing);
      await previewSubmission(tester, first, '私有合成正文');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.text(second.operationId));
      expect(find.text('提交结果未知'), findsOneWidget);
      expect(find.text(b.id), findsOneWidget);
      expect(find.textContaining('请勿重复追加'), findsOneWidget);
      expect(find.text('只读查看本次提交'), findsNothing);
      expect(await writes(), before);
      await tester.runAsync(() => store.removeDraft(key(second)));
      await tap(find.byTooltip('重新核对'));
      expect(find.textContaining('原请求已变化或不可用'), findsOneWidget);
      expect(find.text(second.operationId), findsNothing);
      await tester.runAsync(() => store.removeDraft(key(first)));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('未找到可核对的新追加请求'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('待处理风险数量未知'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-248 check retained revisions and monthly summaries separately',
    (tester) async {
      final store = DailyNotesStore(database);
      addTearDown(store.dispose);
      final native = ModNativeMonthRepository(
        store: ModMonthStore(database),
        diaries: diaries,
      );
      final topic = Diary.empty(type: DiaryType.tiptap)
          .copyWith(title: '阅读', tags: [longRecordTopicTag]);
      ModMonthMutation request(
        String id,
        int month, {
        bool summary = false,
        ModMonthMutation? parent,
      }) {
        final day = DateTime(2026, month, 7, 12);
        final doc = af.Document(
          root: af.pageNode(
            children: [
              if (id == 'updated')
                af.headingNode(level: 2, text: '合成原文$id')
              else
                af.paragraphNode(text: '合成原文$id'),
            ],
          ),
        );
        final body = DailyNotesDocumentEnvelope.encode(doc);
        doc.dispose();
        return ModMonthMutation(
          operationId: 'operation-$id',
          revisionId: 'revision-$id',
          blockId: parent?.blockId ?? 'block-$id',
          topicId: topic.id,
          monthKey: modMonthKey(day),
          dayKey: summary ? null : modDayKey(day),
          kind: summary ? 'summary' : 'entry',
          parentRevisionId: parent?.revisionId,
          occurredAtMs: day.millisecondsSinceEpoch,
          tiptapJson: body,
        );
      }

      Future<void> retain(
        ModMonthMutation m, {
        ModMonthMutation? source,
        String? claimedParent,
      }) {
        final slot =
            source?.blockId ??
            (m.kind == 'summary' ? 'summary' : 'append-synthetic');
        final base = source ?? m;
        final parent = claimedParent ?? m.parentRevisionId;
        return store.saveDraft(
          'long-record:${topic.id}:${base.monthKey}:$slot:edit',
          {
            'schemaVersion': 1,
            'blockId': m.blockId,
            'parentRevisionId': parent,
            'body': m.tiptapJson,
            'baselineBody': base.tiptapJson,
            'baselineEventMs': base.occurredAtMs,
            'baselineDay': base.dayKey,
            'occurredAtMs': m.occurredAtMs,
            'dayKey': m.dayKey,
            'attempt': {
              ...m.toJson(),
              'parentRevisionId': parent,
              'tiptapJson': m.tiptapJson,
            },
          },
        );
      }

      final entry = request('original', 10);
      final moved = request('moved', 11, parent: entry);
      final first = request('report', 10, summary: true);
      final edited = request('updated', 10, summary: true, parent: first);
      final latest = request('latest', 10, summary: true, parent: edited);
      final pending = request('pending', 11, summary: true);
      await tester.runAsync(() async {
        await store.open();
        await diaries.insertDiaries([topic], index: .skip);
        await retain(entry);
        await native.commit(entry);
        await retain(moved, source: entry);
        await native.commit(moved);
        await native.commit(first);
        await retain(edited, source: first);
        await native.commit(edited);
        await native.commit(latest);
        await retain(pending);
      });
      await mount(tester, size: const Size(430, 980));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      Future<int> writes() async =>
          (await database
                  .customSelect('SELECT total_changes() AS n')
                  .getSingle())
              .read<int>('n');
      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(l10n.dailynotesNavigation.health));
      final risks = find.text('恢复风险中心');
      await tester.scrollUntilVisible(
        risks,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tap(risks);
      final before = await writes();
      await tap(find.text('修订与月总结核对'));
      expect(find.text(entry.operationId), findsNothing);
      expect(find.text('追加条目修订 · 2026-11-07 · 已核实本机提交'), findsOneWidget);
      expect(find.text('月总结修订 · 2026-10 · 已核实本机提交'), findsOneWidget);
      expect(find.text('新建月总结 · 2026-11 · 提交结果未知'), findsOneWidget);
      await tap(find.text(moved.operationId));
      expect(find.text('追加条目修订'), findsOneWidget);
      expect(find.text(entry.revisionId), findsOneWidget);
      expect(find.text(moved.revisionId), findsOneWidget);
      await previewSubmission(tester, moved, '合成原文moved');
      await back();
      await tap(find.text(pending.operationId));
      expect(find.text('新建月总结'), findsOneWidget);
      expect(find.text('提交结果未知'), findsOneWidget);
      expect(find.text('父修订 ID'), findsNothing);
      expect(find.text('2026-11'), findsOneWidget);
      expect(find.text('只读查看本次提交'), findsNothing);
      expect(await writes(), before);
      await tester.runAsync(() async {
        await native.commit(pending);
      });
      await tap(find.byTooltip('重新核对'));
      await previewSubmission(tester, pending, '合成原文pending');
      final afterCommit = await writes();
      await back();
      await tap(find.text(edited.operationId));
      expect(find.text('月总结修订'), findsOneWidget);
      expect(find.text('已核实本机提交'), findsOneWidget);
      expect(find.text(first.revisionId), findsOneWidget);
      expect(find.text(edited.revisionId), findsOneWidget);
      expect(find.text(latest.revisionId), findsNothing);
      expect(find.textContaining('合成原文'), findsNothing);
      await previewSubmission(tester, edited, '合成原文updated');
      expect(await writes(), afterCommit);
      // Same slot and operation, but the retained copy no longer matches its parent.
      await tester.runAsync(
        () => retain(edited, source: first, claimedParent: entry.revisionId),
      );
      // The previously verified detail is still on screen. Opening the
      // preview must verify again, including on retry.
      await tap(find.text('只读查看本次提交'));
      expect(find.text('已无法核实这次提交，请返回重新核对。'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      await tap(find.text(l10n.common.retry));
      expect(find.text('已无法核实这次提交，请返回重新核对。'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      await back();
      expect(find.textContaining('原请求已变化或不可用'), findsOneWidget);
      await back();
      expect(find.text('月总结修订 · 2026-10 · 提交结果未知'), findsOneWidget);
      await back();
      await tap(find.text('长期记录追加核对'));
      expect(find.text(entry.operationId), findsOneWidget);
      expect(find.text(moved.operationId), findsNothing);
      expect(find.text(edited.operationId), findsNothing);
      expect(find.text(pending.operationId), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('DN-248 recovery risks separate reports from isolated copies', (
    tester,
  ) async {
    var reads = 0;
    await mount(tester, recoveryCopies: () async {
      reads++;
      return const ModRestoreInventorySnapshotV2([
        ModRestoreInventoryEntryV2(
          path: '/synthetic/copy',
          state: ModRestoreInventoryStateV2.recoveryRequired,
          bytes: null,
          files: null,
          activeDirectory: null,
        ),
      ]);
    });
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    final nav = l10n.dailynotesNavigation;
    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(nav.health));
    final risks = find.text('恢复风险中心');
    await tester.scrollUntilVisible(risks, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(risks).dy;
    await tap(risks);
    expect(find.text('待处理风险数量未知'), findsOneWidget);
    expect(reads, 0);
    await tap(find.text('查看隔离恢复副本'));
    expect(reads, 1);
    await tap(find.text('恢复工作区 1'));
    expect(find.text('/synthetic/copy'), findsOneWidget);
    expect(find.text('恢复事务未完成'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('/synthetic/copy'), findsNothing);
    expect(find.text('待处理风险数量未知'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(risks).dy, closeTo(y, 1));
    expect(find.text(nav.healthPending(count: 4)), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('DN-024 narrow recycle paths survive topic preview and cancel', (
    tester,
  ) async {
    final store = DailyNotesStore(database);
    addTearDown(store.dispose);
    await store.open();
    const prefix = '候鸟迁徙多年观测资料整理';
    const title = '春季沿岸野外调查手记';
    for (final side in ['东岸', '西岸']) {
      final folder = await store.createFolder('$prefix$side');
      final note = await store.saveNote(
        title: title,
        body: '样本',
        folderId: folder.id,
      );
      await store.deleteNote(note.id);
      final parent = await store.createTopic('$prefix$side');
      final topic = await store.createTopic(title, parentId: parent.id);
      await store.deleteTopic(topic.id);
    }
    final pending = store.pendingOperationCount;
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final nav = l10n.dailynotesNavigation;
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(nav.profile));
    await tester.scrollUntilVisible(
      find.text(nav.recycle),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tap(find.text(nav.recycle));
    final clipped = <String>[];
    for (final topics in [false, true]) {
      final chip = find.widgetWithText(
        ChoiceChip,
        topics ? nav.topics : nav.archiveNotes,
      );
      await tap(chip);
      final label = topics
          ? '$prefix东岸 / $title'
          : '${nav.archiveNotes} · $prefix东岸';
      final path = find.text(label);
      await tester.scrollUntilVisible(
        path,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(path), alignment: .45);
      await tester.pumpAndSettle();
      final row = find.ancestor(of: path, matching: find.byType(ListTile));
      for (final item in [
        path,
        find.descendant(of: row, matching: find.text(title)),
      ]) {
        final paragraph = tester.renderObject<RenderParagraph>(item);
        if (paragraph.didExceedMaxLines) {
          clipped.add(paragraph.text.toPlainText());
        }
      }
      if (topics) {
        final y = tester.getTopLeft(path).dy;
        await tap(path);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(TextButton, nav.restore).hitTestable(),
          findsWidgets,
        );
        await tap(find.text(l10n.common.cancel));
        expect(tester.getTopLeft(path).dy, closeTo(y, 1));
      }
      await tester.drag(find.byType(ListView), const Offset(0, 950));
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    }
    await store.refresh();
    expect(store.pendingOperationCount, pending);
    expect(store.deletedNotes, hasLength(2));
    expect(store.deletedTopics, hasLength(2));
    expect(clipped, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'DN-049 restore the right twin in My recycle bin and continue from its topic',
    (tester) async {
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final parent = await reader.createFolder('北线');
      final folder = await reader.createFolder('资料', parentId: parent.id);
      final other = await reader.createFolder('南线');
      final twinFolder = await reader.createFolder('资料', parentId: other.id);
      final active = await reader.createTopic('出行清单');
      final child = await reader.createTopic('路线图', parentId: active.id);
      final suspended = await reader.createTopic('旧行程');
      const title = '出行备忘';
      const body = '北门取票';
      final twin = await reader.saveNote(
        title: title,
        body: '南门取票',
        folderId: twinFolder.id,
      );
      await reader.deleteNote(twin.id);
      final note = await reader.saveNote(
        title: title,
        body: body,
        folderId: folder.id,
        tags: ['周末'],
      );
      await reader.linkNoteToTopics(note.id, [active.id, suspended.id]);
      await reader.deleteTopic(suspended.id);
      final pending = reader.pendingOperationCount;
      await mount(tester);
      final t = l10n.dailynotes;
      final nav = l10n.dailynotesNavigation;
      final page = find.byType(RichNoteEditorPage);
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapTab(tester, t.notesTitle, 2);
      await tap(find.text(title));
      await tap(find.byTooltip(t.unlockEditing));
      await tap(find.byKey(const ValueKey('note-document-more')));
      await tap(find.byKey(const ValueKey('note-document-delete')));
      await tap(find.widgetWithText(TextButton, t.delete));
      expect(page, findsNothing);
      await reader.refresh();
      expect(reader.notes, isEmpty);
      expect(reader.deletedNotes, hasLength(2));
      expect(reader.pendingOperationCount, pending + 1);

      await tapTab(tester, l10n.app.homeNavigatorDiary, 0);
      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.profile));
      await tester.scrollUntilVisible(
        find.text(nav.recycle),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tap(find.text(nav.recycle));
      await tap(find.widgetWithText(ChoiceChip, nav.archiveNotes));
      expect(find.text(title), findsNWidgets(2));
      expect(find.textContaining('南线 / 资料'), findsOneWidget);
      final row = find.widgetWithText(ListTile, body);
      expect(
        find.descendant(of: row, matching: find.textContaining('北线 / 资料')),
        findsOneWidget,
      );
      await tap(find.descendant(of: row, matching: find.text(nav.restore)));

      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('北线 / 资料')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text(active.title)),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          nav.recycleRestoreTrashedTopicLinks(names: suspended.title),
        ),
        findsOneWidget,
      );
      await tap(find.widgetWithText(TextButton, l10n.editor.toolbar.open));
      final restored = tester.widget<RichNoteEditorPage>(page).note!;
      expect(
        (restored.id, restored.folderId, restored.body),
        (note.id, folder.id, body),
      );
      expect(restored.tags, note.tags);
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .editable,
        isFalse,
      );
      await reader.refresh();
      expect(reader.pendingOperationCount, pending + 2);
      expect(reader.deletedNotes.single.id, twin.id);
      expect(reader.notesForTopic(active.id).single.id, note.id);
      expect(reader.notesForTopic(suspended.id), isEmpty);

      const edited = '北线出行备忘';
      await tap(find.byTooltip(t.unlockEditing));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('note-document-header')),
          matching: find.byType(TextField),
        ),
        edited,
      );
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byTooltip(t.savedLocally), findsOneWidget);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(find.text('南门取票'), findsOneWidget);
      for (final screen in [nav.recycle, nav.profile]) {
        expect(find.widgetWithText(AppBar, screen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(find.widgetWithText(ListTile, active.title));
      expect(find.widgetWithText(ListTile, child.title), findsOneWidget);
      await tap(find.widgetWithText(DailyNoteCard, edited));
      final reopened = tester.widget<RichNoteEditorPage>(page).note!;
      expect(
        (reopened.id, reopened.body, reopened.folderId),
        (note.id, body, folder.id),
      );
      await reader.refresh();
      expect(reader.notes.single.toJson(), reopened.toJson());
      expect(reader.deletedNotes.single.id, twin.id);
      expect(reader.topicsForNote(note.id).single.id, active.id);
      expect(reader.pendingOperationCount, pending + 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final replaced in [false, true]) {
    testWidgets(
      'DN-155 recheck new note destination after ${replaced ? 'folder replacement' : 'ancestor rename'}',
      (tester) async {
        final other = DailyNotesStore(database);
        await other.open();
        addTearDown(other.dispose);
        final east = await other.createFolder('东区');
        final folder = await other.createFolder('记录', parentId: east.id);
        final west = await other.createFolder('西区');
        await other.createFolder('记录', parentId: west.id);
        final t = l10n.dailynotes;
        await mount(tester, size: const Size(360, 800));
        await tapTab(tester, t.notesTitle, 2);

        Future<void> tap(Finder finder) async {
          await tester.tap(finder.hitTestable());
          await tester.pumpAndSettle();
        }

        await tap(find.widgetWithText(ActionChip, '东区 / 记录'));
        await tapAction(tester, t.create);
        final page = find.byType(RichNoteEditorPage);
        expect(tester.widget<RichNoteEditorPage>(page).folderId, folder.id);
        final header = find.byKey(const ValueKey('note-document-header'));
        final title = find.descendant(
          of: header,
          matching: find.byType(TextField),
        );
        af.EditorState editor() => tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState;
        const body = '保留这一行和原来的归属选择';
        await tester.enterText(title, '巡检');
        await editor().insertText(0, body, path: [0]);
        // A second store changes the destination before the first debounce fires.
        var target = folder;
        if (replaced) {
          await other.removeFolder(await other.planFolderRemoval(folder.id));
          target = await other.createFolder('记录', parentId: east.id);
          expect(target.id, isNot(folder.id));
        } else {
          await other.renameFolder(east.id, '东站');
        }
        final pending = other.pendingOperationCount;
        final path = other.folderPathSnapshot(target.id)!.path;
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        await other.refresh();
        expect(other.notes, isEmpty);
        expect(other.pendingOperationCount, pending);
        expect(find.byTooltip(t.savedLocally), findsNothing);
        expect(find.text(t.noteMoveSaveConflict), findsOneWidget);
        expect(
          find.descendant(of: header, matching: find.text('东区 / 记录')),
          findsOneWidget,
        );

        Future<void> choose() async {
          await tap(find.widgetWithText(TextButton, t.chooseFolder));
          final choice = find.byKey(ValueKey('note-folder-${target.id}'));
          expect(
            find.descendant(of: choice, matching: find.text(path)),
            findsOneWidget,
          );
          await tap(choice);
          expect(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text(path),
            ),
            findsOneWidget,
          );
        }

        await choose();
        await tap(find.widgetWithText(TextButton, t.cancel));
        await other.refresh();
        expect(other.notes, isEmpty);
        expect(other.pendingOperationCount, pending);
        expect(tester.widget<TextField>(title).controller!.text, '巡检');
        expect(DailyNotesDocumentEnvelope.plainText(editor().document), body);
        await choose();
        await tap(find.widgetWithText(TextButton, t.confirm));
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(find.byTooltip(t.savedLocally), findsOneWidget);
        await other.refresh();
        final saved = other.notes.single;
        expect(
          (saved.folderId, saved.title, saved.body),
          (target.id, '巡检', body),
        );
        expect(other.pendingOperationCount, pending + 1);

        await tap(find.byIcon(LucideIcons.arrowLeft));
        final card = find.byKey(ValueKey(saved.id));
        await tester.ensureVisible(card);
        await tap(card);
        expect(tester.widget<RichNoteEditorPage>(page).note!.id, saved.id);
        expect(
          find.descendant(of: header, matching: find.text(path)),
          findsOneWidget,
        );
        expect(DailyNotesDocumentEnvelope.plainText(editor().document), body);
        expect(editor().editable, isFalse);
        await other.refresh();
        expect(other.pendingOperationCount, pending + 1);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('nested folder note survives save, return and reopen', (
    tester,
  ) async {
    const title = 'R012 synthetic title';
    const body = 'R012 synthetic body';
    const folderName = 'R012 child';
    final seed = DailyNotesStore(database);
    await seed.open();
    final parent = await seed.createFolder('R012 parent');
    final child = await seed.createFolder(folderName, parentId: parent.id);
    expect(seed.notes, isEmpty);
    seed.dispose();

    final text = l10n.dailynotes;
    await mount(tester);
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(ActionChip, folderName));
    await tester.pumpAndSettle();
    await tapAction(tester, text.create);

    final titleField = find.descendant(
      of: find.byKey(const ValueKey('note-document-header')),
      matching: find.byType(TextField),
    );
    af.EditorState editor() => tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await tester.enterText(titleField, title);
    await editor().insertText(0, body, path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byTooltip(text.savedLocally), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();

    // The selected folder appears both in its chip and as the list heading.
    expect(find.text(folderName), findsNWidgets(2));
    expect(find.text(text.allNotes), findsOneWidget);
    await tester.ensureVisible(find.text(title));
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(titleField).controller!.text, title);
    expect(DailyNotesDocumentEnvelope.plainText(editor().document), body);

    final persisted = DailyNotesStore(database);
    await persisted.open();
    final note = persisted.notes.single;
    expect(
      note.id,
      tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note!
          .id,
    );
    expect(note.folderId, child.id);
    expect(note.title, title);
    expect(note.body, body);
    expect(persisted.notes.where((entry) => entry.folderId == null), isEmpty);
    persisted.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'DN-004 recent diary browses active category and exact tag peers',
    (tester) async {
      final category = Category.create(categoryName: '西岸调查');
      Diary entry(String id, int day, List<String> tags, {bool here = true}) {
        final doc = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: '日志 $id')]),
        );
        final content = DailyNotesDocumentEnvelope.encode(doc);
        doc.dispose();
        return Diary.empty(type: DiaryType.tiptap).copyWith(
          id: id,
          title: '观测',
          content: content,
          categoryId: here ? category.id : null,
          time: DateTime(2026, 5, day, 10).toUtc(),
          tags: tags,
        );
      }

      final source = entry('original', 8, ['潮汐', '清晨', '__moodiary_mod_other']);
      final sameDay = entry('same-day', 8, ['水位']);
      final another = entry('next-day', 9, ['潮汐时间']);
      final cross = entry('other-group', 10, ['潮汐'], here: false);
      final hidden = entry('archived', 11, ['潮汐']);
      final removed = entry('deleted', 12, ['潮汐']).copyWith(show: false);
      final topic = entry('long-topic', 13, ['潮汐', '__moodiary_mod_topic_v1']);
      await tester.runAsync(() async {
        await getIt<CategoryRepository>().insertACategory(category);
        await diaries.insertDiaries([
          source,
          sameDay,
          another,
          cross,
          hidden,
          removed,
          topic,
        ], index: .skip);
        await diaries.setDiaryArchived(hidden.id, archived: true);
      });
      final history = RecentVisits(getIt<IKVStorage>());
      for (final d in [topic, removed, hidden, source]) {
        history.record(RecentRecordKind.diary, d.id);
      }
      final t = l10n.dailynotes;
      final editor = find.byType(RichDiaryPage);
      final more = find.byKey(const ValueKey('diary-document-more'));
      final categoryRow = find.byKey(
        const ValueKey('diary-classification-category'),
      );
      Finder peer(Diary d) => find.byKey(ValueKey(('diary-peer', d.id)));
      Finder recent(Diary d) =>
          find.byKey(ValueKey((RecentRecordKind.diary, d.id)));
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(target, findsOneWidget);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder f) async {
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await mount(tester, size: const Size(390, 850));
      await tap(find.byTooltip(l10n.diary.allCategories));
      final menu = find.text(l10n.dailynotesNavigation.recent);
      await tester.ensureVisible(menu);
      await tap(menu);
      await waitFor(recent(source));
      for (final d in [hidden, removed, topic]) {
        expect(recent(d), findsNothing);
      }
      await tap(recent(source));
      await waitFor(more);
      final initial = tester.state(editor);
      await tap(more);
      await tap(find.widgetWithText(SimpleDialogOption, t.diaryClassification));
      await waitFor(categoryRow);
      expect(find.text('__moodiary_mod_other'), findsNothing);
      expect(
        find.byKey(const ValueKey('diary-classification-save')),
        findsNothing,
      );
      await tap(categoryRow);
      await waitFor(peer(sameDay));
      expect(peer(another), findsOneWidget);
      for (final d in [source, cross, hidden, removed, topic]) {
        expect(peer(d), findsNothing);
      }
      final date = MaterialLocalizations.of(tester.element(peer(sameDay)))
          .formatFullDate(sameDay.time.toLocal());
      expect(
        find.descendant(of: peer(sameDay), matching: find.textContaining(date)),
        findsOneWidget,
      );
      await tap(peer(sameDay));
      await waitFor(more);
      expect(tester.widget<RichDiaryPage>(editor).diary!.id, sameDay.id);
      expect(find.byTooltip(t.unlockEditing), findsOneWidget);
      await back();
      await waitFor(peer(sameDay));
      await back();
      await tap(find.text('潮汐'));
      await waitFor(peer(cross));
      for (final d in [source, sameDay, another, hidden, removed, topic]) {
        expect(peer(d), findsNothing);
      }
      await tap(peer(cross));
      await waitFor(more);
      expect(tester.widget<RichDiaryPage>(editor).diary!.id, cross.id);
      await back();
      await waitFor(peer(cross));
      await tester.runAsync(
        () => diaries.setDiaryArchived(cross.id, archived: true),
      );
      await tap(peer(cross));
      await waitFor(find.text(t.diaryReferencesEmpty));
      expect(editor, findsNothing);
      await back();
      await tap(find.text('清晨'));
      await waitFor(find.text(t.diaryReferencesEmpty));
      await back();
      await back();
      expect(tester.state(editor), same(initial));
      expect(find.byTooltip(t.unlockEditing), findsOneWidget);
      final stored = await tester.runAsync(
        () => diaries.getDiaryByBusinessId(source.id),
      );
      expect(stored!.content, source.content);
      expect(stored.tags, source.tags);
      expect(stored.categoryId, category.id);
      await back();
      await waitFor(recent(source));
      await tester.runAsync(
        () => diaries.setDiaryArchived(source.id, archived: true),
      );
      await tap(recent(source));
      await waitFor(recent(sameDay));
      expect(editor, findsNothing);
      expect(recent(source), findsNothing);
      expect(history.read().any((visit) => visit.id == source.id), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-174 recent active note keeps organization routes and rejects archive',
    (tester) async {
      final writer = DailyNotesStore(database);
      addTearDown(writer.dispose);
      await writer.open();
      final note = await writer.saveNote(title: '计划', body: '原文', tags: ['出行']);
      final hidden = await writer.saveNote(title: note.title, body: '归档');
      await writer.setNoteArchived(hidden.id, archived: true);
      final history = RecentVisits(getIt<IKVStorage>());
      history.record(RecentRecordKind.note, hidden.id);
      history.record(RecentRecordKind.note, note.id);
      Finder row(DailyNote n) =>
          find.byKey(ValueKey((RecentRecordKind.note, n.id)));
      Future<void> tap(Finder f) async {
        await tester.tap(f.hitTestable());
        await tester.pumpAndSettle();
      }

      await mount(tester, size: const Size(390, 850));
      await tap(find.byTooltip(l10n.diary.allCategories));
      final menu = find.text(l10n.dailynotesNavigation.recent);
      await tester.ensureVisible(menu);
      await tap(menu);
      expect(row(hidden), findsNothing);
      await tap(row(note));
      final editor = find.byType(RichNoteEditorPage);
      expect(tester.widget<RichNoteEditorPage>(editor).note!.id, note.id);
      await tap(find.byKey(const ValueKey('note-document-more')));
      expect(find.byKey(const ValueKey('note-current-topics')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-current-folder')), findsOneWidget);
      await tap(find.byKey(const ValueKey('note-document-tags')));
      await tap(find.widgetWithText(ListTile, '#出行'));
      await tap(find.widgetWithText(DailyNoteCard, note.title));
      expect(find.byTooltip(l10n.dailynotes.unlockEditing), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => writer.setNoteArchived(note.id, archived: true),
      );
      await tap(row(note));
      expect(editor, findsNothing);
      expect(row(note), findsNothing);
      expect(history.read().any((v) => v.id == note.id), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('DN-174 distinguish recent tasks and diaries before opening', (
    tester,
  ) async {
    final writer = DailyNotesStore(database);
    addTearDown(writer.dispose);
    await writer.open();
    final history = RecentVisits(getIt<IKVStorage>());
    final visit = DateTime(2026, 6, 10, 14);
    const title = '出发准备';
    final tasks = <DailyTask>[];
    for (final list in ['家庭', '公司', '公司']) {
      final task = await writer.saveTask(
        title: title,
        listName: list,
        dueAt: DateTime(2026, 6, 12),
      );
      tasks.add(task);
      history.record(
        RecentRecordKind.task,
        task.id,
        at: visit.add(Duration(minutes: tasks.length)),
      );
    }
    Diary entryOn(int day) {
      final doc = af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: '行程 $day')]),
      );
      final body = DailyNotesDocumentEnvelope.encode(doc);
      doc.dispose();
      return Diary.empty(type: DiaryType.tiptap).copyWith(
        id: 'trip-day-$day',
        title: title,
        content: body,
        time: DateTime(2026, 6, day, 9).toUtc(),
      );
    }

    final entries = [entryOn(8), entryOn(9)];
    await tester.runAsync(() => diaries.insertDiaries(entries, index: .skip));
    for (final entry in entries) {
      history.record(
        RecentRecordKind.diary,
        entry.id,
        at: visit.subtract(Duration(minutes: entry.time.day)),
      );
    }
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.diary.allCategories));
    await tester.pumpAndSettle();
    final recent = find.text(l10n.dailynotesNavigation.recent);
    await tester.ensureVisible(recent);
    await tester.tap(recent.hitTestable());
    await tester.pumpAndSettle();
    final dates = MaterialLocalizations.of(
      tester.element(find.byType(AppBar).first),
    );
    expect(find.text(dates.formatFullDate(visit)), findsOneWidget);
    final target = tasks.last;
    final row = find.byKey(ValueKey((RecentRecordKind.task, target.id)));
    Finder within(Finder item, String text) =>
        find.descendant(of: item, matching: find.textContaining(text));
    expect(within(row, target.listName), findsOneWidget);
    expect(within(row, dates.formatCompactDate(target.dueAt!)), findsOneWidget);
    expect(
      within(row, '#${target.id.substring(target.id.length - 6)}'),
      findsOneWidget,
    );
    await tester.tap(within(row, title).hitTestable());
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DailyNotesTodoEditorPage>(
            find.byType(DailyNotesTodoEditorPage),
          )
          .task!
          .id,
      target.id,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    final original = entries.last;
    final diary = find.byKey(ValueKey((RecentRecordKind.diary, original.id)));
    final scroll = find
        .descendant(
          of: find.byKey(const PageStorageKey('recent-visits')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(diary, 160, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(
      within(diary, dates.formatCompactDate(original.time.toLocal())),
      findsOneWidget,
    );
    double offset() => tester.state<ScrollableState>(scroll).position.pixels;
    final before = offset();
    expect(before, greaterThan(0));
    await tester.tap(within(diary, title).hitTestable());
    final reader = find.byType(RichDiaryPage);
    for (var i = 0; i < 60 && reader.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(
      tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary!.id,
      original.id,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(offset(), closeTo(before, 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final kind in [RecentRecordKind.note, RecentRecordKind.task]) {
    testWidgets(
      'DN-174 recent ${kind.name} rechecks the original after another store removes it',
      (tester) async {
        final writer = DailyNotesStore(database);
        addTearDown(writer.dispose);
        await writer.open();
        final history = RecentVisits(getIt<IKVStorage>());
        final at = DateTime(2026, 5, 12, 10);
        final isNote = kind == RecentRecordKind.note;
        Future<String> create(String body) async => isNote
            ? (await writer.saveNote(title: '交接', body: body)).id
            : (await writer.saveTask(title: '交接', body: body)).id;
        final removed = await create('南岸');
        final twin = await create('北岸');
        history.record(kind, removed, at: at);
        history.record(kind, twin, at: at.add(const Duration(minutes: 1)));
        for (var i = 0; i < 18; i++) {
          final task = await writer.saveTask(title: '事项 $i');
          history.record(
            RecentRecordKind.task,
            task.id,
            at: at.add(Duration(minutes: i + 2)),
          );
        }

        await mount(tester);
        Future<void> tap(Finder finder) async {
          await tester.tap(finder.hitTestable());
          await tester.pumpAndSettle();
        }

        final nav = l10n.dailynotesNavigation;
        await tap(find.byTooltip(l10n.diary.allCategories));
        final recent = find.text(nav.recent);
        await tester.ensureVisible(recent);
        await tap(recent);
        Finder row(String id) => find.byKey(ValueKey((kind, id)));
        final scroll = find
            .descendant(
              of: find.byKey(const PageStorageKey('recent-visits')),
              matching: find.byType(Scrollable),
            )
            .first;
        double offset() =>
            tester.state<ScrollableState>(scroll).position.pixels;
        await tester.scrollUntilVisible(row(removed), 200, scrollable: scroll);
        await tester.pumpAndSettle();
        expect(offset(), greaterThan(0));

        // Keep the drawer's snapshot on screen while a separate store commits.
        await (isNote
            ? writer.deleteNote(removed)
            : writer.deleteTask(removed));
        final pending = writer.pendingOperationCount;
        final visits = history.read().map((v) => (v.kind, v.id, v.at)).toList();
        await tap(row(removed));
        expect(find.byType(RichNoteEditorPage), findsNothing);
        expect(find.byType(DailyNotesTodoEditorPage), findsNothing);
        expect(find.text(nav.recycleRevisionConflict), findsOneWidget);
        expect(row(removed), findsNothing);
        expect(history.read().map((v) => (v.kind, v.id, v.at)), visits);
        expect(offset(), greaterThan(0));
        await tester.drag(find.byType(SnackBar), const Offset(0, 200));
        await tester.pumpAndSettle();
        final beforeOpen = offset();
        await tap(row(twin));
        final opened = isNote
            ? tester
                  .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
                  .note
                  ?.id
            : tester
                  .widget<DailyNotesTodoEditorPage>(
                    find.byType(DailyNotesTodoEditorPage),
                  )
                  .task
                  ?.id;
        expect(opened, twin);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(offset(), closeTo(beforeOpen, 1));
        await writer.refresh();
        expect(writer.pendingOperationCount, pending);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final editing in [true, false]) {
    testWidgets('DN-328 narrow settings return from editor=$editing', (
      tester,
    ) async {
      const channel = MethodChannel('io.material.plugins/dynamic_color');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      getIt.registerSingleton<FontRepository>(FontRepository(database));
      getIt.registerSingleton<ThemeManager>(ThemeManager());
      await mount(tester, size: const Size(320, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final app = l10n.app;
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(l10n.dailynotesNavigation.settings));
      final entry = find.text(editing ? app.diarySettings : app.themeMode);
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      final y = tester.getTopLeft(entry).dy;
      await tap(entry);
      if (editing) {
        final t = l10n.editor.toolbar;
        await tap(find.text(t.settingsTitle));
        bool clipped(String title) => tester
            .renderObject<RenderParagraph>(find.text(title))
            .didExceedMaxLines;
        final titleClipped = clipped(t.settingsTitle);
        await tap(find.byTooltip(t.removeTools));
        await tap(find.byType(SettingListTile).hitTestable().first);
        final countClipped = clipped(t.selectedCount(count: 1));
        expect(find.text(t.remove).hitTestable(), findsOneWidget);
        await tap(find.byType(CloseButton));
        expect(find.text(t.settingsTitle), findsOneWidget);
        await back();
        await back();
        expect((titleClipped, countClipped), (false, false));
      } else {
        expect(
          find.widgetWithText(SimpleDialogOption, app.themeModeSystem),
          findsOneWidget,
        );
        await tester.tap(
          find.widgetWithText(SimpleDialogOption, app.themeModeDark),
        );
        await tester.pumpAndSettle();
        expect(find.text(app.themeModeDark).hitTestable(), findsOneWidget);
        expect(MoodiaryKVs.themeMode.get(), 2);
      }
      expect(tester.getTopLeft(entry).dy, closeTo(y, 1));
      await back();
      await expectTabAndUnmount(tester, 0, app.homePageAddDiaryButton);
    });
  }

  testWidgets('DN-328 narrow about information and return', (
    tester,
  ) async {
    final previous = DeviceInfoPlatform.instance;
    DeviceInfoPlatform.instance = _AboutDevice();
    addTearDown(() => DeviceInfoPlatform.instance = previous);
    PackageInfo.setMockInitialValues(
      appName: 'DailyNotes',
      packageName: 'test.dailynotes',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    const channel = MethodChannel('io.material.plugins/dynamic_color');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    getIt.registerSingleton<FontRepository>(FontRepository(database));
    getIt.registerSingleton<ThemeManager>(ThemeManager());
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final app = l10n.app;
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(l10n.dailynotesNavigation.settings));
    final entry = find.text(app.about);
    await tester.scrollUntilVisible(
      entry,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(entry).dy;
    await tap(entry);
    for (final label in ['0.1.0+1', 'Android 15']) {
      final info = find.text(label);
      expect(info.hitTestable(), findsOneWidget);
      expect(tester.getRect(info).left, greaterThanOrEqualTo(16));
      expect(tester.getRect(info).right, lessThanOrEqualTo(304));
    }
    for (final label in [app.aboutSource, app.aboutLicenses, app.aboutPrivacy]) {
      final link = find.text(label);
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      expect(link.hitTestable(), findsOneWidget);
      if (label == app.aboutLicenses) {
        final top = tester.getTopLeft(link).dy;
        await tap(link);
        expect(find.byType(LicensePage), findsOneWidget);
        await back();
        expect(tester.getTopLeft(link).dy, closeTo(top, 1));
      }
    }
    await back();
    expect(tester.getTopLeft(entry).dy, closeTo(y, 1));
    await back();
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('DN-328 narrow language choices return without changing locale', (
    tester,
  ) async {
    const channel = MethodChannel('io.material.plugins/dynamic_color');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    getIt.registerSingleton<FontRepository>(FontRepository(database));
    getIt.registerSingleton<ThemeManager>(ThemeManager());
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final app = l10n.app;
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(l10n.dailynotesNavigation.settings));
    final entry = find.text(app.language);
    await tester.scrollUntilVisible(
      entry,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(entry).dy;
    final original = MoodiaryKVs.language.get();
    await tap(entry);
    for (final label in [
      app.languageSystem,
      app.languageSimplifiedChinese,
      app.languageEnglish,
    ]) {
      final option = find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text(label),
      );
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      expect(option.hitTestable(), findsOneWidget);
      final row = find.ancestor(
        of: option,
        matching: find.byType(SimpleDialogOption),
      );
      expect(
        tester.getRect(option).right,
        lessThanOrEqualTo(tester.getRect(row).right),
      );
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(MoodiaryKVs.language.get(), original);
    expect(tester.getTopLeft(entry).dy, closeTo(y, 1));
    await back();
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets(
    'DN-069 bottom drawer settings opens diary preferences and returns home',
    (tester) async {
      getIt.registerSingleton<ThemeManager>(ThemeManager());
      await mount(tester);
      final nav = l10n.dailynotesNavigation;
      final app = l10n.app;
      await tester.tap(find.byTooltip(l10n.diary.allCategories));
      await tester.pumpAndSettle();
      await tester.tap(find.text(nav.settings).hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(app.diarySettings).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(app.showWordCount).hitTestable(), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(app.diarySettings).hitTestable(), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectTabAndUnmount(tester, 0, app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-156 narrow footprint shows the selected date through reading',
    (tester) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day - 2);
      final records = [
        for (final hour in [9, 17])
          Diary.empty(type: DiaryType.tiptap).copyWith(
            title: '每日观察记录',
            time: DateTime(day.year, day.month, day.day, hour).toUtc(),
            content:
                '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph",'
                '"content":[{"type":"text","text":"观察 $hour"}]}]}',
          ),
      ];
      await tester.runAsync(() => diaries.insertDiaries(records, index: .skip));
      await mount(tester, size: const Size(320, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final nav = l10n.dailynotesNavigation;
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.profile));
      final cell = find.byKey(ValueKey(day));
      await tester.ensureVisible(cell);
      await tester.pumpAndSettle();
      final position = tester.getTopLeft(cell);
      final date = MaterialLocalizations.of(tester.element(cell))
          .formatFullDate(day);
      final clipped = <String>[];
      void checkDate(String screen) {
        final title = find.text(date).hitTestable();
        expect(title, findsOneWidget);
        final bounds = tester.getRect(title);
        final bar = tester.getRect(find.byType(AppBar).first);
        if (tester.renderObject<RenderParagraph>(title).didExceedMaxLines ||
            bounds.top < bar.top ||
            bounds.bottom > bar.bottom ||
            bounds.right > bar.right) {
          clipped.add(screen);
        }
      }

      await tap(cell);
      checkDate('list');
      final target = find.text('每日观察记录').last;
      await tap(target);
      checkDate('reader');
      expect(find.text('观察 17'), findsOneWidget);
      expect(find.text('观察 9'), findsNothing);
      final time = const TimeOfDay(
        hour: 17,
        minute: 0,
      ).format(tester.element(find.byType(AppBar).first));
      final timeVisible = find
          .textContaining(time)
          .hitTestable()
          .evaluate()
          .isNotEmpty;
      await tester.pageBack();
      await tester.pumpAndSettle();
      checkDate('return');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(cell), position);
      debugPrint(
        'Clipped date on $clipped, reading time visible: $timeVisible',
      );
      expect(clipped, isEmpty);
      expect(timeVisible, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('DN-156 footprint opens only visible originals for a local day', (
    tester,
  ) async {
    final nav = l10n.dailynotesNavigation;
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    Diary row(
      String title,
      String body, {
      List<String> tags = const [],
      bool show = true,
    }) => Diary.empty(type: DiaryType.tiptap).copyWith(
      title: title,
      content: body.isEmpty
          ? ''
          : '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph",'
                '"content":[{"type":"text","text":"$body"}]}]}',
      tags: tags,
      show: show,
      time: day.toUtc(),
    );
    final chosen = row('日记甲', '甲的正文');
    final topic = row('日常记录', '', tags: [ModDiary.topicTag]);
    final archived = row('归档日记', '不可看');
    await tester.runAsync(() async {
      await diaries.insertDiaries([
        chosen,
        row('日记乙', '乙的正文'),
        archived,
        row('已删除', '不可看', show: false),
        topic,
        row('旧版追加', '旧版正文', tags: ['${ModDiary.entryPrefix}${topic.id}']),
      ], index: .skip);
      await diaries.setDiaryArchived(archived.id, archived: true);
      await ModMonthStore(database).appendRevision(
        operationId: 'op-footprint-day',
        blockId: 'block-day',
        revisionId: 'rev-footprint-day',
        topicId: topic.id,
        monthKey: modMonthKey(now),
        kind: 'entry',
        parentRevisionId: null,
        dayKey: modDayKey(now),
        occurredAtMs: now.millisecondsSinceEpoch,
        tiptapJson: '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"本月追加"}]}]}',
      );
    });
    await mount(tester);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(nav.profile));
    await tap(find.byKey(ValueKey(DateTime(day.year, day.month, day.day - 1))));
    expect(find.text(nav.footprintEmpty), findsOneWidget);
    await back();
    await tap(find.byKey(ValueKey(day)));
    expect(find.text('归档日记'), findsNothing);
    expect(find.text('已删除'), findsNothing);
    expect(find.text('日记乙'), findsOneWidget);
    expect(find.text('日常记录'), findsNWidgets(2));
    await tap(find.text('日常记录').last);
    expect(find.text('本月追加'), findsOneWidget);
    await back();
    await tap(find.text('日常记录').first);
    expect(find.text('旧版正文'), findsOneWidget);
    await back();
    await tap(find.text('日记甲'));
    expect(find.text('甲的正文'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.runAsync(
      () => diaries.setDiaryArchived(chosen.id, archived: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('甲的正文'), findsNothing);
    expect(find.text(nav.footprintGone), findsOneWidget);
    await back();
    expect(find.text('日记乙'), findsOneWidget);
    await back();
    expect(find.text(nav.footprint), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-158 review months lead to visible writing days and back', (
    tester,
  ) async {
    final nav = l10n.dailynotesNavigation;
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    final previous = DateTime(now.year, now.month - 1);
    final day = DateTime(previous.year, previous.month, 12);
    Diary row(String title) => Diary.empty(type: DiaryType.tiptap).copyWith(
      title: title,
      content:
          '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph",'
          '"content":[{"type":"text","text":"$title 正文"}]}]}',
      time: day.toUtc(),
    );
    final archived = row('已归档');
    await tester.runAsync(() async {
      final setup = DailyNotesStore(database, clock: () => day);
      await setup.open();
      await setup.saveNote(title: '资料', body: '片段');
      await setup.createTopic('阅读');
      await setup.saveTask(title: '已完成', completed: true);
      await setup.saveTask(title: '进行中');
      await database.customStatement(
        'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
        ['usage:foreground:${previous.year * 100 + previous.month}', '3672000'],
      );
      setup.dispose();
      await diaries.insertDiaries([row('甲'), row('乙'), archived], index: .skip);
      await diaries.setDiaryArchived(archived.id, archived: true);
    });
    await mount(tester);
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    Future<void> reveal(Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tap(find.text(nav.profile));
    final chip = find.widgetWithText(ChoiceChip, nav.reviewKnowledge);
    await reveal(chip);
    await tap(chip);
    final month = find.byKey(ValueKey(('review-month', previous)));
    await reveal(month);
    await tap(month);
    final days = find.byKey(ValueKey(('review-day', day)));
    expect(find.byKey(ValueKey(('review-details', previous))), findsOneWidget);
    for (final (scope, count) in [
      (nav.reviewKnowledgeScope, 2),
      (nav.reviewTasksScope, 1),
    ]) {
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, scope),
          matching: find.text('$count'),
        ),
        findsOneWidget,
      );
    }
    expect(find.textContaining('1小时1分'), findsOneWidget);
    await reveal(days);
    await tap(days);
    expect(find.text('已归档'), findsNothing);
    expect(find.text('甲'), findsOneWidget);
    await tap(find.text('乙'));
    expect(find.text('乙 正文'), findsOneWidget);
    await back();
    await back();
    expect(days, findsOneWidget);
    final picker = find.byType(DropdownButton<int>);
    final label = MaterialLocalizations.of(tester.element(picker))
        .formatMonthYear(current);
    await tap(picker);
    await tap(find.text(label).last);
    expect(find.byKey(ValueKey(('review-details', current))), findsOneWidget);
    expect(days, findsNothing);
    await back();
    expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    final annual = find.text(nav.reviewAnnual(year: now.year));
    await reveal(annual);
    await tap(annual);
    expect(
      tester.widget<DropdownButton<int>>(picker).items,
      hasLength(now.month),
    );
    expect(find.byKey(ValueKey(('review-details', current))), findsOneWidget);
    await back();
    expect(annual, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-158 drawer shows local time in usage trend and annual review',
    (tester) async {
      final nav = l10n.dailynotesNavigation;
      final now = DateTime.now();
      await tester.runAsync(() async {
        final setup = DailyNotesStore(database);
        await setup.open();
        await database.customStatement(
          'INSERT INTO dn_metadata (key, value) VALUES (?, ?)',
          ['usage:foreground:${now.year * 100 + now.month}', '3672000'],
        );
        setup.dispose();
      });
      await mount(tester);
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.profile));
      final chip = find.widgetWithText(ChoiceChip, nav.reviewUsage);
      await tester.scrollUntilVisible(
        chip,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tap(chip);
      expect(find.text(nav.usageScope), findsOneWidget);
      expect(find.text('—'), findsNWidgets(5));
      final trend = find.ancestor(
        of: find.text(nav.usageScope),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(of: trend, matching: find.textContaining('1小时1分')),
        findsOneWidget,
      );
      final annual = find.widgetWithText(ListTile, nav.usageYear);
      await tester.scrollUntilVisible(
        annual,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(of: annual, matching: find.textContaining('1小时1分')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-069 profile reflects the restored diary on returning from recycle',
    (tester) async {
      final nav = l10n.dailynotesNavigation;
      Diary trashed(String title) => Diary.empty(type: DiaryType.tiptap)
          .copyWith(
            title: title,
            content:
                '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph",'
                '"content":[{"type":"text","text":"雨后散步"}]}]}',
            show: false,
          );
      final chosen = trashed('南岸');
      final other = trashed('北岸');
      await tester.runAsync(
        () => diaries.insertDiaries([chosen, other], index: .skip),
      );
      await mount(tester);
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> scrollTo(String label, double delta) async {
        await tester.scrollUntilVisible(
          find.text(label),
          delta,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
      }

      void expectCount(String label, int count) {
        final tile = find.widgetWithText(ListTile, label);
        expect(
          find.descendant(of: tile, matching: find.text('$count')),
          findsOneWidget,
          reason: label,
        );
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.profile));
      await tap(find.text(nav.totalWords));
      expectCount(nav.diaries, 0);
      expectCount(nav.diaryWords, 0);
      await scrollTo(nav.recycle, 160);
      await tap(find.text(nav.recycle));
      await tap(find.widgetWithText(ChoiceChip, nav.archiveDiary));
      await tap(find.text(nav.diaryRecycle));
      await tap(find.text(nav.recycleManage));
      await tap(find.widgetWithText(CheckboxListTile, chosen.title));
      await tap(find.text(nav.recycleRestoreSelected(count: 1)));
      expect(
        find.text(nav.recycleRestoreCounts(restored: 1, failed: 0)),
        findsOneWidget,
      );
      await tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(nav.recycleDone),
        ),
      );
      expect((await diaries.getDiaryByBusinessId(chosen.id))!.show, isTrue);
      expect((await diaries.getDiaryByBusinessId(other.id))!.show, isFalse);
      for (var i = 0; i < 2; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await scrollTo(nav.totalWords, -160);
      expectCount(nav.diaries, 1);
      expectCount(nav.diaryWords, 4);
      expectCount(nav.totalWords, 4);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-159/174 compact drawer reaches profile and calendar with large text',
    (tester) async {
      final store = DailyNotesStore(database);
      await store.open();
      final task = await store.saveTask(title: '回访书店', dueAt: DateTime.now());
      store.dispose();
      final text = l10n.dailynotesNavigation;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const insets = FakeViewPadding(top: 24, bottom: 16);
      tester.view.viewPadding = insets;
      tester.view.padding = insets;
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await mount(tester, size: const Size(640, 320));

      Future<void> open(String label) async {
        await tester.tap(find.byTooltip(l10n.diary.allCategories));
        await tester.pumpAndSettle();
        final drawer = find.byType(Drawer);
        final menu = find.descendant(
          of: drawer,
          matching: find.byType(ListView),
        );
        final settings = find.descendant(
          of: drawer,
          matching: find.text(text.settings),
        );
        expect(tester.getSize(menu).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
        expect(
          find
              .descendant(of: drawer, matching: find.text('DailyNotes'))
              .hitTestable(),
          findsOneWidget,
        );
        expect(find.text(text.preview).hitTestable(), findsOneWidget);
        expect(find.text(text.localOnlyWarning).hitTestable(), findsOneWidget);
        expect(settings.hitTestable(), findsOneWidget);
        final bottom = tester.getCenter(settings);
        final entry = find.descendant(of: drawer, matching: find.text(label));
        await tester.scrollUntilVisible(
          entry.hitTestable(),
          72,
          scrollable: find
              .descendant(of: menu, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(settings), bottom);
        expect(settings.hitTestable(), findsOneWidget);
        await tester.tap(entry.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await open(text.profile);
      expect(find.text(text.footprint).hitTestable(), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await open(text.calendar);
      final tile = find.byKey(ValueKey('calendar-task-${task.id}'));
      await tester.scrollUntilVisible(
        tile,
        125,
        scrollable: find
            .descendant(
              of: find.byKey(const PageStorageKey('calendar-and-day-entries')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        find
            .descendant(of: tile, matching: find.text(task.title))
            .hitTestable(),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.byTooltip(l10n.diary.allCategories).hitTestable(),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('DN-175 drawer opens unverified attachments without resolving unsafe names', (
    tester,
  ) async {
    final text = l10n.dailynotesNavigation;
    await mount(tester, size: const Size(360, 800));
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).hitTestable());
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip(l10n.diary.allCategories));
    await tester.pumpAndSettle();
    await tap(text.health);
    await tester.runAsync(() async {
      await database.customStatement('''
        INSERT INTO diaries (id,title,content,content_text,time,last_modified,show,type)
        VALUES ('test-diary','private-title','','private-body',0,0,1,'tiptap')
      ''');
      await database.customStatement('''
        INSERT INTO diary_media (diary_id,kind,seq,file_name) VALUES
        ('test-diary','image',0,'../private.jpg'),
        ('test-diary','image',1,'../private.jpg'),
        ('test-diary','unknown-kind',0,'private-data')
      ''');
    });
    Future<int> writes() async => (await database
        .customSelect('SELECT total_changes() AS n')
        .getSingle()).read<int>('n');
    final before = await tester.runAsync(writes);
    await tap(text.attachments);
    expect(find.text(text.attachmentIssues), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.text(text.runAttachmentFileCheck));
      await tester.pump();
      await writes();
    });
    await tester.pumpAndSettle();
    final counts = text.attachmentFileCounts(present: 0, missing: 0, unverified: 2);
    expect(find.textContaining(counts), findsOneWidget);
    await tap(text.attachments);
    await tap(text.attachmentIssues);
    expect(find.text(counts), findsOneWidget);
    expect(find.textContaining(text.attachmentInvalidName), findsOneWidget);
    expect(find.textContaining(text.attachmentUnsupportedKind), findsOneWidget);
    expect(find.text(text.attachmentHiddenName), findsNWidgets(2));
    expect(find.textContaining('private'), findsNothing);
    expect(find.textContaining('unknown-kind'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tap(l10n.common.close);
    expect(find.textContaining(counts), findsOneWidget);
    expect(await tester.runAsync(writes), before);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets(
    'DN-220 drawer deep check finds broken links a quick check misses',
    (tester) async {
      final text = l10n.dailynotesNavigation;
      // This disposable in-memory fixture simulates two old dangling rows.
      await tester.runAsync(() async {
        await database.customStatement('''
          INSERT INTO diary_tags (diary_id, seq, tag) VALUES
            ('missing-diary', 0, 'private-tag-a'),
            ('missing-diary', 1, 'private-tag-b')
        ''');
        await database.customStatement('PRAGMA foreign_keys = ON');
        final quick = await database.customSelect('PRAGMA quick_check').get();
        expect(quick.single.data.values.single, 'ok');
        final broken = await database
            .customSelect('PRAGMA foreign_key_check')
            .get();
        expect(broken, hasLength(2));
      });
      await mount(tester, size: const Size(360, 760));
      await tester.tap(find.byTooltip(l10n.diary.allCategories));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(text.health));
      await tester.tap(find.text(text.health));
      await tester.pumpAndSettle();

      Future<int> changes() async =>
          (await database
                  .customSelect('SELECT total_changes() AS n')
                  .getSingle())
              .read<int>('n');

      Future<void> inspect(String label) async {
        await tester.tap(find.text(text.localDatabase));
        await tester.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.text(label));
          await tester.pump();
          await changes();
          await tester.pumpAndSettle();
        });
        await tester.pumpAndSettle();
      }

      final before = await tester.runAsync(changes);
      expect(find.text(text.healthPending(count: 4)), findsOneWidget);
      await inspect(text.runDeepCheck);
      expect(find.text(text.healthIssues(count: 1)), findsOneWidget);
      expect(
        find.text(text.deepCheckReferencesIssue(count: 2)),
        findsOneWidget,
      );
      // A later quick check cannot clear a known relational issue.
      await inspect(text.runLocalCheck);
      expect(find.text(text.healthIssues(count: 1)), findsOneWidget);
      expect(
        find.text(text.deepCheckReferencesIssue(count: 2)),
        findsOneWidget,
      );
      await tester.tap(find.text(text.localDatabase));
      await tester.pumpAndSettle();
      final details = tester.widget<SelectableText>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SelectableText),
        ),
      );
      expect(details.data, contains(text.deepCheckStructureOk));
      expect(details.data, contains('diary_tags → diaries'));
      expect(details.data, isNot(contains('private-tag')));
      expect(details.data, isNot(contains('missing-diary')));
      expect(await tester.runAsync(changes), before);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> openCustomization(WidgetTester tester) async {
    await tester.tap(find.byTooltip(l10n.diary.allCategories));
    await tester.pumpAndSettle();
    final customize = find.text(l10n.dailynotesNavigation.customize);
    await tester.ensureVisible(customize);
    await tester.tap(customize);
    await tester.pumpAndSettle();
  }

  Future<void> openStyles(WidgetTester tester) async {
    await openCustomization(tester);
    await tester.tap(find.byKey(const ValueKey('daily-notes-style-menu')));
    await tester.pumpAndSettle();
  }

  Finder choice(String letter) =>
      find.byKey(ValueKey('daily-notes-style-$letter'));
  Future<void> tapStyle(WidgetTester tester, DailyNotesStyle style) async {
    final option = choice(style.code);
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(choice(style.code), findsNothing);
    expect(ThemeStylePreference(getIt<IKVStorage>()).read(), style);
    expect(tester.takeException(), isNull);
  }

  testWidgets('DN-288 narrow accent palette keeps selection readable', (
    tester,
  ) async {
    const channel = MethodChannel('io.material.plugins/dynamic_color');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    getIt.registerSingleton<FontRepository>(FontRepository(database));
    getIt.registerSingleton<ThemeManager>(ThemeManager());
    await mount(tester, size: const Size(320, 720), watchTheme: true);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await openStyles(tester);
    expect(tester.widget<ListTile>(choice('C')).selected, isTrue);
    await tapStyle(tester, DailyNotesStyle.d);
    await openCustomization(tester);
    await tester.tap(find.text(l10n.app.accentTitle).hitTestable());
    await tester.pumpAndSettle();
    final palette = find.byType(MSwatchRow);
    final tiles = find.descendant(
      of: palette,
      matching: find.byType(AspectRatio),
    );
    final colors = tester.widget<MSwatchRow>(palette).swatches;
    expect(tiles.hitTestable(), findsNWidgets(colors.length));
    final width = tester.getSize(tiles.last).width;
    await tester.tap(tiles.last);
    await tester.pumpAndSettle();
    final selected = tester.widget<MSwatchRow>(palette).selected;
    expect(selected, colors.last);
    expect(
      find.descendant(of: tiles.last, matching: find.byIcon(LucideIcons.check)),
      findsOneWidget,
    );
    final hex = hexOfColor(selected);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.text(hex).first,
    );
    final lines = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: hex.length),
        )
        .map((box) => box.top)
        .toSet();
    final clipped = tester
        .renderObject<RenderParagraph>(find.text(l10n.app.accentCustomTitle))
        .didExceedMaxLines;
    debugPrint(
      'Swatch width $width, hex lines ${lines.length}, title clipped $clipped',
    );
    await tester.tap(
      find.widgetWithText(TextButton, l10n.common.save).hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(MoodiaryKVs.themeAccentColor.get(), selected.toARGB32());
    await openStyles(tester);
    expect(tester.widget<ListTile>(choice('D')).selected, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(width, greaterThanOrEqualTo(48));
    expect(lines, hasLength(1));
    expect(clipped, isFalse);
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets(
    'DN-159/288 drawer accent applies on save and keeps the chosen style',
    (tester) async {
      // The test device has no system palette. Build the custom theme normally.
      const channel = MethodChannel('io.material.plugins/dynamic_color');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      getIt.registerSingleton<FontRepository>(FontRepository(database));
      getIt.registerSingleton<ThemeManager>(ThemeManager());
      await mount(tester, watchTheme: true);
      await openStyles(tester);
      await tapStyle(tester, DailyNotesStyle.d);

      final palette = find.byType(MSwatchRow);
      MSwatchRow swatches() => tester.widget<MSwatchRow>(palette);
      Future<void> openAccent() async {
        await openCustomization(tester);
        final entry = find
            .widgetWithIcon(ListTile, LucideIcons.palette)
            .hitTestable();
        final tile = tester.widget<ListTile>(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(l10n.app.accentCustomTitle), findsOneWidget);
        expect((tile.title as Text).data, l10n.app.accentTitle);
      }

      Future<Color> pick(int index) async {
        final color = swatches().swatches[index];
        await tester.tap(
          find
              .descendant(of: palette, matching: find.byType(AspectRatio))
              .at(index),
        );
        await tester.pumpAndSettle();
        expect(swatches().selected, color);
        return color;
      }

      await openAccent();
      final original = MoodiaryKVs.themeAccentColor.get();
      final picked = await pick(3);
      expect(picked.toARGB32(), isNot(original));
      expect(MoodiaryKVs.themeAccentColor.get(), original);
      await tester.tap(find.widgetWithText(TextButton, l10n.common.save));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(MoodiaryKVs.themeAccentMode.get(), ThemeAccentMode.custom.index);
      expect(MoodiaryKVs.themeAccentColor.get(), picked.toARGB32());
      expect(
        Theme.of(tester.element(find.byType(MNavBar))).colorScheme.primary,
        resolveColorScheme(Brightness.light, MuiAccent.seeded(picked)).primary,
      );
      expect(
        ThemeStylePreference(getIt<IKVStorage>()).read(),
        DailyNotesStyle.d,
      );

      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      await openAccent();
      expect(swatches().selected, picked);
      expect(find.text(hexOfColor(picked)), findsWidgets);
      final preview = await pick(6);
      expect(find.text(hexOfColor(preview)), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openAccent();
      expect(swatches().selected, picked);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets(
    'DN-288 drawer style follows task creation, history and reopening by ID',
    (tester) async {
      final t = l10n.dailynotes;
      final nav = find.byType(MNavBar);
      final editor = find.byType(DailyNotesTodoEditorPage);
      final history = find.byType(TodoCompletionHistoryPage);
      (Color, Color?, ShapeBorder?, double?) surfaces(Finder page) {
        final theme = Theme.of(tester.element(page));
        final card = theme.cardTheme;
        return (
          theme.scaffoldBackgroundColor,
          card.color,
          card.shape,
          card.elevation,
        );
      }

      await mount(tester);
      final defaultStyle = surfaces(nav);
      await openStyles(tester);
      await tapStyle(tester, DailyNotesStyle.d);
      final layers = surfaces(nav);
      expect(layers, isNot(defaultStyle));

      await tapTab(tester, t.todosTitle, 1);
      await tapAction(tester, t.addTask);
      expect(surfaces(editor), layers, reason: 'Task creation lost style D');
      final store = tester.widget<DailyNotesTodoEditorPage>(editor).store;
      const title = '合成待办 · 核对风格';
      await tester.enterText(
        find.descendant(of: editor, matching: find.byType(TextField)).first,
        title,
      );
      await tester.tap(find.widgetWithText(TextButton, t.save));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      final id = store.tasks.single.id;
      expect(surfaces(nav), layers);

      await tester.tap(find.byTooltip(t.todoHistory));
      await tester.pumpAndSettle();
      expect(surfaces(history), layers);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(surfaces(nav), layers);
      await tapTab(tester, l10n.app.homeNavigatorDiary, 0);
      await openStyles(tester);
      await tapStyle(tester, DailyNotesStyle.a);
      final minimal = surfaces(nav);
      expect(minimal, isNot(layers));
      expect(minimal, isNot(defaultStyle));
      expect(store.pendingOperationCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // Re-enter through the saved preference and SQLite, with a fresh router.
      await mount(tester);
      await tapTab(tester, t.todosTitle, 1);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(surfaces(editor), minimal);
      final reopened = tester.widget<DailyNotesTodoEditorPage>(editor);
      expect(reopened.task?.id, id);
      expect(reopened.task?.title, title);
      expect(reopened.store.tasks, hasLength(1));
      await backToTab(tester, 1, t.addTask, useToolbar: true);
    },
  );

  testWidgets(
    'drawer style applies on tap and stays separate from diary dates',
    (tester) async {
      const key = 'dailynotes.theme-style.v1';
      final storage = getIt<IKVStorage>();
      final preference = ThemeStylePreference(storage);
      final record = Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'Style acceptance diary',
        content: '{"type":"doc","content":[{"type":"paragraph"}]}',
        time: DateTime(2026, 11, 14, 16),
      );
      await tester.runAsync(
        () => diaries.insertDiaries([record], index: .skip),
      );
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await mount(tester, size: const Size(320, 830));

      final note = find.text(record.title);
      for (var i = 0; i < 40 && note.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      expect(note, findsOneWidget);
      final original = (await tester.runAsync(diaries.getAllDiaries))!.single;
      final nav = find.byType(MNavBar);
      Color canvas() => Theme.of(tester.element(nav)).scaffoldBackgroundColor;
      (Color?, ShapeBorder?, double?) styleSurface() {
        final theme = Theme.of(tester.element(nav));
        return (
          theme.cardTheme.color,
          theme.cardTheme.shape,
          theme.cardTheme.elevation,
        );
      }

      Future<void> selectLayout(DiaryDateLayout layout) async {
        await tester.tap(find.byTooltip(l10n.diary.sortTitle).hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.dailynotes.diaryDateLayout));
        await tester.pumpAndSettle();
        final option = find.byWidgetPredicate(
          (w) =>
              w is MSheetOptionTile<DiaryDateLayout> &&
              w.option.value == layout,
        );
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await selectLayout(DiaryDateLayout.dateRail);
      final rail = find.byKey(const ValueKey('diary-date-rail'));
      expect(rail, findsOneWidget);
      final before = canvas();
      final initialCards = styleSurface();
      expect(storage.get<String>(key), isNull);
      await openStyles(tester);
      expect(tester.widget<ListTile>(choice('C')).selected, isTrue);
      expect(storage.get<String>(key), isNull);
      await tapStyle(tester, DailyNotesStyle.d);
      final selected = canvas();
      final layerCards = styleSurface();
      expect(selected, isNot(before));
      expect(layerCards, isNot(initialCards));
      expect(rail, findsOneWidget);
      expect(note, findsOneWidget);

      await tapTab(tester, l10n.dailynotes.todosTitle, 1);
      expect(canvas(), selected);
      await tapTab(tester, l10n.dailynotes.notesTitle, 2);
      expect(canvas(), selected);
      await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
      expect(canvas(), selected);
      await tapTab(tester, l10n.app.homeNavigatorDiary, 0);
      expect(rail, findsOneWidget);
      await selectLayout(DiaryDateLayout.continuous);
      expect(rail, findsNothing);
      expect(canvas(), selected);
      expect(preference.read(), DailyNotesStyle.d);

      // Remount the real shell using the same persistent settings service.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await mount(tester, size: const Size(320, 830));
      expect(canvas(), selected);
      await openStyles(tester);
      expect(tester.widget<ListTile>(choice('D')).selected, isTrue);
      await tapStyle(tester, DailyNotesStyle.a);
      final minimalCards = styleSurface();
      await openStyles(tester);
      await tapStyle(tester, DailyNotesStyle.b);
      final lightCards = styleSurface();
      await openStyles(tester);
      await tapStyle(tester, DailyNotesStyle.c);
      expect(canvas(), before);
      expect({
        initialCards,
        layerCards,
        minimalCards,
        lightCards,
      }, hasLength(4));
      final remaining = (await tester.runAsync(diaries.getAllDiaries))!.single;
      expect(
        (remaining.id, remaining.title, remaining.content),
        (original.id, original.title, original.content),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final changed in [false, true]) {
    testWidgets(
      changed
          ? 'DN-238 stale draft selection cannot open a replacement under the same key'
          : 'DN-238 preview same-day drafts and continue only the selected one',
      (tester) async {
        final topic = Diary.empty(type: DiaryType.tiptap)
            .copyWith(title: '步行', tags: [longRecordTopicTag]);
        final now = DateTime.now();
        final day = modDayKey(now);
        final month = modMonthKey(now);
        final prefix = 'long-record:${topic.id}:$month:';
        final first = '${prefix}append-first:edit';
        final second = '${prefix}append-second:edit';
        Map<String, Object?> payload(String id, String tail) {
          final doc = af.Document(
            root: af.pageNode(
              children: [
                for (final text in ['今天', '沿河散步', tail])
                  af.paragraphNode(text: text),
              ],
            ),
          );
          final body = DailyNotesDocumentEnvelope.encode(doc);
          doc.dispose();
          return {
            'schemaVersion': 1,
            'blockId': id,
            'body': body,
            'dayKey': day,
            'occurredAtMs': now.millisecondsSinceEpoch,
            'baselineBody': '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
            'baselineDay': day,
            'baselineEventMs': now.millisecondsSinceEpoch,
          };
        }

        final a = payload('first', '经过南桥');
        final b = payload('second', '经过北桥');
        final replacement = payload('other', '经过东桥');
        final seed = DailyNotesStore(database);
        addTearDown(seed.dispose);
        await tester.runAsync(() async {
          await diaries.insertDiaries([topic], index: .skip);
        });
        await seed.open();
        await seed.saveDraft(first, a);
        await seed.saveDraft(second, b);
        Future<void> tap(Finder target) async {
          for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        Future<int> writes() async =>
            (await database
                    .customSelect('SELECT total_changes() AS n')
                    .getSingle())
                .read<int>('n');

        await mount(tester);
        await tap(find.byKey(ValueKey('long-record-${topic.id}-home')));
        final row = find.byKey(ValueKey(second));
        expect(row, findsOneWidget);
        final composer = find.byType(ModMonthComposer);
        final preview = find.byTooltip(l10n.editor.toolbar.preview);
        if (changed) {
          await seed.saveDraft(second, replacement);
          await tap(row);
          expect(composer, findsNothing);
          expect(
            find.text(l10n.dailynotesNavigation.recycleRevisionConflict),
            findsOneWidget,
          );
          expect(find.text('今天\n沿河散步\n经过东桥'), findsOneWidget);
          await tap(find.byKey(const ValueKey('long-record-document-actions')));
          await tap(find.byKey(const ValueKey('long-record-document-archive')));
          expect(tester.widget<ListTile>(row).onTap, isNull);
          expect(
            tester
                .widget<IconButton>(
                  find.descendant(of: row, matching: find.byType(IconButton)),
                )
                .onPressed,
            isNull,
          );
        } else {
          final before = await writes();
          expect(preview, findsNWidgets(2));
          await tap(preview.first);
          expect(
            tester.widget<SelectableText>(find.byType(SelectableText)).data,
            '今天\n沿河散步\n经过南桥',
          );
          await tap(find.text(l10n.common.close));
          await tap(preview.last);
          expect(
            tester.widget<SelectableText>(find.byType(SelectableText)).data,
            '今天\n沿河散步\n经过北桥',
          );
          expect(composer, findsNothing);
          expect(await writes(), before);
          await tap(find.text(l10n.dailynotes.keepEditing));
          final widget = tester.widget<ModMonthComposer>(composer);
          expect(widget.draftKey, second);
          expect(widget.initialDraft!['blockId'], 'second');
          final editor = tester
              .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
              .editorState;
          await editor.insertText('经过北桥'.length, '看花', path: [2]);
          await tester.pumpAndSettle();
          await tap(find.byTooltip(l10n.common.close));
          await tap(find.text(l10n.month.retainAndLeave));
          await tap(preview.last);
          expect(
            tester.widget<SelectableText>(find.byType(SelectableText)).data,
            '今天\n沿河散步\n经过北桥看花',
          );
          await tap(find.text(l10n.common.close));
        }

        final check = DailyNotesStore(database);
        addTearDown(check.dispose);
        await check.open();
        expect(check.draftsWithPrefix(prefix), hasLength(2));
        expect(check.draft(first), a);
        final retained = check.draft(second)!;
        if (changed) {
          expect(retained, replacement);
        } else {
          expect(retained['blockId'], 'second');
          expect(modBlockText(retained['body'] as String), '今天\n沿河散步\n经过北桥看花');
        }
        expect(
          await ModMonthStore(database)
              .readMonth(topicId: topic.id, monthKey: month),
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('DN-271 narrow archive keeps tabs, topic and return context', (
    tester,
  ) async {
    final topics = List.generate(
      12,
      (i) => Diary.empty(type: DiaryType.tiptap).copyWith(
        id: 'travel-$i',
        title: '春季旅行每日观察记录$i',
        time: DateTime(2026, 4, 20 - i).toUtc(),
        tags: [longRecordTopicTag],
      ),
    );
    final seed = DailyNotesStore(database);
    addTearDown(seed.dispose);
    await seed.open();
    await tester.runAsync(() => diaries.insertDiaries(topics, index: .skip));
    for (final topic in topics) {
      await seed.setLongRecordArchived(topic.id, archived: true);
    }
    await mount(tester, size: const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final nav = l10n.dailynotesNavigation;
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    final clipped = <String>[];
    void checkText(Finder finder) {
      final p = tester.renderObject<RenderParagraph>(finder);
      if (p.didExceedMaxLines) clipped.add(p.text.toPlainText());
    }

    await tap(find.byTooltip(l10n.diary.allCategories));
    await tester.ensureVisible(find.text(nav.archive));
    await tap(find.text(nav.archive));
    for (final label in [
      nav.archiveDiary,
      nav.archiveNotes,
      nav.archiveLongRecords,
    ]) {
      checkText(find.text(label).hitTestable());
    }
    await tap(find.widgetWithText(Tab, nav.archiveNotes));
    checkText(find.text(l10n.dailynotes.ordinaryNotes).hitTestable());
    await tap(find.widgetWithText(Tab, l10n.dailynotes.knowledgeBase));
    await tap(find.widgetWithText(Tab, nav.archiveLongRecords));
    final list = find.byKey(const PageStorageKey('archive-long-records'));
    for (var i = 0; i < 60 && list.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pumpAndSettle();
    }
    final scroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    final target = topics[8];
    final row = find.byKey(ValueKey('long-record-${target.id}-all'));
    await tester.scrollUntilVisible(row, 180, scrollable: scroll);
    await Scrollable.ensureVisible(tester.element(row), alignment: .4);
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(row).dy;
    final title = find.descendant(of: row, matching: find.text(target.title));
    checkText(title);
    debugPrint('clipped labels: $clipped');
    expect(
      find
          .descendant(of: row, matching: find.byTooltip(l10n.common.more))
          .hitTestable(),
      findsOneWidget,
    );
    await tap(title);
    expect(
      tester.widget<ModMonthPage>(find.byType(ModMonthPage)).topicId,
      target.id,
    );
    final status = find.textContaining(l10n.dailynotes.archiveSucceeded);
    for (var i = 0; i < 60 && status.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pumpAndSettle();
    }
    final marked = status.hitTestable().evaluate().isNotEmpty;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row).dy, closeTo(y, 1));
    expect(seed.isLongRecordArchived(target.id), isTrue);
    expect(clipped, isEmpty);
    expect(marked, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-271 archived namesakes open their own read-only revisions directly',
    (tester) async {
      final day = DateTime(2026, 9, 12, 10);
      Diary topic(String id) => Diary.empty(type: DiaryType.tiptap).copyWith(
        id: id,
        title: '散步',
        time: day.toUtc(),
        tags: [longRecordTopicTag],
      );
      // Same title, creation time and short display code.
      final north = topic('walk-north-123456');
      final south = topic('walk-south-123456');
      final native = ModMonthStore(database);
      Future<void> seed(Diary item, String text) async {
        final doc = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: text)]),
        );
        final body = DailyNotesDocumentEnvelope.encode(doc);
        doc.dispose();
        await native.appendRevision(
          operationId: 'op-${item.id}',
          blockId: 'block-${item.id}',
          revisionId: 'revision-${item.id}',
          parentRevisionId: null,
          topicId: item.id,
          monthKey: modMonthKey(day),
          kind: 'entry',
          dayKey: modDayKey(day),
          occurredAtMs: day.millisecondsSinceEpoch,
          tiptapJson: body,
        );
      }

      await tester.runAsync(() async {
        final store = DailyNotesStore(database);
        try {
          await store.open();
          await diaries.insertDiaries([north, south], index: .skip);
          await seed(north, '北岸观鸟');
          await seed(south, '南岸听雨');
          for (final item in [north, south]) {
            await store.setLongRecordArchived(item.id, archived: true);
          }
        } finally {
          store.dispose();
        }
      });
      await mount(tester, size: const Size(360, 820));
      final nav = l10n.dailynotesNavigation;
      Finder row(Diary item) =>
          find.byKey(ValueKey('long-record-${item.id}-all'));
      Finder marker(Diary item) => find.textContaining('#${item.id}');
      Finder more(Diary item) => find.descendant(
        of: row(item),
        matching: find.byTooltip(l10n.common.more),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(finder, findsOneWidget);
      }

      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      Future<int> changes() async =>
          (await database
                  .customSelect('SELECT total_changes() AS n')
                  .getSingle())
              .read<int>('n');

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.archive));
      await tap(find.widgetWithText(Tab, nav.archiveLongRecords));
      await waitFor(row(south));
      final store = tester
          .widget<DailyNotesArchivePage>(find.byType(DailyNotesArchivePage))
          .store;
      final before = await changes();
      final history = find.text(l10n.month.revisionHistory);
      await tap(more(south));
      expect(history.hitTestable(), findsOneWidget);
      expect(find.text('散步 · #${south.id}'), findsOneWidget);
      expect(find.text(l10n.month.append), findsNothing);
      for (final item in [north, south]) {
        expect(
          find.descendant(of: row(item), matching: marker(item)),
          findsOneWidget,
        );
      }
      await tap(history);
      final revision = find.byKey(ValueKey('revision-${south.id}'));
      await waitFor(revision);
      expect(marker(south), findsOneWidget);
      expect(find.byKey(ValueKey('revision-${north.id}')), findsNothing);
      expect(find.byType(ModMonthPage), findsNothing);
      await tap(revision);
      await waitFor(find.text('南岸听雨'));
      expect(find.text('北岸观鸟'), findsNothing);
      expect(marker(south), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).readOnly,
        isTrue,
      );
      await back();
      await back();
      expect(row(south), findsOneWidget);
      expect(await changes(), before);
      expect(store.isLongRecordArchived(south.id), isTrue);
      expect(store.isLongRecordArchived(north.id), isTrue);

      // An outstanding menu must not act on a row which has left this tab.
      await tap(more(north));
      await tester.runAsync(
        () => store.setLongRecordArchived(north.id, archived: false),
      );
      await tap(history);
      expect(history, findsNothing);
      expect(row(north), findsNothing);
      expect(row(south), findsOneWidget);
      expect(store.isLongRecordArchived(south.id), isTrue);
      expect(store.pendingOperationCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-266 read the same topic revisions from home and archive without unarchiving',
    (tester) async {
      final native = ModNativeMonthRepository(
        store: ModMonthStore(database),
        diaries: diaries,
      );
      Diary topic() =>
          Diary.empty(type: DiaryType.tiptap)
              .copyWith(title: '散步', tags: [longRecordTopicTag]);
      final original = topic();
      final other = topic();
      final day = DateTime(2026, 11, 7, 12);
      Future<void> revision(
        Diary owner,
        String id,
        String body, {
        String? parent,
      }) async {
        final document = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: body)]),
        );
        final content = DailyNotesDocumentEnvelope.encode(document);
        document.dispose();
        await native.commit(
          ModMonthMutation(
            operationId: 'op-$id',
            revisionId: id,
            parentRevisionId: parent,
            topicId: owner.id,
            blockId: 'walk-${owner.id}',
            monthKey: modMonthKey(day),
            dayKey: modDayKey(day),
            occurredAtMs: day.millisecondsSinceEpoch,
            kind: 'entry',
            tiptapJson: content,
          ),
        );
      }

      await tester.runAsync(() async {
        await diaries.insertDiaries([original, other], index: .skip);
        await revision(original, 'early-revision', '清晨经过北桥');
        await revision(
          original,
          'latest-revision',
          '傍晚经过北桥',
          parent: 'early-revision',
        );
        await revision(other, 'foreign-revision', '经过南桥');
      });
      await mount(tester);
      final nav = l10n.dailynotesNavigation;
      final menu = find.byKey(const ValueKey('long-record-document-actions'));
      final history = find.widgetWithText(
        SimpleDialogOption,
        l10n.month.revisionHistory,
      );
      Finder row(Diary topic, String view) =>
          find.byKey(ValueKey('long-record-${topic.id}-$view'));
      Future<void> waitFor(Finder target) async {
        for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(target, findsOneWidget);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      Future<int> writes() async =>
          (await database
                  .customSelect('SELECT total_changes() AS n')
                  .getSingle())
              .read<int>('n');
      Future<void> checkHistory({required bool archived}) async {
        await waitFor(menu);
        final detail = tester.widget<ModMonthPage>(find.byType(ModMonthPage));
        expect(detail.topicId, original.id);
        final store = detail.archiveStore!;
        expect(store.isLongRecordArchived(original.id), archived);
        final before = await writes();
        await tap(menu);
        expect(
          find.text(
            archived
                ? l10n.dailynotes.unarchiveNote
                : l10n.dailynotes.archiveNote,
          ),
          findsOneWidget,
        );
        expect(history, findsOneWidget);
        await tap(history);
        final first = find.byKey(const ValueKey('early-revision'));
        await waitFor(first);
        expect(find.byKey(const ValueKey('latest-revision')), findsOneWidget);
        expect(find.byKey(const ValueKey('foreign-revision')), findsNothing);
        await tap(first);
        await waitFor(find.text('清晨经过北桥'));
        expect(find.text('傍晚经过北桥'), findsNothing);
        expect(
          tester.widget<EditableText>(find.byType(EditableText)).readOnly,
          isTrue,
        );
        await back();
        await back();
        expect(
          tester.widget<ModMonthPage>(find.byType(ModMonthPage)).topicId,
          original.id,
        );
        expect(store.isLongRecordArchived(original.id), archived);
        expect(await writes(), before);
      }

      await waitFor(row(original, 'home'));
      await tap(row(original, 'home'));
      await checkHistory(archived: false);
      await tap(menu);
      await tap(find.byKey(const ValueKey('long-record-document-archive')));
      await waitFor(find.text(l10n.dailynotes.archiveSucceeded));
      await back();
      expect(row(original, 'home'), findsNothing);
      expect(row(other, 'home'), findsOneWidget);

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.archive));
      await tap(find.widgetWithText(Tab, nav.archiveLongRecords));
      await waitFor(row(original, 'all'));
      expect(row(other, 'all'), findsNothing);
      await tap(row(original, 'all'));
      await checkHistory(archived: true);
      await back();
      expect(row(original, 'all'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final mode in [ViewModeType.timeline, ViewModeType.feed]) {
    testWidgets(
      'DN-003 retry the ordinary home list beside long records in ${mode.name}',
      (tester) async {
        final source = _CategoryReadProbe(database);
        await getIt.unregister<DiaryRepository>();
        getIt.registerSingleton<DiaryRepository>(source);
        final category = Category.create(categoryName: '田野');
        final doc = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: '河边观察')]),
        );
        final entry = Diary.empty(type: DiaryType.tiptap).copyWith(
          title: '观察日记',
          categoryId: category.id,
          content: DailyNotesDocumentEnvelope.encode(doc),
        );
        doc.dispose();
        final other = Diary.empty(type: DiaryType.tiptap).copyWith(
          title: '未分类日记',
          content: entry.content,
        );
        final topic = Diary.empty(type: DiaryType.tiptap).copyWith(
          title: '采样进度',
          tags: [longRecordTopicTag],
        );
        await tester.runAsync(() async {
          await getIt<CategoryRepository>().insertACategory(category);
          await source.insertDiaries([entry, other, topic], index: .skip);
        });
        MoodiaryKVs.homeViewMode.set(mode.number);
        await mount(tester, size: const Size(360, 800));
        Future<void> waitFor(Finder target) async {
          for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(target, findsOneWidget);
          await tester.pumpAndSettle();
        }

        final preview = find.byKey(ValueKey('long-record-${topic.id}-home'));
        final row = find.byKey(ValueKey(entry.id));
        final filter = find.byTooltip(l10n.dailynotesNavigation.categoryFilter);
        await waitFor(preview);
        await waitFor(row);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(category.categoryName).last);
        await waitFor(find.text(l10n.common.loadFailed));
        expect(row, findsNothing);
        expect(find.text(l10n.diary.tabViewEmpty), findsNothing);
        expect(preview, findsOneWidget);
        expect(find.byTooltip(l10n.month.append), findsOneWidget);
        expect(source.reads, [category.id]);
        final retry = find.widgetWithText(TextButton, l10n.common.retry);
        expect(retry.hitTestable(), findsOneWidget);
        source.unavailable = false;
        await tester.tap(retry);
        await waitFor(row);
        expect(source.reads, [category.id, category.id]);
        expect(find.byKey(ValueKey(other.id)), findsNothing);
        expect(find.text(l10n.common.loadFailed), findsNothing);
        await tester.tap(
          find.descendant(
            of: row,
            matching: find.textContaining(entry.title, findRichText: true),
          ),
        );
        await waitFor(find.byType(RichDiaryPage));
        expect(
          tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary?.id,
          entry.id,
        );
        await tester.binding.handlePopRoute();
        await waitFor(row);
        expect(preview, findsOneWidget);
        expect(find.byKey(ValueKey(other.id)), findsNothing);
        expect(
          find.descendant(
            of: filter,
            matching: find.text(category.categoryName),
          ),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'DN-005 home category filters ordinary diaries only in ${mode.name}',
      (tester) async {
        final categories = getIt<CategoryRepository>();
        final coast = Category.create(categoryName: '海边');
        final inland = Category.create(categoryName: '内陆');
        final document = af.Document(
          root: af.pageNode(children: [af.paragraphNode(text: '实地观察')]),
        );
        final content = DailyNotesDocumentEnvelope.encode(document);
        document.dispose();
        Diary entry(String title, Category? category, int day) =>
            Diary.empty(type: DiaryType.tiptap).copyWith(
              title: title,
              content: content,
              categoryId: category?.id,
              time: DateTime(2026, 6, day),
            );
        final first = entry('同名日记', coast, 10);
        final other = entry('同名日记', inland, 9);
        final archived = entry('归档海边', coast, 8);
        final topics = [
          for (var i = 1; i <= 4; i++)
            entry('长期记录 $i', inland, i).copyWith(tags: [longRecordTopicTag]),
        ];
        await tester.runAsync(() async {
          await categories.insertACategory(coast);
          await categories.insertACategory(inland);
          await diaries.insertDiaries([
            ...topics,
            other,
            first,
            archived,
          ], index: .skip);
          await diaries.setDiaryArchived(archived.id, archived: true);
        });
        MoodiaryKVs.homeViewMode.set(mode.number);
        await mount(tester, size: const Size(360, 850));
        Future<void> waitFor(Finder finder) async {
          for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(finder, findsOneWidget);
          await tester.pumpAndSettle();
        }

        Finder row(Diary d) => find.byKey(ValueKey(d.id));
        Finder preview(Diary d) =>
            find.byKey(ValueKey('long-record-${d.id}-home'));
        List<String> previewIds() {
          final shown = topics
              .where((d) => preview(d).evaluate().isNotEmpty)
              .toList();
          double top(Diary d) => tester.getTopLeft(preview(d)).dy;
          shown.sort((a, b) => top(a).compareTo(top(b)));
          return shown.map((d) => d.id).toList();
        }

        final filter = find.byTooltip(l10n.dailynotesNavigation.categoryFilter);
        final label = find.descendant(
          of: row(first),
          matching: find.textContaining(coast.categoryName, findRichText: true),
        );
        await waitFor(label);
        await waitFor(row(other));
        final initial = previewIds();
        expect(initial, hasLength(3));
        expect(row(archived), findsNothing);
        // The feed previously put the name at the start of a longer line.
        final bounds = tester.getRect(label);
        await tester.tapAt(bounds.centerLeft + const Offset(16, 0));
        await tester.pumpAndSettle();
        expect(find.byType(RichDiaryPage), findsNothing);
        await waitFor(find.text(l10n.diary.searchResult(count: 1)));
        await waitFor(row(first));
        expect(
          find.descendant(of: filter, matching: find.text(coast.categoryName)),
          findsOneWidget,
        );
        expect(row(other), findsNothing);
        expect(row(archived), findsNothing);
        expect(previewIds(), initial);
        expect(find.byTooltip(l10n.month.append), findsNWidgets(3));

        // Ordinary taps still open the selected original. Returning keeps
        // its filter and the same independent long-record preview.
        final headline = find.descendant(
          of: row(first),
          matching: find.textContaining(first.title, findRichText: true),
        );
        await tester.tap(headline);
        await waitFor(find.byType(RichDiaryPage));
        expect(
          tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary?.id,
          first.id,
        );
        await tester.binding.handlePopRoute();
        await waitFor(row(first));
        expect(row(other), findsNothing);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(inland.categoryName));
        await tester.pumpAndSettle();
        await waitFor(row(other));
        expect(row(first), findsNothing);
        expect(
          find.descendant(of: filter, matching: find.text(inland.categoryName)),
          findsOneWidget,
        );
        expect(previewIds(), initial);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.diary.categoryAllDiary));
        await tester.pumpAndSettle();
        await waitFor(row(first));
        expect(row(other), findsOneWidget);
        expect(row(archived), findsNothing);
        expect(previewIds(), initial);

        // While selecting, only the row's selection action is available.
        await tester.longPress(headline);
        await tester.pumpAndSettle();
        expect(filter, findsNothing);
        expect(find.text(l10n.app.homeSelected(count: 1)), findsOneWidget);
        await tester.tap(row(other));
        await tester.pumpAndSettle();
        expect(find.text(l10n.app.homeSelected(count: 2)), findsOneWidget);
        await tester.tap(find.byTooltip(l10n.common.cancel));
        await tester.pumpAndSettle();
        expect(row(first), findsOneWidget);
        expect(row(other), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'DN-166/168 feed sort follows the drawer without reordering long records',
    (tester) async {
      Diary entry(String title, int day, int edited) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            title: title,
            time: DateTime(2026, 6, day),
            lastModified: DateTime(2026, 6, edited),
          );
      final oldest = entry('早间散步', 1, 1);
      final revised = entry('改过的计划', 2, 5);
      final newest = entry('新日记', 3, 3);
      final a = entry('A', 1, 1).copyWith(tags: [longRecordTopicTag]);
      final b = entry('B', 2, 2).copyWith(tags: [longRecordTopicTag]);
      await tester.runAsync(
        () => diaries.insertDiaries([
          oldest,
          revised,
          newest,
          a,
          b,
        ], index: .skip),
      );
      final before = (await tester.runAsync(diaries.getAllDiaries))!;
      await mount(tester, size: const Size(390, 930));
      final t = l10n.dailynotes;
      final sort = find.byTooltip(l10n.diary.sortTitle);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder topic(Diary d, String view) =>
          find.byKey(ValueKey('long-record-${d.id}-$view'));
      void checkHome(List<Diary> order) {
        final positions = order
            .map((d) => tester.getTopLeft(find.byKey(ValueKey(d.id))).dy)
            .toList();
        expect(positions[0], lessThan(positions[1]));
        expect(positions[1], lessThan(positions[2]));
        expect(
          tester.getTopLeft(topic(a, 'home')).dy,
          lessThan(tester.getTopLeft(topic(b, 'home')).dy),
        );
      }

      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(l10n.dailynotesNavigation.customize));
      await tap(find.text(l10n.dailynotesNavigation.diaryViewMode));
      await tap(find.text(l10n.diary.viewModeFeed));
      await tap(find.text(l10n.diary.sortModifiedFirst));
      await tap(find.text(l10n.common.ok));
      expect(MoodiaryKVs.homeSortMode.get(), DiarySort.lastModifiedDesc.number);

      await tap(find.widgetWithText(Tab, t.diaryLongRecords));
      expect(
        tester.getTopLeft(topic(b, 'all')).dy,
        lessThan(tester.getTopLeft(topic(a, 'all')).dy),
      );
      await tap(sort);
      await tester.tap(
        find.ancestor(
          of: find.text(t.diaryLongRecordSortTitle),
          matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(topic(a, 'all')).dy,
        lessThan(tester.getTopLeft(topic(b, 'all')).dy),
      );
      await tap(find.widgetWithText(Tab, t.diaryHomeTab));
      checkHome([revised, newest, oldest]);

      Future<void> changeOrder(
        DiarySort current,
        String label,
        DiarySort next,
      ) async {
        await tap(sort);
        expect(find.text(label), findsOneWidget);
        await tap(find.text(t.diaryOrderGroup));
        final options = tester.widgetList<MSheetOptionTile<int>>(
          find.byType(MSheetOptionTile<int>),
        );
        expect(
          options.where((w) => w.selected).single.option.value,
          current.number,
        );
        await tap(
          find.byWidgetPredicate(
            (w) => w is MSheetOptionTile<int> && w.option.value == next.number,
          ),
        );
        expect(MoodiaryKVs.homeSortMode.get(), next.number);
      }

      await changeOrder(
        .lastModifiedDesc,
        l10n.diary.sortModifiedFirst,
        .timeAsc,
      );
      checkHome([oldest, revised, newest]);
      await changeOrder(
        .timeAsc,
        l10n.diary.sortOldestFirst,
        .lastModifiedDesc,
      );
      checkHome([revised, newest, oldest]);
      expect(
        await tester.runAsync(diaries.getAllDiaries),
        unorderedEquals(before),
      );
      await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
    },
  );

  testWidgets('diary sort sheet offers three real date layouts independently', (
    tester,
  ) async {
    final records = [
      Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'Synthetic latest diary',
        time: DateTime(2026, 11, 14, 16),
      ),
      Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'Synthetic second diary',
        time: DateTime(2026, 11, 14, 9),
      ),
      Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'Synthetic older diary',
        time: DateTime(2026, 10, 30, 10),
      ),
    ];
    await tester.runAsync(() => diaries.insertDiaries(records, index: .skip));
    final before = (await tester.runAsync(diaries.getAllDiaries))!
        .map((d) => (d.id, d.time, d.title))
        .toList();
    MoodiaryKVs.homeSortMode.set(DiarySort.timeDesc.number);
    await mount(tester);
    tester.view.physicalSize = const Size(320, 830);
    final t = l10n.dailynotes;
    final sort = find.byTooltip(l10n.diary.sortTitle);
    Finder keyed(String type, {int? month, int? day}) =>
        find.byWidgetPredicate((w) {
          final k = w.key;
          if (k is! ValueKey) return false;
          return switch (k.value) {
            (final String marker, 2026, final int m) =>
              marker == type && (month == null || month == m),
            (final String marker, 2026, final int m, final int d) =>
              marker == type &&
                  (month == null || month == m) &&
                  (day == null || day == d),
            _ => false,
          };
        });
    final dates = keyed('diary-date-heading');
    final months = keyed('diary-month-heading');
    final rails = find.byKey(const ValueKey('diary-date-rail'));
    final newest = find.text(records.first.title);
    final oldest = find.text(records.last.title);

    Future<void> waitForDiaries() async {
      for (var i = 0; i < 40 && newest.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(newest, findsOneWidget);
      expect(oldest, findsOneWidget);
    }

    Future<void> selectLayout(DiaryDateLayout layout) async {
      await tester.tap(sort);
      await tester.pumpAndSettle();
      final options = find.byType(MSheetOptionTile<DiaryDateLayout>);
      expect(options, findsNothing);
      await tester.tap(find.text(t.diaryDateLayout));
      await tester.pumpAndSettle();
      expect(options, findsNWidgets(3));
      final choice = find.byWidgetPredicate(
        (w) =>
            w is MSheetOptionTile<DiaryDateLayout> && w.option.value == layout,
      );
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      await waitForDiaries();
      expect(
        tester.getTopLeft(newest).dy,
        lessThan(tester.getTopLeft(oldest).dy),
      );
      expect(MoodiaryKVs.homeSortMode.get(), DiarySort.timeDesc.number);
    }

    await waitForDiaries();
    await selectLayout(DiaryDateLayout.continuous);
    expect(dates, findsNWidgets(2));
    expect(months, findsNothing);
    expect(rails, findsNothing);

    await selectLayout(DiaryDateLayout.dateRail);
    expect(dates, findsNothing);
    expect(months, findsNothing);
    expect(rails, findsNWidgets(3));

    await selectLayout(DiaryDateLayout.monthHierarchy);
    expect(dates, findsNWidgets(2));
    expect(months, findsNWidgets(2));
    expect(rails, findsNothing);

    await tester.tap(sort);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.diaryOrderGroup));
    await tester.pumpAndSettle();
    final earlier = find.byWidgetPredicate(
      (w) =>
          w is MSheetOptionTile<int> &&
          w.option.value == DiarySort.timeAsc.number,
    );
    await tester.ensureVisible(earlier);
    await tester.tap(earlier);
    await tester.pumpAndSettle();
    await waitForDiaries();
    expect(months, findsNWidgets(2));
    expect(
      tester.getTopLeft(oldest).dy,
      lessThan(tester.getTopLeft(newest).dy),
    );
    final stored = await tester.runAsync(diaries.getAllDiaries);
    expect(
      stored!.map((d) => (d.id, d.time, d.title)),
      unorderedEquals(before),
    );
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('DN-197 locked diary title stays readable through save details', (
    tester,
  ) async {
    final doc = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: '合成正文')]),
    );
    final diary = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: '春季候鸟观察记录东岸',
      content: DailyNotesDocumentEnvelope.encode(doc),
      time: DateTime(2026, 11, 17, 14, 30),
    );
    doc.dispose();
    await tester.runAsync(() async {
      await diaries.insertDiaries([diary], index: .skip);
    });
    MoodiaryKVs.homeViewMode.set(ViewModeType.timeline.number);
    await mount(tester, size: const Size(320, 680));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    Future<void> waitFor(Finder target) async {
      for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(target, findsOneWidget);
    }

    final row = find.byKey(ValueKey(diary.id));
    await waitFor(row);
    await tester.ensureVisible(row);
    await tester.tap(row.hitTestable());
    final page = find.byType(RichDiaryPage);
    await waitFor(page);
    final header = find.byKey(const ValueKey('diary-document-header'));
    final title = find.descendant(of: header, matching: find.byType(TextField));
    final date = MaterialLocalizations.of(tester.element(header))
        .formatFullDate(diary.time.toLocal());
    final t = l10n.dailynotes;
    void checkReading() {
      expect(tester.widget<RichDiaryPage>(page).diary?.id, diary.id);
      expect(find.text(date).hitTestable(), findsOneWidget);
      expect(find.byTooltip(t.unlockEditing).hitTestable(), findsOneWidget);
      expect(find.byTooltip(t.documentActions).hitTestable(), findsOneWidget);
      final field = tester.widget<TextField>(title);
      expect(field.readOnly, isTrue);
      expect(field.controller!.text, diary.title);
      final text = tester
          .state<EditableTextState>(
            find.descendant(of: title, matching: find.byType(EditableText)),
          )
          .renderEditable;
      final boxes = text.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: diary.title.length),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.left, greaterThanOrEqualTo(-1));
        expect(box.right, lessThanOrEqualTo(text.size.width + 1));
        expect(box.bottom, lessThanOrEqualTo(text.size.height + 1));
      }
    }

    checkReading();
    await tester.tap(find.byTooltip(t.savedLocally).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(t.diarySaveConfirmedHint), findsOneWidget);
    await tester.tap(find.text(l10n.common.close).hitTestable());
    await tester.pumpAndSettle();
    checkReading();
    await tester.binding.handlePopRoute();
    await waitFor(row);
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('DN-005 narrow timeline keeps category and title readable', (
    tester,
  ) async {
    final category = Category.create(categoryName: '野外观察');
    final doc = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: '合成正文')]),
    );
    final diary = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: '春季候鸟观察记录',
      content: DailyNotesDocumentEnvelope.encode(doc),
      categoryId: category.id,
      time: DateTime(2026, 11, 17, 14, 30),
    );
    doc.dispose();
    await tester.runAsync(() async {
      await getIt<CategoryRepository>().insertACategory(category);
      await diaries.insertDiaries([diary], index: .skip);
    });
    MoodiaryKVs.homeViewMode.set(ViewModeType.timeline.number);
    await mount(tester, size: const Size(320, 680));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    Future<void> waitFor(Finder target) async {
      for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(target, findsOneWidget);
    }

    final row = find.byKey(ValueKey(diary.id));
    final chip = find.descendant(
      of: row,
      matching: find.text(category.categoryName),
    );
    await waitFor(chip);
    expect(
      tester.renderObject<RenderParagraph>(chip).didExceedMaxLines,
      isFalse,
    );
    await tester.ensureVisible(chip);
    await tester.tap(chip.hitTestable());
    final count = find.text(l10n.diary.searchResult(count: 1));
    await waitFor(count);
    final selected = find.descendant(
      of: find.byTooltip(l10n.dailynotesNavigation.categoryFilter),
      matching: find.text(category.categoryName),
    );
    final title = find.descendant(of: row, matching: find.text(diary.title));
    await waitFor(title);
    for (final text in [selected, count, title]) {
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isFalse,
        reason: text.toString(),
      );
    }
    await tester.ensureVisible(title);
    await tester.tap(title.hitTestable());
    await waitFor(find.byType(RichDiaryPage));
    expect(
      tester.widget<RichDiaryPage>(find.byType(RichDiaryPage)).diary?.id,
      diary.id,
    );
    await tester.binding.handlePopRoute();
    await waitFor(title);
    expect(selected.hitTestable(), findsOneWidget);
    expect(count, findsOneWidget);
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('DN-290/292 keep the original diary across month layouts', (
    tester,
  ) async {
    final records = List.generate(
      29,
      (i) => Diary.empty(type: DiaryType.tiptap).copyWith(
        title: '同名日记',
        content:
            '{"type":"doc","content":[{"type":"paragraph","content":'
            '[{"type":"text","text":"观察记录 $i"}]}]}',
        time: DateTime(2026, 11, 14 - i, 12),
      ),
    );
    await tester.runAsync(() => diaries.insertDiaries(records, index: .skip));
    // Compare persisted values: insertion normalizes the envelope and UTC time.
    final before = (await tester.runAsync(diaries.getAllDiaries))!;
    MoodiaryKVs.homeViewMode.set(ViewModeType.feed.number);
    MoodiaryKVs.homeSortMode.set(DiarySort.timeDesc.number);
    await mount(tester, size: const Size(360, 800));
    final target = records[20]; // October 25, well below the first viewport.
    final row = find.byKey(ValueKey(target.id));
    final first = find.byKey(ValueKey(records.first.id)).hitTestable();

    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
    }

    Future<void> selectLayout(DiaryDateLayout layout) async {
      await tester.tap(find.byTooltip(l10n.diary.sortTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dailynotes.diaryDateLayout));
      await tester.pumpAndSettle();
      final choice = find.byWidgetPredicate(
        (w) =>
            w is MSheetOptionTile<DiaryDateLayout> && w.option.value == layout,
      );
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(MoodiaryKVs.homeSortMode.get(), DiarySort.timeDesc.number);
    }

    await waitFor(first);
    final list = find
        .descendant(
          of: find.byType(MRefresh),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(row, 320, scrollable: list);
    await Scrollable.ensureVisible(tester.element(row), alignment: .5);
    await tester.pumpAndSettle();
    expect(row.hitTestable(), findsOneWidget);
    expect(first, findsNothing);
    await selectLayout(.continuous);
    expect(row.hitTestable(), findsOneWidget);
    final day = find.byKey(
      const ValueKey(('diary-date-heading', 2026, 10, 25)),
    );
    expect(day.hitTestable(), findsOneWidget);

    for (final layout in [
      DiaryDateLayout.dateRail,
      DiaryDateLayout.monthHierarchy,
    ]) {
      await selectLayout(layout);
      expect(row.hitTestable(), findsOneWidget, reason: layout.name);
      expect(first, findsNothing);
      if (layout == DiaryDateLayout.dateRail) {
        final date = MaterialLocalizations.of(tester.element(row))
            .formatShortMonthDay(target.time);
        expect(
          find.descendant(of: row, matching: find.text(date)),
          findsOneWidget,
        );
      } else {
        expect(day.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey(('diary-month-heading', 2026, 10))),
          findsOneWidget,
        );
      }
      await tester.tap(row);
      final page = find.byType(RichDiaryPage);
      await waitFor(page);
      final opened = tester.widget<RichDiaryPage>(page).diary!;
      expect(opened.id, target.id);
      expect(
        opened.content,
        before.singleWhere((d) => d.id == target.id).content,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(row.hitTestable(), findsOneWidget);
    }
    final stored = await tester.runAsync(diaries.getAllDiaries);
    expect(stored, unorderedEquals(before));
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  testWidgets('large text diary layouts keep dates and original records', (
    tester,
  ) async {
    const document = '{"type":"doc","content":[{"type":"paragraph"}]}';
    final records = [
      Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'November diary',
        content: document,
        time: DateTime(2026, 11, 14, 16),
      ),
      Diary.empty(type: DiaryType.tiptap).copyWith(
        title: 'October diary',
        content: document,
        time: DateTime(2026, 10, 30, 10),
      ),
    ];
    await tester.runAsync(() => diaries.insertDiaries(records, index: .skip));
    final before = (await tester.runAsync(diaries.getAllDiaries))!
        .map((d) => (d.id, d.time, d.title))
        .toList();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final router = await mount(tester, size: const Size(320, 830));
    final sort = find.byTooltip(l10n.diary.sortTitle);
    final newest = find.text(records.first.title);

    for (var i = 0; i < 40 && newest.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(newest, findsOneWidget);

    for (final layout in DiaryDateLayout.values) {
      await tester.tap(sort);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dailynotes.diaryDateLayout));
      await tester.pumpAndSettle();
      final option = find.byWidgetPredicate(
        (w) =>
            w is MSheetOptionTile<DiaryDateLayout> && w.option.value == layout,
      );
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: layout.name);

      for (final record in records) {
        final card = find.text(record.title);
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        if (layout == DiaryDateLayout.monthHierarchy) {
          final month = find.byKey(ValueKey((
            'diary-month-heading',
            record.time.year,
            record.time.month,
          )));
          expect(month, findsOneWidget);
          final labels = find.descendant(of: month, matching: find.byType(Text));
          expect(labels, findsWidgets);
          final bounds = tester.getRect(month).inflate(0.1);
          for (final element in labels.evaluate()) {
            final box = element.renderObject! as RenderBox;
            final label = box.localToGlobal(Offset.zero) & box.size;
            expect(bounds.contains(label.topLeft), isTrue);
            expect(bounds.contains(label.bottomRight), isTrue);
          }
        }
        if (layout == DiaryDateLayout.dateRail) {
          final rail = find.ancestor(
            of: card,
            matching: find.byKey(const ValueKey('diary-date-rail')),
          );
          final abbreviatedDate = MaterialLocalizations.of(
            tester.element(card),
          ).formatShortMonthDay(record.time);
          expect(
            find.descendant(of: rail, matching: find.text(abbreviatedDate)),
            findsOneWidget,
          );
        }
        await tester.tap(card);
        final editorFinder = find.byType(RichDiaryPage);
        for (var i = 0; i < 40 && editorFinder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        final editor = tester.widget<RichDiaryPage>(find.byType(RichDiaryPage));
        expect(editor.diary?.id, record.id);
        router.pop();
        await tester.pumpAndSettle();
      }
    }

    final stored = await tester.runAsync(diaries.getAllDiaries);
    expect(stored!.map((d) => (d.id, d.time, d.title)), unorderedEquals(before));
    await expectTabAndUnmount(tester, 0, l10n.app.homePageAddDiaryButton);
  });

  for (final mode in [ViewModeType.timeline, ViewModeType.feed]) {
    testWidgets(
      'DN-297 cross-page diary selection survives refresh in ${mode.name}',
      (tester) async {
        final source = _FailOneDiaryDeletion(database);
        await getIt.unregister<DiaryRepository>();
        getIt.registerSingleton<DiaryRepository>(source);
        final rows = List.generate(
          36,
          (i) => Diary.empty(type: DiaryType.tiptap).copyWith(
            title: '合成日记 $i',
            time: DateTime(2026, 11, 14, 16, 59 - i),
          ),
        );
        final first = rows.first;
        final later = rows[33];
        final archived = Diary.empty(type: DiaryType.tiptap)
            .copyWith(title: later.title, time: later.time);
        await tester.runAsync(() async {
          await source.insertDiaries([...rows, archived], index: .skip);
          await source.setDiaryArchived(archived.id, archived: true);
        });
        MoodiaryKVs.homeViewMode.set(mode.number);
        MoodiaryKVs.homeSortMode.set(DiarySort.timeDesc.number);
        await mount(tester);

        Future<void> waitFor(Finder target) async {
          for (var i = 0; i < 60 && target.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();
          expect(target, findsOneWidget);
        }

        final top = find.byKey(ValueKey(first.id)).hitTestable();
        final older = find.byKey(ValueKey(later.id)).hitTestable();
        await waitFor(top);
        final list = find
            .descendant(
              of: find.byType(MRefresh),
              matching: find.byType(Scrollable),
            )
            .first;
        Future<void> scrollTo(Finder target, double dy) async {
          for (var i = 0; i < 32 && target.evaluate().isEmpty; i++) {
            await tester.drag(list, Offset(0, dy));
            await tester.pumpAndSettle();
          }
          await waitFor(target);
        }

        await scrollTo(older, -340);
        await tester.longPress(older);
        await tester.pumpAndSettle();
        expect(find.text(l10n.app.homeSelected(count: 1)), findsOneWidget);
        await scrollTo(top, 340);
        await tester.tap(top);
        await tester.pumpAndSettle();
        expect(find.text(l10n.app.homeSelected(count: 2)), findsOneWidget);

        Future<void> confirmSelection(int count) async {
          await tester.tap(find.byTooltip(l10n.common.delete));
          await tester.pumpAndSettle();
          expect(
            find.text(l10n.app.homeDeleteMessage(count: count)),
            findsOneWidget,
          );
          await tester.runAsync(
            () => tester.tap(find.text(l10n.common.delete).hitTestable()),
          );
        }

        if (mode == ViewModeType.timeline) {
          // Refresh at the top, with a second-page item still selected.
          final before = source.refreshes;
          await tester.drag(list, const Offset(0, 480));
          await tester.pumpAndSettle();
          expect(source.refreshes, greaterThan(before));
          expect(source.attempted, isEmpty);
          await confirmSelection(2);
          await waitFor(find.text(l10n.app.homeMovedToRecycle(count: 2)));
          expect(source.attempted, [first.id, later.id]);
        } else {
          // Moving the first item refreshes the list before the user retries.
          source.failOnce = later.id;
          await confirmSelection(2);
          await waitFor(
            find.text(l10n.app.homeRecyclePartial(moved: 1, remaining: 1)),
          );
          expect(source.attempted, [first.id, later.id]);
          expect(find.text(l10n.app.homeSelected(count: 1)), findsOneWidget);
          await confirmSelection(1);
          await waitFor(find.text(l10n.app.homeMovedToRecycle(count: 1)));
          expect(source.attempted, [first.id, later.id, later.id]);
        }
        final trash = await tester.runAsync(source.getRecycleBinDiaries);
        expect(trash!.map((d) => d.id), unorderedEquals([first.id, later.id]));
        expect(find.byTooltip(l10n.common.delete), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('partial diary trash keeps the failed original selected', (
    tester,
  ) async {
    final source = _FailOneDiaryDeletion(database);
    await getIt.unregister<DiaryRepository>();
    getIt.registerSingleton<DiaryRepository>(source);
    final first = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'First synthetic diary',
      time: DateTime(2026, 11, 14, 16),
    );
    final second = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Second synthetic diary',
      time: DateTime(2026, 11, 14, 9),
    );
    await tester.runAsync(
      () => source.insertDiaries([first, second], index: .skip),
    );
    await mount(tester);
    final firstTitle = find.text(first.title).hitTestable();
    final secondTitle = find.text(second.title).hitTestable();
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(finder, findsOneWidget);
    }

    await waitFor(firstTitle);
    await tester.longPress(firstTitle);
    await tester.pumpAndSettle();
    expect(find.text(l10n.app.homeSelected(count: 1)), findsOneWidget);
    await tester.tap(secondTitle);
    await tester.pumpAndSettle();
    expect(find.text(l10n.app.homeSelected(count: 2)), findsOneWidget);

    Future<void> openConfirmation() async {
      await tester.tap(find.byTooltip(l10n.common.delete));
      await tester.pumpAndSettle();
      expect(find.text(l10n.app.homeDeleteTitle), findsOneWidget);
    }

    Future<void> confirm() async {
      await tester.runAsync(
        () => tester.tap(find.text(l10n.common.delete).hitTestable()),
      );
    }

    await openConfirmation();
    final cancel = tester
        .element(find.text(l10n.app.homeDeleteTitle))
        .muiL10n
        .cancel;
    await tester.tap(find.text(cancel).hitTestable());
    await tester.pumpAndSettle();
    expect(source.attempted, isEmpty);
    expect(find.text(l10n.app.homeSelected(count: 2)), findsOneWidget);

    await openConfirmation();
    source.failOnce = second.id;
    await confirm();
    await waitFor(find.text(l10n.app.homeRecyclePartial(moved: 1, remaining: 1)));
    final trashed = await tester.runAsync(source.getRecycleBinDiaries);
    expect(trashed!.map((diary) => diary.id), [first.id]);
    expect(find.text(l10n.app.homeSelected(count: 1)), findsOneWidget);
    expect(secondTitle, findsOneWidget);

    await openConfirmation();
    await confirm();
    await waitFor(find.text(l10n.app.homeMovedToRecycle(count: 1)));
    expect(source.attempted, [first.id, second.id, second.id]);
    final allTrashed = await tester.runAsync(source.getRecycleBinDiaries);
    expect(allTrashed!.map((diary) => diary.id), unorderedEquals([
      first.id,
      second.id,
    ]));
    expect(find.text(l10n.app.homeSelected(count: 1)), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final tree in [true, false]) {
    testWidgets('DN-050 reopen the restored knowledge topic by ID tree=$tree', (
      tester,
    ) async {
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final north = await reader.createTopic('北线');
      final south = await reader.createTopic('南线');
      final twin = await reader.createTopic('旅程', parentId: south.id);
      await reader.deleteTopic(twin.id);
      final topic = await reader.createTopic('旅程', parentId: north.id);
      final child = await reader.createTopic('换乘', parentId: topic.id);
      final leaf = await reader.createTopic('出口', parentId: child.id);
      final separate = await reader.createTopic('旧站', parentId: topic.id);
      await reader.deleteTopic(separate.id);
      final original = await reader.saveNote(
        title: '站内导航',
        body: '南门外 100 米',
        tags: ['交通'],
      );
      final pending = await reader.saveNote(title: '候车室', body: '暂时不用');
      await reader.linkNoteToTopics(original.id, [
        south.id,
        topic.id,
        child.id,
      ]);
      await reader.linkNote(pending.id, child.id);
      await reader.deleteNote(pending.id);
      final count = reader.pendingOperationCount;
      await mount(tester);
      final t = l10n.dailynotes;
      final nav = l10n.dailynotesNavigation;
      Finder inside(Finder parent, Finder child) =>
          find.descendant(of: parent, matching: child);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(find.widgetWithText(ListTile, north.title));
      await tap(find.widgetWithText(ListTile, topic.title));
      await tap(find.byTooltip(t.deleteTopic));
      await tap(
        find.widgetWithText(
          TextButton,
          tree ? t.deleteTopicTree : t.deleteTopicOnly,
        ),
      );
      await reader.refresh();
      expect(
        reader.deletedTopics.map((item) => item.id),
        unorderedEquals([
          twin.id,
          separate.id,
          topic.id,
          if (tree) ...[child.id, leaf.id],
        ]),
      );
      if (!tree) {
        expect(
          reader.topics.singleWhere((item) => item.id == child.id).parentId,
          north.id,
        );
        expect(find.widgetWithText(ListTile, child.title), findsOneWidget);
      }
      expect(reader.notes.single.toJson(), original.toJson());
      final writes = tree ? 3 : 2;
      expect(reader.pendingOperationCount, count + writes);

      await tapTab(tester, l10n.app.homeNavigatorDiary, 0);
      await tap(find.byTooltip(l10n.diary.allCategories));
      await tap(find.text(nav.profile));
      await tester.scrollUntilVisible(
        find.text(nav.recycle),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(find.text(nav.recycle));
      await tap(find.widgetWithText(ChoiceChip, nav.topics));
      final target = find.widgetWithText(ListTile, '北线 / 旅程');
      expect(target, findsOneWidget);
      expect(find.widgetWithText(ListTile, '南线 / 旅程'), findsOneWidget);
      expect(inside(target, find.textContaining(child.title)), findsOneWidget);
      expect(inside(target, find.textContaining(separate.title)), findsNothing);
      await tap(inside(target, find.text(topic.title)));
      final preview = find.byType(AlertDialog);
      expect(inside(preview, find.text('北线 / 旅程')), findsOneWidget);
      if (tree) {
        expect(inside(preview, find.text('北线 / 旅程 / 换乘 / 出口')), findsOneWidget);
      } else {
        expect(
          inside(preview, find.textContaining(child.title)),
          findsOneWidget,
        );
      }
      expect(
        inside(preview, find.textContaining(separate.title)),
        findsNothing,
      );
      await reader.refresh();
      expect(reader.pendingOperationCount, count + writes);
      await tap(inside(preview, find.widgetWithText(TextButton, nav.restore)));

      final result = find.byKey(const Key('topic-restore-result'));
      expect(inside(result, find.text('北线 / 旅程')), findsOneWidget);
      expect(
        inside(result, find.text(nav.recycleTopicPendingNotes(count: 1))),
        tree ? findsOneWidget : findsNothing,
      );
      await tap(inside(result, find.text(l10n.editor.toolbar.open)));
      String? currentId() => tester
          .state<DailyNotesNotesPageState>(find.byType(DailyNotesNotesPage))
          .currentTopicId;
      expect(currentId(), topic.id);
      expect(find.widgetWithText(ListTile, child.title), findsOneWidget);
      expect(find.widgetWithText(ListTile, separate.title), findsNothing);
      await tap(find.widgetWithText(DailyNoteCard, original.title));
      final opened = tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note!;
      expect(opened.toJson(), original.toJson());
      await tap(find.byIcon(LucideIcons.arrowLeft));
      await tap(find.widgetWithText(ListTile, child.title));
      expect(currentId(), child.id);
      expect(find.widgetWithText(ListTile, leaf.title), findsOneWidget);
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        original.id,
      );
      expect(find.text(pending.title), findsNothing);

      await reader.refresh();
      expect(reader.pendingOperationCount, count + 2 * writes);
      expect(
        reader.deletedTopics.map((item) => item.id),
        unorderedEquals([twin.id, separate.id]),
      );
      expect(reader.deletedNotes.single.id, pending.id);
      expect(reader.notes.single.toJson(), original.toJson());
      for (final id in [topic.id, south.id, child.id]) {
        expect(reader.notesForTopic(id).single.id, original.id);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('DN-072 narrow knowledge cards distinguish branch endings', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createTopic('沿岸鸟类调查东区');
    await seed.createTopic('沿岸鸟类调查西区');
    final child = await seed.createTopic('春季迁徙观察南线', parentId: root.id);
    await seed.createTopic('春季迁徙观察北线', parentId: root.id);
    final note = await seed.saveNote(title: '南线', body: '合成观察记录');
    await seed.linkNote(note.id, child.id);
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(320, 680));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item.hitTestable());
      await tester.pumpAndSettle();
    }

    final clipped = <String>[];
    void check(Finder text, String name) {
      if (tester.renderObject<RenderParagraph>(text).didExceedMaxLines) {
        clipped.add(name);
      }
    }

    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    expect(find.text(child.title), findsNothing);
    final page = tester.state<DailyNotesNotesPageState>(
      find.byType(DailyNotesNotesPage),
    );
    for (final topic in [root, child]) {
      check(find.text(topic.title), topic.title);
      await tap(find.widgetWithText(ListTile, topic.title));
      expect(page.currentTopicId, topic.id);
      final heading = find.descendant(
        of: find.byType(AppBar),
        matching: find.text(topic.title),
      );
      check(heading, 'header ${topic.title}');
      final toolbar = tester.getRect(find.byType(NavigationToolbar));
      expect(tester.getTopLeft(heading).dy, greaterThanOrEqualTo(toolbar.top - 1));
      expect(tester.getBottomRight(heading).dy, lessThanOrEqualTo(toolbar.bottom + 1));
      check(find.text(t.subtopics), t.subtopics);
    }
    check(find.text(t.linkedNotes), t.linkedNotes);
    final card = find.widgetWithText(DailyNoteCard, note.title);
    await Scrollable.ensureVisible(tester.element(card), alignment: .45);
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(card).dy;
    await tester.tap(card.hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.note!.id, note.id);
    expect(editor.note!.body, note.body);
    expect(editor.store.pendingOperationCount, pending);
    await tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    expect(page.currentTopicId, child.id);
    expect(tester.getTopLeft(card).dy, closeTo(y, 1));
    await tester.pumpWidget(const SizedBox());
    expect(clipped, isEmpty);
  });

  testWidgets(
    'DN-072 enter a deep branch from a long topic list and return level by level',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final root = await seed.createTopic('实地调查');
      for (var i = 0; i < 24; i++) {
        await seed.createTopic('分区 $i', parentId: root.id);
      }
      final branch = seed.topics.lastWhere((t) => t.parentId == root.id);
      for (var i = 0; i < 24; i++) {
        await seed.createTopic('样方 $i', parentId: branch.id);
      }
      final first = seed.topics.firstWhere((t) => t.parentId == branch.id);
      final note = await seed.saveNote(title: '调查记录', body: '样方中的芦苇');
      await seed.linkNote(note.id, first.id);
      final pending = seed.pendingOperationCount;
      seed.dispose();

      await mount(tester, size: const Size(360, 740));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder row(KnowledgeTopic topic) =>
          find.widgetWithText(ListTile, topic.title);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      final page = tester.state<DailyNotesNotesPageState>(
        find.byType(DailyNotesNotesPage),
      );
      expect(row(branch), findsNothing);
      await tap(row(root));
      await tester.scrollUntilVisible(
        row(branch),
        280,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final previousY = tester.getTopLeft(row(branch)).dy;
      expect(row(branch).hitTestable(), findsOneWidget);
      await tap(row(branch));
      expect(page.currentTopicId, branch.id);
      expect(
        row(first).hitTestable(),
        findsOneWidget,
        reason: 'A new topic must not inherit the parent list offset',
      );
      await tap(row(first));
      expect(page.currentTopicId, first.id);
      await tap(find.widgetWithText(DailyNoteCard, note.title));
      expect(
        tester
            .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
            .note!
            .id,
        note.id,
      );
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(page.currentTopicId, first.id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page.currentTopicId, branch.id);
      expect(row(first).hitTestable(), findsOneWidget);
      await tap(find.byType(BackButton));
      expect(page.currentTopicId, root.id);
      expect(row(branch).hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(row(branch)).dy, closeTo(previousY, 1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page.currentTopicId, isNull);
      expect(row(root).hitTestable(), findsOneWidget);
      expect(row(branch), findsNothing);
      expect(page.widget.store.pendingOperationCount, pending);
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets(
    'DN-291 jump to an ancestor from the end of a branch and ignore stale paths',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final root = await seed.createTopic('华北');
      final sibling = await seed.createTopic('华南');
      final other = await seed.createTopic('行程', parentId: sibling.id);
      final parent = await seed.createTopic('行程', parentId: root.id);
      final target = await seed.createTopic('站点', parentId: parent.id);
      final note = await seed.saveNote(title: '交通安排', body: '北线');
      await seed.linkNote(note.id, target.id);
      for (var i = 0; i < 18; i++) {
        await seed.createTopic('支路 $i', parentId: target.id);
      }
      final before = seed.pendingOperationCount;
      seed.dispose();

      await mount(tester, size: const Size(320, 740));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      final page = tester.state<DailyNotesNotesPageState>(
        find.byType(DailyNotesNotesPage),
      );
      final route = ModalRoute.of(page.context)!;
      final rootBack = route.popDisposition;
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      for (final topic in [root, parent, target]) {
        await tap(find.widgetWithText(ListTile, topic.title));
        expect(page.currentTopicId, topic.id);
      }
      final linked = find.widgetWithText(DailyNoteCard, note.title);
      await tester.scrollUntilVisible(
        linked,
        280,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(linked.hitTestable(), findsOneWidget);
      expect(
        find.widgetWithText(TextButton, root.title).hitTestable(),
        findsNothing,
      );
      final path = find.byTooltip('主题路径');
      Finder entry(KnowledgeTopic topic) =>
          find.byKey(ValueKey('knowledge-path-${topic.id}'));
      await tap(path);
      expect(tester.widget<ListTile>(entry(target)).selected, isTrue);
      expect(entry(parent), findsOneWidget);
      expect(entry(other), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page.currentTopicId, target.id);
      expect(linked.hitTestable(), findsOneWidget);
      await tap(path);
      await tap(entry(root));
      expect(page.currentTopicId, root.id);
      await tap(find.widgetWithText(ListTile, parent.title));
      await tap(find.widgetWithText(ListTile, target.title));
      expect(linked.hitTestable(), findsOneWidget);
      expect(route.popDisposition, isNot(rootBack));
      await tapTab(tester, t.todosTitle, 1);
      expect(route.popDisposition, rootBack);
      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.ordinaryNotes));
      expect(route.popDisposition, rootBack);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      expect(page.currentTopicId, target.id);
      expect(page.widget.store.pendingOperationCount, before);

      await tap(path);
      final store = page.widget.store;
      await tester.runAsync(
        () => store.deleteTopic(parent.id, includeChildren: false),
      );
      await tester.pumpAndSettle();
      expect(entry(parent), findsNothing);
      expect(entry(other), findsNothing);
      expect(entry(target), findsOneWidget);
      expect(entry(root), findsOneWidget);
      await tester.runAsync(
        () => store.deleteTopic(target.id, includeChildren: true),
      );
      await tester.pumpAndSettle();
      final afterChanges = store.pendingOperationCount;
      expect(find.text('当前主题已不可用，请返回知识库。'), findsOneWidget);
      expect(entry(target), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(page.currentTopicId, root.id);
      await tap(path);
      await tap(find.widgetWithText(ListTile, t.knowledgeBase));
      expect(page.currentTopicId, isNull);
      expect(find.byTooltip(t.topicPath), findsNothing);
      expect(find.widgetWithText(ListTile, sibling.title), findsOneWidget);
      expect(store.pendingOperationCount, afterChanges);
      expect(store.notes.single.id, note.id);
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets('knowledge preserves promoted topics and drops deleted paths', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createTopic('Root');
    final parent = await seed.createTopic('Parent', parentId: root.id);
    final child = await seed.createTopic('Child', parentId: parent.id);
    final leaf = await seed.createTopic('Leaf', parentId: child.id);
    final note = await seed.saveNote(title: 'Original', body: 'Linked');
    await seed.linkNote(note.id, child.id);
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.widgetWithText(Tab, text.knowledgeBase));
    final page = tester.state<DailyNotesNotesPageState>(
      find.byType(DailyNotesNotesPage),
    );
    final store = page.widget.store;
    for (final topic in [root, parent, child]) {
      await tap(find.widgetWithText(ListTile, topic.title));
      expect(page.currentTopicId, topic.id);
    }
    expect(store.pendingOperationCount, pending);
    Future<void> remove(String id, {bool subtree = true}) async {
      await store.deleteTopic(id, includeChildren: subtree);
      final afterDelete = store.pendingOperationCount;
      await tester.pumpAndSettle();
      expect(store.pendingOperationCount, afterDelete);
    }

    await remove(parent.id, subtree: false);
    final afterPromotion = store.pendingOperationCount;
    expect(page.currentTopicId, child.id);
    expect(find.text(parent.title), findsNothing);
    expect(tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id, note.id);
    await tap(find.byType(BackButton));
    expect(page.currentTopicId, root.id);
    await tap(find.widgetWithText(ListTile, child.title));
    await tap(find.widgetWithText(ListTile, leaf.title));
    expect(page.currentTopicId, leaf.id);
    expect(store.pendingOperationCount, afterPromotion);

    await remove(leaf.id);
    expect(page.currentTopicId, child.id);
    await remove(root.id);
    expect(page.currentTopicId, isNull);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byType(DailyNoteCard), findsNothing);
    expect(store.notes.single.id, note.id);
    await expectTabAndUnmount(tester, 2, text.create);
  });

  testWidgets(
    'DN-155/291 verify the parent after returning from a child before creating',
    (tester) async {
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final root = await reader.createTopic('项目');
      final twin = await reader.createTopic('计划', parentId: root.id);
      final parent = await reader.createTopic('计划', parentId: root.id);
      final child = await reader.createTopic('草案', parentId: parent.id);
      final pending = reader.pendingOperationCount;
      final codes = topicDisplayCodes({
        parent.id: parent.title,
        twin.id: twin.title,
      });
      String code(KnowledgeTopic topic) => '#${codes[topic.id]!}';
      final t = l10n.dailynotes;
      await mount(tester, size: const Size(680, 380));
      addTearDown(tester.view.resetViewInsets);
      await tapTab(tester, t.notesTitle, 2);
      final page = tester.state<DailyNotesNotesPageState>(
        find.byType(DailyNotesNotesPage),
      );

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Finder tile(String text) => find.widgetWithText(ListTile, text);
      Future<void> openChild(String label, {bool above = false}) async {
        final target = tile(label);
        await tester.scrollUntilVisible(
          target,
          above ? -100 : 100,
          scrollable: find
              .descendant(
                of: find.byKey(
                  PageStorageKey('knowledge-topic-${page.currentTopicId}'),
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tap(target);
      }

      final dialog = find.byType(AlertDialog);
      Finder inDialog(Finder f) => find.descendant(of: dialog, matching: f);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(tile(root.title));
      await openChild(code(parent));
      await openChild(child.title);
      expect(page.currentTopicId, child.id);
      await tap(find.byType(BackButton));
      expect(page.currentTopicId, parent.id);
      await tapAction(tester, t.create);
      final input = inDialog(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(input);
      await tester.pumpAndSettle();
      expect(input.hitTestable(), findsOneWidget);
      await tester.enterText(input, '定稿');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final path = inDialog(find.textContaining('项目 / 计划'));
      expect(path, findsOneWidget);
      await tester.ensureVisible(path);
      await tester.pumpAndSettle();
      expect(path.hitTestable(), findsOneWidget);
      expect(inDialog(find.textContaining(code(parent))), findsOneWidget);
      expect(inDialog(find.textContaining(code(twin))), findsNothing);
      expect(inDialog(find.textContaining(child.title)), findsNothing);
      await tap(inDialog(find.text(t.confirm)));
      expect(dialog, findsNothing);
      await reader.refresh();
      final saved = reader.topics.singleWhere((topic) => topic.title == '定稿');
      expect(saved.parentId, parent.id);
      expect(reader.pendingOperationCount, pending + 1);

      await tap(find.byType(BackButton));
      expect(page.currentTopicId, root.id);
      await openChild(code(twin), above: true);
      expect(page.currentTopicId, twin.id);
      expect(tile(saved.title), findsNothing);
      await tap(find.byType(BackButton));
      await openChild(code(parent));
      await openChild(saved.title);
      expect(page.currentTopicId, saved.id);
      await tap(find.byType(BackButton));
      expect(page.currentTopicId, parent.id);
      await expectTabAndUnmount(tester, 2, t.create);
    },
  );

  testWidgets('knowledge bottom action uses the visible parent or root', (
    tester,
  ) async {
    const rootTitle = 'R013 root';
    const childTitle = 'R013 child';
    const secondRootTitle = 'R013 second root';
    const canceledTitle = 'R013 canceled';

    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    Finder dialogText(String value) =>
        find.descendant(of: dialog, matching: find.text(value));
    Finder topicTile(String value) => find.widgetWithText(ListTile, value);

    Future<void> openTopicDialog(String expectedTitle) async {
      await tapAction(tester, text.create);
      expect(dialog, findsOneWidget);
      expect(dialogText(expectedTitle), findsOneWidget);
      expect(find.byType(RichNoteEditorPage), findsNothing);
    }

    Future<void> typeTopic(String title) async {
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        title,
      );
      await tester.pumpAndSettle();
    }

    Future<void> pressDialog(String action) async {
      await tester.tap(dialogText(action));
      await tester.pumpAndSettle();
    }

    await openTopicDialog(text.newTopic);
    await typeTopic('   ');
    await pressDialog(text.confirm);
    expect(dialog, findsOneWidget);
    await typeTopic(rootTitle);
    await pressDialog(text.confirm);
    expect(dialog, findsNothing);
    expect(topicTile(rootTitle), findsOneWidget);

    await tester.tap(topicTile(rootTitle));
    await tester.pumpAndSettle();
    expect(find.text(text.subtopics), findsOneWidget);
    await openTopicDialog(text.newSubtopic);
    await typeTopic(canceledTitle);
    await pressDialog(text.cancel);
    expect(dialog, findsNothing);
    expect(topicTile(canceledTitle), findsNothing);

    await openTopicDialog(text.newSubtopic);
    await typeTopic(childTitle);
    await pressDialog(text.confirm);
    expect(dialog, findsNothing);
    expect(topicTile(childTitle), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text(text.rootTopics), findsOneWidget);
    expect(topicTile(childTitle), findsNothing);
    await openTopicDialog(text.newTopic);
    await typeTopic(secondRootTitle);
    await pressDialog(text.confirm);
    expect(topicTile(rootTitle), findsOneWidget);
    expect(topicTile(secondRootTitle), findsOneWidget);
    expect(topicTile(childTitle), findsNothing);

    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.topics, hasLength(3));
    final root = persisted.topics.singleWhere((t) => t.title == rootTitle);
    final child = persisted.topics.singleWhere((t) => t.title == childTitle);
    final secondRoot = persisted.topics.singleWhere(
      (t) => t.title == secondRootTitle,
    );
    expect(root.parentId, isNull);
    expect(child.parentId, root.id);
    expect(secondRoot.parentId, isNull);
    expect(persisted.notes, isEmpty);
    expect(persisted.pendingOperationCount, 3);
    persisted.dispose();
    await expectTabAndUnmount(tester, 2, text.create);
  });

  testWidgets(
    'topic detail groups are distinct and retain linked note identity',
    (tester) async {
      const parentTitle = 'R014 parent topic';
      const noteTitle = 'R014 existing linked note';
      final seed = DailyNotesStore(database);
      await seed.open();
      final parent = await seed.createTopic(parentTitle);
      for (var i = 0; i < 32; i++) {
        await seed.createTopic('R014 child $i', parentId: parent.id);
      }
      final children = seed.topics
          .where((t) => t.parentId == parent.id)
          .toList();
      final note = await seed.saveNote(
        title: noteTitle,
        body: 'R014 sample body',
      );
      await seed.linkNote(note.id, parent.id);
      seed.dispose();

      await mount(tester);
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      final text = l10n.dailynotes;
      await tapTab(tester, text.notesTitle, 2);
      await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
      await tester.pumpAndSettle();
      final childGroup = find.byKey(
        const ValueKey('knowledge-subtopics-group'),
      );
      final noteGroup = find.byKey(
        const ValueKey('knowledge-linked-notes-group'),
      );
      expect(childGroup, findsNothing);
      expect(noteGroup, findsNothing);
      await tester.tap(find.widgetWithText(ListTile, parentTitle));
      await tester.pumpAndSettle();

      expect(childGroup, findsOneWidget);
      expect(
        find.descendant(of: childGroup, matching: find.text(text.subtopics)),
        findsOneWidget,
      );
      final firstChild = find.descendant(
        of: childGroup,
        matching: find.widgetWithText(ListTile, children.first.title),
      );
      expect(firstChild.hitTestable(), findsOneWidget);
      expect(find.text(children.last.title, skipOffstage: false), findsNothing);
      await tester.tap(firstChild);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, children.first.title), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, parentTitle), findsOneWidget);

      final detailScroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      final endChild = find.descendant(
        of: childGroup,
        matching: find.widgetWithText(ListTile, children.last.title),
      );
      await tester.scrollUntilVisible(endChild, 280, scrollable: detailScroll);
      expect(endChild, findsOneWidget);
      final linkedNote = find.descendant(
        of: noteGroup,
        matching: find.text(noteTitle),
      );
      await tester.scrollUntilVisible(
        linkedNote,
        280,
        scrollable: detailScroll,
      );
      expect(
        find.descendant(of: noteGroup, matching: find.text(text.linkedNotes)),
        findsOneWidget,
      );
      expect(noteGroup, findsOneWidget);
      expect(linkedNote.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(linkedNote);
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, note.id);
      expect(editor.store.notes, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('ordinary note card keeps overflow count visible at 320 dp', (
    tester,
  ) async {
    const longA =
        'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    const longB =
        'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
    final store = DailyNotesStore(database);
    await store.open();
    await store.saveNote(title: 'R031 no tags', body: 'Body 0');
    await store.saveNote(
      title: 'R031 two tags',
      body: 'Body 2',
      tags: ['small-A', 'small-B'],
    );
    final target = await store.saveNote(
      title: 'R031 four tags',
      body: 'Body 4',
      tags: [longA, longB, 'folded-C', 'folded-D'],
    );
    store.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    await tapTab(tester, l10n.dailynotes.notesTitle, 2);
    final zero = find.widgetWithText(DailyNoteCard, 'R031 no tags');
    final two = find.widgetWithText(DailyNoteCard, 'R031 two tags');
    final four = find.widgetWithText(DailyNoteCard, 'R031 four tags');
    Finder tagText(Finder card) => find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data?.startsWith('#') ?? false),
      ),
    );
    expect(tagText(zero), findsNothing);
    expect(tester.widget<Text>(tagText(two)).data, '#small-A  #small-B');
    final tag = tester.widget<Text>(tagText(four)).data!;
    expect(tag, startsWith('#$longA  #$longB'));
    expect(tag, isNot(contains('folded-C')));
    expect(tag, isNot(contains('folded-D')));
    final independent = find.descendant(of: four, matching: find.text('+2'));
    final rendered = find.descendant(
      of: tagText(four),
      matching: find.byType(RichText),
    );
    final paragraph = tester.renderObject<RenderParagraph>(rendered);
    final offset = tag.indexOf('+2');
    final separate = independent.evaluate().isNotEmpty;
    if (separate) {
      final counter = tester.getRect(independent);
      final labels = tester.getRect(tagText(four));
      final card = tester.getRect(four);
      expect(counter.width, greaterThan(0));
      expect(counter.left, greaterThanOrEqualTo(labels.right));
      expect(counter.right, lessThanOrEqualTo(card.right));
      expect(counter.center.dy, closeTo(labels.center.dy, 0.5));
      final counterParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: independent, matching: find.byType(RichText)),
      );
      expect(
        counterParagraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 2),
        ),
        isNotEmpty,
      );
    }
    final painted =
        offset >= 0 &&
        paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: offset, extentOffset: offset + 2),
                )
                .length >
            0;
    await tester.tap(find.text('R031 four tags'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note
          ?.id,
      target.id,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(
      separate || painted,
      isTrue,
      reason: 'The +2 count must have its own visible paragraph or real selection box',
    );
  });

  testWidgets('knowledge root and ordinary note use matching title hierarchy', (
    tester,
  ) async {
    const rootTitle = 'R015 root topic with a long synthetic title';
    const noteTitle = 'R015 ordinary note with a long synthetic title';
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createTopic(rootTitle);
    const childTitle = 'R015 existing child';
    await seed.createTopic(childTitle, parentId: root.id);
    await seed.saveNote(title: noteTitle, body: 'R015 synthetic summary');
    seed.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    final noteFinder = find.text(noteTitle);
    final noteLabel = tester.widget<Text>(noteFinder);
    expect(noteLabel.maxLines, 1);
    TextStyle renderedStyle(Finder title) => tester
        .widget<RichText>(
          find.descendant(of: title, matching: find.byType(RichText)),
        )
        .text
        .style!;
    final ordinaryStyle = renderedStyle(noteFinder);

    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    final rootTile = find.widgetWithText(ListTile, rootTitle);
    final rootFinder = find.descendant(
      of: rootTile,
      matching: find.text(rootTitle),
    );
    final topicLabel = tester.widget<Text>(rootFinder);
    expect(topicLabel.maxLines, 1);
    expect(topicLabel.overflow, TextOverflow.ellipsis);
    final topicStyle = renderedStyle(rootFinder);
    expect(topicStyle.fontSize, ordinaryStyle.fontSize);
    expect(topicStyle.fontWeight, ordinaryStyle.fontWeight);
    expect(topicLabel.style, noteLabel.style);

    await tester.tap(rootTile);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, rootTitle), findsOneWidget);
    expect(
      find.byKey(const ValueKey('knowledge-subtopics-group')),
      findsOneWidget,
    );
    expect(find.widgetWithText(ListTile, childTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-289 link a note in a short window and reopen the topic',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final topic = await seed.createTopic('植物观察');
      final chosen = await seed.saveNote(title: '观察记录', body: '新叶展开');
      final other = await seed.saveNote(title: '出行计划', body: '周末');
      seed.dispose();
      final t = l10n.dailynotes;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const insets = FakeViewPadding(top: 24, bottom: 16);
      tester.view.viewPadding = insets;
      tester.view.padding = insets;
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);
      await mount(tester, size: const Size(360, 800));
      await tapTab(tester, t.notesTitle, 2);
      await tester.tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tester.pumpAndSettle();
      final root = find.widgetWithText(ListTile, topic.title);
      await tester.tap(root);
      await tester.pumpAndSettle();
      final link = find.widgetWithText(TextButton, t.linkNotes);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();

      final tile = find.widgetWithText(CheckboxListTile, chosen.title);
      expect(tile, findsOneWidget);
      // Keep the picker open while the available height changes.
      tester.view.physicalSize = const Size(480, 260);
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(ListView),
      );
      expect(tester.getSize(list).height, greaterThanOrEqualTo(48));
      if (tile.evaluate().isEmpty) {
        await tester.drag(list, const Offset(0, -120));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      expect(tile.hitTestable(), findsOneWidget);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(tile).value, isTrue);
      final confirm = find.widgetWithText(TextButton, t.confirm);
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      expect(confirm.hitTestable(), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      final result = find.byKey(const ValueKey('topic-link-result'));
      expect(result, findsOneWidget);
      await tester.tap(find.descendant(of: result, matching: confirm));
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(root);
      await tester.pumpAndSettle();
      expect(find.text(other.title), findsNothing);
      await tester.ensureVisible(find.text(chosen.title));
      await tester.tap(find.text(chosen.title));
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note?.id, chosen.id);
      final persisted = DailyNotesStore(database);
      await persisted.open();
      expect(persisted.notesForTopic(topic.id).single.id, chosen.id);
      expect(persisted.notes, hasLength(2));
      expect(persisted.notesForTopic(topic.id).single.body, chosen.body);
      persisted.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('R133 link picker distinguishes notes with identical titles', (
    tester,
  ) async {
    const title = 'Shift note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createFolder('East');
    final west = await seed.createFolder('West');
    final eastLogs = await seed.createFolder('Logs', parentId: east.id);
    final westLogs = await seed.createFolder('Logs', parentId: west.id);
    final topic = await seed.createTopic('R133 source topic');
    final eastNote = await seed.saveNote(
      title: title,
      body: 'Source 1',
      folderId: eastLogs.id,
    );
    final westNote = await seed.saveNote(
      title: title,
      body: 'Source 2',
      folderId: westLogs.id,
    );
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'R133 source topic'));
    await tester.pumpAndSettle();
    final link = find.widgetWithText(TextButton, text.linkNotes);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, title), findsNWidgets(2));
    final target = find.widgetWithText(CheckboxListTile, 'West / Logs');
    expect(target, findsOneWidget);
    expect(
      find.widgetWithText(CheckboxListTile, 'East / Logs'),
      findsOneWidget,
    );
    await tester.tap(target);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.confirm));
    await tester.pumpAndSettle();
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.notesForTopic(topic.id).single.id, westNote.id);
    expect(
      persisted.notes.map((n) => n.id),
      unorderedEquals([eastNote.id, westNote.id]),
    );
    persisted.dispose();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('same-folder link candidates can be selected by body excerpt', (
    tester,
  ) async {
    const title = 'Shift note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final folder = await seed.createFolder('Logs');
    final topic = await seed.createTopic('Shared topic');
    final eastNote = await seed.saveNote(
      title: title,
      body: 'Source 1',
      folderId: folder.id,
    );
    final westNote = await seed.saveNote(
      title: title,
      body: 'Source 2',
      folderId: folder.id,
    );
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Shared topic'));
    await tester.pumpAndSettle();
    final link = find.widgetWithText(TextButton, text.linkNotes);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, title), findsNWidgets(2));
    expect(find.widgetWithText(CheckboxListTile, 'Logs'), findsNWidgets(2));
    final target = find.widgetWithText(CheckboxListTile, 'Source 2');
    expect(target, findsOneWidget);
    expect(
      find.widgetWithText(CheckboxListTile, 'Source 1'),
      findsOneWidget,
    );
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text.confirm));
    await tester.pumpAndSettle();
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.notesForTopic(topic.id).single.id, westNote.id);
    expect(
      {for (final n in persisted.notes) n.id: n.toJson()},
      {eastNote.id: eastNote.toJson(), westNote.id: westNote.toJson()},
    );
    persisted.dispose();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('link picker keeps identifying details readable through the result', (
    tester,
  ) async {
    const title = 'Shift note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createFolder('春季河岸巡查');
    final folder = await seed.createFolder('交接班记录', parentId: root.id);
    const path = '春季河岸巡查 / 交接班记录';
    final topic = await seed.createTopic('Shared topic');
    final eastNote = await seed.saveNote(
      title: title,
      body: '本周路线调整东区',
      folderId: folder.id,
    );
    final westNote = await seed.saveNote(
      title: title,
      body: '本周路线调整西区',
      folderId: folder.id,
    );
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Shared topic'));
    await tester.pumpAndSettle();
    final link = find.widgetWithText(TextButton, text.linkNotes);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    Future<void> show(Finder line) async {
      await tester.ensureVisible(line);
      await tester.pumpAndSettle();
      expect(line.hitTestable(), findsOneWidget);
    }

    Future<void> identify(Finder row, String excerpt) async {
      for (final value in [path, excerpt]) {
        final line = find.descendant(of: row, matching: find.text(value));
        await show(line);
        expect(
          tester.renderObject<RenderParagraph>(line).didExceedMaxLines,
          isFalse,
          reason: value,
        );
      }
    }

    for (final note in [westNote, eastNote]) {
      final row = find.widgetWithText(CheckboxListTile, note.body);
      await identify(row, note.body);
      final box = find.descendant(of: row, matching: find.byType(Checkbox));
      await show(box);
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(row).value, isTrue);
    }
    final confirm = find.widgetWithText(TextButton, text.confirm);
    await tester.tap(confirm.hitTestable());
    await tester.pumpAndSettle();
    final details = find.byKey(const ValueKey('topic-link-result-details'));
    final expand = find.descendant(of: details, matching: find.text(text.linkedNotes));
    await show(expand);
    await tester.tap(expand);
    await tester.pumpAndSettle();
    for (final note in [westNote, eastNote]) {
      await identify(find.widgetWithText(ListTile, note.body), note.body);
    }
    await tester.tap(confirm.hitTestable());
    await tester.pumpAndSettle();
    expect(details, findsNothing);
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(
      persisted.notesForTopic(topic.id).map((note) => note.id),
      unorderedEquals([eastNote.id, westNote.id]),
    );
    expect(
      {for (final n in persisted.notes) n.id: n.toJson()},
      {eastNote.id: eastNote.toJson(), westNote.id: westNote.toJson()},
    );
    persisted.dispose();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-090 inspect and edit originals without losing the unlink selection',
    (tester) async {
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final topic = await reader.createTopic('周末出行');
      final other = await reader.createTopic('年度计划');
      final folder = await reader.createFolder('车票');
      Future<DailyNote> linked(String body) async {
        final note = await reader.saveNote(
          title: '出行备忘',
          body: body,
          folderId: folder.id,
          tags: ['同行'],
        );
        await reader.linkNoteToTopics(note.id, [topic.id, other.id]);
        return note;
      }

      final first = await linked('东门出发');
      final second = await linked('南门出发');
      final kept = await linked('西门出发');
      final start = reader.pendingOperationCount;
      await mount(tester);
      final t = l10n.dailynotes;
      final manage = find.byKey(const Key('topic-links-manage'));
      final picker = find.byKey(const Key('topic-links-select'));
      final confirmation = find.byKey(const Key('topic-links-confirm'));
      final result = find.byKey(const Key('topic-links-result'));
      final editor = find.byType(RichNoteEditorPage);
      Finder inside(Finder parent, Finder target) =>
          find.descendant(of: parent, matching: target);
      Finder choice(DailyNote n) =>
          find.byKey(ValueKey('topic-links-item-${n.id}'));
      bool checked(DailyNote n) =>
          tester.widget<CheckboxListTile>(choice(n)).value!;
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(find.widgetWithText(ListTile, topic.title));
      await tap(manage);
      await tap(find.widgetWithText(CheckboxListTile, first.body));
      expect(checked(first), isTrue);
      expect(
        inside(picker, find.byTooltip(l10n.editor.toolbar.open)),
        findsNWidgets(3),
      );
      await tap(find.byKey(ValueKey('topic-links-open-${second.id}')));
      expect(tester.widget<RichNoteEditorPage>(editor).note!.id, second.id);
      expect(
        tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState
            .editable,
        isFalse,
      );
      await reader.refresh();
      expect(reader.pendingOperationCount, start);
      await tap(find.byTooltip(t.unlockEditing));
      const renamed = '南门集合备忘';
      await tester.enterText(
        inside(
          find.byKey(const ValueKey('note-document-header')),
          find.byType(TextField),
        ),
        renamed,
      );
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byTooltip(t.savedLocally), findsOneWidget);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      expect(inside(picker, find.text(topic.title)), findsOneWidget);
      expect(inside(choice(second), find.text(renamed)), findsOneWidget);
      expect(checked(first), isTrue);
      expect(checked(second), isFalse);
      expect(checked(kept), isFalse);
      await tap(choice(second));
      await reader.refresh();
      final before = {for (final n in reader.notes) n.id: n.toJson()};
      expect(reader.pendingOperationCount, start + 1);
      await tap(inside(picker, find.widgetWithText(TextButton, t.unlink)));
      expect(inside(confirmation, find.text(topic.title)), findsOneWidget);
      expect(inside(confirmation, find.text(renamed)), findsOneWidget);
      expect(inside(confirmation, find.text(first.body)), findsOneWidget);
      expect(inside(confirmation, find.text(kept.body)), findsNothing);
      await reader.refresh();
      expect(reader.notesForTopic(topic.id), hasLength(3));
      await tap(
        inside(confirmation, find.widgetWithText(TextButton, t.confirm)),
      );
      expect(inside(result, find.text('${t.unlink}: 2')), findsOneWidget);
      await tap(inside(result, find.byType(TextButton)));
      expect(find.byType(DailyNoteCard), findsOneWidget);
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        kept.id,
      );
      await tap(find.byType(BackButton));
      await tap(find.widgetWithText(ListTile, other.title));
      await tap(find.widgetWithText(DailyNoteCard, renamed));
      final reopened = tester.widget<RichNoteEditorPage>(editor).note!;
      expect(
        (reopened.id, reopened.body, reopened.folderId),
        (second.id, second.body, folder.id),
      );
      expect(reopened.tags, second.tags);
      await reader.refresh();
      expect(reader.notesForTopic(topic.id).single.id, kept.id);
      expect(
        reader.notesForTopic(other.id).map((n) => n.id).toSet(),
        before.keys.toSet(),
      );
      expect({for (final n in reader.notes) n.id: n.toJson()}, before);
      expect(reader.pendingOperationCount, start + 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-087 show both ends of the reference and leave them intact on cancel',
    (tester) async {
      final reader = DailyNotesStore(database);
      addTearDown(reader.dispose);
      await reader.open();
      final topic = await reader.createTopic('研发小组');
      final folder = await reader.createFolder('现场');
      final note = await reader.saveNote(
        title: '会议纪要',
        body: '安排演示',
        folderId: folder.id,
      );
      await reader.linkNote(note.id, topic.id);
      final start = reader.pendingOperationCount;
      await mount(tester);
      final t = l10n.dailynotes;
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(find.widgetWithText(ListTile, topic.title));
      await tap(find.byTooltip(t.unlink));
      final confirm = find.byType(AlertDialog);
      for (final label in [
        topic.title,
        note.title,
        folder.name,
        note.body,
        t.unlinkConfirm,
      ]) {
        expect(
          find.descendant(of: confirm, matching: find.text(label)),
          findsOneWidget,
          reason: label,
        );
      }
      await tap(find.widgetWithText(TextButton, t.cancel));
      await reader.refresh();
      expect(reader.pendingOperationCount, start);
      expect(reader.notesForTopic(topic.id).single.id, note.id);
      await tap(find.byTooltip(t.unlink));
      await tap(find.widgetWithText(TextButton, t.confirm));
      expect(find.text(t.noLinkedNotes), findsOneWidget);
      await reader.refresh();
      expect(reader.notesForTopic(topic.id), isEmpty);
      expect(reader.notes.single.toJson(), note.toJson());
      expect(reader.pendingOperationCount, start + 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'DN-096 stale entries and partial failures never retarget a namesake',
    (tester) async {
      final writer = DailyNotesStore(database);
      addTearDown(writer.dispose);
      await writer.open();
      final topic = await writer.createTopic('备选方案');
      Future<DailyNote> link(String body) async {
        final note = await writer.saveNote(title: '计划', body: body);
        await writer.linkNote(note.id, topic.id);
        return note;
      }

      final stale = await link('徒步');
      final ok = await link('骑行');
      final failed = await link('乘车');
      final pending = writer.pendingOperationCount;
      final t = l10n.dailynotes;
      await mount(tester);

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Finder inside(Finder parent, String text) =>
          find.descendant(of: parent, matching: find.text(text));
      await tapTab(tester, t.notesTitle, 2);
      await tap(find.widgetWithText(Tab, t.knowledgeBase));
      await tap(find.widgetWithText(ListTile, topic.title));
      await tap(find.byKey(const Key('topic-links-manage')));
      await tap(find.widgetWithText(CheckboxListTile, stale.body));
      await writer.unlinkNote(stale.id, topic.id);
      await tap(find.byKey(ValueKey('topic-links-open-${stale.id}')));
      expect(find.byType(RichNoteEditorPage), findsNothing);
      expect(find.text(t.topicUnlinkLinkUnavailable), findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, stale.body), findsNothing);
      final unlink = find.widgetWithText(TextButton, t.unlink);
      expect(tester.widget<TextButton>(unlink).onPressed, isNull);
      await tap(find.widgetWithText(CheckboxListTile, ok.body));
      await tap(find.widgetWithText(CheckboxListTile, failed.body));
      await tap(unlink);
      // Reject only one relation in the synthetic SQLite database.
      await database.customStatement(
        'CREATE TEMP TRIGGER reject_one_link BEFORE UPDATE ON dn_links '
        'WHEN OLD.note_id IN (SELECT id FROM dn_records '
        "WHERE payload LIKE '%乘车%') BEGIN SELECT RAISE(ABORT, 'synthetic'); END",
      );
      await tap(find.widgetWithText(TextButton, t.confirm));
      await database.customStatement('DROP TRIGGER reject_one_link');
      await writer.refresh();
      expect(writer.notesForTopic(topic.id).single.id, failed.id);
      expect(writer.pendingOperationCount, pending + 2);

      final result = find.byKey(const Key('topic-links-result'));
      expect(inside(result, ok.body), findsOneWidget);
      expect(inside(result, failed.body), findsNothing);
      await tap(inside(result, t.topicUnlinkFailureDetails));
      final details = find.byKey(const Key('topic-links-failure-details'));
      expect(inside(details, failed.body), findsOneWidget);
      expect(inside(details, ok.body), findsNothing);
      await tap(find.byKey(const Key('topic-links-retry')));
      expect(
        find.widgetWithText(CheckboxListTile, failed.body),
        findsOneWidget,
      );
      expect(find.widgetWithText(CheckboxListTile, ok.body), findsNothing);
      await tap(find.widgetWithText(TextButton, t.confirm));
      expect(inside(result, '${t.unlink}: 2'), findsOneWidget);
      await writer.refresh();
      expect(writer.notesForTopic(topic.id), isEmpty);
      expect(writer.pendingOperationCount, pending + 3);
      expect(
        {for (final n in writer.notes) n.id: n.toJson()},
        {
          for (final n in [stale, ok, failed]) n.id: n.toJson(),
        },
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('unlink management identifies the same-folder note before confirmation', (
    tester,
  ) async {
    const title = 'Shift note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createFolder('春季河岸巡查');
    final folder = await seed.createFolder('交接班记录', parentId: root.id);
    const path = '春季河岸巡查 / 交接班记录';
    final topic = await seed.createTopic('Shared topic');
    final eastNote = await seed.saveNote(
      title: title,
      body: '本周路线调整东区',
      folderId: folder.id,
    );
    final westNote = await seed.saveNote(
      title: title,
      body: '本周路线调整西区',
      folderId: folder.id,
    );
    await seed.linkNote(eastNote.id, topic.id);
    await seed.linkNote(westNote.id, topic.id);
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Shared topic'));
    await tester.pumpAndSettle();
    final manage = find.byKey(const ValueKey('topic-links-manage'));
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    Future<void> readDetails(Finder container) async {
      for (final value in [path, westNote.body]) {
        final line = find.descendant(of: container, matching: find.text(value));
        await tester.ensureVisible(line);
        await tester.pumpAndSettle();
        expect(
          tester.renderObject<RenderParagraph>(line).didExceedMaxLines,
          isFalse,
          reason: value,
        );
        expect(line.hitTestable(), findsOneWidget);
      }
    }

    expect(find.widgetWithText(CheckboxListTile, path), findsNWidgets(2));
    final target = find.widgetWithText(CheckboxListTile, '本周路线调整西区');
    await readDetails(target);
    final checkbox = find.descendant(of: target, matching: find.byType(Checkbox));
    await tester.ensureVisible(checkbox);
    await tester.pumpAndSettle();
    await tester.tap(checkbox.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, text.unlink));
    await tester.pumpAndSettle();
    final confirmation = find.byKey(const ValueKey('topic-links-confirm'));
    Finder inConfirmation(String value) =>
        find.descendant(of: confirmation, matching: find.text(value));
    await readDetails(confirmation);
    expect(inConfirmation(text.cancel).hitTestable(), findsOneWidget);
    expect(inConfirmation('${text.linkedNotes}: 1'), findsOneWidget);
    expect(inConfirmation(title), findsOneWidget);
    expect(inConfirmation(path), findsOneWidget);
    expect(inConfirmation('本周路线调整西区'), findsOneWidget);
    expect(inConfirmation('本周路线调整东区'), findsNothing);
    final before = DailyNotesStore(database);
    await before.open();
    expect(before.notesForTopic(topic.id).length, 2);
    before.dispose();
    await tester.tap(inConfirmation(text.confirm).hitTestable());
    await tester.pumpAndSettle();
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.notesForTopic(topic.id).single.id, eastNote.id);
    expect(
      {for (final n in persisted.notes) n.id: n.toJson()},
      {eastNote.id: eastNote.toJson(), westNote.id: westNote.toJson()},
    );
    persisted.dispose();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'DN-081 distinguish identical paths and follow only a live topic link',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final root = await seed.createTopic('城市交通规划项目');
      final parent = await seed.createTopic('轨道交通', parentId: root.id);
      final north = await seed.createTopic('站点', parentId: parent.id);
      final south = await seed.createTopic('站点', parentId: parent.id);
      await seed.createTopic('北线', parentId: north.id);
      final other = await seed.saveNote(title: '南线', body: '其他主题原文');
      await seed.linkNote(other.id, south.id);
      final note = await seed.saveNote(title: '行程计划', body: '原文保持不变');
      final before = seed.pendingOperationCount;
      seed.dispose();

      await mount(tester, size: const Size(320, 800));
      final t = l10n.dailynotes;
      await tapTab(tester, t.notesTitle, 2);
      final page = tester.state<DailyNotesNotesPageState>(
        find.byType(DailyNotesNotesPage),
      );
      final store = page.widget.store;
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item.hitTestable());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> pickTopics() async {
        await tap(find.byTooltip(t.unlockEditing));
        await tap(find.byKey(const ValueKey('note-document-more')));
        await tap(find.byKey(const ValueKey('note-document-link-topics')));
      }

      Finder choice(KnowledgeTopic topic) =>
          find.byKey(ValueKey('note-link-topic-${topic.id}'));
      Finder detail(KnowledgeTopic topic) =>
          find.byKey(ValueKey('note-linked-topic-${topic.id}'));
      Finder inside(Finder row, Finder content) =>
          find.descendant(of: row, matching: content);
      const path = '城市交通规划项目 / 轨道交通 / 站点';
      final summary = find.byKey(const ValueKey('note-link-topics-result'));
      final expand = inside(summary, find.byType(ExpansionTile));

      await tap(find.text(note.title));
      await pickTopics();
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      Future<void> checkRow(Finder row) async {
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final viewport = tester.getRect(
          find.ancestor(of: row, matching: find.byType(Scrollable)).first,
        );
        // The full branch and its identifying clue must be visible together.
        for (final label in [find.text(path), find.textContaining('北线')]) {
          final bounds = tester.getRect(inside(row, label));
          expect(bounds.top, greaterThanOrEqualTo(viewport.top - 1));
          expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom + 1));
        }
      }

      await checkRow(choice(north));
      expect(
        inside(choice(north), find.byType(Checkbox)).hitTestable(),
        findsOneWidget,
      );
      expect(find.text(path), findsNWidgets(2));
      expect(inside(choice(north), find.textContaining('北线')), findsOneWidget);
      expect(inside(choice(south), find.textContaining('南线')), findsOneWidget);
      final northCode = tester
          .widget<Text>(inside(choice(north), find.textContaining('北线')))
          .data!
          .split(' ')
          .first;
      expect(northCode, startsWith('#'));
      expect(inside(choice(south), find.textContaining(northCode)), findsNothing);
      await tap(choice(parent));
      expect(tester.widget<CheckboxListTile>(choice(north)).value, isFalse);
      await tap(choice(north));
      expect(tester.widget<CheckboxListTile>(choice(south)).value, isFalse);
      await tap(find.text(t.confirm).last);
      expect(inside(summary, find.text('${t.linked} (2)')), findsOneWidget);
      await tap(expand);
      await checkRow(detail(north));
      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      expect(inside(detail(north), find.text(path)), findsOneWidget);
      expect(inside(detail(north), find.textContaining('北线')), findsOneWidget);
      expect(inside(detail(north), find.textContaining(northCode)), findsOneWidget);
      expect(detail(south), findsNothing);
      await tap(detail(north));
      expect(page.currentTopicId, north.id);
      expect(page.isKnowledgeContext, isTrue);
      expect(find.text('北线'), findsOneWidget);
      expect(find.text('南线'), findsNothing);
      await tap(find.byTooltip(t.topicPath));
      expect(find.text(northCode), findsOneWidget);
      for (final topic in [root, parent, north]) {
        expect(find.byKey(ValueKey('knowledge-path-${topic.id}')), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final card = find.widgetWithText(DailyNoteCard, note.title);
      await tap(card);
      final editor = find.byType(RichNoteEditorPage);
      expect(tester.widget<RichNoteEditorPage>(editor).note?.id, note.id);
      final persisted = DailyNotesStore(database);
      await persisted.open();
      expect(persisted.pendingOperationCount, before + 2);
      expect(
        {for (final n in persisted.notes) n.id: n.toJson()},
        {note.id: note.toJson(), other.id: other.toJson()},
      );
      expect(
        persisted.topicsForNote(note.id).map((topic) => topic.id),
        unorderedEquals([parent.id, north.id]),
      );
      persisted.dispose();

      // Another operation removes the new relation while the summary is open.
      await pickTopics();
      expect(tester.widget<CheckboxListTile>(choice(north)).onChanged, isNull);
      await tap(choice(south));
      await tap(find.text(t.confirm).last);
      await tap(expand);
      await store.unlinkNote(note.id, south.id);
      await tester.pumpAndSettle();
      expect(inside(detail(south), find.text(t.topicPathUnavailable)), findsOneWidget);
      expect(tester.widget<ListTile>(detail(south)).onTap, isNull);
      await tap(inside(summary, find.text(l10n.common.close)));
      expect(editor, findsOneWidget);
      expect(page.currentTopicId, north.id);
      expect(store.notesForTopic(south.id).single.id, other.id);
      expect(store.notesForTopic(north.id).single.id, note.id);
      await tap(find.byIcon(LucideIcons.arrowLeft));
      await tap(find.byType(BackButton));
      expect(page.currentTopicId, parent.id);
      await tap(find.text(northCode));
      expect(page.currentTopicId, north.id);
      expect(store.pendingOperationCount, before + 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('R142 note management links just the selected topics', (tester) async {
    const noteTitle = 'R142 distinct note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final note = await seed.saveNote(title: noteTitle, body: 'Original note text');
    final parent = await seed.createTopic('R142 Parent');
    final child = await seed.createTopic('Child', parentId: parent.id);
    final sibling = await seed.createTopic('Sibling', parentId: parent.id);
    final existing = await seed.createTopic('R142 Existing');
    await seed.linkNote(note.id, existing.id);
    final before = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    await tester.tap(find.text(noteTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.unlockEditing));
    await tester.pumpAndSettle();
    Future<void> openPicker() async {
      await tester.tap(find.byKey(const ValueKey('note-document-more')));
      await tester.pumpAndSettle();
      final action = find.byKey(const ValueKey('note-document-link-topics'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
    }
    Finder choice(KnowledgeTopic topic) => find.byKey(ValueKey('note-link-topic-${topic.id}'));
    CheckboxListTile box(KnowledgeTopic topic) => tester.widget<CheckboxListTile>(choice(topic));
    Future<void> mark(KnowledgeTopic topic) async {
      await tester.ensureVisible(choice(topic));
      await tester.tap(choice(topic));
      await tester.pumpAndSettle();
    }

    await openPicker();
    expect(box(existing).value, isTrue);
    expect(box(existing).onChanged, isNull);
    await mark(parent);
    expect(box(parent).value, isTrue);
    expect(box(child).value, isFalse);
    expect(box(sibling).value, isFalse);
    await tester.tap(find.text(t.cancel).last);
    await tester.pumpAndSettle();
    final result = find.byKey(const ValueKey('note-link-topics-result'));
    expect(result, findsNothing);
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.pendingOperationCount, before);
    expect(persisted.topicsForNote(note.id).map((topic) => topic.id), [existing.id]);

    await openPicker();
    await mark(child);
    expect(box(parent).value, isFalse);
    await mark(parent);
    expect(box(sibling).value, isFalse);
    await tester.tap(find.text(t.confirm).last);
    await tester.pumpAndSettle();
    await persisted.refresh();
    expect(persisted.topicsForNote(note.id).map((topic) => topic.id),
        unorderedEquals([parent.id, child.id, existing.id]));
    expect(persisted.notes.single.toJson(), note.toJson());
    expect(persisted.pendingOperationCount, before + 2);

    // DN-084: the note-side result covers only the confirmed selection.
    Finder inResult(String label) =>
        find.descendant(of: result, matching: find.text(label));
    expect(inResult('${t.linked} (2)'), findsOneWidget);
    final details = find.descendant(
      of: result,
      matching: find.byType(ExpansionTile),
    );
    final childPath = '${parent.title} / ${child.title}';
    expect(inResult(parent.title), findsNothing);
    expect(inResult(childPath), findsNothing);
    await tester.tap(details.hitTestable());
    await tester.pumpAndSettle();
    expect(inResult(parent.title), findsOneWidget);
    expect(inResult(childPath), findsOneWidget);
    expect(inResult(existing.title), findsNothing);
    expect(inResult('${parent.title} / ${sibling.title}'), findsNothing);
    await tester.ensureVisible(inResult(childPath));
    await tester.pumpAndSettle();
    expect(inResult(childPath).hitTestable(), findsOneWidget);
    await tester.tap(inResult(l10n.common.close).hitTestable());
    await tester.pumpAndSettle();
    expect(result, findsNothing);
    expect(find.byType(RichNoteEditorPage), findsOneWidget);
    await persisted.refresh();
    expect(persisted.pendingOperationCount, before + 2);
    expect(persisted.notes.single.toJson(), note.toJson());

    await openPicker();
    expect(box(parent).onChanged, isNull);
    expect(box(child).onChanged, isNull);
    await mark(sibling);
    await database.customStatement(
      'CREATE TEMP TRIGGER reject_note_link BEFORE INSERT ON dn_links '
      "BEGIN SELECT RAISE(ABORT, 'synthetic refusal'); END",
    );
    await tester.tap(find.text(t.confirm).last);
    await tester.pumpAndSettle();
    await database.customStatement('DROP TRIGGER reject_note_link');
    expect(result, findsNothing);
    expect(find.text(t.saveFailed), findsOneWidget);
    await persisted.refresh();
    expect(persisted.topicsForNote(note.id).map((topic) => topic.id),
        unorderedEquals([parent.id, child.id, existing.id]));
    expect(persisted.pendingOperationCount, before + 2);
    persisted.dispose();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('topic link result is brief until details are expanded', (
    tester,
  ) async {
    const topicTitle = 'R017 topic';
    const selectedTitle = 'R017 chosen note';
    const untouchedTitle = 'R017 untouched note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final topic = await seed.createTopic(topicTitle);
    final selectedNote = await seed.saveNote(
      title: selectedTitle,
      body: 'R017',
    );
    await seed.saveNote(title: untouchedTitle, body: 'R017');
    seed.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, topicTitle));
    await tester.pumpAndSettle();

    final link = find.widgetWithText(TextButton, text.linkNotes);
    final result = find.byKey(const ValueKey('topic-link-result'));
    Future<void> selectNote() async {
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, selectedTitle));
      await tester.pumpAndSettle();
    }

    await selectNote();
    await tester.tap(find.text(text.cancel));
    await tester.pumpAndSettle();
    expect(result, findsNothing);
    expect(find.text(text.noLinkedNotes), findsOneWidget);

    await selectNote();
    await tester.tap(find.text(text.confirm));
    await tester.pumpAndSettle();
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.notesForTopic(topic.id).single.id, selectedNote.id);
    expect(persisted.notes, hasLength(2));
    persisted.dispose();

    expect(result, findsOneWidget);
    expect(
      find.descendant(
        of: result,
        matching: find.byWidgetPredicate((widget) {
          return widget is Text &&
              (widget.data?.contains(text.linked) ?? false) &&
              (widget.data?.contains('1') ?? false);
        }),
      ),
      findsOneWidget,
    );
    final details = find.byKey(const ValueKey('topic-link-result-details'));
    expect(details, findsOneWidget);
    Finder resultText(String title) =>
        find.descendant(of: result, matching: find.text(title));
    expect(resultText(selectedTitle).hitTestable(), findsNothing);
    await tester.tap(
      find.descendant(of: details, matching: find.text(text.linkedNotes)),
    );
    await tester.pumpAndSettle();
    expect(resultText(selectedTitle).hitTestable(), findsOneWidget);
    expect(resultText(untouchedTitle), findsNothing);
    await tester.tap(resultText(text.confirm));
    await tester.pumpAndSettle();
    expect(result, findsNothing);
    expect(find.text(selectedTitle).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('pending topic link ignores taps behind the dialog', (
    tester,
  ) async {
    final release = Completer<void>();
    var armed = false;
    var writes = 0;
    final store = DailyNotesStore(
      database,
      beforeOutboxWrite: () async {
        if (armed) {
          writes++;
          await release.future;
        }
      },
    );
    addTearDown(store.dispose);
    await store.open();
    final topic = await store.createTopic('Busy link topic');
    final note = await store.saveNote(
      title: 'One linked note',
      body: 'Tap race draft',
    );
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesNotesPage(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    final link = find.widgetWithText(TextButton, t.linkNotes);
    final backgroundTap = tester.getCenter(link);
    await tap(link);
    await tap(find.widgetWithText(CheckboxListTile, note.title));
    armed = true;
    await tap(find.widgetWithText(TextButton, t.confirm));
    expect(writes, 1);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(backgroundTap);
    await tester.pumpAndSettle();
    final reopenedWhilePending = find.byType(AlertDialog).evaluate().isNotEmpty;
    if (reopenedWhilePending) await tap(find.text(t.cancel));
    release.complete();
    await tester.pumpAndSettle();
    expect(reopenedWhilePending, isFalse);
    expect(find.byKey(const ValueKey('topic-link-result')), findsOneWidget);
    expect(store.notesForTopic(topic.id).single.id, note.id);
    expect(writes, 1);
    await tap(find.widgetWithText(TextButton, t.confirm));
    expect(link.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('topic link confirmation checks if a chosen note was archived', (
    tester,
  ) async {
    final store = DailyNotesStore(database);
    addTearDown(store.dispose);
    await store.open();
    final target = await store.createTopic('Target topic');
    final previous = await store.createTopic('Existing topic');
    final laterArchived = await store.saveNote(
      title: 'Archive between selection and confirmation',
      body: 'Keep this original',
    );
    final active = await store.saveNote(title: 'Keep active', body: 'Active source');
    await store.linkNote(laterArchived.id, previous.id);
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesNotesPage(store: store),
      ),
    ));
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, 'Target topic'));
    await tap(find.widgetWithText(TextButton, t.linkNotes));
    await tap(find.widgetWithText(CheckboxListTile, laterArchived.title));
    await tap(find.widgetWithText(CheckboxListTile, active.title));
    await store.setNoteArchived(laterArchived.id, archived: true);
    final pending = store.pendingOperationCount;
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(TextButton, t.confirm));
    final result = find.byKey(const ValueKey('topic-link-result'));
    expect(
      find.descendant(of: result, matching: find.text(t.batchLinkResult(linked: 1, failed: 1))),
      findsOneWidget,
      reason: 'A newly archived selection cannot appear as a successful link',
    );
    expect(store.notesForTopic(target.id).map((note) => note.id), [active.id]);
    expect(store.isNoteArchived(laterArchived.id), isTrue);
    expect(store.pendingOperationCount, pending + 1);
    await store.setNoteArchived(laterArchived.id, archived: false);
    await store.refresh();
    expect(store.notesForTopic(target.id).map((note) => note.id), [active.id]);
    expect(store.notesForTopic(previous.id).single.id, laterArchived.id);
    expect(store.notes.firstWhere((n) => n.id == laterArchived.id).body, 'Keep this original');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final unlink in [false, true]) {
    testWidgets(
      'DN-098 reopened pending conflicts are scoped and read only, unlink=$unlink',
      (tester) async {
        final writer = DailyNotesStore(database);
        addTearDown(writer.dispose);
        await writer.open();
        final topic = await writer.createTopic('项目准备');
        final other = await writer.createTopic('其他主题');
        final folder = await writer.createFolder('执行清单');
        final target = await writer.saveNote(
          title: '集合位置',
          body: '西门',
          folderId: folder.id,
        );
        final namesake = await writer.saveNote(title: target.title, body: '东门');
        final ordinary = await writer.saveNote(title: '常规失败', body: '未确认');
        if (unlink) {
          await writer.linkNote(target.id, topic.id);
        } else {
          await writer.linkNote(namesake.id, topic.id);
        }
        await writer.recordLinkFailure(
          topic.id, 'z', target.id, conflict: true, unlink: unlink,
        );
        await writer.recordLinkFailure(
          topic.id, 'z', ordinary.id, conflict: false, unlink: unlink,
        );
        await writer.recordLinkFailure(
          topic.id, 'a', namesake.id, conflict: true, unlink: unlink,
        );
        await writer.recordLinkFailure(
          topic.id, 'z', namesake.id, conflict: true, unlink: !unlink,
        );
        await writer.recordLinkFailure(
          other.id, 'z', namesake.id, conflict: true, unlink: unlink,
        );
        final t = l10n.dailynotes;
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        Future<void> back() async {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        Future<int> changes() async => (await database.customSelect(
          'SELECT total_changes() AS n',
        ).getSingle()).read<int>('n');

        await mount(tester, size: const Size(360, 780));
        await tapTab(tester, t.notesTitle, 2);
        await tap(find.widgetWithText(Tab, t.knowledgeBase));
        await tap(find.widgetWithText(ListTile, topic.title));
        await tap(unlink
            ? find.byKey(const Key('topic-links-manage'))
            : find.widgetWithText(TextButton, t.linkNotes));
        await tap(find.byKey(Key(unlink ? 'topic-unlink-pending' : 'topic-link-pending')));
        await tap(find.text('批次 1（2）'));
        final before = await changes();
        final open = find.byKey(const ValueKey('pending-conflicts-z'));
        await tap(open);
        expect(find.text(t.batchMoveConflicts), findsOneWidget);
        expect(find.text(target.title), findsOneWidget);
        expect(find.text(ordinary.title), findsNothing);
        expect(find.text(folder.name), findsOneWidget);
        expect(find.text(topic.title), findsOneWidget);
        await tap(find.text(target.title));
        expect(find.text(t.batchMoveDetails), findsOneWidget);
        expect(find.text(target.body), findsOneWidget);
        expect(find.text(namesake.body), findsNothing);
        expect(find.text(unlink ? t.linked : l10n.dailynotesNavigation.linkCurrentlyAbsent), findsOneWidget);
        await back();
        expect(await changes(), before);

        // Another store archives the original while the old list is visible.
        await writer.setNoteArchived(target.id, archived: true);
        final afterArchive = await changes();
        await tap(find.text(target.title));
        expect(find.text(t.linkNoteUnavailable), findsOneWidget);
        expect(find.text(target.body), findsNothing);
        expect(find.text(namesake.body), findsNothing);
        expect(find.text(t.linked), findsNothing);
        expect(find.text(l10n.dailynotesNavigation.linkCurrentlyAbsent), findsNothing);
        await back();
        expect(find.text(t.linkNoteUnavailable), findsOneWidget);
        await back();
        expect(open, findsOneWidget);
        expect(await changes(), afterArchive);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  for (final settle in [false, true]) {
    testWidgets(
      'DN-099 review new add failures after reopening, settle=$settle',
      (tester) async {
        final writer = DailyNotesStore(database);
        addTearDown(writer.dispose);
        await writer.open();
        final topic = await writer.createTopic('旅行安排');
        final other = await writer.createTopic('另一主题');
        final folder = await writer.createFolder('春季旅行筹备记录');
        final notes = [
          for (final route in ['北门', '南门', '东门', '西门'])
            await writer.saveNote(title: '集合地点', body: route, folderId: folder.id),
        ];
        final [ok, chosen, changed, later] = notes;
        await writer.linkNote(chosen.id, other.id);
        // A legacy entry for the very same note must stay read-only.
        await writer.recordLinkFailure(
          topic.id,
          'old',
          chosen.id,
          conflict: false,
        );
        final before = writer.pendingOperationCount;
        final t = l10n.dailynotes;
        Finder within(Finder parent, Finder child) =>
            find.descendant(of: parent, matching: child);
        Finder button(String label) => find.widgetWithText(TextButton, label);
        Finder check(DailyNote n) =>
            find.widgetWithText(CheckboxListTile, n.body);
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        Future<void> enter() async {
          await mount(tester, size: const Size(360, 800));
          await tapTab(tester, t.notesTitle, 2);
          await tap(find.widgetWithText(Tab, t.knowledgeBase));
          await tap(find.widgetWithText(ListTile, topic.title));
          await tap(button(t.linkNotes));
        }

        Future<void> leave() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }

        Future<void> verify(List<DailyNote> linked, int writes) async {
          await writer.refresh();
          expect(
            writer.notesForTopic(topic.id).map((n) => n.id),
            unorderedEquals(linked.map((n) => n.id)),
          );
          expect(writer.notesForTopic(other.id).single.id, chosen.id);
          expect(writer.pendingOperationCount, before + writes);
          expect(
            writer.notes.map((n) => n.toJson()),
            unorderedEquals(notes.map((n) => n.toJson())),
          );
          expect((await writer.pendingLinkBatches(topic.id))['old'], {
            chosen.id: false,
          });
        }

        await enter();
        for (final note in notes) {
          await tap(check(note));
        }
        await database.customStatement('''
      CREATE TEMP TRIGGER reject_new_links BEFORE INSERT ON dn_links
      WHEN NEW.note_id != '${ok.id}'
      BEGIN SELECT RAISE(ABORT, 'synthetic'); END
    ''');
        await tap(button(t.confirm));
        await database.customStatement('DROP TRIGGER reject_new_links');
        expect(
          find.text(t.batchLinkResult(linked: 1, failed: 3)),
          findsOneWidget,
        );
        await tap(button(t.confirm));
        await leave();
        await verify([ok], 1);
        final pending = await writer.pendingLinkBatches(topic.id);
        final batch = pending.keys.singleWhere((id) => id != 'old');
        final pendingDialog = find.byKey(const Key('pending-links-dialog'));
        final review = find.byKey(ValueKey('review-link-batch-$batch'));
        final result = find.byKey(const Key('topic-link-result'));
        Future<void> openFailures() async {
          await enter();
          await tap(find.byKey(const Key('topic-link-pending')));
          tester.view.physicalSize = const Size(480, 260);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
          final rows = within(pendingDialog, find.byType(ExpansionTile));
          expect(rows, findsNWidgets(2));
          final old = within(pendingDialog, find.textContaining('（1）'));
          await tap(old);
          expect(find.byKey(const Key('review-link-batch-old')), findsNothing);
          await tap(old);
          await tap(within(pendingDialog, find.textContaining('（3）')));
          expect(review, findsOneWidget);
          for (final note in [chosen, changed, later]) {
            final excerpt = within(pendingDialog, find.text(note.body));
            expect(excerpt, findsOneWidget);
            await tester.ensureVisible(excerpt);
            await tester.pumpAndSettle();
            expect(excerpt.hitTestable(), findsOneWidget);
          }
          await tap(review);
          await tap(within(result, find.text(t.topicUnlinkFailureDetails)));
          expect(within(result, check(ok)), findsNothing);
        }

        await openFailures();
        await verify([ok], 1);
        final box = within(check(chosen), find.byType(Checkbox));
        await tap(within(result, box));
        expect(tester.widget<CheckboxListTile>(within(result, check(chosen))).value, isTrue);
        await tap(within(result, button(t.batchMoveRetrySelected)));
        final confirmation = find.byKey(const Key('topic-link-retry-confirm'));
        final details = find.byKey(const Key('topic-link-retry-details'));
        expect(within(details, find.text(chosen.body)), findsNothing);
        await tap(within(details, find.text(topic.title)));
        expect(within(details, find.text(chosen.body)), findsOneWidget);
        expect(within(details, find.text(later.body)), findsNothing);
        final chosenLine = within(details, find.text(chosen.body));
        await tester.ensureVisible(chosenLine);
        await tester.pumpAndSettle();
        expect(chosenLine.hitTestable(), findsOneWidget);
        expect(within(confirmation, button(t.confirm)).hitTestable(), findsOneWidget);
        await tap(within(confirmation, button(t.cancel)));
        tester.view.physicalSize = const Size(360, 800);
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.pumpAndSettle();
        await verify([ok], 1);
        await tap(within(result, find.text(t.topicUnlinkFailureDetails)));
        await tap(within(result, check(chosen)));
        await tap(within(result, check(changed)));
        if (settle) await tap(within(result, check(later)));
        await tap(within(result, button(t.batchMoveRetrySelected)));
        if (settle) {
          await tap(within(confirmation, button(t.confirm)));
          await verify(notes, 4);
          expect(
            within(result, button(t.batchMoveRetrySelected)),
            findsNothing,
          );
          await tap(within(result, button(t.confirm)));
          await leave();
          await enter();
          await tap(find.byKey(const Key('topic-link-pending')));
          await tap(within(pendingDialog, find.textContaining('已结清')));
          await tap(find.byKey(ValueKey('settled-link-batch-$batch')));
          expect(
            within(result, button(t.batchMoveRetrySelected)),
            findsNothing,
          );
          expect(within(result, find.text('第 1 次重试')), findsNothing);
          await tap(within(result, find.text('重试记录')));
          await tap(within(result, find.text('第 1 次重试')));
          expect(within(result, find.text(chosen.body)), findsOneWidget);
          expect(within(result, find.byType(CheckboxListTile)), findsNothing);
          await verify(notes, 4);
          await tap(within(result, button(t.confirm)));
          await leave();
          return;
        }
        // The link changed after confirmation opened, even though it looks absent again.
        await writer.linkNote(changed.id, topic.id);
        await writer.unlinkNote(changed.id, topic.id);
        await tap(within(confirmation, button(t.confirm)));
        await verify([ok, chosen], 4);
        expect(
          within(result, find.text(t.batchLinkResult(linked: 2, failed: 2))),
          findsOneWidget,
        );
        await tap(within(result, find.text('本次重试')));
        expect(
          within(result, find.text(t.batchLinkResult(linked: 1, failed: 0))),
          findsOneWidget,
        );
        expect(within(result, find.text('跳过 (1)')), findsOneWidget);
        expect(within(result, button(t.batchMoveRetrySelected)), findsNothing);
        await tap(within(result, find.text('累计结果')));
        await tap(within(result, find.text(t.topicUnlinkFailureDetails)));
        expect(within(result, check(changed)), findsNothing);
        expect(within(result, check(chosen)), findsNothing);
        expect(within(result, check(later)), findsOneWidget);
        await tap(within(result, button(t.confirm)));
        await leave();
        await verify([ok, chosen], 4);
        expect((await writer.pendingLinkBatches(topic.id))[batch], {
          changed.id: true,
          later.id: false,
        });

        await enter();
        await tap(find.byKey(const Key('topic-link-pending')));
        await tap(within(pendingDialog, find.textContaining('（2）')));
        await tap(review);
        expect(
          within(result, find.text(t.batchLinkResult(linked: 2, failed: 2))),
          findsOneWidget,
        );
        expect(within(result, find.text('第 1 次重试')), findsNothing);
        await tap(within(result, find.text('重试记录')));
        await tap(within(result, find.text('第 1 次重试')));
        final first = find.byKey(const Key('topic-link-attempt-1'));
        expect(within(first, find.text(chosen.body)), findsOneWidget);
        expect(within(first, find.text(changed.body)), findsOneWidget);
        expect(within(first, find.text(later.body)), findsNothing);
        expect(within(first, find.byType(CheckboxListTile)), findsNothing);
        await verify([ok, chosen], 4);
        await tap(within(result, button(t.confirm)));
        await leave();
      },
    );
  }

  testWidgets('topic link retry writes only confirmed unchanged failures', (
    tester,
  ) async {
    final other = DailyNotesStore(database);
    addTearDown(other.dispose);
    await other.open();
    final topic = await other.createTopic('Retry target');
    final notes = [
      for (final name in ['First', 'Safe', 'Removed', 'Later', 'Changed'])
        await other.saveNote(title: name, body: 'Original $name'),
    ];
    final initial = other.pendingOperationCount;
    await mount(tester, size: const Size(430, 1100));
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Finder button(String label) => find.widgetWithText(TextButton, label);
    Finder check(int i) => find.widgetWithText(CheckboxListTile, notes[i].title);
    Future<void> verify(int writes, List<int> indices) async {
      await other.refresh();
      expect(other.pendingOperationCount, writes);
      expect(
        other.notesForTopic(topic.id).map((n) => n.id),
        unorderedEquals(indices.map((i) => notes[i].id)),
      );
      expect(
        {for (final n in other.notes) n.id: n.body},
        {for (final n in notes) n.id: n.body},
      );
    }

    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    await tap(button(t.linkNotes));
    for (var i = 0; i < notes.length; i++) {
      await tap(check(i));
    }
    await database.customStatement('''
      CREATE TEMP TRIGGER reject_links BEFORE INSERT ON dn_links
      WHEN NEW.note_id != '${notes.first.id}'
      BEGIN SELECT RAISE(ABORT, 'synthetic refusal'); END
    ''');
    await tap(button(t.confirm));
    await database.customStatement('DROP TRIGGER reject_links');
    await verify(initial + 1, [0]);
    expect(find.text(t.batchLinkResult(linked: 1, failed: 4)), findsOneWidget);
    final retry = button(t.batchMoveRetrySelected);
    expect(retry, findsOneWidget);
    expect(tester.widget<TextButton>(retry).onPressed, isNull);

    Future<void> select(List<int> indices) async {
      await tap(find.text(t.topicUnlinkFailureDetails));
      expect(check(0), findsNothing);
      for (final i in indices) {
        await tap(check(i));
      }
      await tap(retry);
    }

    await select([1]);
    await tap(button(t.cancel));
    await verify(initial + 1, [0]);
    expect(find.text(t.batchLinkResult(linked: 1, failed: 4)), findsOneWidget);
    expect(find.text('本次重试'), findsNothing);
    final history = find.text('重试记录');
    expect(history, findsNothing);
    await select([2, 1]);
    await other.linkNote(notes[2].id, topic.id);
    await other.unlinkNote(notes[2].id, topic.id);
    final before = other.pendingOperationCount;
    await tap(button(t.confirm));
    await verify(before + 1, [0, 1]);
    final overall = find.text(t.batchLinkResult(linked: 2, failed: 3));
    expect(overall, findsOneWidget);
    await tap(find.text('本次重试'));
    expect(overall, findsNothing);
    expect(find.text(t.batchLinkResult(linked: 1, failed: 0)), findsOneWidget);
    expect(find.text('跳过 (1)'), findsOneWidget);
    expect(retry, findsNothing);
    await tap(find.text('累计结果'));
    expect(overall, findsOneWidget);
    await verify(before + 1, [0, 1]);

    await tap(find.text(t.topicUnlinkFailureDetails));
    expect(find.text(l10n.dailynotesNavigation.recycleRevisionConflict), findsOneWidget);
    expect(check(1), findsNothing);
    expect(check(2), findsNothing);
    await tap(check(3));
    final conflict = find.byKey(ValueKey('link-conflict-${notes[2].id}'));
    expect(conflict, findsOneWidget);
    await tap(conflict);
    final detail = find.byKey(const ValueKey('link-conflict-detail'));
    Finder inside(String text) =>
        find.descendant(of: detail, matching: find.text(text));
    expect(inside(topic.title), findsOneWidget);
    expect(inside(notes[2].title), findsOneWidget);
    expect(inside('当前未关联'), findsOneWidget);
    expect(inside(notes[3].title), findsNothing);
    await tap(inside(MaterialLocalizations.of(tester.element(detail)).closeButtonLabel));
    expect(tester.widget<CheckboxListTile>(check(3)).value, isTrue);
    await verify(before + 1, [0, 1]);
    await tap(retry);
    await tap(button(t.confirm));
    await verify(before + 2, [0, 1, 3]);
    final first = find.text('第 1 次重试');
    final second = find.text('第 2 次重试');
    expect(history, findsOneWidget);
    expect(first, findsNothing);
    await tap(history);
    expect(second, findsOneWidget);
    expect(find.text('第 3 次重试'), findsNothing);
    final summary = find.text(t.batchLinkResult(linked: 1, failed: 0));
    expect(summary, findsNothing);
    await tap(first);
    expect(summary, findsOneWidget);
    expect(find.text('跳过 (1)'), findsOneWidget);
    await tap(first);
    await tap(second);
    expect(summary, findsOneWidget);
    expect(find.text('跳过 (0)'), findsOneWidget);
    await tap(history);
    await verify(before + 2, [0, 1, 3]);
    await select([4]);
    await other.deleteTopic(topic.id);
    await other.restoreTopic(topic.id);
    final changed = other.pendingOperationCount;
    await tap(button(t.confirm));
    await verify(changed, [0, 1, 3]);
    expect(find.text(t.batchLinkResult(linked: 3, failed: 2)), findsOneWidget);
    expect(retry, findsNothing);
    await tap(button(t.confirm));
    // Only these two changed independently. Neither successful retry remains pending.
    expect((await other.pendingLinkBatches(topic.id)).values.single, {
      notes[2].id: true,
      notes[4].id: true,
    });
    await expectTabAndUnmount(tester, 2, t.create);
  });

  testWidgets('topic links show truthful partial result after a failed write', (
    tester,
  ) async {
    var armed = false;
    var calls = 0;
    final store = DailyNotesStore(
      database,
      beforeOutboxWrite: () async {
        if (armed && ++calls == 2) throw StateError('synthetic write failure');
      },
    );
    addTearDown(store.dispose);
    await store.open();
    final topic = await store.createTopic('Partial link topic');
    final unrelated = await store.createTopic('Another target');
    final scanner = await store.createFolder('Scanner folder');
    final track = await store.createFolder('Track folder');
    final a = await store.saveNote(
      title: 'Same titled note', body: 'Body A', folderId: scanner.id,
    );
    final b = await store.saveNote(
      title: 'Same titled note', body: 'Body B', folderId: track.id,
    );
    final c = await store.saveNote(title: 'Untouched C', body: 'Body C');
    final pending = store.pendingOperationCount;
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> mountPicker(DailyNotesStore source) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesNotesPage(store: source),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }
    await mountPicker(store);
    final t = l10n.dailynotes;
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, 'Partial link topic'));
    await tap(find.widgetWithText(TextButton, t.linkNotes));
    await tap(find.widgetWithText(CheckboxListTile, scanner.name));
    await tap(find.widgetWithText(CheckboxListTile, track.name));
    armed = true;
    await tap(find.widgetWithText(TextButton, t.confirm));
    expect(calls, 2);
    final result = find.byKey(const ValueKey('topic-link-result'));
    expect(result, findsOneWidget);
    Finder label(String value) =>
        find.descendant(of: result, matching: find.text(value));
    expect(label(t.batchLinkResult(linked: 1, failed: 1)), findsOneWidget);
    expect(label(a.title), findsNothing);
    expect(label(scanner.name), findsNothing);
    expect(label(track.name), findsNothing);
    expect(label(c.title), findsNothing);
    await tap(label(t.linkedNotes));
    final success = find.byKey(const ValueKey('topic-link-result-details'));
    final failure = find.byKey(const ValueKey('topic-link-result-failed-details'));
    Finder detail(Finder section, String value) =>
        find.descendant(of: section, matching: find.text(value));
    expect(detail(success, a.title), findsOneWidget);
    expect(detail(success, scanner.name), findsOneWidget);
    expect(detail(success, track.name), findsNothing);
    await tap(label(t.topicUnlinkFailureDetails));
    expect(detail(failure, b.title), findsOneWidget);
    expect(detail(failure, track.name), findsOneWidget);
    expect(detail(failure, scanner.name), findsNothing);
    expect(label('Body A'), findsNothing);
    expect(label('Body B'), findsNothing);
    expect(label(c.title), findsNothing);
    expect(label('synthetic write failure'), findsNothing);
    await tap(label(t.confirm));
    expect(result, findsNothing);
    await store.refresh();
    expect(store.notesForTopic(topic.id).map((n) => n.id), [a.id]);
    expect(store.pendingOperationCount, pending + 1);
    expect(
      {for (final note in store.notes) note.id: note.body},
      {a.id: 'Body A', b.id: 'Body B', c.id: 'Body C'},
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final reopened = DailyNotesStore(database);
    addTearDown(reopened.dispose);
    await reopened.open();
    expect(await reopened.pendingLinkBatches(unrelated.id), isEmpty);
    expect((await reopened.pendingLinkBatches(topic.id)).values.single, {b.id: false});
    final metadata = await database.customSelect(
      "SELECT key, value FROM dn_metadata WHERE key LIKE 'link-add:%'",
    ).getSingle();
    expect(metadata.read<String>('key'), endsWith(':${b.id}'));
    expect(metadata.read<String>('value'), 'failed');
    Future<int> changes() async => (await database.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n');
    final before = await changes();
    await mountPicker(reopened);
    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    await tap(find.widgetWithText(TextButton, t.linkNotes));
    await tap(find.byKey(const ValueKey('topic-link-pending')));
    final dialog = find.byKey(const ValueKey('pending-links-dialog'));
    await tap(detail(dialog, '批次 1（1）'));
    expect(detail(dialog, b.title), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.textContaining(track.name)), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.textContaining(scanner.name)), findsNothing);
    expect(detail(dialog, b.body), findsNothing);
    final close = MaterialLocalizations.of(tester.element(dialog)).closeButtonLabel;
    await tap(detail(dialog, close));
    await tap(find.widgetWithText(TextButton, t.cancel));
    expect(await changes(), before);
    expect(reopened.notesForTopic(topic.id).single.id, a.id);
    expect(reopened.pendingOperationCount, pending + 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    Future<void> settle(String target, DailyNote note) async {
      await reopened.recordLinkFailure(target, 'same', note.id, conflict: false);
      await reopened.registerLinkBatch(target, 'same', [note.id]);
      await reopened.linkNoteToTopics(note.id, [target],
          expected: reopened.linkCandidates(target, [note])[note.id]!,
          retryBatchId: 'same');
    }
    await settle(topic.id, b);
    await settle(unrelated.id, c);
    await reopened.recordLinkFailure(topic.id, 'same', a.id,
        conflict: false, unlink: true);
    await reopened.registerLinkBatch(topic.id, 'same', [a.id], unlink: true);
    expect(await reopened.retryTopicUnlink(
      reopened.topicUnlinkSnapshot(a.id, topic.id)!, batchId: 'same',
    ), isTrue);
    await database.customStatement(
      "INSERT INTO dn_metadata (key,value) VALUES (?,?)",
      ['settled:link-add:${topic.id}:legacy:', '2026-01-01T00:00:00.000Z'],
    );
    final reader = DailyNotesStore(database);
    addTearDown(reader.dispose);
    await reader.open();
    await mountPicker(reader);
    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    final start = await changes();
    for (final unlink in [false, true]) {
      await tap(unlink ? find.byKey(const Key('topic-links-manage'))
          : find.widgetWithText(TextButton, t.linkNotes));
      await tap(find.byKey(Key(unlink ? 'topic-unlink-pending' : 'topic-link-pending')));
      final summary = detail(dialog, '已结清 · 已解决 1 个失败项');
      expect(summary, findsOneWidget);
      expect(detail(dialog, '批次 1（1）'), unlink ? findsNothing : findsOneWidget);
      expect(detail(dialog, a.title), findsNothing);
      await tap(summary);
      expect(detail(dialog, a.title), findsOneWidget);
      expect(detail(dialog, c.title), findsNothing);
      expect(find.descendant(of: dialog, matching: find.textContaining(
        unlink ? scanner.name : track.name,
      )), findsOneWidget);
      await tap(summary);
      expect(detail(dialog, a.title), findsNothing);
      await tap(detail(dialog, close));
      await tap(find.widgetWithText(TextButton, t.cancel));
    }
    expect(await changes(), start);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final scenario in ['normal', 'stale', 'pick', 'reopen']) {
    final stale = scenario == 'stale';
    final pick = scenario == 'pick';
    testWidgets(
      'topic management safely unlinks selected relations with partial results: $scenario',
      (tester) async {
        const topicTitle = 'Selected topic';
        var armed = false;
        var attempted = 0;
        final store = _UnlinkReviewStore(
          database,
          beforeOutboxWrite: () async {
            if (armed && (++attempted == 2 || (pick && attempted == 3))) {
              throw StateError('synthetic second-transaction failure');
            }
          },
        );
        addTearDown(store.dispose);
        await store.open();
        final topic = await store.createTopic(topicTitle);
        final other = await store.createTopic('Other topic');
        final first = await store.saveNote(title: 'Chosen alpha', body: 'A');
        final second = await store.saveNote(title: 'Chosen beta', body: 'B');
        final fixed = await store.saveNote(title: 'Untouched gamma', body: 'C');
        final originals = {first.id: 'A', second.id: 'B', fixed.id: 'C'};
        for (final note in [first, second, fixed]) {
          await store.linkNote(note.id, topic.id);
          await store.linkNote(note.id, other.id);
        }

        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Future<void> mountTopic(DailyNotesStore current) async {
          await tester.pumpWidget(
            TranslationProvider(
              child: MaterialApp(
                theme: buildMuiTheme(brightness: Brightness.light),
                localizationsDelegates: const [
                  ...GlobalMaterialLocalizations.delegates,
                  GlobalMuiLocalizations.delegate,
                ],
                home: DailyNotesNotesPage(store: current),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }
        await mountTopic(store);
        final text = l10n.dailynotes;
        await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, topicTitle));
        await tester.pumpAndSettle();

        final manage = find.byKey(const ValueKey('topic-links-manage'));
        final selection = find.byKey(const ValueKey('topic-links-select'));
        final confirmation = find.byKey(const ValueKey('topic-links-confirm'));
        final result = find.byKey(const ValueKey('topic-links-result'));
        Finder inside(Finder parent, Finder matching) =>
            find.descendant(of: parent, matching: matching);
        Finder action(Finder parent, String label) => inside(
          parent,
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        Future<void> tap(Finder target) async {
          expect(target.hitTestable(), findsOneWidget);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        Future<void> select(List<DailyNote> notes) async {
          await tap(manage);
          expect(selection, findsOneWidget);
          for (final note in notes) {
            await tap(
              inside(
                selection,
                find.widgetWithText(CheckboxListTile, note.title),
              ),
            );
          }
          await tap(action(selection, text.unlink));
          expect(confirmation, findsOneWidget);
          for (final note in notes) {
            expect(
              inside(confirmation, find.textContaining(note.title)),
              findsWidgets,
            );
          }
        }

        Set<String> idsFor(String topicId) =>
            store.notesForTopic(topicId).map((note) => note.id).toSet();
        final allIds = originals.keys.toSet();
        final pending = store.pendingOperationCount;
        await select([first, second]);
        expect(idsFor(topic.id), allIds);
        await tap(action(confirmation, text.cancel));
        expect(result, findsNothing);
        expect(idsFor(topic.id), allIds);
        expect(store.pendingOperationCount, pending);

        await select([first, second, if (pick) fixed]);
        armed = true;
        await tap(action(confirmation, text.confirm));
        armed = false;
        expect(attempted, pick ? 3 : 2);
        if (pick) {
          final failedNotes = [first, second, fixed]
              .where((n) => idsFor(topic.id).contains(n.id)).toList();
          final success = [first, second, fixed]
              .singleWhere((n) => !idsFor(topic.id).contains(n.id));
          expect(failedNotes, hasLength(2));
          final retry = find.byKey(const ValueKey('topic-links-retry'));
          final retryConfirm =
              find.byKey(const ValueKey('topic-links-retry-confirm'));
          Finder choice(DailyNote note) => inside(
            retryConfirm,
            find.byKey(ValueKey('topic-links-retry-item-${note.id}')),
          );
          await tap(inside(result, retry));
          expect(choice(success), findsNothing);
          expect(choice(failedNotes.first), findsOneWidget);
          await tap(choice(failedNotes.first));
          await tap(choice(failedNotes.last));
          final confirm = action(retryConfirm, text.confirm);
          expect(tester.widget<TextButton>(confirm).onPressed, isNull);
          await tap(choice(failedNotes.last));
          await tap(confirm);
          expect(idsFor(topic.id), {failedNotes.first.id});
          expect(idsFor(other.id), allIds);
          expect(store.pendingOperationCount, pending + 2);
          void counts(int success, int failure) {
            expect(inside(result, find.text('${text.unlink}: $success')), findsOneWidget);
            expect(inside(result, find.text('${text.saveFailed}: $failure')), findsOneWidget);
          }
          counts(2, 1);
          expect(inside(result, find.text('重试记录 (1)')), findsOneWidget);
          await tap(inside(result, find.text('本次重试')));
          counts(1, 0);
          expect(inside(result, find.text('跳过: 0')), findsOneWidget);
          await tap(inside(result, find.text('累计结果')));
          counts(2, 1);
          expect(idsFor(topic.id), {failedNotes.first.id});
          expect(idsFor(other.id), allIds);
          expect(store.pendingOperationCount, pending + 2);
          await tap(inside(result, retry));
          expect(choice(failedNotes.last), findsNothing);
          await tap(action(retryConfirm, text.confirm));
          expect(idsFor(topic.id), isEmpty);
          expect(idsFor(other.id), allIds);
          expect({for (final n in store.notes) n.id: n.body}, originals);
          expect(store.pendingOperationCount, pending + 3);
          expect(inside(result, retry), findsNothing);
          final history = inside(result, find.text('重试记录 (2)'));
          final firstRetry = inside(result, find.text('第 1 次重试'));
          final secondRetry = inside(result, find.text('第 2 次重试'));
          expect(firstRetry, findsNothing);
          await tester.ensureVisible(history);
          await tester.pumpAndSettle();
          await tap(history);
          final summary = inside(result, find.text('成功 1，失败 0，跳过 0'));
          expect(summary, findsNothing);
          for (final entry in [firstRetry, secondRetry]) {
            await tester.ensureVisible(entry);
            await tester.pumpAndSettle();
            await tap(entry);
            expect(summary, findsOneWidget);
            await tap(entry);
          }
          expect(idsFor(topic.id), isEmpty);
          expect(idsFor(other.id), allIds);
          expect(store.pendingOperationCount, pending + 3);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          return;
        }
        expect(result, findsOneWidget);
        final kept = [
          first,
          second,
        ].singleWhere((n) => idsFor(topic.id).contains(n.id));
        final unlinked = [first, second].singleWhere((n) => n.id != kept.id);
        void expectCount(String tag, int count) {
          final f = inside(result, find.byKey(ValueKey('topic-links-$tag')));
          expect(f, findsOneWidget);
          final caption = tester.widget<Text>(f).data!;
          expect(
            RegExp(r'[0-9]+').allMatches(caption).map((m) => m.group(0)),
            contains('$count'),
          );
        }

        expectCount('success', 1);
        expectCount('failure', 1);
        expect(inside(result, find.textContaining(unlinked.title)), findsWidgets);
        final failureDetails = find.byKey(
          const ValueKey('topic-links-failure-details'),
        );
        expect(inside(result, failureDetails), findsOneWidget);
        expect(inside(result, find.textContaining(kept.title)), findsNothing);
        final realWriteFailure = find.byWidgetPredicate(
          (w) => w is SelectableText && w.data == '本机关联写入失败，未确认解除。',
        );
        expect(inside(result, realWriteFailure), findsNothing);
        await tap(inside(failureDetails, find.text('查看失败详情')));
        expect(
          inside(failureDetails, find.textContaining(kept.title)),
          findsWidgets,
        );
        expect(inside(failureDetails, realWriteFailure), findsOneWidget);
        final check = inside(result, find.text('核对当前关联'));
        expect(check, findsOneWidget);
        store.failCheck = true;
        await tap(check);
        expect(inside(result, find.text(text.topicUnlinkReadFailed)), findsOneWidget);
        expect(inside(result, find.text(text.topicUnlinkStillLinked)), findsNothing);
        store.failCheck = false;
        await tap(check);
        expect(inside(failureDetails, find.text(text.topicUnlinkStillLinked)), findsOneWidget);
        expect(inside(result, find.text('当前未关联')), findsOneWidget);
        expectCount('success', 1);
        expectCount('failure', 1);
        expect(
          inside(failureDetails, find.textContaining(unlinked.title)),
          findsNothing,
        );
        expect(
          inside(
            result,
            find.textContaining('synthetic second-transaction failure'),
          ),
          findsNothing,
        );
        await tap(inside(failureDetails, find.text('查看失败详情')));
        expect(inside(result, find.textContaining(kept.title)), findsNothing);
        expect(idsFor(topic.id), {fixed.id, kept.id});
        expect(idsFor(other.id), allIds);
        expect({for (final n in store.notes) n.id: n.body}, originals);
        expect(store.pendingOperationCount, pending + 1);
        final retry = find.byKey(const ValueKey('topic-links-retry'));
        await tap(inside(result, retry));
        final retryConfirm = find.byKey(const ValueKey('topic-links-retry-confirm'));
        expect(inside(retryConfirm, find.text(kept.title)), findsOneWidget);
        expect(inside(retryConfirm, find.text(unlinked.title)), findsNothing);
        await tap(action(retryConfirm, text.cancel));
        expect(inside(result, find.text('本次重试')), findsNothing);
        expect(find.byKey(const ValueKey('topic-unlink-history')), findsNothing);
        expect(result, findsOneWidget);
        expect(store.pendingOperationCount, pending + 1);
        final batch = (await store.pendingLinkBatches(topic.id, unlink: true)).entries.single;
        expect(batch.value, {kept.id: false});
        await store.recordLinkFailure(topic.id, batch.key, kept.id, conflict: false);
        if (scenario == 'reopen') {
          Future<DailyNotesStore> review({required bool settled}) async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            final reader = DailyNotesStore(database);
            addTearDown(reader.dispose);
            await reader.open();
            await mountTopic(reader);
            await tap(find.widgetWithText(Tab, text.knowledgeBase));
            await tap(find.widgetWithText(ListTile, topicTitle));
            await tap(manage);
            await tap(find.byKey(const Key('topic-unlink-pending')));
            final dialog = find.byKey(const Key('pending-links-dialog'));
            await tap(
              inside(
                dialog,
                find.text(settled ? '已结清 · 已解决 1 个失败项' : '批次 1（1）'),
              ),
            );
            final review = inside(
              dialog,
              find.byKey(
                ValueKey(
                  settled
                      ? 'settled-unlink-batch-${batch.key}'
                      : 'review-unlink-batch-${batch.key}',
                ),
              ),
            );
            await tester.ensureVisible(review);
            await tester.pumpAndSettle();
            await tap(review);
            return reader;
          }

          final reader = await review(settled: false);
          expectCount('success', 1);
          expectCount('failure', 1);
          await tap(inside(result, retry));
          expect(inside(retryConfirm, find.text(kept.title)), findsOneWidget);
          expect(inside(retryConfirm, find.text(unlinked.title)), findsNothing);
          await tap(inside(retryConfirm, find.text('查看影响范围')));
          expect(inside(retryConfirm, find.text(topicTitle)), findsOneWidget);
          await tap(action(retryConfirm, text.cancel));
          expect(reader.pendingOperationCount, pending + 1);
          expect(
            (await reader.reviewUnlinkBatch(topic.id, batch.key))!.history,
            isEmpty,
          );
          await tap(inside(result, retry));
          await tap(action(retryConfirm, text.confirm));
          expectCount('success', 2);
          expectCount('failure', 0);
          await tap(inside(result, find.text('本次重试')));
          expectCount('success', 1);
          expect(inside(result, find.text(unlinked.title)), findsNothing);
          expect(reader.pendingOperationCount, pending + 2);
          expect(
            await reader.pendingLinkBatches(topic.id, unlink: true),
            isEmpty,
          );
          expect(await reader.pendingLinkBatches(topic.id), {
            batch.key: {kept.id: false},
          });
          final after = await review(settled: true);
          expectCount('success', 2);
          expect(inside(result, retry), findsNothing);
          expect(inside(result, find.text('第 1 次重试')), findsNothing);
          await tap(inside(result, find.text('重试记录 (1)')));
          await tap(inside(result, find.text('第 1 次重试')));
          final history = find.byKey(const ValueKey('topic-unlink-history'));
          expect(inside(history, find.text(kept.title)), findsOneWidget);
          expect(inside(history, find.text(unlinked.title)), findsNothing);
          expect(after.notesForTopic(topic.id).map((n) => n.id), [fixed.id]);
          expect(
            after.notesForTopic(other.id).map((n) => n.id).toSet(),
            allIds,
          );
          expect({for (final n in after.notes) n.id: n.body}, originals);
          expect(after.pendingOperationCount, pending + 2);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          return;
        }
        await tap(inside(result, retry));
        if (stale) {
          await store.unlinkNote(kept.id, topic.id);
          await store.linkNote(kept.id, topic.id);
        }
        await tap(action(retryConfirm, text.confirm));
        if (stale) {
          expectCount('success', 1);
          expectCount('failure', 1);
          await tap(inside(result, find.text('本次重试')));
          expectCount('success', 0);
          expectCount('failure', 0);
          expect(inside(result, find.text('跳过: 1')), findsOneWidget);
          await tap(inside(result, find.text('累计结果')));
          await tap(inside(failureDetails, find.text('查看失败详情')));
          await tap(check);
          expect(inside(failureDetails, find.text('当前已关联，关联记录已变化。')), findsOneWidget);
          expect(inside(failureDetails, find.text(text.topicUnlinkStillLinked)), findsNothing);
          expect(inside(result, retry), findsNothing);
          expect(idsFor(topic.id), {fixed.id, kept.id});
          expect(idsFor(other.id), allIds);
          expect(store.pendingOperationCount, pending + 3);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          final reader = DailyNotesStore(database);
          addTearDown(reader.dispose);
          await reader.open();
          expect(await reader.pendingLinkBatches(topic.id, unlink: true), {
            batch.key: {kept.id: true},
          });
          expect(await reader.pendingLinkBatches(topic.id), {
            batch.key: {kept.id: false},
          });
          await mountTopic(reader);
          await tap(find.widgetWithText(Tab, text.knowledgeBase));
          await tap(find.widgetWithText(ListTile, topicTitle));
          Future<int> changes() async => (await database.customSelect(
            'SELECT total_changes() AS n',
          ).getSingle()).read<int>('n');
          final before = await changes();
          await tap(manage);
          await tap(find.byKey(const Key('topic-unlink-pending')));
          final dialog = find.byKey(const ValueKey('pending-links-dialog'));
          await tap(inside(dialog, find.text('批次 1（1）')));
          expect(inside(dialog, find.text(kept.title)), findsOneWidget);
          expect(inside(dialog, find.textContaining('状态已变化')), findsOneWidget);
          expect(inside(dialog, find.text(unlinked.title)), findsNothing);
          expect(inside(dialog, retry), findsNothing);
          final close = MaterialLocalizations.of(tester.element(dialog)).closeButtonLabel;
          await tap(inside(dialog, find.text(close)));
          await tap(action(selection, text.cancel));
          expect(await changes(), before);
          await reader.refresh();
          expect(reader.notesForTopic(topic.id).map((n) => n.id),
              unorderedEquals([fixed.id, kept.id]));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          return;
        }
        expect(await store.pendingLinkBatches(topic.id, unlink: true), isEmpty);
        expect(await store.pendingLinkBatches(topic.id), {
          batch.key: {kept.id: false},
        });
        expectCount('success', 2);
        expectCount('failure', 0);
        expect(inside(result, failureDetails), findsNothing);
        expect(inside(result, retry), findsNothing);
        expect(idsFor(topic.id), {fixed.id});
        expect(idsFor(other.id), allIds);
        expect({for (final n in store.notes) n.id: n.body}, originals);
        expect(store.pendingOperationCount, pending + 2);
        await tap(
          inside(result, find.byWidgetPredicate((w) => w is ButtonStyleButton)),
        );
        expect(find.widgetWithText(AppBar, topicTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

  }

  testWidgets('repeated confirm taps submit a pending unlink batch once', (
    tester,
  ) async {
    final store = _PausedUnlinkStore(database);
    addTearDown(store.dispose);
    await store.open();
    final topic = await store.createTopic('R026 topic');
    final first = await store.saveNote(title: 'R026 first', body: 'A');
    final second = await store.saveNote(title: 'R026 second', body: 'B');
    for (final note in [first, second]) {
      await store.linkNote(note.id, topic.id);
    }
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesNotesPage(store: store),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final text = l10n.dailynotes;
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    await tap(find.byKey(const ValueKey('topic-links-manage')));
    for (final note in [first, second]) {
      await tap(find.widgetWithText(CheckboxListTile, note.title));
    }
    await tap(find.widgetWithText(TextButton, text.unlink));
    final confirm = find.descendant(
      of: find.byKey(const ValueKey('topic-links-confirm')),
      matching: find.widgetWithText(TextButton, text.confirm),
    );
    final position = tester.getCenter(confirm.hitTestable());
    await tester.tapAt(position);
    await tester.pump();
    expect(store.calls, hasLength(1));
    await tester.tapAt(position);
    await tester.pump();
    expect(store.calls, hasLength(1));
    expect(store.pendingOperationCount, pending);
    store.release.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic-links-result')), findsOneWidget);
    expect(
      store.calls,
      unorderedEquals([(first.id, topic.id), (second.id, topic.id)]),
    );
    expect(store.pendingOperationCount, pending + 2);
    expect(store.notesForTopic(topic.id), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final route in ['list', 'search', 'topic']) {
    testWidgets('note card rechecks visibility before opening: $route', (
      tester,
    ) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final topic = await seed.createTopic('Routes');
      final b = await seed.saveNote(title: 'Twin', body: 'Still visible');
      final a = await seed.saveNote(title: 'Twin', body: 'Old card');
      await seed.linkNote(a.id, topic.id);
      await seed.linkNote(b.id, topic.id);
      seed.dispose();

      await mount(tester, size: const Size(392, 900));
      final labels = l10n.dailynotes;
      await tapTab(tester, labels.notesTitle, 2);
      final page = tester.widget<DailyNotesNotesPage>(find.byType(DailyNotesNotesPage));
      final store = page.store;
      if (route == 'topic') {
        await tester.tap(find.widgetWithText(Tab, labels.knowledgeBase));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, topic.title));
        await tester.pumpAndSettle();
      } else if (route == 'search') {
        await tester.tap(find.byTooltip(labels.searchNotes));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), a.title);
        await tester.pumpAndSettle();
      }
      final old = find.text(a.body);
      await tester.ensureVisible(old);
      await tester.pumpAndSettle();
      expect(old.hitTestable(), findsOneWidget);
      if (route == 'topic') {
        await store.unlinkNote(a.id, topic.id);
        expect(store.unarchivedNotes.map((n) => n.id), contains(a.id));
      } else if (route == 'search') {
        await store.setNoteArchived(a.id, archived: true);
      } else {
        await store.deleteNote(a.id);
      }
      final pending = store.pendingOperationCount;
      // Tap the still-painted card before the store notification rebuilds it.
      await tester.tap(old);
      await tester.pumpAndSettle();
      expect(find.byType(RichNoteEditorPage), findsNothing);
      expect(old, findsNothing);
      expect(store.pendingOperationCount, pending);

      await tester.ensureVisible(find.text(b.body));
      await tester.pumpAndSettle();
      await tester.tap(find.text(b.body));
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
      expect(editor.note!.id, b.id);
      expect(editor.note!.body, b.body);
      expect(find.byTooltip(labels.unlockEditing), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(b.body), findsOneWidget);
      if (route == 'search') {
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, a.title);
      }
      if (route == 'topic') {
        expect(tester.state<DailyNotesNotesPageState>(find.byType(DailyNotesNotesPage)).currentTopicId, topic.id);
      }
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('topic cards show paths for cross-folder title matches', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final topic = await seed.createTopic('Routes');
    final paths = <String, String>{};
    for (final name in ['East', 'West']) {
      final root = await seed.createFolder(name);
      final logs = await seed.createFolder('Logs', parentId: root.id);
      final note = await seed.saveNote(
        title: 'Shift',
        body: '$name body',
        folderId: logs.id,
      );
      paths[note.id] = '$name / Logs';
      await seed.linkNote(note.id, topic.id);
      if (name == 'East') {
        final unique = await seed.saveNote(
          title: 'Plan',
          body: 'Only one',
          folderId: logs.id,
        );
        await seed.linkNote(unique.id, topic.id);
      }
    }
    final originals = seed.unarchivedNotesForTopic(topic.id);
    expect(originals, hasLength(3));
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final labels = l10n.dailynotes;
    await tapTab(tester, labels.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, labels.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, topic.title));
    await tester.pumpAndSettle();
    final scroll = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    ).first;
    for (final note in originals) {
      final card = find.widgetWithText(DailyNoteCard, note.body);
      await tester.scrollUntilVisible(card, 90, scrollable: scroll);
      await Scrollable.ensureVisible(tester.element(card), alignment: .45);
      await tester.pumpAndSettle();
      final path = paths[note.id];
      expect(tester.widget<DailyNoteCard>(card).folderPath, path);
      if (path == null) continue;
      final label = find.descendant(of: card, matching: find.text(path));
      expect(label.hitTestable(), findsOneWidget);
      await tester.tap(label);
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, note.id);
      expect(editor.note!.body, note.body);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
      await tester.pumpAndSettle();
      expect(editor.store.pendingOperationCount, pending);
      expect(
        editor.store.unarchivedNotesForTopic(topic.id).map((n) => n.id),
        originals.map((n) => n.id),
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-061 narrow results distinguish long topic and folder paths', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    const root = '候鸟迁徙路线连续多年野外调查';
    final folder = await seed.createFolder(root);
    final parent = await seed.createTopic(root);
    final notes = <String, DailyNote>{};
    for (final side in ['东岸', '西岸']) {
      final branch = await seed.createTopic(side, parentId: parent.id);
      final topic = await seed.createTopic('白鹭', parentId: branch.id);
      final leaf = await seed.createFolder('资料$side', parentId: folder.id);
      final note = await seed.saveNote(
        title: '白鹭观察',
        body: '记录$side',
        folderId: leaf.id,
      );
      await seed.linkNote(note.id, topic.id);
      notes[side] = note;
    }
    final pending = seed.pendingOperationCount;
    seed.dispose();
    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final t = l10n.dailynotes;
    await tester.tap(find.text(t.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '白鹭');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    final clipped = <String>[];
    for (final label in ['$root / 东岸', '$root / 资料东岸']) {
      final path = find.text(label);
      await tester.scrollUntilVisible(path, 90, scrollable: scroll);
      await Scrollable.ensureVisible(tester.element(path), alignment: .45);
      await tester.pumpAndSettle();
      if (tester.renderObject<RenderParagraph>(path).didExceedMaxLines) {
        clipped.add(label);
      }
    }
    final path = find.text('$root / 资料东岸');
    final y = tester.getTopLeft(path).dy;
    final tile = find.ancestor(of: path, matching: find.byType(ListTile));
    expect(
      find
          .descendant(of: tile, matching: find.byTooltip(t.topicPath))
          .hitTestable(),
      findsOneWidget,
    );
    await tester.tap(path.hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.note!.id, notes['东岸']!.id);
    expect(editor.store.pendingOperationCount, pending);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '白鹭',
    );
    expect(tester.getTopLeft(path).dy, closeTo(y, 1));
    expect(clipped, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('DN-068 empty knowledge library still opens both views', (
    tester,
  ) async {
    await mount(tester, size: const Size(320, 640));
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final labels = l10n.dailynotes;
    await tester.tap(find.text(labels.assistantKnowledgeOrganize));
    await tester.pumpAndSettle();
    for (final (section, status, empty) in [
      ('变更建议审核', '变更建议未接入', labels.noTopics),
      ('历史整理记录', '整理执行记录未接入', labels.noLinkedNotes),
    ]) {
      expect(find.text(labels.noTopics), findsOneWidget);
      await tester.tap(find.text(section).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(status), findsOneWidget);
      expect(find.text(empty), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-068 review and history distinguish live links from AI changes', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final parent = await seed.createTopic('研究');
    final child = await seed.createTopic('资料', parentId: parent.id);
    final folder = await seed.createFolder('工作');
    final note = await seed.saveNote(
      title: '实验记录',
      body: '合成正文',
      folderId: folder.id,
    );
    await seed.linkNote(note.id, child.id);
    final hidden = await seed.saveNote(title: '归档样本', body: '');
    await seed.linkNote(hidden.id, child.id);
    await seed.setNoteArchived(hidden.id, archived: true);
    await seed.saveNote(title: '无关笔记', body: '');
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(360, 760));
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final store = tester
        .widget<AssistantKnowledgeActions>(find.byType(AssistantKnowledgeActions))
        .store;
    final original = store.unarchivedNotes.singleWhere((n) => n.id == note.id);
    final revision = original.storageRevision!;
    Future<void> tap(String text) async {
      final target = find.text(text);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    void checkDisabled(String action) {
      final button = find.widgetWithText(FilledButton, action);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text(hidden.title), findsNothing);
      expect(find.text('无关笔记'), findsNothing);
      expect(find.text(note.body), findsNothing);
    }

    await tap(l10n.dailynotes.assistantKnowledgeOrganize);
    await tap('变更建议审核');
    expect(find.text('变更建议未接入'), findsOneWidget);
    await tap('前后对比与影响范围');
    expect(find.text('修改前与修改后'), findsOneWidget);
    expect(find.text('影响范围'), findsOneWidget);
    await tap('研究 / 资料');
    expect(find.text(note.title), findsOneWidget);
    expect(find.text(folder.name), findsOneWidget);
    checkDisabled('执行所选变更');
    await back();
    await tap('历史整理记录');
    expect(find.text('整理执行记录未接入'), findsOneWidget);
    await tap('撤销详情');
    expect(find.text('撤销条件'), findsOneWidget);
    await tap(note.title);
    expect(find.text(revision.toString()), findsOneWidget);
    expect(find.text('研究 / 资料'), findsOneWidget);
    checkDisabled('撤销整理');
    expect(store.pendingOperationCount, pending);
    expect(
      store.unarchivedNotesForTopic(child.id).single.toJson(),
      original.toJson(),
    );

    // A link removed elsewhere must disappear even while details are open.
    await store.unlinkNote(note.id, child.id);
    await tester.pumpAndSettle();
    expect(find.text(note.title), findsNothing);
    expect(find.text(l10n.dailynotes.noLinkedNotes), findsOneWidget);
    expect(find.text('整理执行记录未接入'), findsOneWidget);
    await back();
    expect(find.text(parent.title), findsOneWidget);
    await back();
    expect(find.text(l10n.dailynotes.assistantKnowledgeSearch), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  Future<void> checkAssistantPaths(
    WidgetTester tester, {
    required bool organize,
  }) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createFolder('East');
    final west = await seed.createFolder('West');
    final eastLogs = await seed.createFolder('Logs', parentId: east.id);
    final westLogs = await seed.createFolder('Logs', parentId: west.id);
    final originals = <String, DailyNote>{
      'East / Logs': await seed.saveNote(
        title: 'Shift note',
        body: 'Same shift details',
        folderId: eastLogs.id,
      ),
      'West / Logs': await seed.saveNote(
        title: 'Shift note',
        body: 'Same shift details',
        folderId: westLogs.id,
      ),
    };
    final checklist = await seed.saveNote(
      title: 'Shift checklist',
      body: 'Only one',
      folderId: eastLogs.id,
    );
    if (organize) {
      final parent = await seed.createTopic('Parent');
      final child = await seed.createTopic('Child', parentId: parent.id);
      for (final note in [...originals.values, checklist]) {
        await seed.linkNote(note.id, child.id);
      }
    }
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(320, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final labels = l10n.dailynotes;
    if (organize) {
      await tester.tap(find.text(labels.assistantKnowledgeOrganize));
      await tester.pumpAndSettle();
      expect(find.text('Child'), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, 'Parent'));
      await tester.pumpAndSettle();
      expect(find.text(labels.subtopics), findsOneWidget);
      expect(find.text(labels.linkedNotes), findsOneWidget);
      expect(find.text(labels.noTopics), findsNothing);
      expect(find.text(labels.noLinkedNotes), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Child'));
      await tester.pumpAndSettle();
      expect(find.text(labels.subtopics), findsOneWidget);
      expect(find.text(labels.linkedNotes), findsOneWidget);
      expect(find.text(labels.noTopics), findsOneWidget);
      expect(find.text(labels.noLinkedNotes), findsNothing);
      expect(tester.takeException(), isNull);
    } else {
      await tester.tap(find.text(labels.assistantKnowledgeSearch));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'shift');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    final unique = find.widgetWithText(ListTile, 'Shift checklist');
    expect(unique, findsOneWidget);
    expect(tester.widget<ListTile>(unique).subtitle, isA<Text>());
    expect(
      find.descendant(of: unique, matching: find.text('East / Logs')),
      findsNothing,
    );
    final scrollable = find.descendant(
      of: organize ? find.byType(CustomScrollView) : find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    for (final entry in originals.entries.toList().reversed) {
      final pathText = find.text(entry.key);
      if (organize) {
        expect(pathText, findsOneWidget, reason: 'Missing topic path ${entry.key}');
      }
      await tester.scrollUntilVisible(pathText, 90, scrollable: scrollable);
      await Scrollable.ensureVisible(tester.element(pathText), alignment: .45);
      await tester.pumpAndSettle();
      expect(pathText.hitTestable(), findsOneWidget);
      await tester.tap(pathText.hitTestable());
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, entry.value.id);
      expect(editor.note!.body, entry.value.body);
      expect(editor.store.pendingOperationCount, pending);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'assistant search labels duplicate titles with their folder paths',
    (tester) => checkAssistantPaths(tester, organize: false),
  );

  testWidgets(
    'assistant organize opens original cross-folder notes in a child topic',
    (tester) => checkAssistantPaths(tester, organize: true),
  );

  testWidgets('DN-042 locked tags open exact cross-folder originals and return', (
    tester,
  ) async {
    var tick = 0;
    final seed = DailyNotesStore(
      database,
      clock: () => DateTime.utc(2026, 6, 1, 12, tick++),
    );
    await seed.open();
    final east = await seed.createFolder('东岸');
    final west = await seed.createFolder('西岸');
    final here = await seed.createFolder('观测', parentId: east.id);
    final there = await seed.createFolder('观测', parentId: west.id);
    Future<DailyNote> note(String body, String? folder, List<String> tags) =>
        seed.saveNote(title: '记录', body: body, folderId: folder, tags: tags);
    final peer = await note('原始数据', there.id, ['潮汐']);
    for (var i = 0; i < 12; i++) {
      await note('测量 $i', null, ['潮汐']);
    }
    final other = await note('其他日期', null, ['日落']);
    final partial = await note('#日落', there.id, ['日落时间']);
    final archived = await note('归档', there.id, ['潮汐', '日落']);
    await seed.setNoteArchived(archived.id, archived: true);
    final source = await note('原稿', here.id, ['日落', '海鸟', '潮汐']);
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(400, 850));
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    final editor = find.byType(RichNoteEditorPage);
    Finder card(DailyNote n) => find.byWidgetPredicate(
      (w) => w is DailyNoteCard && w.note.id == n.id,
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    Future<void> openTags() async {
      await tap(find.byKey(const ValueKey('note-document-more')));
      await tap(find.byKey(const ValueKey('note-document-tags')));
    }

    await tap(card(source));
    final initial = tester.state(editor);
    final store = tester.widget<RichNoteEditorPage>(editor).store;
    await openTags();
    await tap(find.text('#日落'));
    expect(card(partial), findsNothing);
    expect(card(archived), findsNothing);
    expect(card(other), findsOneWidget);
    expect(tester.widget<DailyNoteCard>(card(other)).folderPath, t.uncategorized);
    expect(tester.widget<DailyNoteCard>(card(source)).folderPath, '东岸 / 观测');
    await back();
    await tap(find.text('#潮汐'));
    final scroll = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(card(peer), 330, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(tester.widget<DailyNoteCard>(card(peer)).folderPath, '西岸 / 观测');
    final y = tester.getTopLeft(card(peer)).dy;
    await tap(card(peer));
    expect(tester.widget<RichNoteEditorPage>(editor).note!.id, peer.id);
    expect(find.byTooltip(t.unlockEditing), findsOneWidget);
    await back();
    expect(tester.getTopLeft(card(peer)).dy, closeTo(y, 1));
    await back();
    await tap(find.text('#海鸟'));
    await tap(card(source));
    expect(tester.state(editor), same(initial));
    expect(find.byTooltip(t.unlockEditing), findsOneWidget);
    expect(store.pendingOperationCount, pending);

    await openTags();
    await tap(find.text('#日落'));
    Future<void> clearTags(DailyNote n) async {
      await tester.runAsync(() => store.saveNote(
        id: n.id,
        title: n.title,
        body: n.body,
        folderId: n.folderId,
        tags: const [],
      ));
    }

    // Both ends must still have the selected tag even before repaint.
    await clearTags(other);
    await tap(card(other));
    expect(editor, findsNothing);
    expect(card(other), findsNothing);
    await clearTags(source);
    await tap(card(source));
    expect(editor, findsNothing);
    expect(find.text(t.noMatches), findsOneWidget);
    await back();
    expect(find.text(t.diaryClassificationNoTags), findsOneWidget);
    await back();
    expect(tester.state(editor), same(initial));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-040 locked originals browse only live folder and topic peers', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createFolder('East');
    final west = await seed.createFolder('West');
    final here = await seed.createFolder('Logs', parentId: east.id);
    final there = await seed.createFolder('Logs', parentId: west.id);
    final root = await seed.createTopic('Fieldwork');
    final child = await seed.createTopic('Spring', parentId: root.id);
    Future<DailyNote> note(String body, String folderId) =>
        seed.saveNote(title: 'Visit', body: body, folderId: folderId);
    final folderPeer = await note('Morning', here.id);
    final topicPeer = await note('Evening', there.id);
    final hidden = await note('Archived', here.id);
    final original = await note('Field notes', here.id);
    await seed.linkNote(original.id, root.id);
    for (final n in [original, topicPeer, hidden]) {
      await seed.linkNote(n.id, child.id);
    }
    await seed.setNoteArchived(hidden.id, archived: true);
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(400, 900));
    final t = l10n.dailynotes;
    await tapTab(tester, t.notesTitle, 2);
    final editor = find.byType(RichNoteEditorPage);
    Finder card(DailyNote n) => find.byWidgetPredicate(
      (w) => w is DailyNoteCard && w.note.id == n.id,
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    Future<void> browse(String what) async {
      await tap(find.byKey(const ValueKey('note-document-more')));
      await tap(find.byKey(ValueKey('note-current-$what')));
    }
    void locked(DailyNote n) {
      expect(tester.widget<RichNoteEditorPage>(editor).note!.id, n.id);
      expect(find.byTooltip(t.unlockEditing), findsOneWidget);
    }

    await tap(card(original));
    locked(original);
    final initial = tester.state(editor);
    final store = tester.widget<RichNoteEditorPage>(editor).store;
    await browse('folder');
    expect(find.text('East / Logs'), findsOneWidget);
    expect(card(hidden), findsNothing);
    expect(card(topicPeer), findsNothing);
    await tap(card(folderPeer));
    locked(folderPeer);
    await back();
    await tap(card(original));
    expect(tester.state(editor), same(initial));
    await back();

    await tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tap(find.widgetWithText(ListTile, root.title));
    await tap(card(original));
    locked(original);
    final fromKnowledge = tester.state(editor);
    await browse('topics');
    await tap(find.text('Fieldwork / Spring'));
    expect(card(hidden), findsNothing);
    expect(card(folderPeer), findsNothing);
    expect(find.text('West / Logs'), findsOneWidget);
    await tap(card(topicPeer));
    locked(topicPeer);
    await back();
    expect(store.pendingOperationCount, pending);
    // An old painted peer must not open after the source link disappears.
    await tester.runAsync(() => store.unlinkNote(original.id, child.id));
    await tester.tap(card(topicPeer).hitTestable());
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(find.text('Fieldwork / Spring'), findsNothing);
    await back();
    expect(tester.state(editor), same(fromKnowledge));
    locked(original);
    await browse('folder');
    await tester.runAsync(() => store.setNoteArchived(folderPeer.id, archived: true));
    await tester.tap(card(folderPeer).hitTestable());
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(card(folderPeer), findsNothing);
    await back();
    await back();
    expect(card(original).hitTestable(), findsOneWidget);
    expect(card(folderPeer), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-040 assistant opens the original note via its topic paths', (
    tester,
  ) async {
    final assistant = _OfflineAssistantProbe();
    getIt.registerSingleton<AssistantService>(assistant);
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createTopic('东岸');
    final west = await seed.createTopic('西岸');
    final a = await seed.createTopic('观察', parentId: east.id);
    final b = await seed.createTopic('观察', parentId: west.id);
    final removed = await seed.createTopic('失效主题');
    final original = await seed.saveNote(title: '现场速记', body: '见到白鹭');
    final sibling = await seed.saveNote(title: '潮汐表', body: '西岸潮位');
    final hidden = await seed.saveNote(title: '归档资料', body: '白鹭');
    for (final topic in [a, b, removed]) {
      await seed.linkNote(original.id, topic.id);
    }
    await seed.deleteTopic(removed.id);
    await seed.linkNote(sibling.id, b.id);
    await seed.linkNote(hidden.id, b.id);
    await seed.setNoteArchived(hidden.id, archived: true);
    final pending = seed.pendingOperationCount;
    seed.dispose();

    Future<void> tap(Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await mount(tester, size: const Size(360, 800));
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final t = l10n.dailynotes;
    await tap(find.text(t.assistantKnowledgeSearch));
    await tester.enterText(find.byType(TextField), '白鹭');
    await tester.pumpAndSettle();
    expect(find.text(sibling.title), findsNothing);
    expect(find.text(hidden.title), findsNothing);
    await tap(find.widgetWithText(ListTile, original.title));
    await tap(find.byKey(const ValueKey('note-document-more')));
    await tap(find.byKey(const ValueKey('note-document-tags')));
    expect(find.text(t.diaryClassificationNoTags), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byKey(const ValueKey('note-document-more')));
    await tap(find.byKey(const ValueKey('note-current-folder')));
    expect(find.text(t.uncategorized), findsOneWidget);
    expect(find.widgetWithText(DailyNoteCard, hidden.title), findsNothing);
    await tap(find.widgetWithText(DailyNoteCard, sibling.title));
    expect(
      tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage)).note!.id,
      sibling.id,
    );
    await tap(find.byIcon(LucideIcons.arrowLeft));
    await tap(find.widgetWithText(DailyNoteCard, original.title));
    await tap(find.byKey(const ValueKey('note-document-more')));
    await tap(find.byKey(const ValueKey('note-current-topics')));
    expect(find.text('东岸 / 观察'), findsOneWidget);
    expect(find.text('西岸 / 观察'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byIcon(LucideIcons.arrowLeft));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '白鹭');
    final paths = find.descendant(
      of: find.widgetWithText(ListTile, original.title),
      matching: find.byTooltip(t.topicPath),
    );
    expect(paths, findsOneWidget);
    await tap(paths);
    expect(find.text('东岸 / 观察'), findsOneWidget);
    expect(find.text('失效主题'), findsNothing);
    await tap(find.text('西岸 / 观察'));
    expect(find.text(sibling.title), findsOneWidget);
    expect(find.text(hidden.title), findsNothing);
    await tap(find.widgetWithText(ListTile, original.title));
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.note!.id, original.id);
    expect(editor.note!.body, original.body);
    expect(find.byTooltip(t.unlockEditing), findsOneWidget);
    await tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '白鹭',
    );
    final store = editor.store;
    expect(store.pendingOperationCount, pending);
    await tap(paths);
    final stale = find.text('西岸 / 观察');
    await tester.runAsync(() => store.unlinkNote(original.id, b.id));
    // The painted choice must no longer open the old destination.
    await tap(stale);
    expect(find.text(sibling.title), findsNothing);
    expect(stale, findsNothing);
    expect(find.text('东岸 / 观察'), findsOneWidget);
    await tester.runAsync(
      () => store.setNoteArchived(original.id, archived: true),
    );
    final afterArchive = store.pendingOperationCount;
    await tester.pumpAndSettle();
    expect(find.text('东岸 / 观察'), findsNothing);
    expect(find.text(original.title), findsNothing);
    await tap(find.byTooltip(l10n.common.close));
    expect(find.text(t.assistantKnowledgeNoMatches), findsOneWidget);
    expect(store.pendingOperationCount, afterArchive);
    expect(assistant.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('DN-063 assistant searches the same live index it rebuilds', (
    tester,
  ) async {
    getIt.registerSingleton<AssistantService>(_OfflineAssistantProbe());
    await mount(tester);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final actions = find.byType(AssistantKnowledgeActions);
    final store = tester.widget<AssistantKnowledgeActions>(actions).store;
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '溪谷');
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListTile, '路线');
    final none = find.text(l10n.dailynotes.assistantKnowledgeNoMatches);
    expect(none, findsOneWidget);
    late DailyNote note;
    late KnowledgeTopic topic;
    await tester.runAsync(() async {
      note = await store.saveNote(title: '路线', body: '走过溪谷小径');
    });
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    await tester.runAsync(() async {
      note = await store.saveNote(id: note.id, title: note.title, body: '小径');
      await store.saveDraft('index-test', {'body': '溪谷草稿'});
    });
    await tester.pumpAndSettle();
    expect(none, findsOneWidget);
    await tester.runAsync(() async {
      topic = await store.createTopic('溪谷观察');
      await store.linkNote(note.id, topic.id);
    });
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    await tester.runAsync(() => store.setNoteArchived(note.id, archived: true));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(find.widgetWithText(ListTile, topic.title), findsOneWidget);
    await tester.runAsync(() async {
      final other = DailyNotesStore(database);
      await other.open();
      await other.setNoteArchived(note.id, archived: false);
      other.dispose();
      await store.refresh();
    });
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    Future<int> changes() async => (await tester.runAsync(() async =>
        (await database.customSelect('SELECT total_changes() AS n').getSingle())
            .read<int>('n')))!;
    final before = await changes();
    final pending = store.pendingOperationCount;
    await tester.tap(find.text('本机索引状态'));
    await tester.pumpAndSettle();
    expect(find.text('暂无成功记录'), findsOneWidget);
    expect(find.text('普通笔记 1 篇'), findsOneWidget);
    expect(find.text('知识主题 1 个'), findsOneWidget);
    expect(find.text('有效直接关联 1 条'), findsOneWidget);
    await tester.tap(find.text('重建本机索引'));
    await tester.pumpAndSettle();
    expect(find.text('索引可用'), findsOneWidget);
    expect(find.text('暂无成功记录'), findsNothing);
    expect(store.knowledgeIndex.lastRebuild, isNotNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '溪谷');
    expect(await changes(), before);
    expect(store.pendingOperationCount, pending);
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    final original = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(original.note!.id, note.id);
    expect(original.note!.body, '小径');
    expect(original.note!.storageRevision, note.storageRevision);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('assistant finds linked notes across matching topics', (
    tester,
  ) async {
    final assistant = _OfflineAssistantProbe();
    getIt.registerSingleton<AssistantService>(assistant);
    final seed = DailyNotesStore(database);
    await seed.open();
    final east = await seed.createTopic('东区');
    final west = await seed.createTopic('西区');
    final first = await seed.createTopic('雨林观察', parentId: east.id);
    final second = await seed.createTopic('雨林观察', parentId: west.id);
    final child = await seed.createTopic('未命中的子主题', parentId: first.id);
    final direct = await seed.saveNote(title: '雨林简报', body: '直接命中');
    await seed.linkNote(direct.id, first.id);
    final linked = await seed.saveNote(title: '物种清单', body: '树蛙和兰花');
    await seed.linkNote(linked.id, first.id);
    await seed.linkNote(linked.id, second.id);
    for (final title in ['已归档', '已回收', '已解除', '仅关联子主题']) {
      final note = await seed.saveNote(title: title, body: '不应出现');
      await seed.linkNote(note.id, title == '仅关联子主题' ? child.id : first.id);
      if (title == '已归档') await seed.setNoteArchived(note.id, archived: true);
      if (title == '已回收') await seed.deleteNote(note.id);
      if (title == '已解除') await seed.unlinkNote(note.id, first.id);
    }
    await seed.saveTask(title: '雨林待办');
    final pending = seed.pendingOperationCount;
    seed.dispose();

    await mount(tester, size: const Size(360, 900));
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final labels = l10n.dailynotes;
    await tester.tap(find.text(labels.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '雨林');
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListTile, linked.title);
    expect(row, findsOneWidget);
    expect(find.widgetWithText(ListTile, direct.title), findsOneWidget);
    expect(find.text('不应出现'), findsNothing);
    expect(find.text('雨林待办'), findsNothing);
    expect(find.text('[3]'), findsNothing);
    for (final path in ['东区 / 雨林观察', '西区 / 雨林观察']) {
      expect(
        find.descendant(of: row, matching: find.textContaining(path)),
        findsOneWidget,
      );
    }

    final preview = find.byType(LocalNoteCitationBody);
    for (final (i, note) in [direct, linked].indexed) {
      await tester.tap(find.text('[${i + 1}]'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: preview, matching: find.text(note.body)),
        findsOneWidget,
      );
    }
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(page.note!.id, linked.id);
    expect(page.note!.body, linked.body);
    expect(find.byTooltip(labels.unlockEditing), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    await tester.pumpAndSettle();
    final store = page.store;
    expect(store.pendingOperationCount, pending);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '雨林',
    );

    await tester.runAsync(() => store.unlinkNote(linked.id, first.id));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(find.textContaining('东区 / 雨林观察'), findsNothing);
    await tester.runAsync(() => store.deleteTopic(second.id));
    final afterChange = store.pendingOperationCount;
    // The last matching link is no longer valid, even before the next frame.
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(RichNoteEditorPage), findsNothing);
    expect(row, findsNothing);
    expect(find.text('[2]'), findsNothing);
    expect(find.text(linked.body), findsNothing);
    expect(find.widgetWithText(ListTile, direct.title), findsOneWidget);
    expect(store.pendingOperationCount, afterChange);
    expect(assistant.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('knowledge excerpt reveals a late body match and opens its note', (
    tester,
  ) async {
    final store = DailyNotesStore(database);
    await store.open();
    const cluster = '👩🏽‍🔬';
    final note = await store.saveNote(
      title: '合成记录',
      body: '${cluster * 140}温室 ABC 读数${'尾' * 140}第二次 abc',
    );
    store.dispose();
    await mount(tester);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('[1]'));
    await tester.pumpAndSettle();
    final snippet = tester.widgetList<Text>(find.descendant(
      of: find.byType(LocalNoteCitationBody), matching: find.byType(Text),
    )).map((w) => w.data ?? '').firstWhere((value) => value.contains('…'));
    expect(snippet, contains('温室 ABC 读数'));
    expect(snippet, startsWith('…$cluster'));
    expect(snippet, endsWith('尾…'));
    expect(snippet.characters.length, 122);
    await tester.tap(find.widgetWithText(ListTile, note.title));
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(page.note!.id, note.id);
    expect(page.note!.body, note.body);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('assistant shows untitled local hits without changing search or records', (
    tester,
  ) async {
    final seed = DailyNotesStore(database);
    await seed.open();
    for (final body in ['合成温室甲', '合成温室乙']) {
      await seed.saveNote(title: '', body: body);
    }
    final notes = seed.unarchivedNotes.toList();
    final operations = seed.pendingOperationCount;
    seed.dispose();
    await mount(tester);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final labels = l10n.dailynotes;
    await tester.tap(find.text(labels.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), labels.untitledNote);
    await tester.pumpAndSettle();
    expect(find.text(labels.assistantKnowledgeNoMatches), findsOneWidget);
    await tester.enterText(find.byType(TextField), '温室');
    await tester.pumpAndSettle();
    for (final (index, note) in notes.indexed) {
      final row = find.widgetWithText(ListTile, note.body);
      final rowTitle = (tester.widget<ListTile>(row).title! as Text).data;
      await tester.tap(find.text('[${index + 1}]'));
      await tester.pumpAndSettle();
      final excerpt = find.byType(LocalNoteCitationBody);
      expect(find.descendant(of: excerpt, matching: find.text(note.body)), findsOneWidget);
      final excerptTitle = tester.widgetList<Text>(
        find.descendant(of: excerpt, matching: find.byType(Text)),
      ).map((widget) => widget.data).whereType<String>().toList();
      await tester.tap(row);
      await tester.pumpAndSettle();
      final page = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
      expect(page.note!.id, note.id);
      expect(page.note!.title, '');
      expect(page.note!.body, note.body);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft));
      await tester.pumpAndSettle();
      expect(page.store.pendingOperationCount, operations);
      expect((rowTitle, excerptTitle.contains(labels.untitledNote)),
          (labels.untitledNote, true));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('assistant history retries local reads and retains prior rows', (
    tester,
  ) async {
    final chats = _HistoryReads(database);
    getIt.registerSingleton<ChatRepository>(chats);
    final now = DateTime.now();
    final session = ChatSession(
      id: 'local-history-1',
      title: 'Initial session',
      providerId: 'offline',
      model: 'synthetic',
      createdAt: now,
      updatedAt: now,
    );
    await chats.upsertSession(session);
    await mount(tester);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    final labels = l10n.dailynotes;
    await tester.tap(find.byTooltip(labels.assistantHistory));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    final failure = find.text(labels.storeOpenFailed);
    final retry = find.widgetWithText(TextButton, labels.retry);
    expect(failure, findsOneWidget);
    expect(find.text(l10n.assistant.historyEmpty), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(chats.reads, 1);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(failure, findsNothing);
    expect(find.text(session.title), findsOneWidget);
    expect(find.byKey(ValueKey(session.id)), findsOneWidget);

    chats.failNext = true;
    await chats.upsertSession(session.copyWith(title: 'Updated session'));
    await tester.pumpAndSettle();
    expect(chats.reads, 3);
    expect(failure, findsOneWidget);
    expect(find.text(session.title), findsOneWidget);
    expect(find.text('Updated session'), findsNothing);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(chats.reads, 4);
    expect(failure, findsNothing);
    expect(find.text(session.title), findsNothing);
    expect(find.text('Updated session'), findsOneWidget);
    expect(find.byKey(ValueKey(session.id)), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  for (final configured in [false, true]) {
    testWidgets('assistant settings show provider details, configured=$configured', (
      tester,
    ) async {
      final assistant = _OfflineAssistantProbe();
      getIt.registerSingleton<AssistantService>(assistant);
      getIt.registerSingleton<ChatRepository>(ChatRepository(database));
      const id = 'offline-example';
      const name = '调研笔记助手配置（测试用）';
      const model = 'synthetic-offline-model-2026';
      if (configured) {
        await tester.runAsync(() => getIt<LlmProviderRepository>().upsertProvider(
          LlmProvider(
            id: id,
            name: name,
            type: AssistantProviderType.openaiCompletions.id,
            baseUrl: 'https://provider.invalid',
            defaultModel: model,
            createdAt: DateTime.utc(2026),
            sortOrder: 0,
          ),
        ));
        MoodiaryKVs.assistantActiveProviderId.set(id);
      }
      final initial = MoodiaryKVs.assistantActiveProviderId.get();
      final t = l10n.assistant;
      await mount(tester, size: const Size(360, 800));
      await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
      await tester.tap(find.byTooltip(l10n.dailynotes.assistantHistory));
      await tester.pumpAndSettle();
      final settings = find.byTooltip(t.menuSettings);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      final entry = find.widgetWithText(SettingListTile, t.modelProviderTitle);
      expect(find.text(t.settingTitle), findsOneWidget);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in [const Size(320, 568), const Size(480, 240)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final add = find.byType(FloatingActionButton);
        expect(add.hitTestable(), findsOneWidget);
        if (configured) {
          for (final label in [name, t.modelProviderDefault, model, t.modelProviderNoKey]) {
            final line = find.text(label);
            await tester.ensureVisible(line);
            await tester.pumpAndSettle();
            expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines,
                isFalse, reason: label);
            expect(line.hitTestable(), findsOneWidget);
          }
        } else {
          final hint = find.text(t.modelProviderEmptyHint);
          await tester.ensureVisible(hint);
          await tester.pumpAndSettle();
          expect(tester.getBottomRight(hint).dy,
              lessThanOrEqualTo(tester.getTopLeft(add).dy));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(t.settingTitle), findsOneWidget);
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(settings.hitTestable(), findsOneWidget);
      expect(MoodiaryKVs.assistantActiveProviderId.get(), initial);
      expect(assistant.calls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('no assistant provider preserves draft without a model request', (
    tester,
  ) async {
    final assistant = _OfflineAssistantProbe();
    final chats = ChatRepository(database);
    getIt.registerSingleton<AssistantService>(assistant);
    getIt.registerSingleton<ChatRepository>(chats);
    await mount(tester);

    final labels = l10n.assistant;
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tapAction(tester, labels.newChat);
    expect(find.text(labels.notConfiguredBanner), findsOneWidget);
    const input = 'Synthetic offline draft';
    final editor = find.byType(EditableText);
    final composer = tester.widget<EditableText>(editor).controller;
    await tester.enterText(editor, input);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(labels.send));
    await tester.pumpAndSettle();

    expect(
      composer.text,
      input,
      reason: 'without a provider, keep the unsent draft in the composer',
    );
    expect(find.text(labels.needProvider, findRichText: true), findsOneWidget);
    expect(assistant.calls, 0);
    final sessions = await tester.runAsync(chats.getAllSessions);
    expect(sessions, isEmpty);
    await backToTab(tester, 3, labels.newChat);
  });

  for (final scenario in ['session', 'message', 'new input']) {
    testWidgets('assistant local send retry: $scenario', (
      tester,
    ) async {
      final failSession = scenario == 'session';
      final chats = _RejectFirstSend(database, failSession);
      final service = _LocalReply();
      addTearDown(() {
        if (!chats.release.isCompleted) chats.release.complete();
      });
      getIt.registerSingleton<ChatRepository>(chats);
      getIt.registerSingleton<AssistantService>(service);
      final providers = getIt<LlmProviderRepository>();
      await tester.runAsync(() async {
        await providers.upsertProvider(LlmProvider(
          id: 'offline', name: 'Synthetic',
          type: AssistantProviderType.openaiCompletions.id,
          baseUrl: 'https://provider.invalid', defaultModel: 'dummy',
          createdAt: DateTime.utc(2026), sortOrder: 0,
        ));
        await providers.setKey('offline', 'synthetic-only');
      });
      await mount(tester);
      await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
      await tapAction(tester, l10n.assistant.newChat);
      final input = find.byType(EditableText);
      final composer = tester.widget<EditableText>(input).controller;
      final send = find.byTooltip(l10n.assistant.send);
      const draft = '  Synthetic draft  ';
      await tester.enterText(input, draft);
      await tester.pumpAndSettle();
      await tester.tap(send);
      for (var i = 0; chats.armed && i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(chats.armed, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      if (scenario == 'new input') composer.text = 'New draft';
      chats.release.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final expected = scenario == 'new input' ? 'New draft' : draft;
      expect(composer.text, expected);
      expect(find.text(l10n.dailynotes.saveFailed), findsOneWidget);
      expect(service.requests, isEmpty);
      final before = (await tester.runAsync(chats.getAllSessions))!;
      expect(before, hasLength(failSession ? 0 : 1));
      if (!failSession) {
        expect(await tester.runAsync(() => chats.getMessages(before.single.id)), isEmpty);
      }

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      for (var i = 0; service.requests.length < 2 && i < 70; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      final session = (await tester.runAsync(chats.getAllSessions))!.single;
      if (!failSession) expect(session.id, before.single.id);
      final messages = (await tester.runAsync(() => chats.getMessages(session.id)))!;
      expect(messages.map((m) => m.content), [expected.trim(), 'Synthetic reply']);
      expect(session.title, 'Synthetic reply');
      expect(service.requests, hasLength(2));
      expect(composer.text, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('assistant provider without a key preserves draft without a model request', (
    tester,
  ) async {
    final assistant = _OfflineAssistantProbe();
    final chats = ChatRepository(database);
    getIt.registerSingleton<AssistantService>(assistant);
    getIt.registerSingleton<ChatRepository>(chats);
    const providerName = 'Synthetic no-key provider';
    await tester.runAsync(() => getIt<LlmProviderRepository>().upsertProvider(
      LlmProvider(
        id: 'offline-provider',
        name: providerName,
        type: AssistantProviderType.openaiCompletions.id,
        baseUrl: 'https://provider.invalid',
        defaultModel: 'dummy-model',
        createdAt: DateTime.utc(2026),
        sortOrder: 0,
      ),
    ));
    await mount(tester);

    final labels = l10n.assistant;
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tapAction(tester, labels.newChat);
    expect(
      find.text(labels.providerKeyMissingBanner(name: providerName)),
      findsOneWidget,
    );
    const input = 'Synthetic offline draft';
    final editor = find.byType(EditableText);
    final composer = tester.widget<EditableText>(editor).controller;
    await tester.enterText(editor, input);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(labels.send));
    await tester.pumpAndSettle();

    expect(
      composer.text,
      input,
      reason: 'without a key, keep the unsent draft in the composer',
    );
    expect(find.text(labels.needApiKey, findRichText: true), findsOneWidget);
    expect(assistant.calls, 0);
    final sessions = await tester.runAsync(chats.getAllSessions);
    expect(sessions, isEmpty);
    await backToTab(tester, 3, labels.newChat);
  });

  testWidgets(
    'DN-066 read a past answer and return to the same chat position and draft',
    (tester) async {
      final chats = ChatRepository(database);
      final assistant = _OfflineAssistantProbe();
      getIt.registerSingleton<ChatRepository>(chats);
      getIt.registerSingleton<AssistantService>(assistant);
      const id = 'synthetic-reader';
      const name = '河岸生态调查观测记录整理与复核（南坡）';
      final now = DateTime.now();
      await chats.upsertSession(
        ChatSession(
          id: id,
          title: name,
          providerId: 'offline',
          model: 'synthetic',
          createdAt: now,
          updatedAt: now,
        ),
      );
      final answer = [
        '# 样地概况',
        '先核对**观测日期**。',
        for (var i = 1; i <= 24; i++) '第 $i 组土样的观测记录。',
        '- 北坡\n- 南坡',
        '末段结论：两组均需复核。',
      ].join('\n\n');
      final messages = ['整理调查结果', answer, '下一项计划', '另一个回答'];
      for (final (index, body) in messages.indexed) {
        await chats.addMessage(
          ChatMessage(
            id: 'turn-$index',
            sessionId: id,
            role: index.isEven ? 'user' : 'assistant',
            content: body,
            reasoning: index == 1 ? '内部推理标记' : null,
            createdAt: now.add(Duration(seconds: index)),
          ),
        );
      }
      await mount(tester, size: const Size(360, 800));
      await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
      await tester.tap(find.byTooltip(l10n.dailynotes.assistantHistory));
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final row = find.byKey(const ValueKey(id));
      for (final size in [const Size(320, 568), const Size(480, 260)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final title = find.descendant(of: row, matching: find.text(name));
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        expect(tester.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse);
        expect(title.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final composer = find.descendant(
        of: find.byType(MField),
        matching: find.byType(EditableText),
      );
      expect(composer.hitTestable(), findsOneWidget);
      final historyChat = find.descendant(
        of: find.byType(AssistantPage),
        matching: find.byType(CustomScrollView),
      );
      expect(tester.getSize(historyChat).height, greaterThan(100));
      final visibleRead = find.text('阅读').hitTestable();
      await tester.tap(visibleRead);
      await tester.pumpAndSettle();
      expect(find.text('阅读回答'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(visibleRead, findsOneWidget);
      expect(composer.hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      const draft = '尚未发送的追问';
      await tester.enterText(composer, draft);
      await tester.pumpAndSettle();

      final page = find.byType(AssistantPage);
      final conversation = tester.state(page);
      final chat = find.descendant(
        of: page,
        matching: find.byType(CustomScrollView),
      );
      final earlier = find.byWidgetPredicate(
        (w) => w is AssistantAnswerBody && w.text == answer,
      );
      final read = find.descendant(
        of: find.ancestor(of: earlier, matching: find.byType(Column)).first,
        matching: find.text('阅读'),
      );
      expect(earlier, findsOneWidget);
      expect(read, findsOneWidget);
      final position = Scrollable.of(tester.element(read)).position;
      await tester.timedDrag(
        chat,
        const Offset(0, 100),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      expect(position.extentAfter, greaterThan(0));
      final origin = tester.getTopLeft(read);
      final offset = position.pixels;
      await tester.tap(read.hitTestable());
      await tester.pumpAndSettle();

      expect(find.text('阅读回答'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.byTooltip(l10n.assistant.send), findsNothing);
      expect(
        tester
            .widget<AssistantAnswerBody>(find.byType(AssistantAnswerBody))
            .text,
        answer,
      );
      final rendered = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((w) => w.text.toPlainText())
          .join();
      expect(rendered, contains('样地概况'));
      expect(rendered, contains('观测日期'));
      expect(rendered, contains('第 12 组土样'));
      expect(rendered, contains('南坡'));
      expect(rendered, isNot(contains('另一个回答')));
      expect(rendered, isNot(contains('内部推理标记')));
      // Markdown can use a single RenderParagraph for multiple paragraphs.
      // Check the actual last line, not the centre of that render object.
      final end = find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains('末段结论'),
      );
      final paragraph = tester.renderObject<RenderParagraph>(end);
      final start = paragraph.text.toPlainText().indexOf('末段结论');
      Offset lastLine() {
        final box = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: start + 1),
            )
            .single;
        return paragraph.localToGlobal(box.toRect().center);
      }

      final reader = find.byKey(const ValueKey('assistant-answer-scroll'));
      final viewport = tester.getRect(reader);
      expect(lastLine().dy, greaterThan(viewport.bottom));
      await tester.drag(
        reader,
        Offset(0, -tester.getSize(find.byType(AssistantAnswerBody)).height),
      );
      await tester.pumpAndSettle();
      expect(viewport.contains(lastLine()), isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.state(page), same(conversation));
      expect(position.pixels, closeTo(offset, 1));
      expect(tester.getTopLeft(read), origin);
      expect(tester.widget<EditableText>(composer).controller.text, draft);
      final stored = (await tester.runAsync(() => chats.getMessages(id)))!;
      expect(stored.map((m) => m.content), messages);
      expect(assistant.calls, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('fullscreen draft keeps a line above the keyboard and returns without sending', (
    tester,
  ) async {
    final chats = ChatRepository(database);
    final assistant = _OfflineAssistantProbe();
    getIt.registerSingleton<ChatRepository>(chats);
    getIt.registerSingleton<AssistantService>(assistant);
    final timestamp = DateTime.now();
    const reply = '离线答复。\n\n**检查晶圆位置**';
    const id = 'synthetic-draft-session';
    await chats.upsertSession(ChatSession(
      id: id,
      title: 'Synthetic draft session',
      providerId: 'offline',
      model: 'synthetic',
      createdAt: timestamp,
      updatedAt: timestamp,
    ));
    await chats.addMessage(ChatMessage(
      id: 'synthetic-reply',
      sessionId: id,
      role: 'assistant',
      content: reply,
      createdAt: timestamp,
    ));
    await mount(tester, size: const Size(360, 800));
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tester.tap(find.byTooltip(l10n.dailynotes.assistantHistory));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(id)));
    await tester.pumpAndSettle();

    final field = find.byType(EditableText);
    final original = List.generate(12, (i) => '草稿第 $i 行').join('\n');
    final edited = '$original\n补充问题';
    await tester.enterText(field, original);
    await tester.pumpAndSettle();
    final open = find.byTooltip(l10n.assistant.composerFullscreen);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.resetViewInsets);
    for (final accept in [false, true]) {
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      await tester.tap(open.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).controller.text, original);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.view.physicalSize = const Size(568, 320);
      tester.view.viewInsets = const FakeViewPadding(bottom: 210);
      await tester.pumpAndSettle();
      await tester.enterText(field, edited);
      await tester.pumpAndSettle();
      final render = tester.state<EditableTextState>(field).renderEditable;
      expect(render.size.height, greaterThanOrEqualTo(render.preferredLineHeight));
      expect(tester.getBottomRight(field).dy, lessThanOrEqualTo(110));
      expect(find.byType(CloseButton).hitTestable(), findsOneWidget);
      final done = find.widgetWithText(TextButton, l10n.common.ok);
      expect(done.hitTestable(), findsOneWidget);
      await tester.tap(accept ? done : find.byType(CloseButton));
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      expect(tester.widget<EditableText>(field).controller.text, accept ? edited : original);
      expect(tester.takeException(), isNull);
    }
    expect(assistant.calls, 0);
    final stored = (await tester.runAsync(() => chats.getMessages(id)))!;
    expect(stored.single.content, reply);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('assistant reply copy recovers from denied clipboard', (
    tester,
  ) async {
    final chats = ChatRepository(database);
    final assistant = _OfflineAssistantProbe();
    getIt.registerSingleton<ChatRepository>(chats);
    getIt.registerSingleton<AssistantService>(assistant);
    final timestamp = DateTime.now();
    const reply = '离线答复。\n\n**检查晶圆位置**';
    const id = 'synthetic-copy-session';
    await chats.upsertSession(ChatSession(
      id: id,
      title: 'Synthetic copy session',
      providerId: 'offline',
      model: 'synthetic',
      createdAt: timestamp,
      updatedAt: timestamp,
    ));
    await chats.addMessage(ChatMessage(
      id: 'synthetic-reply',
      sessionId: id,
      role: 'assistant',
      content: reply,
      createdAt: timestamp,
    ));
    final attempts = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.setData') return null;
      attempts.add((call.arguments as Map)['text'] as String);
      if (attempts.length == 1) {
        throw PlatformException(code: 'clipboard_denied');
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, size: const Size(320, 850), initDialogs: true);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tester.tap(find.byTooltip(l10n.dailynotes.assistantHistory));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(id)));
    await tester.pumpAndSettle();
    final copy = find.text(l10n.assistant.copyTooltip).hitTestable();
    expect(copy, findsOneWidget);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.dailynotes.editorClipboardFailed), findsOneWidget);
    expect(find.text(l10n.assistant.copied), findsNothing);
    expect(attempts, [reply]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(attempts, [reply, reply]);
    expect(find.text(l10n.assistant.copied), findsOneWidget);
    final restored = (await tester.runAsync(() => chats.getMessages(id)))!;
    expect(restored.single.content, reply);
    expect(assistant.calls, 0);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('history delete waits for commit and permits manual retry', (
    tester,
  ) async {
    final chats = _PausedHistoryDelete(database);
    getIt.registerSingleton<ChatRepository>(chats);
    final now = DateTime.now();
    for (final id in ['target', 'sibling']) {
      await chats.upsertSession(ChatSession(
        id: id,
        title: 'Shared title',
        providerId: 'offline',
        model: 'synthetic',
        createdAt: now,
        updatedAt: now,
      ));
      await chats.addMessage(ChatMessage(
        id: 'message-$id',
        sessionId: id,
        role: 'user',
        content: 'Body $id',
        createdAt: now,
      ));
    }
    await database.customStatement(
      'CREATE TEMP TRIGGER reject_history BEFORE DELETE ON chat_sessions '
      "BEGIN SELECT RAISE(ABORT, 'synthetic refusal'); END",
    );
    await mount(tester);
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    await tester.tap(find.byTooltip(l10n.dailynotes.assistantHistory));
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey('target'));
    final sibling = find.byKey(const ValueKey('sibling'));
    final start = tester.getCenter(target);
    final swipe = Offset(-tester.getSize(target).width * .8, 0);
    Future<void> drag() async {
      await tester.dragFrom(start, swipe);
      await tester.pumpAndSettle();
    }

    Future<void> confirm() async {
      await drag();
      await tester.tap(find.text(l10n.common.delete).hitTestable().last);
      await tester.pumpAndSettle();
    }

    await drag();
    final cancel = tester.element(find.text(l10n.common.delete).last).muiL10n.cancel;
    await tester.tap(find.text(cancel).hitTestable());
    await tester.pumpAndSettle();
    expect(chats.attempts, isEmpty);
    await confirm();
    expect(chats.attempts, ['target']);
    expect(target, findsOneWidget);
    expect(sibling, findsOneWidget);
    await drag();
    expect(find.text(l10n.common.delete), findsNothing);
    expect(chats.attempts, ['target']);
    expect(await chats.getSession('target'), isNotNull);
    chats.release.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('删除会话失败'), findsOneWidget);
    expect(find.text('Shared title'), findsNWidgets(2));
    for (final id in ['target', 'sibling']) {
      expect((await chats.getMessages(id)).single.content, 'Body $id');
    }
    await database.customStatement('DROP TRIGGER reject_history');
    await confirm();
    expect(chats.attempts, ['target', 'target']);
    expect(target, findsNothing);
    expect(sibling, findsOneWidget);
    expect(await chats.getSession('target'), isNull);
    expect((await chats.getMessages('sibling')).single.content, 'Body sibling');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('bottom assistant action opens the real new conversation route', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.assistant.newChat;
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    expect(
      tester.widget<AssistantPage>(find.byType(AssistantPage)).homeActions,
      isNotNull,
    );
    await tapAction(tester, action);
    expect(
      GoRouterState.of(tester.element(find.byType(AssistantPage))).uri.path,
      AssistantConversationRoute.path,
    );
    final page = tester.widget<AssistantPage>(find.byType(AssistantPage));
    expect(page.homeActions, isNull);
    expect(page.initialSessionId, isNull);
    await backToTab(tester, 3, action);
  });
}
