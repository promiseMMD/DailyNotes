import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/home/mod_lan_month_http.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';

const topicId = 'aac26e25-4a1d-4b4c-b256-9b0c347d36e2';
const month = '2026-11';
String body(String text) => jsonEncode({'type':'doc','attrs':{'v':2},'content':[
  {'type':'paragraph','content':[{'type':'text','text':text,'marks':[{'type':'bold'}]}]}]});

void main() {
  setUpAll(() => getIt.registerSingleton<IKVStorage>(MemoryKVStorage()));
  tearDownAll(getIt.reset);
  late MoodiaryDatabase db;
  late DiaryRepository diaries;
  late ModNativeMonthRepository native;
  late Diary topic;
  late List<String> notifications;
  var counter = 0;

  ModMonthMutation operation({ModStoredBlock? base, String? text,
    String date = '2026-11-07', bool deleted = false, bool summary = false}) {
    final id = ++counter;
    return ModMonthMutation(operationId: 'native-op-$id', revisionId: 'native-rev-$id',
      blockId: base?.blockId ?? 'native-block-$id', topicId: topicId,
      monthKey: date.substring(0,7), kind: base?.kind ?? (summary ? 'summary' : 'entry'),
      parentRevisionId: base?.revisionId,
      dayKey: summary || base?.kind == 'summary' ? null : date,
      occurredAtMs: base?.occurredAtMs ?? 1794038400123,
      tiptapJson: text == null && base != null ? base.tiptapJson : body(text ?? '中文记录'),
      deleted: deleted);
  }

  setUp(() async {
    counter = 0;
    notifications = [];
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory(
      setup: (sqlite) => sqlite.execute('PRAGMA foreign_keys = ON')));
    diaries = DiaryRepository(db);
    topic = Diary.create(title: '工作记录', content: body('主题'), contentText: '主题',
      imageName: [], audioName: [], videoName: [], tags: [ModDiary.topicTag],
      type: DiaryType.tiptap).copyWith(id: topicId);
    await diaries.insertADiary(topic);
    native = ModNativeMonthRepository(store: ModMonthStore(db), diaries: diaries,
      onCommitted: notifications.add);
  });
  tearDown(() async => db.close());

  test('discovery is read-only and does not create a Diary or month row', () async {
    final snapshot = await native.load(topicId, month);
    expect(snapshot.months, [month]);
    expect(snapshot.blocks, isEmpty);
    expect((await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_pages').getSingle()).read<int>('n'), 0);
    expect((await diaries.getAllDiaries()).map((d)=>d.id), [topicId]);
  });

  test('R139 read index includes visible legacy-only months without writing', () async {
    Diary legacy(String id, String parent, DateTime date, {bool show = true}) =>
        Diary.create(
          title: id, content: body(id), contentText: id,
          imageName: [], audioName: [], videoName: [],
          tags: ['${ModDiary.entryPrefix}$parent'], type: DiaryType.tiptap,
        ).copyWith(time: date.toUtc(), show: show);
    final kept = legacy('kept legacy', topicId, DateTime(2024, 2, 29, 12));
    await diaries.insertADiary(kept);
    await diaries.insertADiary(
      legacy('hidden legacy', topicId, DateTime(2024, 1, 12), show: false),
    );
    await diaries.insertADiary(
      legacy('different topic', 'other-topic', DateTime(2023, 12, 20)),
    );
    final january = await native.load(topicId, month);
    expect(january.months, [month]);
    expect(january.readingMonths, unorderedEquals([month, '2024-02']));
    final february = await native.load(topicId, '2024-02');
    expect(february.legacyAppends.map((entry) => entry.id), [kept.id]);
    expect(february.legacyAppends.single.contentText, 'kept legacy');
    final pages = await db.customSelect(
      'SELECT COUNT(*) AS n FROM mod_month_pages',
    ).getSingle();
    expect(pages.read<int>('n'), 0);
    expect((await diaries.getAllDiaries()).length, 4);
    expect(notifications, isEmpty);
  });

  test('native create/edit preserves rich marks, event precision and stable identity', () async {
    final first = await native.commit(operation());
    final second = await native.commit(operation(base:first,text:'正文修改'));
    expect(second.blockId, first.blockId);
    expect(second.parentRevisionId, first.revisionId);
    expect(second.occurredAtMs, 1794038400123);
    expect(second.tiptapJson, contains('bold'));
    expect(modBlockText(second.tiptapJson), '正文修改');
    expect((await native.load(topicId,month)).blocks.single.revisionId, second.revisionId);
    expect((await diaries.getAllDiaries()).length, 1);
    expect(notifications, [topicId,topicId]);
  });

  test('identical retry after another edit returns its own receipt without reverting head', () async {
    final attempt = operation();
    final first = await native.commit(attempt);
    final latest = await native.commit(operation(base:first,text:'后续修改'));
    final replay = await native.commit(attempt);
    expect(replay.revisionId, first.revisionId);
    expect((await native.load(topicId,month)).blocks.single.revisionId, latest.revisionId);
    expect((await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_blocks').getSingle()).read<int>('n'), 1);
  });

  test('native refuses a stale PC parent and leaves both draft and saved block intact', () async {
    final first = await native.commit(operation());
    final draft = operation(base:first,text:'未覆盖的手机草稿');
    final pc = operation(base:first,text:'PC 最新内容');
    await native.store.appendRevision(operationId:pc.operationId,blockId:pc.blockId,
      revisionId:pc.revisionId,topicId:pc.topicId,monthKey:pc.monthKey,kind:pc.kind,
      parentRevisionId:pc.parentRevisionId,dayKey:pc.dayKey,
      occurredAtMs:pc.occurredAtMs,tiptapJson:pc.tiptapJson);
    await expectLater(native.commit(draft), throwsA(isA<ModMonthStoreException>()
      .having((e)=>e.code,'code','stale_revision')));
    expect(draft.toJson()['document'], jsonDecode(body('未覆盖的手机草稿')));
    expect((await native.load(topicId,month)).blocks.single.tiptapJson, body('PC 最新内容'));
  });

  test('cross-month edit moves the same block and keeps old and new revision history', () async {
    final first = await native.commit(operation());
    final moved = await native.commit(operation(base:first,date:'2026-12-03',text:'跨月'));
    expect((await native.load(topicId,month)).blocks, isEmpty);
    final december = await native.load(topicId,'2026-12');
    expect(december.blocks.single.blockId, first.blockId);
    expect(december.months, ['2026-12',month]);
    expect(moved.parentRevisionId, first.revisionId);
    expect((await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_revisions').getSingle()).read<int>('n'), 2);
  });

  test('summary tombstone restores the same identity and does not allow a second summary', () async {
    final summary = await native.commit(operation(summary:true));
    final deleted = await native.commit(ModMonthMutation.fromBlock(summary,
      operationId:'native-delete-summary',revisionId:'native-summary-tombstone',deleted:true));
    await expectLater(native.commit(operation(summary:true)),throwsA(isA<ModMonthStoreException>()));
    final restored = await native.commit(ModMonthMutation.fromBlock(deleted,
      operationId:'native-restore-summary',revisionId:'native-summary-restored',deleted:false));
    expect(restored.blockId, summary.blockId);
    expect(restored.deleted, false);
    expect((await native.load(topicId,month)).blocks.length,1);
  });

  test('delete/restore retains exact event and body and never changes legacy Diaries', () async {
    final first = await native.commit(operation());
    final deleted = await native.commit(ModMonthMutation.fromBlock(first,
      operationId:'native-delete-entry',revisionId:'native-entry-tombstone',deleted:true));
    final restored = await native.commit(ModMonthMutation.fromBlock(deleted,
      operationId:'native-restore-entry',revisionId:'native-entry-restored',deleted:false));
    expect(restored.occurredAtMs,first.occurredAtMs);
    expect(restored.dayKey,first.dayKey);
    expect(restored.tiptapJson,first.tiptapJson);
    expect(await diaries.getDiaryByBusinessId(topicId),topic);
  });

  test('day trash rejects stale scope and restores only the selected day', () async {
    const day = '2026-11-07';
    final first = await native.commit(operation(text: 'First'));
    final otherDay = await native.commit(operation(date: '2026-11-08'));
    final summary = await native.commit(operation(summary: true));
    final selection = {first.blockId: first.revisionId};
    final later = await native.commit(operation(text: 'Added during confirmation'));

    await expectLater(
      native.trashDay(topicId: topicId, dayKey: day, expectedRevisions: selection),
      throwsA(isA<ModMonthStoreException>().having((error) => error.code, 'code', 'stale_day')),
    );
    expect(await native.listTrashedAppends(), isEmpty);
    expect(notifications.length, 4);

    selection[later.blockId] = later.revisionId;
    expect(
      await native.trashDay(topicId: topicId, dayKey: day, expectedRevisions: selection),
      2,
    );
    expect(notifications.length, 5);
    final surviving = await native.store.readMonth(topicId: topicId, monthKey: month);
    expect(surviving.map((block) => block.blockId), unorderedEquals([otherDay.blockId, summary.blockId]));

    final deleted = await native.listTrashedAppends();
    final result = await native.restoreDay(topicId: topicId, dayKey: day, appends: deleted);
    expect(result.restored, 2);
    expect(result.failures, isEmpty);
    final restored = await native.store.readMonth(topicId: topicId, monthKey: month);
    for (final original in [first, later]) {
      final entry = restored.singleWhere((row) => row.blockId == original.blockId);
      expect(entry.dayKey, original.dayKey);
      expect(entry.occurredAtMs, original.occurredAtMs);
      expect(entry.tiptapJson, original.tiptapJson);
    }
  });

  test('day trash rolls back earlier writes if a later append fails', () async {
    final first = await native.commit(operation());
    final second = await native.commit(operation());
    final ordered = await native.store.readMonth(topicId: topicId, monthKey: month);
    final failingId = ordered.last.blockId;
    await db.customStatement("""
      CREATE TRIGGER fail_day_delete BEFORE INSERT ON mod_month_revisions
      WHEN NEW.deleted = 1 AND NEW.block_id = '$failingId'
      BEGIN SELECT RAISE(ABORT, 'injected day delete failure'); END
    """);

    await expectLater(
      native.trashDay(
        topicId: topicId,
        dayKey: first.dayKey!,
        expectedRevisions: {first.blockId: first.revisionId, second.blockId: second.revisionId},
      ),
      throwsA(anything),
    );
    expect(notifications.length, 2);
    expect(await native.listTrashedAppends(), isEmpty);
    final active = await native.store.readMonth(topicId: topicId, monthKey: month);
    expect(active.map((entry) => entry.revisionId), ordered.map((entry) => entry.revisionId));
    final ops = await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_ops').getSingle();
    expect(ops.read<int>('n'), 2);
  });

  test('legacy day trash guards the selected scope and rolls back partial writes', () async {
    final start = DateTime(2026, 11, 7);
    final next = DateTime(2026, 11, 8);
    const day = '2026-11-07';
    Diary legacy(String title, DateTime time, {String parent = topicId}) =>
        Diary.empty(type: DiaryType.tiptap).copyWith(
          title: title,
          content: body(title),
          tags: ['${ModDiary.entryPrefix}$parent'],
          time: time.toUtc(),
        );
    final first = legacy('First', start);
    final last = legacy('Last microsecond', next.subtract(const Duration(microseconds: 1)));
    final tomorrow = legacy('Next day', next);
    final unrelated = legacy('Other topic', start, parent: 'unrelated-topic');
    await diaries.insertDiaries([first, last, tomorrow, unrelated], index: .skip);
    final snapshots = [
      (await diaries.getDiaryByBusinessId(first.id))!,
      (await diaries.getDiaryByBusinessId(last.id))!,
    ];

    Future<int> trash(List<Diary> selected) => native.trashLegacyDay(
      topicId: topicId,
      dayKey: day,
      expected: selected,
    );
    await expectLater(
      trash([snapshots.first]),
      throwsA(isA<ModMonthStoreException>().having((e) => e.code, 'code', 'stale_day')),
    );
    expect(await diaries.getDiaryByBusinessId(first.id), snapshots.first);

    final dateOrder = await diaries.getDiariesByDateRange(start, next);
    final failing = dateOrder.where((row) => [first.id, last.id].contains(row.id)).last;
    await db.customStatement("""
      CREATE TRIGGER fail_legacy_trash BEFORE UPDATE OF show ON diaries
      WHEN OLD.id = '${failing.id}' AND NEW.show = 0
      BEGIN SELECT RAISE(ABORT, 'injected legacy batch error'); END
    """);
    final published = <DiaryEvent>[];
    final subscription = diaries.diaryEvents.listen(published.add);
    addTearDown(subscription.cancel);
    await expectLater(trash(snapshots), throwsA(anything));
    expect(await diaries.getDiaryByBusinessId(first.id), snapshots.first);
    expect(await diaries.getDiaryByBusinessId(last.id), snapshots.last);
    expect(published, isEmpty);
    await db.customStatement('DROP TRIGGER fail_legacy_trash');

    expect(await trash(snapshots), 2);
    expect(notifications, [topicId]);
    for (final original in snapshots) {
      final trashed = (await diaries.getDiaryByBusinessId(original.id))!;
      expect(trashed, original.copyWith(show: false, lastModified: trashed.lastModified));
    }
    expect((await diaries.getDiaryByBusinessId(tomorrow.id))!.show, isTrue);
    expect((await diaries.getDiaryByBusinessId(unrelated.id))!.show, isTrue);

    final trashed = await diaries.getRecycleBinDiaries();
    final restored = await native.restoreDay(
      topicId: topicId,
      dayKey: day,
      appends: const [],
      legacyAppends: trashed,
    );
    expect(restored.restored, 2);
    expect(restored.failures, isEmpty);
    for (final original in snapshots) {
      final recovered = (await diaries.getDiaryByBusinessId(original.id))!;
      expect(recovered, original.copyWith(lastModified: recovered.lastModified));
    }
  });

  test('mixed day trash rolls back both formats and restores the same snapshots', () async {
    const day = '2026-11-07';
    final nativeEntry = await native.commit(operation(text: 'Native'));
    final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Legacy',
      content: body('Legacy'),
      time: DateTime(2026, 11, 7, 12).toUtc(),
      tags: ['${ModDiary.entryPrefix}$topicId'],
    );
    await diaries.insertADiary(legacy, index: .skip);
    final preview = await native.load(topicId, month);
    final legacySnapshot = preview.legacyAppends.single;
    final revisions = {nativeEntry.blockId: nativeEntry.revisionId};
    Future<int> trash(List<Diary> legacyEntries) => native.trashDay(
      topicId: topicId,
      dayKey: day,
      expectedRevisions: revisions,
      expectedLegacy: legacyEntries,
    );

    await expectLater(
      trash([]),
      throwsA(isA<ModMonthStoreException>().having((e) => e.code, 'code', 'stale_day')),
    );
    expect(await native.listTrashedAppends(), isEmpty);

    await db.customStatement("""
      CREATE TRIGGER fail_mixed_trash BEFORE INSERT ON mod_month_revisions
      WHEN NEW.deleted = 1
      BEGIN SELECT RAISE(ABORT, 'injected native write failure'); END
    """);
    final published = <DiaryEvent>[];
    final subscription = diaries.diaryEvents.listen(published.add);
    addTearDown(subscription.cancel);
    await expectLater(trash([legacySnapshot]), throwsA(anything));
    expect(await diaries.getDiaryByBusinessId(legacy.id), legacySnapshot);
    expect(await native.listTrashedAppends(), isEmpty);
    expect(published, isEmpty);
    expect(notifications, [topicId]);
    await db.customStatement('DROP TRIGGER fail_mixed_trash');

    expect(await trash([legacySnapshot]), 2);
    final hiddenLegacy = (await diaries.getDiaryByBusinessId(legacy.id))!;
    expect(hiddenLegacy, legacySnapshot.copyWith(show: false, lastModified: hiddenLegacy.lastModified));
    final hiddenNative = (await native.listTrashedAppends()).single;
    expect(hiddenNative.blockId, nativeEntry.blockId);
    final restored = await native.restoreDay(
      topicId: topicId,
      dayKey: day,
      appends: [hiddenNative],
      legacyAppends: [hiddenLegacy],
    );
    expect(restored.restored, 2);
    expect(restored.failures, isEmpty);
    expect((await diaries.getDiaryByBusinessId(legacy.id))!.content, legacySnapshot.content);
    expect((await native.load(topicId, month)).blocks.single.tiptapJson, nativeEntry.tiptapJson);
  });

  test('topic deletion between load and save refuses writes without orphan blocks', () async {
    await native.load(topicId,month);
    await diaries.updateADiary(newDiary: topic.copyWith(show:false), index: IndexMode.skip);
    await expectLater(native.commit(operation()),throwsA(isA<ModMonthStoreException>()
      .having((e)=>e.code,'code','topic_not_available')));
    expect((await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_blocks').getSingle()).read<int>('n'),0);
  });

  test('ordinary Diary cannot become a native long-term topic by passing its ID', () async {
    await diaries.updateADiary(newDiary: topic.copyWith(tags:[]), index:IndexMode.skip);
    await expectLater(native.load(topicId,month),throwsA(isA<ModMonthStoreException>()));
    await expectLater(native.commit(operation()),throwsA(isA<ModMonthStoreException>()));
  });

  test('unsupported persisted document is not silently flattened or repaired', () async {
    await native.commit(operation());
    await db.customStatement("UPDATE mod_month_revisions SET body_json = '{\"type\":\"doc\",\"attrs\":{\"v\":99}}'");
    await expectLater(native.load(topicId,month),throwsA(isA<Exception>()));
    final row = await db.customSelect('SELECT body_json FROM mod_month_revisions').getSingle();
    expect(row.read<String>('body_json'), contains('99'));
  });

  test('notification failure after commit remains a successful save', () async {
    final repository = ModNativeMonthRepository(store:native.store,diaries:diaries,
      onCommitted:(_) => throw StateError('closed subscriber'));
    final saved = await repository.commit(operation());
    expect((await native.load(topicId,month)).blocks.single.revisionId,saved.revisionId);
  });

  test('out-of-range persisted timestamp fails the snapshot before native rendering', () async {
    await native.commit(operation());
    await db.customStatement('UPDATE mod_month_revisions SET occurred_at_ms = 9223372036854775807');
    await expectLater(native.load(topicId,month),throwsA(isA<ModMonthStoreException>()
      .having((e)=>e.code,'code','invalid_event_time')));
    expect((await db.customSelect('SELECT COUNT(*) AS n FROM mod_month_revisions').getSingle()).read<int>('n'),1);
  });

  test('invalid archive date is rejected instead of normalizing across a month boundary', () async {
    await native.commit(operation());
    await db.customStatement("UPDATE mod_month_revisions SET day_key = '2026-11-31'");
    await expectLater(native.load(topicId,month),throwsA(isA<ModMonthStoreException>()
      .having((e)=>e.code,'code','invalid_record_day')));
  });

  test('real HTTP and native adapters share heads and cross-device stale-parent protection', () async {
    final first = await native.commit(operation());
    final handler = ModLanMonthHttp(store:native.store,repository:diaries);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4,0);
    final client = HttpClient();
    final authority = '127.0.0.1:${server.port}';
    server.listen((r) async => handler.tryHandle(r,authority:authority,
      csrfToken:'test-csrf',isSessionActive:()=>true));
    try {
      Future<({int status,Map<String,dynamic> body})> send({ModMonthMutation? mutation}) async {
        final request = await client.openUrl(mutation == null ? 'GET':'POST',
          Uri.parse('http://$authority/api/v3/months/$topicId/$month${mutation==null?'':'/revisions'}'));
        request.headers.set('origin','http://$authority');
        request.headers.set('x-moodiary-csrf','test-csrf');
        if(mutation != null) {
          final json = mutation.toJson()..remove('schemaVersion')..remove('topicId')..remove('monthKey');
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(json));
        }
        final response = await request.close();
        final json = jsonDecode(await utf8.decoder.bind(response).join()) as Map<String,dynamic>;
        return(status:response.statusCode,body:json);
      }
      final read = await send();
      expect(read.status,200);
      expect((read.body['blocks'] as List).single['revisionId'],first.revisionId);
      final pc = operation(base:first,text:'来自 PC 的新版本');
      expect((await send(mutation:pc)).status,200);
      expect((await native.load(topicId,month)).blocks.single.revisionId,pc.revisionId);
      await expectLater(native.commit(operation(base:first,text:'过期手机草稿')),
        throwsA(isA<ModMonthStoreException>()));
      final latest = (await native.load(topicId,month)).blocks.single;
      final phone = await native.commit(operation(base:latest,text:'来自手机的后续版本'));
      expect((await send(mutation:operation(base:latest,text:'过期 PC 草稿'))).status,409);
      final nativeDoc = DailyNotesDocumentEnvelope.encode(af.Document(root: af.pageNode(children: [
        af.headingNode(level: 2, text: '完整原生格式'),
        af.bulletedListNode(text: '列表'),
      ])));
      final rich = await native.commit(ModMonthMutation(
        operationId:'native-op-appflowy', revisionId:'native-rev-appflowy',
        blockId:phone.blockId, topicId:topicId, monthKey:month, kind:'entry',
        parentRevisionId:phone.revisionId, dayKey:phone.dayKey,
        occurredAtMs:phone.occurredAtMs, tiptapJson:nativeDoc,
      ));
      final blocked = await send(mutation:operation(base:rich,text:'丢失格式的旧客户端内容'));
      expect(blocked.status,409);
      expect(blocked.body['error'],'native_document_read_only');
      expect((await native.load(topicId,month)).blocks.single.tiptapJson,nativeDoc);
    } finally {
      client.close(force:true);
      await server.close(force:true);
    }
  });
}
