import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_recovery_view.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _DeferredRecoveryRepository extends ModNativeMonthRepository {
  _DeferredRecoveryRepository(ModMonthStore store, DiaryRepository diaries)
    : super(store: store, diaries: diaries);

  final waiting = Completer<List<ModStoredBlock>>();

  @override
  Future<ModNativeMonthSnapshot> load(String topicId, String monthKey) async =>
      throw StateError('unavailable');

  @override
  Future<List<ModStoredBlock>> readRecoveryMonth(
    String topicId,
    String monthKey,
  ) => waiting.future;
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  Map<String, dynamic> nativeDocument({int tables = 1}) {
    final nodes = <af.Node>[];
    for (var index = 0; index < tables; index++) {
      final table = createDocumentSimpleTable();
      table.updateAttributes({DocumentSimpleTableKeys.headerRow: true});
      table.children[0].children[0].children.single.updateAttributes({
        af.blockComponentDelta: (af.Delta()..insert('可恢复表格$index')).toJson(),
      });
      table.children[1].children[1].children.single.updateAttributes({
        af.blockComponentDelta: (af.Delta()..insert('原文😀')).toJson(),
      });
      nodes.add(table);
    }
    nodes.add(af.Node(type: 'future-block', attributes: {'secret': '保留原始内容'}));
    final document = af.Document(root: af.pageNode(children: nodes));
    final value =
        jsonDecode(jsonEncode(document.toJson())) as Map<String, dynamic>;
    document.dispose();
    return value;
  }

  String envelope(Map<String, dynamic> native, {Object version = 1}) =>
      jsonEncode({
        'type': 'doc',
        'attrs': {
          'v': 2,
          DailyNotesDocumentEnvelope.nativeKey: {
            'version': version,
            'document': native,
          },
        },
        // The preview reads native data only and never treats this projection
        // as evidence that the document can safely be edited or saved.
        'content': <Object>[],
      });

  Widget app(Widget home) => TranslationProvider(
    child: MaterialApp(
      theme: buildMuiTheme(brightness: Brightness.light),
      localizationsDelegates: const [
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      // ignore: deprecated_member_use
      builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
      home: home,
    ),
  );

  test('reads bounded tables without accepting the document for editing', () {
    final native = nativeDocument(tables: 4);
    final raw = jsonEncode(native);
    final note = readRecoverableSimpleTables(
      raw,
      format: DocumentRecoveryFormat.native,
    );
    expect(note, hasLength(3));
    expect(note.first.cells.first.first, '可恢复表格0');
    expect(note.first.headerRow, isTrue);
    expect(jsonEncode(native), raw);
    expect(
      readRecoverableSimpleTables(
        envelope(native),
        format: DocumentRecoveryFormat.envelope,
      ).first.cells.last.last,
      '原文😀',
    );
    expect(
      readRecoverableSimpleTables(raw, format: DocumentRecoveryFormat.unknown),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(raw, format: DocumentRecoveryFormat.envelope),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(
        envelope(native, version: 2),
        format: DocumentRecoveryFormat.envelope,
      ),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(
        envelope(native, version: 1.0),
        format: DocumentRecoveryFormat.envelope,
      ),
      isEmpty,
    );
  });

  test('rejects unknown table contents and resource-intensive inputs', () {
    final styled = nativeDocument();
    final table = (styled['document']['children'] as List).first as Map;
    table['children'][0]['children'][0]['children'][0]['data']['delta'][0]['attributes'] =
        {'bold': true};
    expect(
      readRecoverableSimpleTables(
        jsonEncode(styled),
        format: DocumentRecoveryFormat.native,
      ),
      isEmpty,
    );
    final oversized = createDocumentSimpleTable(rows: 21, columns: 20);
    final document = af.Document(root: af.pageNode(children: [oversized]));
    final oversizedRaw = jsonEncode(document.toJson());
    document.dispose();
    expect(
      readRecoverableSimpleTables(
        oversizedRaw,
        format: DocumentRecoveryFormat.native,
      ),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(
        'a' * (DailyNotesDocumentEnvelope.maxBytes + 1),
        format: DocumentRecoveryFormat.native,
      ),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(
        '${'[' * 70}0${']' * 70}',
        format: DocumentRecoveryFormat.native,
      ),
      isEmpty,
    );
    expect(
      readRecoverableSimpleTables(
        '{"document":',
        format: DocumentRecoveryFormat.native,
      ),
      isEmpty,
    );
    // Brackets and escaped quotes in strings must not affect the depth check.
    final escaped = nativeDocument();
    final root = escaped['document'] as Map;
    root['data'] = {'description': r'[[[[{"escaped": true}]]]]'};
    expect(
      readRecoverableSimpleTables(
        jsonEncode(escaped),
        format: DocumentRecoveryFormat.native,
      ),
      hasLength(1),
    );
  });

  testWidgets(
    'recovery shows a partial read-only preview and copies raw JSON',
    (tester) async {
      final raw = jsonEncode(nativeDocument());
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        app(
          Scaffold(
            body: UnsupportedDocumentRecoveryView(
              raw: raw,
              format: DocumentRecoveryFormat.native,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('可恢复表格0'), findsOneWidget);
      expect(find.text('原文😀'), findsOneWidget);
      expect(find.textContaining('其他正文、格式和附件可能未显示'), findsOneWidget);
      expect(find.byType(af.AppFlowyEditor), findsNothing);
      await tester.tap(find.byKey(const ValueKey('recovery-copy-original')));
      await tester.pumpAndSettle();
      expect(copied, raw);
      expect(find.text('已复制到剪贴板'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a clipboard error is shown without losing the source', (
    tester,
  ) async {
    final raw = jsonEncode(nativeDocument());
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard-unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: UnsupportedDocumentRecoveryView(
            raw: raw,
            format: DocumentRecoveryFormat.native,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('recovery-copy-original')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.editorCopyFailed), findsOneWidget);
    expect(find.text('可恢复表格0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing the document cannot leave an old preview visible', (
    tester,
  ) async {
    final first = jsonEncode(nativeDocument());
    final second = jsonEncode(nativeDocument(tables: 0));
    Widget recovery(String raw) => app(
      Scaffold(
        body: UnsupportedDocumentRecoveryView(
          raw: raw,
          format: DocumentRecoveryFormat.native,
        ),
      ),
    );
    await tester.pumpWidget(recovery(first));
    expect(find.text('可恢复表格0'), findsOneWidget);
    await tester.pumpWidget(recovery(second));
    expect(find.text('可恢复表格0'), findsNothing);
    expect(
      find.byKey(const ValueKey('recovery-copy-original')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('recovery tables remain scrollable on a short phone screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      app(
        Scaffold(
          body: UnsupportedDocumentRecoveryView(
            raw: jsonEncode(nativeDocument(tables: 3)),
            format: DocumentRecoveryFormat.native,
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('可恢复表格2'));
    await tester.pumpAndSettle();
    final horizontal = find
        .byKey(const ValueKey('simple-table-preview-scroll'))
        .last;
    await tester.drag(horizontal, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(find.text('可恢复表格2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unsupported note recovery never creates a write', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var store = DailyNotesStore(db);
    await store.open();
    final raw = jsonEncode(nativeDocument());
    final initialDocument = af.Document(
      root: af.pageNode(children: [af.paragraphNode(text: '旧正文')]),
    );
    final initial = await store.saveRichNote(
      title: '测试笔记',
      plainText: '旧正文',
      documentJson: jsonEncode(initialDocument.toJson()),
      documentVersion: 1,
    );
    initialDocument.dispose();
    final stored = await db
        .customSelect(
          'SELECT revision, payload FROM dn_records WHERE id = ?',
          variables: [Variable.withString(initial.id)],
        )
        .getSingle();
    final payload = jsonDecode(stored.read<String>('payload')) as Map;
    payload['documentJson'] = raw;
    final importedPayload = jsonEncode(payload);
    await db.customStatement('UPDATE dn_records SET payload = ? WHERE id = ?', [
      importedPayload,
      initial.id,
    ]);
    store.dispose();
    store = DailyNotesStore(db);
    await store.open();
    final note = store.notes.single;
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    expect(find.text('可恢复表格0'), findsOneWidget);
    expect(find.byType(af.AppFlowyEditor), findsNothing);
    expect(store.pendingOperationCount, pending);
    expect(note.documentJson, raw);
    final after = await db
        .customSelect(
          'SELECT revision, payload FROM dn_records WHERE id = ?',
          variables: [Variable.withString(initial.id)],
        )
        .getSingle();
    expect(after.read<int>('revision'), stored.read<int>('revision'));
    expect(after.read<String>('payload'), importedPayload);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    await db.close();
  });

  testWidgets('unsupported diary recovery leaves the saved diary untouched', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = DiaryRepository(db);
    final raw = envelope(nativeDocument());
    final diary = Diary.create(
      title: '测试日记',
      content: raw,
      contentText: 'cached preview',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [],
      type: DiaryType.tiptap,
    );
    await repository.insertADiary(diary);
    final before = (await repository.getDiaryByBusinessId(diary.id))!;
    await tester.pumpWidget(
      app(RichDiaryPage(repository: repository, diary: before)),
    );
    await tester.pumpAndSettle();
    expect(find.text('可恢复表格0'), findsOneWidget);
    expect(find.byType(af.AppFlowyEditor), findsNothing);
    expect((await repository.getDiaryByBusinessId(diary.id))!.content, raw);
    await tester.pumpWidget(const SizedBox());
    await db.close();
  });

  testWidgets('unsupported long-record draft offers its original JSON', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final drafts = DailyNotesStore(db);
    await drafts.open();
    final diaries = DiaryRepository(db);
    final topic = Diary.create(
      title: '长期记录',
      content: '',
      contentText: '',
      imageName: [],
      audioName: [],
      videoName: [],
      tags: [ModDiary.topicTag],
      type: DiaryType.tiptap,
    );
    await diaries.insertADiary(topic);
    final repository = ModNativeMonthRepository(
      store: ModMonthStore(db),
      diaries: diaries,
    );
    final raw = envelope(nativeDocument());
    final now = DateTime.now();
    final month = modMonthKey(now);
    final day = modDayKey(now);
    final draftKey = 'long-record:${topic.id}:$month:append-recovery-1234:edit';
    final draft = <String, Object?>{
      'schemaVersion': 1,
      'blockId': 'recovery-draft-block',
      'body': raw,
      'occurredAtMs': now.millisecondsSinceEpoch,
      'dayKey': day,
      'baselineBody': '{"type":"doc","attrs":{"v":2},"content":[]}',
      'baselineDay': day,
      'baselineEventMs': now.millisecondsSinceEpoch,
    };
    await drafts.saveDraft(draftKey, draft);
    expect(
      (await loadModAppendDrafts(repository, topic.id)).single.key,
      draftKey,
    );
    await tester.pumpWidget(
      app(
        ModMonthPage(
          repository: repository,
          topicId: topic.id,
          openLegacy: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(draftKey)));
    await tester.pumpAndSettle();
    expect(find.text('可恢复表格0'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('recovery-copy-original')),
      findsOneWidget,
    );
    expect(find.byType(af.AppFlowyEditor), findsNothing);
    expect(drafts.draft(draftKey)!['body'], raw);
    await tester.pumpWidget(const SizedBox());
    expect(drafts.draft(draftKey)!['body'], raw);
    drafts.dispose();
    await db.close();
  });

  testWidgets(
    'an unsupported saved long record is recoverable from its month',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      final topic = Diary.create(
        title: '长期记录',
        content: '',
        contentText: '',
        imageName: [],
        audioName: [],
        videoName: [],
        tags: [ModDiary.topicTag],
        type: DiaryType.tiptap,
      );
      await diaries.insertADiary(topic);
      final repository = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: diaries,
      );
      final original = af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: '旧正文')]),
      );
      final saved = await repository.commit(
        ModMonthMutation(
          operationId: 'recovery-operation-1',
          revisionId: 'recovery-revision-1',
          blockId: 'recovery-block-1',
          topicId: topic.id,
          monthKey: '2026-11',
          kind: 'entry',
          parentRevisionId: null,
          dayKey: '2026-11-17',
          occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
          tiptapJson: DailyNotesDocumentEnvelope.encode(original),
        ),
      );
      original.dispose();
      final raw = envelope(nativeDocument());
      await db.customStatement(
        'UPDATE mod_month_revisions SET body_json = ? WHERE revision_id = ?',
        [raw, saved.revisionId],
      );
      await expectLater(repository.load(topic.id, '2026-11'), throwsException);
      await tester.pumpWidget(
        app(
          ModMonthPage(
            topicId: topic.id,
            repository: repository,
            dayKey: '2026-11-17',
            openLegacy: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.month.readOnly), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('month-recovery-open')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.month.recoveryNotice), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('month-recovery-item-1')));
      await tester.pumpAndSettle();
      expect(find.text('可恢复表格0'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recovery-copy-original')),
        findsOneWidget,
      );
      final stored = await db
          .customSelect(
            'SELECT body_json FROM mod_month_revisions WHERE revision_id = ?',
            variables: [Variable.withString(saved.revisionId)],
          )
          .getSingle();
      expect(stored.read<String>('body_json'), raw);
      final heads = await repository.readRecoveryMonth(topic.id, '2026-11');
      expect(heads.single.revisionId, saved.revisionId);
      expect(heads.single.tiptapJson, raw);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await db.close();
    },
  );

  testWidgets('a delayed recovery cannot open over another page', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final repository = _DeferredRecoveryRepository(
      ModMonthStore(db),
      DiaryRepository(db),
    );
    await tester.pumpWidget(
      app(
        ModMonthPage(
          topicId: 'topic_123456',
          repository: repository,
          dayKey: '2026-11-17',
          openLegacy: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('month-recovery-open'));
    await tester.tap(button);
    await tester.pump();
    final navigator = Navigator.of(tester.element(button));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('其他页面'))),
      ),
    );
    await tester.pumpAndSettle();
    repository.waiting.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('其他页面'), findsOneWidget);
    expect(find.textContaining(l10n.month.recoveryTitle), findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(button).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await db.close();
  });

  test(
    'recovery refuses mismatched or multiple heads and unavailable topics',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final diaries = DiaryRepository(db);
      final topic = Diary.create(
        title: '长期记录',
        content: '',
        contentText: '',
        imageName: [],
        audioName: [],
        videoName: [],
        tags: [ModDiary.topicTag],
        type: DiaryType.tiptap,
      );
      await diaries.insertADiary(topic);
      final repository = ModNativeMonthRepository(
        store: ModMonthStore(db),
        diaries: diaries,
      );
      final document = af.Document(
        root: af.pageNode(children: [af.paragraphNode(text: '正文')]),
      );
      final raw = DailyNotesDocumentEnvelope.encode(document);
      document.dispose();
      for (final id in ['one', 'two']) {
        await repository.commit(
          ModMonthMutation(
            operationId: 'operation-$id-1234',
            revisionId: 'revision-$id-1234',
            blockId: 'block-$id-1234',
            topicId: topic.id,
            monthKey: '2026-11',
            kind: 'entry',
            parentRevisionId: null,
            dayKey: '2026-11-17',
            occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
            tiptapJson: raw,
          ),
        );
      }
      await db.customStatement(
        'UPDATE mod_month_heads SET revision_id = ? WHERE block_id = ?',
        ['revision-two-1234', 'block-one-1234'],
      );
      await expectLater(
        repository.readRecoveryMonth(topic.id, '2026-11'),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'invalid_recovery_head',
          ),
        ),
      );
      await db.customStatement(
        'UPDATE mod_month_heads SET revision_id = ? WHERE block_id = ?',
        ['revision-one-1234', 'block-one-1234'],
      );
      await repository.commit(
        ModMonthMutation(
          operationId: 'operation-one-next',
          revisionId: 'revision-one-next',
          blockId: 'block-one-1234',
          topicId: topic.id,
          monthKey: '2026-11',
          kind: 'entry',
          parentRevisionId: 'revision-one-1234',
          dayKey: '2026-11-17',
          occurredAtMs: DateTime(2026, 11, 17).millisecondsSinceEpoch,
          tiptapJson: raw,
        ),
      );
      await db.customStatement(
        'INSERT INTO mod_month_heads (block_id, revision_id) VALUES (?, ?)',
        ['block-one-1234', 'revision-one-1234'],
      );
      await expectLater(
        repository.readRecoveryMonth(topic.id, '2026-11'),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'block_has_multiple_heads',
          ),
        ),
      );
      await diaries.updateADiary(
        newDiary: topic.copyWith(tags: []),
        index: IndexMode.skip,
      );
      await expectLater(
        repository.readRecoveryMonth(topic.id, '2026-11'),
        throwsA(
          isA<ModMonthStoreException>().having(
            (error) => error.code,
            'code',
            'topic_not_available',
          ),
        ),
      );
      await db.close();
    },
  );
}
