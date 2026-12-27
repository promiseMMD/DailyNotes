// The app still uses this compatibility bridge for its native widget themes.
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/dailynotes/recovery/append_request_check.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_lan_page.dart';
import 'package:moodiary_mobile/app/home/mod_lan_service.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_mobile/app/home/mod_month_updates.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _Repository implements DiaryRepository {
  final events = StreamController<DiaryEvent>.broadcast();
  final topic = Diary.create(
    title: 'Pinned topic',
    content: '',
    contentText: '',
    imageName: [],
    audioName: [],
    videoName: [],
    type: DiaryType.tiptap,
    tags: [ModDiary.topicTag, ModDiary.pinTag, '${ModDiary.rankPrefix}0'],
  );
  @override
  Stream<DiaryEvent> get diaryEvents => events.stream;
  @override
  Stream<void> get diaryArchiveChanges => const Stream<void>.empty();
  @override
  Future<Set<String>> archivedDiaryIds() async => {};
  late final records = [topic];
  @override
  Future<List<Diary>> getAllDiaries() async => records;
  @override
  Future<Diary?> getDiaryByBusinessId(String id) async =>
      records.where((diary) => diary.id == id).firstOrNull;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MoodiaryDatabase db;
  late _Repository repository;
  setUp(() {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    repository = _Repository();
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<DiaryRepository>(repository);
  });
  tearDown(() async {
    await repository.events.close();
    await db.close();
    await getIt.reset();
  });

  Future<void> mountHome(WidgetTester tester) async {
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
            af.AppFlowyEditorLocalizations.delegate,
          ],
          builder: (context, child) =>
              MaterialUiCompatibilityBridge(child: child!),
          home: const Scaffold(
            body: DiaryLongRecords(
              showAll: false,
              selecting: false,
              home: Text('Original home'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'home plus opens one protected sheet without pushing a topic page',
    (tester) async {
      await mountHome(tester);
      await tester.tap(find.byTooltip(l10n.month.append));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsOneWidget);
      expect(find.byType(ModTopicPage), findsNothing);
      expect(find.byType(ModMonthPage), findsNothing);
      await tester.tapAt(const Offset(380, 500));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.common.close));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsNothing);
      expect(find.text('Original home'), findsOneWidget);
      expect(find.byType(ModTopicPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final retry in [true, false]) {
    testWidgets(
      'DN-212 failed append exit ${retry ? "retries only the draft" : "keeps earlier draft after explicit loss confirmation"}',
      (tester) async {
        final t = l10n.month;
        final risk = l10n.dailynotes;
        Future<void> tap(Finder target) async {
          await tester.tap(target.hitTestable());
          await tester.pumpAndSettle();
        }

        await mountHome(tester);
        await tap(find.byTooltip(t.append));
        final composer = tester.widget<ModMonthComposer>(
          find.byType(ModMonthComposer),
        );
        final key = composer.draftKey!;
        final input = tester
            .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
            .editorState;
        const first = '之前保留的内容';
        const extra = '，尚未落盘';
        await input.insertText(0, first, path: [0]);
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        final previous = composer.draftStore!.draft(key)!;
        expect(modBlockText(previous['body'] as String), first);
        await db.customStatement('''
          CREATE TEMP TRIGGER fail_exit_draft BEFORE INSERT ON dn_metadata
          WHEN NEW.key LIKE 'draft:long-record:%'
          BEGIN SELECT RAISE(ABORT, 'synthetic draft failure'); END
        ''');
        await input.insertText(first.length, extra, path: [0]);
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text(risk.discardUnsavedAction), findsNothing);
        await tap(find.text(t.retainAndLeave));
        expect(find.text(t.draftSaveFailed), findsOneWidget);
        expect(composer.draftStore!.draft(key), previous);
        await tap(find.text(risk.discardUnsavedAction));
        expect(find.text(risk.discardUnsavedWarning), findsOneWidget);
        await tap(find.text(risk.cancel));
        await tap(find.text(t.keepEditing));
        expect(find.byType(ModMonthComposer), findsOneWidget);
        expect(
          DailyNotesDocumentEnvelope.plainText(input.document),
          first + extra,
        );
        expect(find.text(t.draftAutosaveFailed), findsOneWidget);
        await tap(find.byTooltip(l10n.common.close));
        expect(find.text(risk.discardUnsavedAction), findsOneWidget);
        if (retry) {
          await db.customStatement('DROP TRIGGER fail_exit_draft');
          await tap(find.text(t.retainAndLeave));
        } else {
          await tap(find.text(risk.discardUnsavedAction));
          await tap(find.text(risk.discardUnsavedConfirm));
        }
        expect(find.byType(ModMonthComposer), findsNothing);
        expect(find.text('Original home'), findsOneWidget);
        final fresh = DailyNotesStore(db);
        addTearDown(fresh.dispose);
        await fresh.open();
        final retained = fresh.draft(key)!;
        expect(retained['blockId'], previous['blockId']);
        expect(retained['attempt'], isNull);
        expect(
          modBlockText(retained['body'] as String),
          retry ? first + extra : first,
        );
        if (!retry) expect(retained, previous);
        expect(
          await ModMonthStore(db).monthKeysForTopic(repository.topic.id),
          isEmpty,
        );
      },
    );
  }

  group('DN-237 long record references', () {
    Future<void> tap(WidgetTester tester, Finder target) async {
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    af.EditorState editor(WidgetTester tester) => tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;

    Future<int> changes() async =>
        (await db.customSelect('SELECT total_changes() AS n').getSingle())
            .read<int>('n');

    Future<List<ModStoredBlock>> entries(String month) =>
        ModMonthStore(db)
            .readMonth(topicId: repository.topic.id, monthKey: month);

    final read = find.byKey(const ValueKey('long-read-committed'));

    testWidgets(
      'DN-240 draft status follows the local write without submitting',
      (tester) async {
        await mountHome(tester);
        await tap(tester, find.byTooltip(l10n.month.append));
        final input = editor(tester);
        final composer = tester.widget<ModMonthComposer>(
          find.byType(ModMonthComposer),
        );
        expect(find.byTooltip(l10n.dailynotes.unsaved), findsOneWidget);
        await input.insertText(0, '尚未提交', path: [0]);
        await tester.pump();
        expect(find.byTooltip(l10n.month.draftAutosavePending), findsOneWidget);
        await tap(tester, find.byKey(const ValueKey('long-save-status')));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is SelectableText &&
                w.data!.contains(l10n.month.draftAutosaved),
          ),
          findsOneWidget,
        );
        await tap(tester, find.text(l10n.common.close));
        expect(editor(tester), same(input));
        expect(await entries(composer.monthKey), isEmpty);
        expect(
          modBlockText(
            composer.draftStore!.draft(composer.draftKey!)!['body'] as String,
          ),
          '尚未提交',
        );
      },
    );

    testWidgets('failed autosave keeps the editor while reading this topic', (
      tester,
    ) async {
      final now = DateTime.now();
      final month = modMonthKey(now);
      final previous = DateTime(now.year, now.month - 1, 10);
      final topic = repository.topic;
      final t = l10n.month;
      const draft = '尚未提交的饮食记录';
      const addition = '，继续补充';
      const original = '本月已提交';
      final saved = await ModMonthStore(db).appendRevision(
        operationId: 'committed-operation',
        blockId: 'committed-block',
        revisionId: 'committed-revision',
        parentRevisionId: null,
        topicId: topic.id,
        monthKey: month,
        kind: 'entry',
        dayKey: modDayKey(now),
        occurredAtMs: now.millisecondsSinceEpoch,
        tiptapJson: DailyNotesDocumentEnvelope.encode(
          af.Document(
            root: af.pageNode(children: [af.paragraphNode(text: original)]),
          ),
        ),
      );
      Diary legacy(String text, DateTime time, String parent) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            id: text,
            contentText: text,
            time: time,
            tags: ['${ModDiary.entryPrefix}$parent'],
          );
      repository.records.addAll([
        legacy('上月已提交', previous, topic.id),
        legacy('别的主题', now, 'unrelated-topic'),
        legacy('已移入回收站', now, topic.id).copyWith(show: false),
      ]);
      await mountHome(tester);
      await tap(tester, find.byTooltip(t.append));
      expect(read, findsNothing);
      final input = editor(tester);
      await db.customStatement('''
        CREATE TEMP TRIGGER fail_local_draft BEFORE INSERT ON dn_metadata
        WHEN NEW.key LIKE 'draft:long-record:%'
        BEGIN SELECT RAISE(ABORT, 'synthetic draft failure'); END
      ''');
      await input.insertText(0, draft, path: [0]);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.text(t.draftAutosaveFailed), findsOneWidget);
      expect(read, findsOneWidget);
      expect(find.text(t.readCommitted), findsOneWidget);
      final before = await changes();
      await tap(tester, read);
      expect(find.text(t.committedHint), findsOneWidget);
      expect(find.text(original), findsOneWidget);
      expect(find.text('别的主题'), findsNothing);
      expect(find.text('已移入回收站'), findsNothing);
      expect(find.text(draft), findsNothing);
      expect(find.byType(af.AppFlowyEditor), findsNothing);
      expect(
        find.byType(ModMonthComposer, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text(l10n.common.save), findsNothing);
      // Losing the original topic must not keep stale text or follow a
      // namesake. Refresh can only reload the ID owned by this draft.
      repository.records[0] = topic.copyWith(id: 'unrelated-topic');
      ModMonthUpdates.publish(topic.id);
      await tester.pumpAndSettle();
      expect(find.text(t.recoveryFailed), findsOneWidget);
      expect(find.text(original), findsNothing);
      expect(find.text('别的主题'), findsNothing);
      repository.records[0] = topic;
      await tap(tester, find.text(t.refresh));
      expect(find.text(original), findsOneWidget);
      await tap(
        tester,
        find.byKey(const ValueKey('long-record-period-select')),
      );
      await tap(tester, find.text(modMonthKey(previous)));
      expect(find.text('上月已提交'), findsOneWidget);
      expect(find.text(original), findsNothing);
      await tap(tester, find.text(l10n.dailynotes.returnToNoteDraft));
      expect(await changes(), before);
      expect(editor(tester), same(input));
      expect(DailyNotesDocumentEnvelope.plainText(input.document), draft);
      expect(find.text(t.draftAutosaveFailed), findsOneWidget);
      expect((await entries(month)).single.revisionId, saved.revisionId);
      await db.customStatement('DROP TRIGGER fail_local_draft');
      await tap(tester, find.text(l10n.common.retry));
      expect(find.byTooltip(t.draftAutosaved), findsOneWidget);
      expect((await entries(month)).single.revisionId, saved.revisionId);
      await input.insertText(draft.length, addition, path: [0]);
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(FilledButton, l10n.common.save));
      final result = await entries(month);
      expect(result, hasLength(2));
      expect(
        modBlockText(
          result.singleWhere((b) => b.blockId != saved.blockId).tiptapJson,
        ),
        draft + addition,
      );
    });

    testWidgets('a readable commit does not acknowledge a pending request', (
      tester,
    ) async {
      final t = l10n.month;
      const text = '回执待确认的追加';
      await tester.runAsync(() async {
        await DiaryRepository(db).insertDiaries([repository.topic], index: .skip);
      });
      await mountHome(tester);
      await tap(tester, find.byTooltip(t.append));
      final input = editor(tester);
      final composer = tester.widget<ModMonthComposer>(
        find.byType(ModMonthComposer),
      );
      await input.insertText(0, text, path: [0]);
      await tester.pumpAndSettle();
      // Commit succeeds, but clearing the write-ahead request fails.
      await db.customStatement('''
        CREATE TEMP TRIGGER fail_cleanup BEFORE DELETE ON dn_metadata
        WHEN OLD.key LIKE 'draft:long-record:%'
        BEGIN SELECT RAISE(ABORT, 'synthetic cleanup failure'); END
      ''');
      await tap(tester, find.widgetWithText(FilledButton, l10n.common.save));
      final saved = (await entries(composer.monthKey)).single;
      expect(find.text(t.uncertain), findsOneWidget);
      final pending = composer.draftStore!.draft(composer.draftKey!)!;
      expect((pending['attempt'] as Map)['blockId'], saved.blockId);
      final before = await changes();
      await tap(tester, find.byKey(const ValueKey('long-save-status')));
      expect(
        find.text((pending['attempt'] as Map)['operationId'] as String),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(editor(tester), same(input));
      expect(find.text(t.uncertain), findsOneWidget);
      final checked = (await readAppendChecks(db)).items.single;
      expect(checked.verified, isTrue);
      expect(checked.blockId, saved.blockId);
      expect(checked.revisionId, saved.revisionId);
      expect(checked.operationId, (pending['attempt'] as Map)['operationId']);
      await tap(tester, read);
      expect(find.text(text), findsOneWidget);
      expect(find.text(t.savedLocal), findsNothing);
      expect(find.byType(af.AppFlowyEditor), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await changes(), before);
      expect(editor(tester), same(input));
      expect(composer.draftStore!.draft(composer.draftKey!), pending);
      expect(find.text(t.uncertain), findsOneWidget);
      await db.customStatement('DROP TRIGGER fail_cleanup');
      await tap(tester, find.widgetWithText(FilledButton, t.retrySame));
      expect(find.byType(ModMonthComposer), findsNothing);
      final after = (await entries(composer.monthKey)).single;
      expect(after.blockId, saved.blockId);
      expect(after.revisionId, saved.revisionId);
    });
  });

  testWidgets(
    'DN-012 manually submitted free text keeps its layout when reopened for reading',
    (tester) async {
      final topic = repository.topic;
      final store = ModMonthStore(db);
      final t = l10n.month;
      const first = '　　早餐　米粥';
      const last = '运动后加餐　苹果 🍎';
      const text = '$first\n\n$last\n';
      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      af.EditorState editor() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;
      await mountHome(tester);
      await tap(find.byTooltip(t.append));
      final composer = find.byType(ModMonthComposer);
      final month = tester.widget<ModMonthComposer>(composer).monthKey;
      Future<List<ModStoredBlock>> entries() =>
          store.readMonth(topicId: topic.id, monthKey: month);
      final input = editor();
      await input.insertText(0, first, path: [0]);
      await input.apply(
        input.transaction..insertNodes(
          [1],
          [
            af.paragraphNode(),
            af.paragraphNode(text: last),
            af.paragraphNode(),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(DailyNotesDocumentEnvelope.plainText(input.document), text);
      expect(await entries(), isEmpty);
      await tap(find.widgetWithText(FilledButton, l10n.common.save));
      final saved = (await entries()).single;
      expect(saved.topicId, topic.id);
      expect(
        DailyNotesDocumentEnvelope.plainText(
          DailyNotesDocumentEnvelope.decode(saved.tiptapJson),
        ),
        text,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.text(topic.title));
      await tap(find.widgetWithText(ListTile, modBlockText(saved.tiptapJson)));
      expect(
        tester.widget<ModMonthComposer>(composer).block!.blockId,
        saved.blockId,
      );
      expect(editor().editable, isFalse);
      expect(DailyNotesDocumentEnvelope.plainText(editor().document), text);
      await tap(find.byTooltip(l10n.common.close));

      for (final scale in [t.monthView, t.quarterView]) {
        await tap(find.byTooltip(t.readingScale));
        await tap(find.text(scale));
        final body = tester.widget<SelectableText>(find.byType(SelectableText));
        expect(body.textSpan?.toPlainText() ?? body.data, text, reason: scale);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      final unchanged = (await entries()).single;
      expect(unchanged.revisionId, saved.revisionId);
      expect(unchanged.tiptapJson, saved.tiptapJson);
    },
  );

  testWidgets(
    'DN-011/013/015 topic and day share mixed entries and legacy-only months',
    (tester) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, 3, 9);
      final older = DateTime(now.year, now.month - 1, 6, 10);
      final topic = repository.topic;
      Diary legacy(String id, String text, DateTime at, String parent) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            id: id,
            contentText: text,
            time: at,
            tags: ['${ModDiary.entryPrefix}$parent'],
          );
      const morning = 'early\nline two\nline three\nline four';
      repository.records.addAll([
        legacy('shared-id', morning, day, topic.id),
        legacy('late', 'Evening', day.add(const Duration(hours: 10)), topic.id),
        legacy('old', 'Last month', older, topic.id),
        legacy('other', 'Other topic', day, 'other-topic'),
        legacy('hidden', 'Hidden', day, topic.id).copyWith(show: false),
      ]);
      const code = 'one\ntwo\nthree\nfour\nfive';
      final document = af.Document(
        root: af.pageNode(
          children: [
            documentCodeNode(
              language: 'python',
              delta: af.Delta()..insert(code),
            ),
          ],
        ),
      );
      final raw = DailyNotesDocumentEnvelope.encode(document);
      document.dispose();
      await ModMonthStore(db).appendRevision(
        operationId: 'operation-midday',
        blockId: 'shared-id',
        revisionId: 'revision-midday',
        parentRevisionId: null,
        topicId: topic.id,
        monthKey: modMonthKey(day),
        kind: 'entry',
        dayKey: modDayKey(day),
        occurredAtMs: day.add(const Duration(hours: 3)).millisecondsSinceEpoch,
        tiptapJson: raw,
        deleted: false,
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');

      await mountHome(tester);
      tester.view.physicalSize = const Size(390, 1600);
      await tester.pumpAndSettle();
      await tap(find.text(topic.title));
      final before = await changes();
      final t = l10n.month;
      expect(find.textContaining('3 · early'), findsOneWidget);
      await tap(find.text(modDayKey(day)));
      expect(find.text(t.dayCount(count: 3)), findsOneWidget);
      final first = find.byKey(const ValueKey(('legacy', 'shared-id')));
      final native = find.byKey(const ValueKey('shared-id'));
      final last = find.byKey(const ValueKey(('legacy', 'late')));
      double top(Finder row) => tester.getTopLeft(row).dy;
      expect(top(first), lessThan(top(native)));
      expect(top(native), lessThan(top(last)));
      expect(
        find.descendant(of: first, matching: find.byType(SelectableText)),
        findsOneWidget,
      );
      expect(find.text(morning), findsOneWidget);
      expect(find.text(code, findRichText: true), findsWidgets);
      expect(find.text(l10n.diary.edit), findsOneWidget);
      expect(find.text('Hidden'), findsNothing);
      expect(find.text('Other topic'), findsNothing);
      final time = TimeOfDay.fromDateTime(day).format(tester.element(first));
      expect(find.textContaining(time), findsOneWidget);
      await tap(find.byTooltip(t.hideEntryTimes));
      expect(find.textContaining(time), findsNothing);
      await tester.enterText(find.byType(TextField), 'EVENING');
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(native, findsNothing);
      expect(last, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.byType(DropdownButton<String>));
      await tap(find.text(modMonthKey(older)).last);
      await tap(find.text(modDayKey(older)));
      expect(find.text(t.dayCount(count: 1)), findsOneWidget);
      expect(find.text('Last month'), findsOneWidget);
      expect(find.text(l10n.diary.edit), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(modDayKey(older)), findsOneWidget);
      expect(await changes(), before);
    },
  );

  testWidgets(
    'DN-011/013/014/015 home opens a continuous month with a dated index',
    (tester) async {
      final now = DateTime.now();
      final month = modMonthKey(now);
      final previous = DateTime(now.year, now.month - 1, 7, 9);
      final topic = repository.topic;
      final store = ModMonthStore(db);
      DateTime at(int day, int hour) =>
          DateTime(now.year, now.month, day, hour);
      Future<void> record(
        String id,
        String text,
        DateTime time, {
        bool summary = false,
      }) async {
        await store.appendRevision(
          operationId: 'operation-$id',
          blockId: 'month-block-$id',
          revisionId: 'revision-$id',
          parentRevisionId: null,
          topicId: topic.id,
          monthKey: month,
          kind: summary ? 'summary' : 'entry',
          dayKey: summary ? null : modDayKey(time),
          occurredAtMs: time.millisecondsSinceEpoch,
          tiptapJson: DailyNotesDocumentEnvelope.encode(
            af.Document(
              root: af.pageNode(children: [af.paragraphNode(text: text)]),
            ),
          ),
          deleted: false,
        );
      }

      await record('summary', 'Monthly review', at(1, 1), summary: true);
      await record('late', 'Evening', at(2, 19));
      await record('early', 'Morning', at(2, 8));
      for (var i = 0; i < 51; i++) {
        await record(
          'middle-$i',
          'Middle $i',
          at(3, 8).add(Duration(minutes: i)),
        );
      }
      await record('last', 'Final entry', at(27, 15));
      Diary legacy(String title, DateTime time, String parent) =>
          Diary.empty(type: DiaryType.tiptap).copyWith(
            id: title,
            contentText: title,
            time: time,
            tags: ['${ModDiary.entryPrefix}$parent'],
          );
      repository.records.addAll([
        legacy('Noon', at(2, 12), topic.id),
        legacy('Older month', previous, topic.id),
        legacy('Unrelated', at(2, 10), 'another-topic'),
        legacy('Trashed', at(2, 11), topic.id).copyWith(show: false),
      ]);

      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<int> changes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');

      await mountHome(tester);
      await tap(find.text(topic.title));
      final before = await changes();
      final t = l10n.month;
      await tap(find.byTooltip(t.readingScale));
      final menuItem = find.byKey(const ValueKey('long-record-month-reader'));
      expect(menuItem, findsOneWidget);
      expect(find.text(t.monthView), findsOneWidget);
      await tap(menuItem);
      expect(find.text('Monthly review'), findsOneWidget);
      expect(find.text('$month-01'), findsNothing);
      expect(find.text('$month-02'), findsOneWidget);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Morning'), lessThan(top('Noon')));
      expect(top('Noon'), lessThan(top('Evening')));
      expect(find.text('Trashed'), findsNothing);
      expect(find.text('Unrelated'), findsNothing);
      expect(find.text(l10n.diary.edit), findsNothing);
      expect(find.text(l10n.common.delete), findsNothing);
      expect(find.byType(ModMonthComposer), findsNothing);
      final clock = TimeOfDay.fromDateTime(at(2, 12))
          .format(tester.element(find.text('Noon')));
      expect(find.text(clock), findsOneWidget);
      await tap(find.byTooltip(t.hideEntryTimes));
      expect(find.text(clock), findsNothing);
      expect(find.text('$month-02'), findsOneWidget);
      expect(find.text('Noon'), findsOneWidget);

      final index = find.byKey(const ValueKey('long-record-day-index'));
      await tap(index);
      await tap(find.text('$month-27').hitTestable());
      expect(find.text('Final entry').hitTestable(), findsOneWidget);
      await tap(find.byTooltip(t.showEntryTimes));
      expect(find.text('Final entry').hitTestable(), findsOneWidget);
      await tester.drag(find.text('Final entry'), const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(find.text('Middle 50').hitTestable(), findsOneWidget);
      await tap(index);
      await tap(find.text('$month-02').hitTestable());
      expect(find.text('Morning').hitTestable(), findsOneWidget);

      await tap(find.byKey(const ValueKey('long-record-period-select')));
      await tap(find.text(modMonthKey(previous)).hitTestable());
      expect(find.text('Older month'), findsOneWidget);
      expect(find.text('Morning'), findsNothing);
      expect(find.text('Monthly review'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<ModMonthPage>(find.byType(ModMonthPage)).topicId,
        topic.id,
      );
      expect(find.text(month), findsOneWidget);
      expect(await changes(), before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DN-239 home append opens the saved month at the exact new entry',
    (tester) async {
      final now = DateTime.now();
      final previous = DateTime(now.year, now.month - 1);
      final month = modMonthKey(previous);
      final store = ModMonthStore(db);
      final topicId = repository.topic.id;
      const text = '水温记录';
      // The first entry has identical text. The new one is beyond page one.
      for (var i = 0; i < 51; i++) {
        await store.appendRevision(
          operationId: 'earlier-operation-$i',
          blockId: 'earlier-block-$i',
          revisionId: 'earlier-revision-$i',
          parentRevisionId: null,
          topicId: topicId,
          monthKey: month,
          kind: 'entry',
          dayKey: '$month-01',
          occurredAtMs: previous.millisecondsSinceEpoch + i,
          tiptapJson:
              '{"type":"doc","attrs":{"v":2},"content":['
              '{"type":"paragraph","content":['
              '{"type":"text","text":"${i == 0 ? text : 'entry $i'}"}]}]}',
          deleted: false,
        );
      }
      await mountHome(tester);
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip(l10n.month.append));
      await tap(find.text(modDayKey(now)));
      final dialog = find.byType(DatePickerDialog);
      final labels = MaterialLocalizations.of(tester.element(dialog));
      await tap(find.byTooltip(labels.previousMonthTooltip));
      await tap(find.descendant(of: dialog, matching: find.text('12')));
      await tap(
        find.descendant(of: dialog, matching: find.text(labels.okButtonLabel)),
      );
      final editor = tester.widget<af.AppFlowyEditor>(
        find.byType(af.AppFlowyEditor),
      );
      await editor.editorState.insertText(0, text, path: [0]);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, l10n.common.save));

      final rows = await store.readMonth(topicId: topicId, monthKey: month);
      expect(rows, hasLength(52));
      final saved = rows.singleWhere((row) => row.dayKey == '$month-12');
      expect(modBlockText(saved.tiptapJson), text);
      expect(find.byType(ModMonthComposer), findsNothing);
      expect(
        find.byType(ModMonthPage),
        findsOneWidget,
        reason: 'A confirmed home append must open the original topic.',
      );
      expect(
        tester.widget<ModMonthPage>(find.byType(ModMonthPage)).topicId,
        topicId,
      );
      expect(find.text(month), findsOneWidget);
      expect(find.text(l10n.month.locateFailed), findsNothing);
      await tap(find.text(text).hitTestable());
      final opened = tester.widget<ModMonthComposer>(
        find.byType(ModMonthComposer),
      );
      expect(opened.block?.blockId, saved.blockId);
      expect(opened.block?.revisionId, saved.revisionId);
      await tap(find.byTooltip(l10n.common.close));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Original home'), findsOneWidget);
      expect(
        await store.readMonth(topicId: topicId, monthKey: month),
        hasLength(52),
      );
    },
  );

  for (final kind in ['entry', 'summary']) {
    testWidgets('DN-266 opens only the saved revisions of the current $kind', (
      tester,
    ) async {
      final now = DateTime.now();
      final month = modMonthKey(now);
      final topic = repository.topic;
      final store = ModMonthStore(db);
      Future<ModStoredBlock> save(String type, String id, {String? parent}) =>
          store.appendRevision(
            operationId: 'operation-$id',
            blockId: 'block-$type',
            revisionId: 'revision-$id',
            parentRevisionId: parent,
            topicId: topic.id,
            monthKey: month,
            kind: type,
            dayKey: type == 'entry' ? modDayKey(now) : null,
            occurredAtMs: now.millisecondsSinceEpoch,
            tiptapJson: DailyNotesDocumentEnvelope.encode(
              af.Document(
                root: af.pageNode(
                  children: [
                    af.paragraphNode(text: id),
                    if (id == 'original')
                      documentToggleNode(
                        collapsed: true,
                        delta: af.Delta()..insert('原版细节'),
                        children: [
                          af.todoListNode(checked: true, text: '已检查'),
                          documentCodeNode(
                            language: 'python',
                            delta: af.Delta()..insert('  print("$kind")\n'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
      final first = await save(kind, 'original');
      final current = await save(kind, 'updated', parent: first.revisionId);
      final other = await save(kind == 'entry' ? 'summary' : 'entry', 'other');
      Future<int> writes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target.hitTestable());
        await tester.pumpAndSettle();
      }

      await mountHome(tester);
      await tap(find.text(topic.title));
      if (kind == 'entry') {
        await tap(find.widgetWithText(ListTile, 'updated'));
      } else {
        final tile = find.byKey(ValueKey('summary-$month'));
        await tap(
          find.descendant(of: tile, matching: find.text(l10n.month.summary)),
        );
        await tap(
          find.descendant(of: tile, matching: find.text(l10n.diary.edit)),
        );
      }
      final editor = find.byType(af.AppFlowyEditor);
      final original = tester.widget<af.AppFlowyEditor>(editor).editorState;
      expect(original.editable, isFalse);
      await tap(find.byKey(const ValueKey('long-save-status')));
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.data!.contains(current.revisionId),
        ),
        findsOneWidget,
      );
      await tap(find.text(l10n.common.close));
      expect(
        tester.widget<af.AppFlowyEditor>(editor).editorState,
        same(original),
      );
      expect(original.editable, isFalse);
      final editing = kind == 'entry';
      if (editing) {
        await tap(find.byTooltip(l10n.dailynotes.unlockEditing));
        await original.insertText('updated'.length, ' draft', path: [0]);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }
      final before = await writes();
      await tap(find.byKey(const ValueKey('long-document-more')));
      final history = find.text(l10n.month.revisionHistory);
      expect(history, findsOneWidget);
      await tap(history);
      expect(find.text(l10n.month.revisionBlockTitle), findsOneWidget);
      expect(find.byKey(ValueKey(current.revisionId)), findsOneWidget);
      expect(find.byKey(ValueKey(other.revisionId)), findsNothing);
      await tap(find.byKey(ValueKey(first.revisionId)));
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.data == 'original',
        ),
        findsOneWidget,
      );
      expect(find.byType(af.AppFlowyEditor), findsNothing);
      expect(find.text('Python'), findsNothing);
      await tap(find.byTooltip(l10n.dailynotes.toggleExpand));
      expect(find.text('Python'), findsOneWidget);
      final parts = tester.widgetList<SelectableText>(find.byType(SelectableText))
          .map((w) => w.textSpan?.toPlainText() ?? w.data).toList();
      expect(parts, contains('  [x] 已检查'));
      expect(parts, contains('  print("$kind")\n'));
      expect(parts, isNot(contains('updated')));
      expect(find.byType(Checkbox), findsNothing);
      await tap(find.byTooltip(l10n.dailynotes.toggleCollapse));
      expect(find.text('Python'), findsNothing);
      for (var i = 0; i < 2; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<af.AppFlowyEditor>(editor).editorState,
        same(original),
      );
      expect(original.editable, editing);
      expect(
        DailyNotesDocumentEnvelope.plainText(original.document),
        editing ? 'updated draft' : 'updated',
      );
      expect(await writes(), before);
    });
  }

  testWidgets(
    'DN-197 leaving a reopened long record preserves unsubmitted edits',
    (tester) async {
      final now = DateTime.now();
      final month = modMonthKey(now);
      final topicId = repository.topic.id;
      final store = ModMonthStore(db);
      const original = '日常观察';
      const extra = '，补充内容';
      final saved = await store.appendRevision(
        operationId: 'original-operation',
        blockId: 'original-block',
        revisionId: 'original-revision',
        parentRevisionId: null,
        topicId: topicId,
        monthKey: month,
        kind: 'entry',
        dayKey: modDayKey(now),
        occurredAtMs: now.millisecondsSinceEpoch,
        tiptapJson: DailyNotesDocumentEnvelope.encode(
          af.Document(
            root: af.pageNode(children: [af.paragraphNode(text: original)]),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<Map<String, Object?>?> readDraft(String key) async {
        final drafts = DailyNotesStore(db);
        try {
          await drafts.open();
          return drafts.draft(key);
        } finally {
          drafts.dispose();
        }
      }

      Future<ModStoredBlock> head() async =>
          (await store.readMonth(topicId: topicId, monthKey: month)).single;
      af.EditorState editor() => tester
          .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
          .editorState;

      await mountHome(tester);
      await tap(find.text(repository.topic.title));
      await tap(find.text(original));
      final key = tester
          .widget<ModMonthComposer>(find.byType(ModMonthComposer))
          .draftKey!;
      final unlock = find.byTooltip(l10n.dailynotes.unlockEditing);
      await tap(unlock);
      await editor().insertText(original.length, extra, path: [0]);
      await tester.pumpAndSettle();
      await tap(find.byTooltip(l10n.common.close));
      await tap(find.text(l10n.month.retainAndLeave));
      final retained = (await readDraft(key))!;
      expect(modBlockText(retained['body'] as String), original + extra);
      expect(retained['parentRevisionId'], saved.revisionId);

      await tap(find.text(original));
      expect(unlock, findsOneWidget);
      expect(
        DailyNotesDocumentEnvelope.plainText(editor().document),
        original + extra,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await readDraft(key), retained);
      expect(find.text(l10n.month.retainDraftMessage), findsOneWidget);
      await tap(find.text(l10n.month.retainAndLeave));
      expect(await readDraft(key), retained);
      final unchanged = await head();
      expect(unchanged.revisionId, saved.revisionId);
      expect(unchanged.tiptapJson, saved.tiptapJson);

      await tap(find.text(original));
      await tap(unlock);
      await tap(find.widgetWithText(FilledButton, l10n.common.save));
      final updated = await head();
      expect(updated.blockId, saved.blockId);
      expect(updated.parentRevisionId, saved.revisionId);
      expect(updated.tiptapJson, retained['body']);
      expect(await readDraft(key), isNull);
      await tap(find.text(original + extra));
      await tap(find.byTooltip(l10n.common.close));
      expect(find.byType(ModMonthPage), findsOneWidget);
      expect(find.byType(ModMonthComposer), findsNothing);
    },
  );

  testWidgets('LAN shortcut describes paired editing and leaves service off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 760);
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
          builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
          home: const ModHubPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final shortcut = find.text('局域网 Web 工作台');
    expect(shortcut, findsOneWidget);
    expect(find.text('局域网 Web 工作台 · W1'), findsNothing);
    expect(find.text('仅在可信 Wi-Fi 使用 · 配对后可编辑简单文本日记'), findsOneWidget);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byType(ModLanWebPage), findsOneWidget);
    expect(find.text(l10n.dailynotesNavigation.lanIdle), findsOneWidget);
    expect(find.text(l10n.dailynotesNavigation.lanAddressMissing), findsOneWidget);
    expect(find.text(l10n.dailynotesNavigation.lanAddressManual), findsNothing);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(ModLanServer.instance.isRunning, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('long record sorting also changes the home preview', (
    tester,
  ) async {
    final baseline = DateTime.utc(2026, 1);
    repository.records
      ..clear()
      ..addAll([
        for (var i = 0; i < 4; i++)
          repository.topic.copyWith(
            id: 'topic-$i',
            title: 'Record $i',
            time: baseline.add(Duration(days: i)),
            tags: [ModDiary.topicTag],
          ),
        repository.topic.copyWith(
          id: 'ordinary',
          title: 'Ordinary pin',
          tags: [ModDiary.pinTag],
        ),
        repository.topic.copyWith(
          id: 'hidden',
          title: 'Deleted topic',
          show: false,
        ),
      ]);
    Future<void> show({required bool all}) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: .light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
            home: Scaffold(
              body: DiaryLongRecords(
                showAll: all,
                selecting: false,
                home: const Text('Ordinary diary feed'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> pickOrder(String title) async {
      await tester.tap(find.byTooltip(l10n.diary.sortTitle));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text(title),
          matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(all: false);
    expect(find.text('Record 0'), findsNothing);
    expect(find.text('Record 3'), findsOneWidget);
    expect(find.text('Ordinary diary feed'), findsOneWidget);
    expect(find.text('Ordinary pin'), findsNothing);
    expect(find.text('Deleted topic'), findsNothing);
    await show(all: true);
    expect(find.text('Record 0'), findsOneWidget);
    expect(find.text('Record 3'), findsOneWidget);
    expect(find.text('Ordinary diary feed'), findsNothing);
    await pickOrder(l10n.dailynotes.diaryLongRecordSortTitle);
    await show(all: false);
    expect(find.text('Record 0'), findsOneWidget);
    expect(find.text('Record 3'), findsNothing);

    // Dates are deliberately out of submission order.
    const month = '2026-11';
    const body =
        '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph",'
        '"content":[{"type":"text","text":"Submitted"}]}]}';
    var clock = DateTime.utc(2026, 12, 1);
    final monthStore = ModMonthStore(db, clock: () => clock);
    final native = ModNativeMonthRepository(
      store: monthStore,
      diaries: repository,
      onCommitted: ModMonthUpdates.publish,
    );
    Future<ModStoredBlock> append(
      int record, {
      required int day,
      String kind = 'entry',
    }) => native.commit(
      ModMonthMutation(
        operationId: 'submit-operation-$record',
        revisionId: 'submit-revision-$record',
        blockId: 'submitted-block-$record',
        topicId: 'topic-$record',
        monthKey: month,
        kind: kind,
        dayKey: kind == 'entry'
            ? '$month-${day.toString().padLeft(2, '0')}'
            : null,
        parentRevisionId: null,
        occurredAtMs: DateTime.utc(2026, 11, day).millisecondsSinceEpoch,
        tiptapJson: body,
      ),
    );
    void expectOrder(List<int> records) {
      var previous = -1.0;
      for (final id in records) {
        final top = tester.getTopLeft(find.text('Record $id')).dy;
        expect(top, greaterThan(previous));
        previous = top;
      }
    }

    await tester.runAsync(() async {
      final first = await append(0, day: 20);
      clock = DateTime.utc(2026, 12, 2);
      final second = await append(1, day: 2);
      clock = DateTime.utc(2026, 12, 3);
      await append(2, day: 28, kind: 'summary');
      final drafts = DailyNotesStore(db);
      await drafts.open();
      await drafts.saveDraft('long-record:topic-2:$month:append-test:edit', {
        'body': body,
        'dayKey': '$month-29',
      });
      drafts.dispose();
      await show(all: true);
      await pickOrder(l10n.dailynotes.diaryLongRecordSortRecentAppend);
      expectOrder([1, 0, 3, 2]);
      await show(all: false);
      expectOrder([1, 0, 3]);
      expect(find.text('Record 2'), findsNothing);

      clock = DateTime.utc(2026, 12, 4);
      final edited = await native.commit(
        ModMonthMutation.fromBlock(
          first,
          operationId: 'edit-operation-0',
          revisionId: 'edit-revision-0',
          deleted: false,
        ),
      );
      await native.commit(
        ModMonthMutation.fromBlock(
          edited,
          operationId: 'trash-operation-0',
          revisionId: 'trash-revision-0',
          deleted: true,
        ),
      );
      expect(await monthStore.latestAppendCommitTimes(), {
        'topic-0': first.editedAtMs,
        'topic-1': second.editedAtMs,
      });
      final third = await append(3, day: 1);
      expect(
        (await monthStore.latestAppendCommitTimes())['topic-3'],
        third.editedAtMs,
      );
      await tester.pumpAndSettle();
      expectOrder([3, 1, 0]);
    });
  });
}
