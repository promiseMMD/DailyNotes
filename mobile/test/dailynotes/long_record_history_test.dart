import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_native.dart';
import 'package:moodiary_mobile/app/home/mod_month_store.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('long record menu opens the exact saved revision read-only', (
    tester,
  ) async {
    await LocaleSettings.setLocale(AppLocale.zh);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final diaries = DiaryRepository(db);
    var clock = DateTime.utc(2026, 11, 7, 12);
    final native = ModNativeMonthRepository(
      store: ModMonthStore(db, clock: () => clock),
      diaries: diaries,
    );
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<DiaryRepository>(diaries);
    addTearDown(getIt.reset);
    addTearDown(db.close);

    Diary topic(String title) =>
        Diary.empty(type: DiaryType.tiptap)
            .copyWith(title: title, tags: [ModDiary.topicTag]);
    final selected = topic('History target');
    final other = topic('Other record');
    const topicBlock = 'target-append';
    String document(String text) =>
        '{"type":"doc","attrs":{"v":2},"content":[{"type":"paragraph","content":[{"type":"text","text":"$text"}]}]}';
    ModMonthMutation version(
      String id,
      String text, {
      required String topicId,
      String blockId = topicBlock,
      String? parent,
    }) => ModMonthMutation(
      operationId: 'operation-$id',
      revisionId: id,
      blockId: blockId,
      topicId: topicId,
      monthKey: '2026-11',
      kind: 'entry',
      parentRevisionId: parent,
      dayKey: '2026-11-07',
      occurredAtMs: 1794038400000,
      tiptapJson: document(text),
    );

    await tester.runAsync(() async {
      await diaries.insertDiaries([selected, other], index: .skip);
      await native.commit(
        version('first-revision', 'Older saved content', topicId: selected.id),
      );
      clock = clock.add(const Duration(minutes: 10));
      await native.commit(
        version(
          'latest-revision',
          'Newer saved content',
          topicId: selected.id,
          parent: 'first-revision',
        ),
      );
      await native.commit(
        version(
          'foreign-revision',
          'Other topic content',
          topicId: other.id,
          blockId: 'foreign-append',
        ),
      );
      final history = await native.listTopicHistory(selected.id, limit: 2);
      expect(history.map((revision) => revision.revisionId), [
        'latest-revision',
        'first-revision',
      ]);
      expect(history.first.current, isTrue);
      expect(history.last.current, isFalse);
      await expectLater(
        native.readTopicRevision(other.id, history.last),
        throwsA(isA<ModMonthStoreException>()),
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: const Scaffold(
              body: DiaryLongRecords(
                showAll: true,
                selecting: false,
                home: SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await diaries.getAllDiaries();
      await tester.pumpAndSettle();
    });

    Future<void> waitForPage() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final future = tester
          .widget<FutureBuilder<Object?>>(
            find.byWidgetPredicate((widget) => widget is FutureBuilder),
          )
          .future;
      await future;
      await tester.pumpAndSettle();
    }

    final row = find.widgetWithText(ListTile, selected.title);
    await tester.runAsync(() async {
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip(l10n.common.more)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.month.revisionHistory));
      await waitForPage();
    });
    expect(find.byKey(const ValueKey('foreign-revision')), findsNothing);
    expect(find.textContaining(l10n.month.revisionCurrent), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('first-revision')));
      await waitForPage();
    });
    expect(find.text('Older saved content'), findsOneWidget);
    expect(find.text('Newer saved content'), findsNothing);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).readOnly,
      isTrue,
    );
    await tester.runAsync(() async {
      final current = (await native.load(selected.id, '2026-11')).blocks.single;
      expect(current.revisionId, 'latest-revision');
      expect(current.tiptapJson, document('Newer saved content'));
      expect(
        await native.listTopicHistory(selected.id, limit: 10),
        hasLength(2),
      );
    });
  });
}
