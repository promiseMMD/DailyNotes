import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/assistant/assistant_knowledge_actions.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _IndexProbe extends DailyNotesStore {
  _IndexProbe(super.database);

  bool fail = false;
  int reads = 0;

  @override
  List<DailyNote> get unarchivedNotes {
    reads++;
    if (fail) throw StateError('synthetic read failure');
    return super.unarchivedNotes;
  }
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  test('DN-063 rolled-back edits never enter the long-text index', () async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var reject = false;
    final store = DailyNotesStore(db, beforeOutboxWrite: () async {
      if (reject) throw StateError('synthetic rollback');
    });
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final index = store.knowledgeIndex;
    final prefix = String.fromCharCodes(List.generate(1100, (i) => 0x4e00 + i));
    final original = await store.saveNote(title: '记录', body: '$prefix溪谷');
    final pending = store.pendingOperationCount;
    reject = true;
    await expectLater(
      store.saveNote(id: original.id, title: '记录', body: '青山'),
      throwsStateError,
    );
    for (final query in ['溪谷', '溪']) {
      expect(index.matches(query).single.note.id, original.id);
    }
    expect(index.matches('青山'), isEmpty);
    expect(store.pendingOperationCount, pending);
    reject = false;
    await store.saveNote(id: original.id, title: '记录', body: '青山');
    expect(index.matches('溪谷'), isEmpty);
    expect(index.matches('青山').single.note.id, original.id);
  });

  testWidgets('DN-063 rebuild failure and concurrent archive stay read-only', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = _IndexProbe(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    late DailyNote note;
    await tester.runAsync(() async {
      await store.open();
      note = await store.saveNote(title: '条目', body: '春风');
    });
    final index = store.knowledgeIndex;
    final initialReads = store.reads;
    await tester.runAsync(() => store.saveDraft('only', {'title': '秋风'}));
    expect(index.matches('秋风'), isEmpty);
    expect(index.matches('春风').single.note.id, note.id);
    expect(store.reads, initialReads);
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: Scaffold(body: AssistantKnowledgeActions(store: store)),
      ),
    ));
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '春风');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, note.title), findsOneWidget);
    expect(store.reads, initialReads);
    await tester.tap(find.text('本机索引状态'));
    await tester.pumpAndSettle();
    final rebuild = find.text('重建本机索引');
    await tester.tap(rebuild);
    await tester.pumpAndSettle();
    final last = index.lastRebuild;
    expect(last, isNotNull);
    store.fail = true;
    await tester.tap(rebuild);
    await tester.pumpAndSettle();
    expect(find.text('本次重建失败，仍在使用原索引。'), findsOneWidget);
    expect(index.lastRebuild, last);
    expect(index.matches('春风').single.note.id, note.id);
    // An incremental read failure must hide the previous snapshot.
    await tester.runAsync(() => store.setNoteArchived(note.id, archived: true));
    await tester.pumpAndSettle();
    expect(index.available, isFalse);
    expect(index.matches('春风'), isEmpty);
    store.fail = false;
    await tester.tap(rebuild);
    await tester.pumpAndSettle();
    expect(index.noteCount, 0);
    expect(index.rebuildFailed, isFalse);
    await tester.runAsync(() => store.setNoteArchived(note.id, archived: false));
    expect(index.noteCount, 1);
    final rebuilding = index.rebuild();
    expect(index.rebuilding, isTrue);
    await index.rebuild();
    await tester.runAsync(() => store.setNoteArchived(note.id, archived: true));
    final pending = store.pendingOperationCount;
    await tester.pumpAndSettle();
    await rebuilding;
    expect(index.rebuilding, isFalse);
    expect(index.available, isTrue);
    expect(find.text('普通笔记 0 篇'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.assistantKnowledgeNoMatches), findsOneWidget);
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('search separates same-name topics under different parents', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final ids = <String, String>{};
    await tester.runAsync(() async {
      await store.open();
      for (final parentTitle in ['Scanner', 'Track']) {
        final parent = await store.createTopic(parentTitle);
        final child = await store.createTopic('Troubleshooting', parentId: parent.id);
        ids[parentTitle] = child.id;
        final note = await store.saveNote(title: '$parentTitle guide', body: 'Test body');
        await store.linkNote(note.id, child.id);
        final archived = await store.saveNote(title: '$parentTitle archived', body: 'Archived body');
        await store.linkNote(archived.id, child.id);
        await store.setNoteArchived(archived.id, archived: true);
      }
    });
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: Scaffold(body: AssistantKnowledgeActions(store: store)),
      ),
    ));
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'troubleshooting');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Troubleshooting'), findsNWidgets(2));
    for (final (parent, other) in [('Scanner', 'Track'), ('Track', 'Scanner')]) {
      final row = find.widgetWithText(ListTile, parent);
      expect(row, findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '$parent guide'), findsOneWidget);
      expect(find.widgetWithText(ListTile, '$other guide'), findsNothing);
      expect(find.widgetWithText(ListTile, '$parent archived'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(store.pendingOperationCount, pending);

    final stale = find.widgetWithText(ListTile, 'Scanner');
    expect(stale, findsOneWidget);
    await tester.runAsync(() => store.deleteTopic(ids['Scanner']!));
    final afterDelete = store.pendingOperationCount;
    // Tap the original result before the store notification repaints it.
    await tester.tap(stale.hitTestable());
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    expect(tester.widget<TextField>(search).controller!.text, 'troubleshooting');
    expect(find.text(l10n.dailynotes.noLinkedNotes), findsNothing);
    expect(find.byKey(ValueKey(ids['Scanner']!)), findsNothing);
    expect(store.pendingOperationCount, afterDelete);

    await tester.tap(find.byKey(ValueKey(ids['Track']!)).hitTestable());
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Track guide'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Scanner guide'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, 'troubleshooting');
    expect(store.pendingOperationCount, afterDelete);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('local knowledge search recognizes #tag without expanding scope', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    late DailyNote target;
    await tester.runAsync(() async {
      await store.open();
      target = await store.saveNote(
        title: 'Active guide', body: 'Details', tags: ['Optics'],
      );
      final archived = await store.saveNote(
        title: 'Archived guide', body: 'Details', tags: ['Optics'],
      );
      await store.setNoteArchived(archived.id, archived: true);
      await store.saveNote(title: 'Literal hash', body: 'Example # token');
      await store.saveNote(title: 'Other guide', body: 'Details', tags: ['Track']);
    });
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: Scaffold(body: AssistantKnowledgeActions(store: store)),
      ),
    ));
    await tester.tap(find.text(l10n.dailynotes.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    final active = find.widgetWithText(ListTile, 'Active guide');
    final archived = find.widgetWithText(ListTile, 'Archived guide');
    final other = find.widgetWithText(ListTile, 'Other guide');
    for (final query in ['optics', '#OpTiCs', '# optics ']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(active, findsOneWidget, reason: 'active tag query: $query');
      expect(archived, findsNothing, reason: 'archived remains out of scope');
      expect(other, findsNothing);
    }
    await tester.ensureVisible(active);
    await tester.tap(active.hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(editor.note!.id, target.id);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft).hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Literal hash'), findsOneWidget);
    expect(active, findsNothing);
    expect(other, findsNothing);
    expect(store.pendingOperationCount, pending);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> verifyLocalExcerpts(
    WidgetTester tester,
    AppLocale locale,
  ) async {
    await tester.runAsync(() => LocaleSettings.setLocale(locale));
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zh));
    final heading = locale == AppLocale.zh ? '本地摘录' : 'Local excerpts';
    final clear = locale == AppLocale.zh ? '清除搜索' : 'Clear search';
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
      expect(find.text(heading), findsNothing);
    }
    await search('同名');
    expect(find.text(heading), findsOneWidget);
    await tester.tap(find.byTooltip(clear));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text(heading), findsNothing);
    await search('同名');
    String preview(int index) => '${matches[index].body.substring(0, 120)}…';
    for (final i in [0, 1]) {
      await tester.tap(find.text('[${i + 1}]'));
      await tester.pumpAndSettle();
      expect(find.text(preview(i)), findsOneWidget);
      expect(find.text(preview(1 - i)), findsNothing);
    }
    await tester.tap(find.widgetWithText(ListTile, matches[1].body));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note!
          .id,
      matches[1].id,
    );
    expect(find.text(heading), findsNothing);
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
  }

  for (final locale in [AppLocale.zh, AppLocale.en]) {
    testWidgets(
      'local search excerpts follow live note IDs without writing (${locale.name})',
      (tester) => verifyLocalExcerpts(tester, locale),
    );
  }

  Future<void> verifyDeletedRow(WidgetTester tester, {required bool search}) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final notes = (await tester.runAsync(() async {
      await store.open();
      final topic = search ? null : await store.createTopic('Projects');
      final ids = <String>[];
      for (final name in ['East', 'West']) {
        final folder = await store.createFolder(name);
        final note = await store.saveNote(
          title: 'Same',
          body: 'Body $name',
          folderId: folder.id,
        );
        if (topic != null) await store.linkNote(note.id, topic.id);
        ids.add(note.id);
      }
      return ids;
    }))!;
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
    if (search) {
      await tester.tap(find.text(t.assistantKnowledgeSearch));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Same');
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      await tester.tap(find.text(t.assistantKnowledgeOrganize));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Projects'));
    }
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Same'), findsNWidgets(2));
    expect(find.text('West'), findsOneWidget);
    final old = find.text('East');
    expect(old, findsOneWidget);
    await tester.runAsync(() => store.deleteNote(notes.first));
    final pending = store.pendingOperationCount;
    // Tap the old tile after commit but before ListenableBuilder repaints.
    await tester.tap(old);
    await tester.pumpAndSettle();
    expect(find.byType(RichNoteEditorPage, skipOffstage: false), findsNothing);
    expect(find.text(t.batchMoveNoteChanged), findsOneWidget);
    expect(find.text('Body East'), findsNothing);
    expect(store.pendingOperationCount, pending);
    await tester.tap(find.widgetWithText(ListTile, 'Body West'));
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(page.note!.id, notes.last);
    expect(page.note!.body, 'Body West');
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets(
    'assistant organize rejects a deleted row before repaint',
    (tester) => verifyDeletedRow(tester, search: false),
  );
  testWidgets(
    'assistant search rejects a deleted row before repaint',
    (tester) => verifyDeletedRow(tester, search: true),
  );

  testWidgets('assistant topic browsing opens direct children without writes', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final note = (await tester.runAsync(() async {
      await store.open();
      final parent = await store.createTopic('Photo process');
      final child = await store.createTopic('Tool setup', parentId: parent.id);
      await store.createTopic('Others');
      final original = await store.saveNote(title: 'Setup guide', body: 'Original');
      await store.linkNote(original.id, child.id);
      return original;
    }))!;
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
    final t = l10n.dailynotes;
    await tester.tap(find.text(t.assistantKnowledgeSearch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'photo');
    await tester.pumpAndSettle();
    expect(find.text('Tool setup'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Photo process'));
    await tester.pumpAndSettle();
    expect(find.text('Setup guide'), findsNothing);
    expect(find.widgetWithText(ListTile, 'Others'), findsNothing);
    final childRow = find.widgetWithText(ListTile, 'Tool setup');
    expect(childRow, findsOneWidget);
    await tester.tap(childRow);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, note.title));
    await tester.pumpAndSettle();
    expect(tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage)).note!.id,
        note.id);
    expect(store.pendingOperationCount, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('assistant organize starts at roots but search finds children', (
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
      final root = await store.createTopic('Tools');
      final child = await store.createTopic('Setup', parentId: root.id);
      await store.createTopic('Checks', parentId: child.id);
      await store.createTopic('Other root');
    });
    final pending = store.pendingOperationCount;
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
    final text = l10n.dailynotes;
    Finder topic(String title) => find.widgetWithText(ListTile, title);
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text(text.assistantKnowledgeOrganize));
    expect(topic('Tools'), findsOneWidget);
    expect(topic('Other root'), findsOneWidget);
    expect(topic('Setup'), findsNothing);
    expect(topic('Checks'), findsNothing);
    await tap(topic('Tools'));
    expect(topic('Setup'), findsOneWidget);
    expect(topic('Checks'), findsNothing);
    await tap(topic('Setup'));
    expect(topic('Checks'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tap(find.text(text.assistantKnowledgeSearch));
    await tester.enterText(find.byType(TextField), 'checks');
    await tester.pumpAndSettle();
    expect(topic('Checks'), findsOneWidget);
    expect(topic('Tools'), findsNothing);
    expect(store.pendingOperationCount, pending);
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
    final clear = find.byKey(const ValueKey('assistant-knowledge-clear-query'));
    expect(clear, findsNothing);
    await tester.enterText(find.byType(TextField), 'not-found-task');
    await tester.pumpAndSettle();
    expect(find.text(t.assistantKnowledgeNoMatches), findsOneWidget);
    expect(clear.hitTestable(), findsOneWidget);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(clear, findsNothing);
    expect(find.text(t.assistantKnowledgeSearchHint), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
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
  testWidgets('assistant topic shows untitled rows and opens the right note', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final notes = (await tester.runAsync(() async {
      await store.open();
      final topic = await store.createTopic('Untitled note topic');
      final a = await store.saveNote(title: '', body: 'Alpha topic body');
      final b = await store.saveNote(title: '', body: 'Beta topic body');
      await store.linkNote(a.id, topic.id);
      await store.linkNote(b.id, topic.id);
      return [a, b];
    }))!;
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
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    await tester.tap(find.text(t.assistantKnowledgeOrganize));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Untitled note topic'));
    await tester.pumpAndSettle();
    expect(find.text(t.untitledNote), findsNWidgets(2));
    for (final original in notes) {
      final row = find.widgetWithText(ListTile, original.body);
      expect(
        find.descendant(of: row, matching: find.text(t.untitledNote)),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, original.id);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft));
      await tester.pumpAndSettle();
    }
    expect(store.pendingOperationCount, operations);
    for (final note in store.notes) {
      expect(note.title, isEmpty);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
