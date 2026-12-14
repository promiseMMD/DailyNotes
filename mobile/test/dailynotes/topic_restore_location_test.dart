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

  for (final scenario in ['root', 'root en', 'in place', 'stale', 'failure', 'links', 'links en']) {
    testWidgets('recycle topic location: $scenario', (tester) async {
      LocaleSettings.setLocaleSync(
        scenario.endsWith(' en') ? AppLocale.en : AppLocale.zh,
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
      final links = scenario.startsWith('links');
      late String leaf, separate, live;
      final twins = <String>{};
      await tester.runAsync(() async {
        await store.open();
        parent = (await store.createTopic('Parent')).id;
        child = (await store.createTopic('Child', parentId: parent)).id;
        if (scenario == 'failure' || scenario == 'stale') {
          final note = await store.saveNote(title: 'Waiting', body: 'Draft');
          await store.linkNoteToTopics(note.id, [child]);
          await store.deleteNote(note.id);
        }
        if (links) {
          leaf = (await store.createTopic('Leaf', parentId: child)).id;
          separate = (await store.createTopic('Separate', parentId: child)).id;
          live = (await store.saveNote(title: 'Live', body: 'Visible')).id;
          await store.linkNoteToTopics(live, [child]);
          for (final body in ['A', 'B']) {
            final note = await store.saveNote(title: 'Twin', body: body);
            twins.add(note.id);
            await store.linkNoteToTopics(note.id, [child, leaf]);
            await store.deleteNote(note.id);
          }
          final other = await store.saveNote(title: 'Other', body: 'Excluded');
          await store.linkNoteToTopics(other.id, [separate, child]);
          await store.unlinkNote(other.id, child);
          await store.deleteNote(other.id);
          await store.deleteTopic(separate);
        }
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
      if (links) {
        await tester.tap(find.widgetWithText(ChoiceChip, text.topics));
        await tester.pumpAndSettle();
      }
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
      if (links) {
        final en = scenario.endsWith(' en');
        expect(find.textContaining(en
            ? 'Linked notes still in the recycle bin: 2.'
            : '仍有 2 篇关联笔记在回收站'), findsOneWidget);
        expect(find.textContaining(en
            ? 'Restored to the knowledge base root.'
            : '已恢复到知识库首页'), findsOneWidget);
        expect(store.notesForTopic(child).single.id, live);
        expect(store.notesForTopic(leaf), isEmpty);
        expect(store.deletedTopics.map((t) => t.id), unorderedEquals([parent, separate]));
        expect(store.deletedNotes, hasLength(3));
        await tester.tap(find.widgetWithText(ChoiceChip, text.archiveNotes));
        await tester.pumpAndSettle();
        final original = store.deletedNotes.firstWhere((n) => twins.contains(n.id));
        final restore = find.descendant(
          of: find.widgetWithText(ListTile, 'Twin').first,
          matching: find.text(text.restore),
        );
        await tester.ensureVisible(restore);
        await tester.runAsync(() async {
          await tester.tap(restore);
          await store.refresh();
        });
        await tester.pumpAndSettle();
        final restored = store.notesForTopic(leaf).single;
        expect(restored.id, original.id);
        expect(restored.body, original.body);
        expect(store.notesForTopic(child).map((n) => n.id), unorderedEquals([live, original.id]));
        expect(store.deletedNotes, hasLength(2));
        return;
      }
      expect(find.textContaining('关联笔记在回收站'), findsNothing);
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
