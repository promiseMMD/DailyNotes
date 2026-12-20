import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_editor/moodiary_editor.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

const topic='aac26e25-4a1d-4b4c-b256-9b0c347d36e2';
const selectedDay='2026-11-01';
String doc(String text)=>jsonEncode({'type':'doc','attrs':{'v':2},'content':[
  {'type':'paragraph','content':[{'type':'text','text':text}]}]});
ModStoredBlock block(String id,String text,{String day=selectedDay,
  bool deleted=false,String kind='entry',int created=100})=>ModStoredBlock(
  blockId:id,revisionId:'revision-$id',parentRevisionId:null,topicId:topic,
  monthKey:'2026-11',kind:kind,dayKey:kind=='summary'?null:day,
  occurredAtMs:1794038400000,createdAtMs:created,editedAtMs:1794038400000,
  tiptapJson:doc(text),deleted:deleted);

class _Editor extends MoodiaryEditorController{
  @override Future<void> blur()async{}
  @override Future<String> snapshot()async=>doc('saved to selected day');
}
class _Repository extends ModNativeMonthRepository{
  final blocks=<String,ModStoredBlock>{};
  final attempts=<ModMonthMutation>[];
  Map<String, String>? trashedDay;
  List<Diary> legacyEntries = [];
  List<Diary> trashedLegacy = [];
  bool failReads=false;
  bool loseAcknowledgement=false;
  int reads=0;
  _Repository(ModMonthStore store,DiaryRepository diaries):super(store:store,diaries:diaries){
    for(final b in [block('z-first-created','selected first',created:100),
      block('a-later-created','selected second',created:200),
      block('other-day-block','another day',day:'2026-11-08'),
      block('deleted-block','deleted text',deleted:true),
      block('monthly-summary','summary body',kind:'summary')]){blocks[b.blockId]=b;}
  }
  @override Future<ModNativeMonthSnapshot> load(String id,String month)async{
    reads++;
    if(failReads)throw StateError('read failed');
    return ModNativeMonthSnapshot(topic:Diary.create(title:'Native topic',
      content:doc('topic'),contentText:'topic',imageName:[],audioName:[],videoName:[],
      tags:[ModDiary.topicTag],type:DiaryType.tiptap).copyWith(id:topic),
      monthKey:month,months:{month,'2026-11',...blocks.values.map((b) => b.monthKey)}.toList(),legacyCount:0,
      blocks:blocks.values.where((b)=>b.monthKey==month), legacyAppends:legacyEntries);
  }
  @override
  Future<int> trashDay({
    required String topicId,
    required String dayKey,
    required Map<String, String> expectedRevisions,
    List<Diary> expectedLegacy = const [],
  }) async {
    expect(topicId, topic);
    expect(dayKey, selectedDay);
    trashedDay = expectedRevisions;
    trashedLegacy = expectedLegacy;
    legacyEntries = [];
    for (final id in expectedRevisions.keys) {
      blocks.remove(id);
    }
    return expectedRevisions.length + expectedLegacy.length;
  }
  @override Future<ModStoredBlock> commit(ModMonthMutation op)async{
    attempts.add(op);
    final saved=blocks[op.blockId]??ModStoredBlock(blockId:op.blockId,
      revisionId:op.revisionId,parentRevisionId:op.parentRevisionId,topicId:topic,
      monthKey:op.monthKey,kind:op.kind,dayKey:op.dayKey,
      occurredAtMs:op.occurredAtMs,createdAtMs:1794038500000,
      editedAtMs:1794038500000,tiptapJson:op.tiptapJson,deleted:op.deleted);
    blocks[op.blockId]=saved;
    if(loseAcknowledgement)throw StateError('saved but acknowledgement lost');
    return saved;
  }
}

void main(){
  late MoodiaryDatabase db;
  late _Repository repository;
  late _Editor editor;
  setUp((){
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    db=MoodiaryDatabase.forTesting(NativeDatabase.memory());
    repository=_Repository(ModMonthStore(db),DiaryRepository(db));
    editor=_Editor();
  });
  tearDown(()async{await db.close();await getIt.reset();});
  Future<void> mount(WidgetTester tester,{String? day=selectedDay,bool keyboard=false,bool narrow=false})async{
    tester.view.physicalSize=narrow?const Size(320,1200):const Size(390,844);
    tester.view.devicePixelRatio=1;
    if(keyboard)tester.view.viewInsets=const FakeViewPadding(bottom:320);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(TranslationProvider(child:MaterialApp(
      theme:buildMuiTheme(brightness:.light),
      localizationsDelegates:const [...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate],
      builder:(context,child)=>MediaQuery(data: MediaQuery.of(context).copyWith(
        textScaler: narrow ? const TextScaler.linear(2) : MediaQuery.textScalerOf(context)),
        child: MaterialUiCompatibilityBridge(child:child!)),
      home:ModMonthPage(topicId:topic,repository:repository,openLegacy:()async{},
        dayKey:day,composerController:editor))));
    await tester.pumpAndSettle();
  }

  testWidgets('quarter expands selectable headings and bullets without writes', (
    tester,
  ) async {
    final month = modMonthKey(DateTime.now());
    final native = DailyNotesDocumentEnvelope.encode(af.Document(
      root: af.pageNode(children: [
        af.headingNode(level: 2, text: 'Notes'),
        af.bulletedListNode(delta: af.Delta()..insert('East')),
        af.bulletedListNode(delta: af.Delta()..insert('West')),
      ]),
    ));
    final tiptap = jsonEncode({
      'type': 'doc', 'attrs': {'v': 2},
      'content': [
        {'type': 'heading', 'attrs': {'level': 1}, 'content': [
          {'type': 'text', 'text': 'Plan'},
        ]},
        {'type': 'paragraph', 'content': [
          {'type': 'text', 'text': 'One'},
          {'type': 'hardBreak'},
          {'type': 'text', 'text': 'Two'},
        ]},
      ],
    });
    repository.blocks.clear();
    void add(String id, int time, String raw) {
      repository.blocks[id] = ModStoredBlock(
        blockId: id, revisionId: 'rev-$id', parentRevisionId: null,
        topicId: topic, monthKey: month, kind: 'entry', dayKey: '$month-01',
        occurredAtMs: time, createdAtMs: time, editedAtMs: time,
        tiptapJson: raw, deleted: false,
      );
    }
    add('native', 200, native);
    add('old', 100, tiptap);
    add('unknown', 300, doc('Readable').replaceFirst('paragraph', 'future'));
    final before = Map.of(repository.blocks);
    await mount(tester, day: null, narrow: true);
    final scale = find.byKey(const ValueKey('long-record-reading-scale'));
    await tester.tap(scale);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.month.quarterView));
    await tester.pumpAndSettle();
    final tile = find.byKey(ValueKey('long-record-period-month-$month'));
    final header = find.descendant(of: tile, matching: find.text(month));
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(header);
      await tester.pumpAndSettle();
      await tester.tap(header.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(l10n.month.openOriginalMonth), i == 0 ? findsNothing : findsOneWidget);
    }
    final entries = tester.widgetList<SelectableText>(
      find.descendant(of: tile, matching: find.byType(SelectableText)),
    ).toList();
    expect(entries.map((e) => e.textSpan?.toPlainText() ?? e.data), [
      'Plan\nOne\nTwo', 'Notes\n• East\n• West', 'Readable',
    ]);
    for (final entry in entries.take(2)) {
      final span = entry.textSpan!;
      expect(span.children!.first.style?.fontWeight, FontWeight.bold);
    }
    final original = find.text(l10n.month.openOriginalMonth);
    await tester.ensureVisible(original);
    await tester.pumpAndSettle();
    await tester.tap(original.hitTestable());
    await tester.pumpAndSettle();
    expect(scale, findsOneWidget);
    expect(tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    ).value, month);
    expect(repository.attempts, isEmpty);
    expect(repository.blocks, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DN-016 year to quarter keeps checklist states in read-only text', (
    tester,
  ) async {
    final date = DateTime.now();
    final month = modMonthKey(date);
    final time = date.millisecondsSinceEpoch;
    final raw = DailyNotesDocumentEnvelope.encode(
      af.Document(
        root: af.pageNode(children: [
          af.paragraphNode(text: '每日观察'),
          af.todoListNode(checked: true, text: '记录水温'),
          af.todoListNode(checked: false, text: '记录水温'),
          af.paragraphNode(text: '下次继续'),
        ]),
      ),
    );
    repository.blocks
      ..clear()
      ..['checklist'] = ModStoredBlock(
        blockId: 'checklist',
        revisionId: 'rev-checklist',
        parentRevisionId: null,
        topicId: topic,
        monthKey: month,
        kind: 'entry',
        dayKey: modDayKey(date),
        occurredAtMs: time,
        createdAtMs: time,
        editedAtMs: time,
        tiptapJson: raw,
        deleted: false,
      );
    await mount(tester, day: null);
    await tester.tap(find.byKey(const ValueKey('long-record-reading-scale')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.month.yearView));
    await tester.pumpAndSettle();
    await tester.tap(find.text(month).hitTestable());
    await tester.pumpAndSettle();

    final body = find.descendant(
      of: find.byKey(ValueKey('long-record-period-month-$month')),
      matching: find.byType(SelectableText),
    );
    String displayed() {
      final text = tester.widget<SelectableText>(body);
      return text.textSpan?.toPlainText() ?? text.data!;
    }

    const expected = '每日观察\n[x] 记录水温\n[ ] 记录水温\n下次继续';
    expect(find.text(modDayKey(date)), findsOneWidget);
    expect(displayed(), expected);
    await tester.tap(body);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.month.hideEntryTimes));
    await tester.pumpAndSettle();
    expect(displayed(), expected);
    expect(repository.attempts, isEmpty);
    expect(repository.blocks.values.single.tiptapJson, raw);
  });

  testWidgets('entry times are view-only and independent across month and day', (tester) async {
    final times = [
      DateTime(2026, 5, 14, 23, 55),
      DateTime(2026, 5, 14, 23, 58),
      DateTime(2026, 5, 15, 0, 2),
    ];
    const ids = ['one', 'two', 'three'];
    const bodies = ['检查蒸汽表', '补录温度', '写交接记录'];
    repository.blocks.clear();
    for (var i = 0; i < times.length; i++) {
      final time = times[i].millisecondsSinceEpoch;
      final entry = ModStoredBlock(
        blockId: ids[i], revisionId: 'rev-$i', parentRevisionId: null,
        topicId: topic, monthKey: '2026-05', kind: 'entry',
        dayKey: i < 2 ? '2026-05-14' : '2026-05-15',
        occurredAtMs: time, createdAtMs: time, editedAtMs: time,
        tiptapJson: doc(bodies[i]), deleted: false,
      );
      repository.blocks[ids[i]] = entry;
    }
    final original = Map.of(repository.blocks);
    await mount(tester, day: null, narrow: true);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026-05').last);
    await tester.pumpAndSettle();

    Future<void> toggle(bool currentlyShown) async {
      await tester.tap(find.byTooltip(currentlyShown
          ? l10n.month.hideEntryTimes : l10n.month.showEntryTimes));
      await tester.pumpAndSettle();
    }
    final list = find.byType(ListView);
    Future<void> reveal(Finder target) async {
      final scroll = tester.widget<ListView>(list).controller!;
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(target, 180,
          scrollable: find.descendant(of: list, matching: find.byType(Scrollable)).first);
      await tester.pumpAndSettle();
    }
    Future<void> checkEntries(int count, bool visible) async {
      final positions = <double>[];
      for (var i = 0; i < count; i++) {
        final row = find.byKey(ValueKey(ids[i]));
        await reveal(row);
        positions.add(tester.widget<ListView>(list).controller!.offset +
            tester.getTopLeft(row).dy);
        final time = TimeOfDay.fromDateTime(times[i]).format(tester.element(row));
        expect(find.descendant(of: row, matching: find.text(bodies[i])), findsOneWidget);
        expect(find.descendant(of: row, matching: find.text(time)),
            visible ? findsOneWidget : findsNothing);
      }
      expect(positions[0], lessThan(positions[1]));
    }
    await checkEntries(3, true);
    await toggle(true);
    await checkEntries(3, false);
    expect(find.text('2026-05-15'), findsOneWidget);
    final day = find.text('2026-05-14');
    await reveal(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('three')), findsNothing);
    await checkEntries(2, true);
    await toggle(true);
    await checkEntries(2, false);
    await toggle(false);
    await checkEntries(2, true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await checkEntries(3, false);
    await toggle(false);
    await checkEntries(3, true);
    expect(repository.attempts, isEmpty);
    expect(repository.trashedDay, isNull);
    expect(repository.blocks, original);
  });

  testWidgets('daily route isolates the selected day and uses original creation order',(tester)async{
    await mount(tester);
    expect(find.text(l10n.month.dayTitle(title:'Native topic',day:selectedDay)),findsOneWidget);
    expect(find.text(l10n.month.dayCount(count:2)),findsOneWidget);
    expect(find.text('another day'),findsNothing);
    expect(find.text('summary body'),findsNothing);
    expect(find.text('deleted text'),findsNothing);
    final first=tester.getTopLeft(find.byKey(const ValueKey('z-first-created'))).dy;
    final second=tester.getTopLeft(find.byKey(const ValueKey('a-later-created'))).dy;
    expect(first,lessThan(second));
    expect(find.byType(DropdownButton<String>),findsNothing);
  });

  testWidgets('day recycle confirms the full scope even when search hides entries', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(find.byType(TextField), 'selected first');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    expect(find.text('selected second'), findsNothing);
    await tester.tap(find.text(l10n.month.trashDayAction));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.month.trashDayConfirm(day: selectedDay, count: 2)),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.common.cancel));
    await tester.pumpAndSettle();
    expect(repository.trashedDay, isNull);

    await tester.tap(find.text(l10n.month.trashDayAction));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.month.trashDayAction));
    await tester.pumpAndSettle();
    expect(repository.trashedDay, {
      'z-first-created': 'revision-z-first-created',
      'a-later-created': 'revision-a-later-created',
    });
    expect(find.text(l10n.month.dayCount(count: 0)), findsOneWidget);
  });

  testWidgets('daily recycle preview includes both formats for the same day', (
    tester,
  ) async {
    final legacy = Diary.empty(type: DiaryType.tiptap).copyWith(
      title: 'Legacy entry',
      tags: ['${ModDiary.entryPrefix}$topic'],
      time: DateTime(2026, 11, 1, 12).toUtc(),
    );
    final other = legacy.copyWith(
      id: 'other-day-legacy',
      time: DateTime(2026, 11, 8, 12).toUtc(),
    );
    repository.legacyEntries = [legacy, other];
    await mount(tester);
    await tester.tap(find.text(l10n.month.trashDayAction));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.month.trashMixedDayConfirm(
        day: selectedDay,
        nativeCount: 2,
        legacyCount: 1,
      )),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, l10n.month.trashDayAction));
    await tester.pumpAndSettle();
    expect(repository.trashedLegacy, [legacy]);
    expect(repository.trashedDay, hasLength(2));
  });

  testWidgets('month day header opens a separate daily route and Back preserves month view',(tester)async{
    await mount(tester,day:null);
    // The month view starts at the real current month, whereas this fixture's
    // entries live in November 2026. Select it explicitly so the test does
    // not depend on the calendar month in which it runs.
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026-11').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(l10n.month.openDay).first);
    await tester.tap(find.text(l10n.month.openDay).first);
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButton<String>),findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButton<String>),findsOneWidget);
  });

  testWidgets('quick append saves to selected past date, closes sheet and stays on the day',(tester)async{
    await mount(tester,keyboard:true);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(ModMonthComposer),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.tap(find.widgetWithText(FilledButton,l10n.common.save));
    await tester.pumpAndSettle();
    expect(find.byType(ModMonthComposer),findsNothing);
    expect(repository.attempts.single.dayKey,selectedDay);
    expect(repository.attempts.single.monthKey,'2026-11');
    expect(find.text(l10n.month.dayTitle(title:'Native topic',day:selectedDay)),findsOneWidget);
    expect(find.text(l10n.month.dayCount(count:3)),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('lost save acknowledgement retains the sheet and retries the identical operation',(tester)async{
    repository.loseAcknowledgement=true;
    await mount(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton,l10n.common.save));
    await tester.pumpAndSettle();
    expect(find.byType(ModMonthComposer),findsOneWidget);
    expect(find.text(l10n.month.uncertain),findsOneWidget);
    repository.loseAcknowledgement=false;
    await tester.tap(find.widgetWithText(FilledButton,l10n.month.retrySame));
    await tester.pumpAndSettle();
    expect(find.byType(ModMonthComposer),findsNothing);
    expect(repository.attempts.length,2);
    expect(identical(repository.attempts.first,repository.attempts.last),true);
    expect(repository.blocks.values.where((b)=>modBlockText(b.tiptapJson)=='saved to selected day').length,1);
  });

  testWidgets('invalid daily route is read-only and cannot load or create blocks',(tester)async{
    await mount(tester,day:'2026-11-31');
    expect(find.text(l10n.month.readOnly),findsOneWidget);
    expect(repository.reads,0);
    expect(tester.widget<FloatingActionButton>(find.byType(FloatingActionButton)).onPressed,isNull);
    expect(repository.attempts,isEmpty);
    expect(tester.takeException(),isNull);
  });
}
