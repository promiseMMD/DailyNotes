import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_editor/moodiary_editor.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_callout_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_mobile/app/home/mod_month_updates.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2';
const body =
    '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"cached native record"}]}]}';

class _ControlledRepository extends ModNativeMonthRepository {
  bool fail = false;
  String text = body;
  ModStoredBlock? appended;
  List<ModStoredBlock> extra = [];
  List<String> indexed = [];
  final loads = <String>[];
  _ControlledRepository(ModMonthStore store, DiaryRepository diaries)
    : super(store: store, diaries: diaries);
  @override
  Future<ModNativeMonthSnapshot> load(String id, String month) async {
    loads.add(month);
    if (fail) throw StateError('format or storage failure');
    return ModNativeMonthSnapshot(
      topic: Diary.create(
        title: 'Native topic',
        content: body,
        contentText: 'topic',
        imageName: [],
        audioName: [],
        videoName: [],
        tags: [ModDiary.topicTag],
        type: DiaryType.tiptap,
      ).copyWith(id: topicId),
      monthKey: month,
      months: {month, ...indexed},
      legacyCount: 7,
      blocks: [
        ModStoredBlock(
          blockId: 'native-block-widget',
          revisionId: 'native-revision-widget',
          parentRevisionId: null,
          topicId: topicId,
          monthKey: month,
          kind: 'entry',
          dayKey: '$month-01',
          occurredAtMs: 1794038400123,
          editedAtMs: 1794038400123,
          tiptapJson: text,
          deleted: false,
        ),
        ...extra.where((block) => block.monthKey == month),
        if (appended != null && appended!.monthKey == month) appended!,
      ],
    );
  }
}

class _DraftEditor extends MoodiaryEditorController {
  @override
  Future<void> blur() async {}
  @override
  Future<String> snapshot() async => body;
}

void main() {
  late MoodiaryDatabase db;
  late _ControlledRepository repository;
  setUp(() {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    repository = _ControlledRepository(ModMonthStore(db), DiaryRepository(db));
  });
  tearDown(() async {
    await db.close();
    await getIt.reset();
  });

  Future<void> mount(
    WidgetTester tester, {
    ModNativeMonthRepository? source,
    Future<ModStoredBlock?> Function(String, String?)? testAppend,
    MoodiaryEditorController? composerController,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: .light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          builder: (context, child) =>
              MaterialUiCompatibilityBridge(child: child!),
          home: ModMonthPage(
            topicId: topicId,
            repository: source ?? repository,
            openLegacy: () async {},
            testAppend: testAppend,
            composerController: composerController,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'DN-015/016 month and year drill-down read a rich revision without writing',
    (tester) async {
      final store = DailyNotesStore(db);
      await store.open();
      store.dispose();
      final source = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: DiaryRepository(db),
      );
      await source.diaries.insertADiary(
        Diary.create(
          title: 'Period reader',
          content: body,
          contentText: 'Review',
          imageName: [],
          audioName: [],
          videoName: [],
          tags: [ModDiary.topicTag],
          type: DiaryType.tiptap,
        ).copyWith(id: topicId),
      );
      final now = DateTime.now();
      final month = modMonthKey(now);
      final day = modDayKey(now);
      Future<ModStoredBlock> commit(String id, String raw, {String? parent}) =>
          source.commit(
            ModMonthMutation(
              operationId: 'operation-$id',
              revisionId: 'revision-$id',
              blockId: 'period-entry',
              topicId: topicId,
              monthKey: month,
              kind: 'entry',
              parentRevisionId: parent,
              dayKey: day,
              occurredAtMs: now.millisecondsSinceEpoch,
              tiptapJson: raw,
            ),
          );

      final first = await commit('first', body);
      final code = '  x = 1\n\n${'a' * 8500}\n  return x\n';
      final document = af.Document(
        root: af.pageNode(
          children: [
            documentCalloutNode(delta: af.Delta()..insert('观察提示')),
            af.quoteNode(
              delta: af.Delta()..insert('原话', attributes: {'italic': true}),
            ),
            documentToggleNode(
              level: 2,
              collapsed: true,
              delta: af.Delta()..insert('观察细节'),
              children: [
                af.numberedListNode(
                  number: 3,
                  delta: af.Delta()..insert('第三项'),
                  children: [af.todoListNode(checked: true, text: '完成')],
                ),
                af.numberedListNode(delta: af.Delta()..insert('第四项')),
              ],
            ),
            documentCodeNode(
              language: 'python',
              delta: af.Delta()..insert(code),
            ),
          ],
        ),
      );
      final raw = DailyNotesDocumentEnvelope.encode(document);
      document.dispose();
      final saved = await commit('updated', raw, parent: first.revisionId);
      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      final before = await changes();
      await mount(tester, source: source);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      final t = l10n.month;
      final labels = l10n.dailynotes;
      final scale = find.byKey(const ValueKey('long-record-reading-scale'));
      Finder text(String value) => find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            (w.textSpan?.toPlainText() ?? w.data) == value,
      );
      for (final year in [false, true]) {
        await tap(scale);
        await tap(find.text(year ? t.yearView : t.monthView));
        if (year) {
          expect(text('观察提示'), findsNothing);
          await tap(find.text(month));
        }
        expect(find.text(day), findsOneWidget);
        expect(text('cached native record'), findsNothing);
        expect(text('观察提示'), findsOneWidget);
        expect(find.text('${DocumentCalloutKeys.pin} '), findsOneWidget);
        final quote = tester.widget<SelectableText>(text('原话')).textSpan!;
        expect(quote.children!.single.style?.fontStyle, FontStyle.italic);
        expect(text('观察细节'), findsOneWidget);
        expect(text('    [x] 完成'), findsNothing);
        await tap(find.byTooltip(labels.toggleExpand));
        expect(text('  3. 第三项'), findsOneWidget);
        expect(text('  4. 第四项'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        await tap(text('    [x] 完成'));
        await tap(find.byTooltip(t.hideEntryTimes));
        expect(text('    [x] 完成'), findsOneWidget);
        expect(find.byTooltip(t.showEntryTimes), findsOneWidget);
        expect(find.text('Python'), findsOneWidget);
        expect(
          tester.widget<SelectableText>(text(code)).style?.fontFamily,
          'monospace',
        );
        expect(find.byType(ModMonthComposer), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
        if (year) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expect(scale, findsOneWidget);
      }
      final persisted = (await source.load(topicId, month)).blocks.single;
      expect(persisted.topicId, topicId);
      expect(persisted.blockId, saved.blockId);
      expect(persisted.revisionId, saved.revisionId);
      expect(persisted.tiptapJson, raw);
      expect(await changes(), before);
    },
  );

  testWidgets(
    'DN-016 year index opens a summary-only month without reporting it empty',
    (tester) async {
      // Initialize the draft schema before measuring writes during navigation.
      final store = DailyNotesStore(db);
      await store.open();
      store.dispose();
      final source = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: DiaryRepository(db),
      );
      await source.diaries.insertADiary(
        Diary.create(
          title: 'Monthly review',
          content: body,
          contentText: 'Review',
          imageName: [],
          audioName: [],
          videoName: [],
          tags: [ModDiary.topicTag],
          type: DiaryType.tiptap,
        ).copyWith(id: topicId),
      );
      final now = DateTime.now();
      final start = (now.month - 1) ~/ 3 * 3 + 1;
      Future<ModStoredBlock> summary(int month, String text) {
        final date = DateTime(now.year, month, 1, 12);
        return source.commit(
          ModMonthMutation(
            operationId: 'create-summary-$month',
            revisionId: 'revision-summary-$month',
            blockId: 'summary-block-$month',
            topicId: topicId,
            monthKey: modMonthKey(date),
            kind: 'summary',
            parentRevisionId: null,
            dayKey: null,
            occurredAtMs: date.millisecondsSinceEpoch,
            tiptapJson: body.replaceFirst('cached native record', text),
          ),
        );
      }

      final kept = await summary(start, 'Review without daily entries');
      final removed = await summary(start + 1, 'Removed review');
      await source.commit(
        ModMonthMutation.fromBlock(
          removed,
          operationId: 'remove-review',
          revisionId: 'removed-review-revision',
          deleted: true,
        ),
      );
      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      final before = await changes();
      await mount(tester, source: source);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      final t = l10n.month;
      await tap(find.byKey(const ValueKey('long-record-reading-scale')));
      await tap(find.text(t.yearView));
      expect(find.text('Review without daily entries'), findsNothing);
      await tap(find.text(kept.monthKey));
      final keptTile = find.byKey(
        ValueKey('long-record-period-month-${kept.monthKey}'),
      );
      Finder within(Finder tile, String text) =>
          find.descendant(of: tile, matching: find.text(text));
      expect(within(keptTile, t.periodEmpty), findsNothing);
      expect(within(keptTile, t.summary), findsOneWidget);
      expect(within(keptTile, 'Review without daily entries'), findsOneWidget);
      expect(within(keptTile, '${kept.monthKey}-01'), findsNothing);
      expect(find.text(l10n.diary.edit), findsNothing);
      final removedTile = find.byKey(
        ValueKey('long-record-period-month-${removed.monthKey}'),
      );
      await tap(within(removedTile, removed.monthKey));
      expect(within(removedTile, t.periodEmpty), findsOneWidget);
      expect(within(removedTile, t.summary), findsNothing);
      expect(find.text('Removed review'), findsNothing);
      await tap(within(keptTile, t.openOriginalMonth));
      expect(
        tester
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .value,
        kept.monthKey,
      );
      expect(find.text(t.empty), findsNothing);
      await tap(find.text(t.summary));
      expect(find.text('Review without daily entries'), findsOneWidget);
      expect(find.text('Removed review'), findsNothing);
      await tester.enterText(find.byType(TextField), 'absent');
      await tester.pumpAndSettle();
      expect(find.text(t.empty), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text(t.empty), findsNothing);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('DN-014 switching months retries only the selected month', (
    tester,
  ) async {
    final now = DateTime.now();
    final target = modMonthKey(DateTime(now.year, now.month - 1));
    repository.indexed = [target];
    await mount(tester);
    final t = l10n.month;
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip(t.hideEntryTimes));
    await tap(find.byTooltip(t.readingScale));
    await tap(find.text(t.monthView));
    expect(find.byTooltip(t.showEntryTimes), findsOneWidget);
    expect(find.text('cached native record'), findsOneWidget);

    repository.fail = true;
    await tap(find.byKey(const ValueKey('long-record-period-select')));
    await tap(find.text(target).hitTestable());
    expect(find.text(t.recoveryFailed), findsOneWidget);
    expect(find.text(t.periodEmpty), findsNothing);
    expect(find.text('cached native record'), findsNothing);
    expect(find.byTooltip(t.dayIndex), findsNothing);
    expect(repository.loads.last, target);

    repository.fail = false;
    repository.text = body.replaceFirst(
      'cached native record',
      'recovered month',
    );
    await tap(find.text(t.refresh));
    expect(repository.loads.last, target);
    expect(find.text('recovered month'), findsOneWidget);
    expect(find.text('$target-01'), findsOneWidget);
    expect(find.text('cached native record'), findsNothing);
    expect(find.byTooltip(t.showEntryTimes), findsOneWidget);
    expect(find.byTooltip(t.dayIndex), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R139 follows selected February on month to quarter and year', (tester) async {
    const feb = '2024-02';
    repository.indexed = [feb, '2024-03', '2024-07', '2023-12'];
    ModStoredBlock dated(String id, String text, int hour, {bool deleted = false}) =>
        ModStoredBlock(
          blockId: id, revisionId: '$id-rev', parentRevisionId: null,
          topicId: topicId, monthKey: feb, kind: 'entry', dayKey: '2024-02-29',
          occurredAtMs: DateTime(2024, 2, 29, hour).millisecondsSinceEpoch,
          editedAtMs: DateTime(2024, 2, 29, hour).millisecondsSinceEpoch,
          tiptapJson: body.replaceFirst('cached native record', text),
          deleted: deleted,
        );
    repository.extra = [
      dated('second', 'second leap day entry', 11),
      dated('removed', 'removed leap day entry', 12, deleted: true),
      dated('first', 'first leap day entry', 10),
    ];
    await mount(tester);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(feb).last);
    await tester.pumpAndSettle();
    final scale = find.byKey(const ValueKey('long-record-reading-scale'));
    final t = LocaleSettings.instance.currentTranslations.month;
    Future<void> open(String title) async {
      await tester.tap(scale);
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    final before = repository.loads.length;
    await open(t.quarterView);
    expect(find.text('2024 Q1'), findsOneWidget);
    expect(find.text('2024-02-29'), findsOneWidget);
    expect(find.text('first leap day entry'), findsOneWidget);
    expect(find.text('second leap day entry'), findsOneWidget);
    expect(find.text('removed leap day entry'), findsNothing);
    expect(tester.getTopLeft(find.text('first leap day entry')).dy,
        lessThan(tester.getTopLeft(find.text('second leap day entry')).dy));
    expect(repository.loads.length, before);
    await tester.tap(find.byTooltip(t.hideEntryTimes));
    await tester.pumpAndSettle();
    expect(find.byTooltip(t.showEntryTimes), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await open(t.yearView);
    expect(find.text('2024 Q1'), findsOneWidget);
    expect(find.text(feb), findsOneWidget);
    expect(find.text('2024-07'), findsNothing);
    expect(find.text('first leap day entry'), findsNothing);
    expect(repository.loads.length, before);
    await tester.tap(find.text(feb));
    await tester.pumpAndSettle();
    expect(find.text('2024-02-29'), findsOneWidget);
    expect(find.text('first leap day entry'), findsOneWidget);
    expect(repository.loads.length, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'native month shows local-only status, real block and explicit legacy boundary',
    (tester) async {
      await mount(tester);
      expect(find.text('Native topic'), findsOneWidget);
      expect(find.text('cached native record'), findsOneWidget);
      expect(find.text('1 · cached native record'), findsOneWidget);
      expect(find.text(l10n.month.localOnly), findsOneWidget);
      expect(find.text(l10n.month.legacy(count: 7)), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'PC invalidation updates native list but failed validation keeps cached rows read-only',
    (tester) async {
      await mount(tester);
      repository.text = body.replaceAll(
        'cached native record',
        'PC committed record',
      );
      ModMonthUpdates.publish(topicId);
      await tester.pumpAndSettle();
      expect(find.text('PC committed record'), findsOneWidget);
      repository.fail = true;
      ModMonthUpdates.publish(topicId);
      await tester.pumpAndSettle();
      expect(find.text('PC committed record'), findsOneWidget);
      expect(find.text(l10n.month.readOnly), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      final edit = find.widgetWithText(TextButton, l10n.diary.edit);
      expect(tester.widget<TextButton>(edit).onPressed, isNull);
      repository.fail = false;
      await tester.tap(find.widgetWithText(TextButton, l10n.common.retry));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'confirmed append opens its month and remains visible outside the search filter',
    (tester) async {
      const appended = ModStoredBlock(
        blockId: 'appended-id-123',
        revisionId: 'appended-revision',
        parentRevisionId: null,
        topicId: topicId,
        monthKey: '2030-02',
        kind: 'entry',
        dayKey: '2030-02-05',
        occurredAtMs: 1896480000000,
        editedAtMs: 1896480000000,
        tiptapJson: '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"new append text"}]}]}',
        deleted: false,
      );
      await mount(
        tester,
        testAppend: (month, day) async {
          repository.appended = appended;
          return appended;
        },
      );
      await tester.enterText(find.byType(TextField), 'unmatched');
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('2030-02'), findsOneWidget);
      expect(find.text('new append text'), findsOneWidget);
      expect(find.text(l10n.month.locatedOutsideFilter), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text ??
            tester
                .widget<EditableText>(find.byType(EditableText))
                .controller
                .text,
        'unmatched',
      );
      expect(find.text(l10n.month.locateFailed), findsNothing);
    },
  );

  testWidgets('cancelled append does not claim success or navigate', (
    tester,
  ) async {
    await mount(tester, testAppend: (month, day) async => null);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('cached native record'), findsOneWidget);
    expect(find.text(l10n.month.savedLocal), findsNothing);
    expect(find.text(l10n.month.locateFailed), findsNothing);
  });

  testWidgets(
    'shows only this record’s append drafts and resumes the exact legacy draft',
    (tester) async {
      final store = DailyNotesStore(db);
      await store.open();
      final payload = <String, Object?>{
        'schemaVersion': 1,
        'blockId': 'draft-block-123',
        'body': body,
        'dayKey': '2026-11-05',
        'occurredAtMs': 1793865600000,
        'baselineBody':
            '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
        'baselineDay': '2026-11-05',
        'baselineEventMs': 1793865600000,
      };
      const key = 'long-record:$topicId:2026-11:2026-11-05:edit';
      await store.saveDraft(key, payload);
      await store.saveDraft(
        'long-record:another-topic:2026-11:2026-11-05:edit',
        payload,
      );
      await store.saveDraft(
        'long-record:$topicId:2026-11:existing-block-123:edit',
        payload,
      );
      store.dispose();
      await mount(tester, composerController: _DraftEditor());
      expect(find.text(l10n.month.pendingDrafts), findsOneWidget);
      expect(find.byKey(const ValueKey(key)), findsOneWidget);
      expect(
        find.text(l10n.month.pendingDraftLocal(day: '2026-11-05')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey(key)));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MoodiaryEditor>(find.byType(MoodiaryEditor))
            .initialContent,
        body,
      );
      final composer = tester.widget<ModMonthComposer>(
        find.byType(ModMonthComposer),
      );
      expect(composer.draftKey, key);
      expect(composer.initialDraft!['blockId'], 'draft-block-123');
    },
  );

  testWidgets('two new drafts created on the same day remain separate', (
    tester,
  ) async {
    await mount(tester, composerController: _DraftEditor());
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.common.close));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.month.retainAndLeave));
      await tester.pumpAndSettle();
    }
    final store = DailyNotesStore(db);
    await store.open();
    final saved = store.draftsWithPrefix('long-record:$topicId:');
    expect(saved.length, 2);
    expect(saved.values.map((item) => item['blockId']).toSet().length, 2);
    expect(find.text(l10n.month.pendingDrafts), findsOneWidget);
    store.dispose();
  });

  testWidgets('a damaged sibling does not block a readable append draft', (
    tester,
  ) async {
    const bad = 'long-record:$topicId:2026-11:append-corrupt:edit';
    const good = 'long-record:$topicId:2026-11:append-readable:edit';
    final store = DailyNotesStore(db);
    await store.open();
    await store.saveDraft(bad, {'schemaVersion': 99, 'body': 'unreadable'});
    await store.saveDraft(good, {
      'schemaVersion': 1,
      'blockId': 'draft-block-123',
      'body': body,
      'dayKey': '2026-11-05',
      'occurredAtMs': 1793865600000,
      'baselineBody': '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph"}]}',
      'baselineDay': '2026-11-05',
      'baselineEventMs': 1793865600000,
    });
    store.dispose();
    Future<String> bytes() async => (await db.customSelect(
      "SELECT hex(value) AS raw FROM dn_metadata WHERE key = 'draft:$bad'",
    ).getSingle()).read<String>('raw');
    final before = await bytes();
    await mount(tester, composerController: _DraftEditor());
    expect(find.text(l10n.month.draftListFailed), findsOneWidget);
    expect(find.byKey(const ValueKey(bad)), findsNothing);
    final tile = find.byKey(const ValueKey(good));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final composer = tester.widget<ModMonthComposer>(find.byType(ModMonthComposer));
    expect(composer.draftKey, good);
    expect(composer.initialDraft!['blockId'], 'draft-block-123');
    expect(tester.widget<MoodiaryEditor>(find.byType(MoodiaryEditor)).initialContent, body);
    expect(await bytes(), before);
  });

  testWidgets('an unreadable draft is reported and left in storage', (
    tester,
  ) async {
    const key = 'long-record:$topicId:2026-11:append-corrupt:edit';
    final store = DailyNotesStore(db);
    await store.open();
    await store.saveDraft(key, {'schemaVersion': 99, 'body': 'unreadable'});
    store.dispose();
    await mount(tester);
    expect(find.text(l10n.month.draftListFailed), findsOneWidget);
    final check = DailyNotesStore(db);
    await check.open();
    expect(check.draft(key)!['body'], 'unreadable');
    check.dispose();
  });

  testWidgets(
    'locates an appended record beyond the first page in a long list',
    (tester) async {
      const month = '2030-02';
      repository.extra = List.generate(
        70,
        (index) => ModStoredBlock(
          blockId: 'extra-block-$index',
          revisionId: 'extra-revision-$index',
          parentRevisionId: null,
          topicId: topicId,
          monthKey: month,
          kind: 'entry',
          dayKey: '$month-01',
          occurredAtMs: 1794038400123 + index,
          editedAtMs: 1794038400123,
          tiptapJson: body,
          deleted: false,
        ),
      );
      const appended = ModStoredBlock(
        blockId: 'appended-id-long',
        revisionId: 'appended-revision-long',
        parentRevisionId: null,
        topicId: topicId,
        monthKey: month,
        kind: 'entry',
        dayKey: '$month-05',
        occurredAtMs: 1896480000000,
        editedAtMs: 1896480000000,
        tiptapJson: '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"distant append"}]}]}',
        deleted: false,
      );
      await mount(
        tester,
        testAppend: (_, __) async {
          repository.appended = appended;
          return appended;
        },
      );
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('distant append'), findsOneWidget);
      expect(find.text(l10n.month.locateFailed), findsNothing);
    },
  );
}
