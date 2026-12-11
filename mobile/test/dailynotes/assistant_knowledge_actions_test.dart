import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/assistant/assistant_knowledge_actions.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  testWidgets('local search excerpts follow live note IDs without writing', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(() async {
      await store.open();
      await store.saveNote(title: '同名', body: '甲' * 125);
      await store.saveNote(title: '同名', body: '乙' * 125);
      await store.createTopic('仅主题');
    });
    final matches = store.unarchivedNotes.toList();
    final before = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Scaffold(body: AssistantKnowledgeActions(store: store)),
        ),
      ),
    );
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    Future<void> search(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
    }

    for (final query in ['仅主题', '无匹配', '']) {
      await search(query);
      expect(find.text('本地摘录'), findsNothing);
    }
    await search('同名');
    expect(find.text('本地摘录'), findsOneWidget);
    String preview(int index) => '${matches[index].body.substring(0, 120)}…';
    for (final i in [0, 1]) {
      await tester.tap(find.text('[${i + 1}]'));
      await tester.pumpAndSettle();
      expect(find.text(preview(i)), findsOneWidget);
      expect(find.text(preview(1 - i)), findsNothing);
    }
    await tester.tap(find.widgetWithText(ListTile, matches[1].body));
    await tester.pumpAndSettle();
    expect(find.text('本地摘录'), findsNothing);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(find.text(preview(1)), findsOneWidget);
    expect(store.pendingOperationCount, before);
    await tester.runAsync(
      () => store.setNoteArchived(matches[1].id, archived: true),
    );
    final afterArchive = store.pendingOperationCount;
    await tester.pumpAndSettle();
    expect(find.text(preview(1)), findsNothing);
    expect(find.text(matches[1].body), findsNothing);
    expect(find.text('[2]'), findsNothing);
    expect(store.pendingOperationCount, afterArchive);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('search and topic browsing read only active local knowledge', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await tester.runAsync(() async {
      await store.open();
      final topic = await store.createTopic('Garden topic');
      final linked = await store.saveNote(title: 'Seed list', body: 'Garden');
      await store.linkNote(linked.id, topic.id);
      await store.saveNote(title: 'Garden unlinked', body: '');
      final archived = await store.saveNote(title: 'Garden archived', body: '');
      await store.linkNote(archived.id, topic.id);
      await store.setNoteArchived(archived.id, archived: true);
      await store.saveTask(title: 'Garden task');
    });
    final operations = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: Scaffold(body: AssistantKnowledgeActions(store: store)),
        ),
      ),
    );
    final t = l10n.dailynotes;
    await tester.tap(find.text(t.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    expect(find.text('Seed list'), findsNothing);
    await tester.enterText(find.byType(TextField), 'garden');
    await tester.pumpAndSettle();
    expect(find.text('Seed list'), findsOneWidget);
    expect(find.text('Garden topic'), findsOneWidget);
    expect(find.text('Garden unlinked'), findsOneWidget);
    expect(find.text('Garden archived'), findsNothing);
    expect(find.text('Garden task'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.assistantKnowledgeOrganize));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden topic'));
    await tester.pumpAndSettle();
    expect(find.text('Seed list'), findsOneWidget);
    expect(find.text('Garden unlinked'), findsNothing);
    expect(find.text('Garden archived'), findsNothing);
    expect(store.pendingOperationCount, operations);
    await tester.pumpWidget(const SizedBox());
  });
}
