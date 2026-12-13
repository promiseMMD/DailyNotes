import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_recycle_page.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    await AppLocale.en.build();
  });
  tearDownAll(() => LocaleSettings.setLocaleSync(AppLocale.zh));

  for (final scenario in ['root', 'root en', 'in place', 'stale', 'failure']) {
    testWidgets('recycle topic location: $scenario', (tester) async {
      LocaleSettings.setLocaleSync(
        scenario == 'root en' ? AppLocale.en : AppLocale.zh,
      );
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var fail = false;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (fail) throw StateError('synthetic rollback');
        },
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      late String parent;
      late String child;
      await tester.runAsync(() async {
        await store.open();
        parent = (await store.createTopic('Parent')).id;
        child = (await store.createTopic('Child', parentId: parent)).id;
        await store.deleteTopic(scenario == 'in place' ? child : parent);
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesRecyclePage(store: store),
          ),
        ),
      );
      final text = l10n.dailynotesNavigation;
      final button = find.descendant(
        of: find.widgetWithText(ListTile, 'Child'),
        matching: find.text(text.restore),
      );
      await tester.ensureVisible(button);
      await tester.runAsync(() async {
        if (scenario == 'stale') await store.restoreTopic(child);
        fail = scenario == 'failure';
        await tester.tap(button);
        await store.refresh();
      });
      await tester.pumpAndSettle();
      expect(
        find.text(
          scenario == 'root en'
              ? 'Restored to the knowledge base root. The parent topic was not restored.'
              : '已恢复到知识库首页，原父级未一起恢复。',
        ),
        scenario.startsWith('root') ? findsOneWidget : findsNothing,
      );
      if (fail) {
        expect(find.text(text.restoreFailed), findsOneWidget);
        expect(
          store.deletedTopics.map((t) => t.id),
          containsAll([parent, child]),
        );
        expect(store.topics, isEmpty);
        return;
      }
      final restored = store.topics.singleWhere((t) => t.id == child);
      if (scenario == 'in place') {
        expect(restored.parentId, parent);
      } else {
        expect(restored.parentId, isNull);
        expect(store.deletedTopics.single.id, parent);
        expect(find.text('Parent'), findsOneWidget);
      }
    });
  }
}
