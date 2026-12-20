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
  Future<void> openHistory(WidgetTester tester, {bool filter = false}) async {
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
      String month = '2026-11',
    }) => ModMonthMutation(
      operationId: 'operation-$id',
      revisionId: id,
      blockId: blockId,
      topicId: topicId,
      monthKey: month,
      kind: 'entry',
      parentRevisionId: parent,
      dayKey: '$month-07',
      occurredAtMs: DateTime.parse('$month-07T12:00:00Z')
          .millisecondsSinceEpoch,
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
          month: '2026-10',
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
      if (filter) {
        // A different append on the same day and a whole page of later saves.
        await native.commit(
          version(
            'sibling-revision',
            'Another entry',
            topicId: selected.id,
            blockId: 'sibling-block',
          ),
        );
        clock = DateTime.utc(2027, 1, 1);
        for (var i = 0; i < 50; i++) {
          await native.commit(
            version(
              'later-save-$i',
              'December $i',
              topicId: selected.id,
              blockId: 'later-block-$i',
              month: '2026-12',
            ),
          );
        }
      }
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
    if (filter) {
      Finder revision(String id) => find.byKey(ValueKey(id));
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      expect(revision('first-revision'), findsNothing);
      final picker = find.byTooltip('按记录月份查找');
      expect(picker, findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(picker);
        for (
          var i = 0;
          i < 60 && find.text('2026-11').evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
      });
      expect(find.text('2026-10'), findsNothing);
      expect(find.text('2026-12'), findsOneWidget);
      expect(find.text('2027-01'), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.text('2026-11'));
        await waitForPage();
      });
      expect(revision('sibling-revision'), findsOneWidget);
      expect(revision('first-revision'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(revision('first-revision'));
        await waitForPage();
      });
      expect(find.text('Older saved content'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('查看此条目的全部版本'));
        await waitForPage();
      });
      expect(revision('sibling-revision'), findsNothing);
      expect(find.textContaining(l10n.month.revisionOrigin), findsOneWidget);
      expect(revision('first-revision'), findsOneWidget);
      expect(revision('latest-revision'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(revision('latest-revision'));
        await waitForPage();
      });
      expect(find.text('Newer saved content'), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).readOnly,
        isTrue,
      );
      expect(find.text('查看此条目的全部版本'), findsNothing);
      await back();
      await back();
      expect(find.text('Older saved content'), findsOneWidget);
      await back();
      expect(revision('sibling-revision'), findsOneWidget);
      await back();
      expect(picker, findsOneWidget);
      expect(revision('first-revision'), findsNothing);
      await tester.runAsync(() async {
        expect(
          await native.listTopicHistory(selected.id, limit: 60),
          hasLength(53),
        );
      });
      return;
    }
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
  }

  testWidgets(
    'long record menu opens the exact saved revision read-only',
    (tester) => openHistory(tester),
  );
  testWidgets(
    'DN-251 find older revisions by record month and original block',
    (tester) => openHistory(tester, filter: true),
  );
}
