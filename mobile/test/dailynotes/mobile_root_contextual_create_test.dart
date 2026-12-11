import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_assistant/src/data/llm_provider_repository.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/diary/rich_diary_page.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_envelope.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/task_groups.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todo_editor_page.dart';
import 'package:moodiary_mobile/app/router/router.dart';
import 'package:moodiary_mobile/app/shell/root_shell.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:moodiary_sync/moodiary_sync.dart';
import 'package:mui/mui.dart';

class _IdleSyncRunner implements SyncRunner {
  @override
  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PausedUnlinkStore extends DailyNotesStore {
  _PausedUnlinkStore(super.database);

  final release = Completer<void>();
  final calls = <(String, String)>[];

  @override
  Future<void> unlinkNote(String noteId, String topicId) async {
    calls.add((noteId, topicId));
    await release.future;
    await super.unlinkNote(noteId, topicId);
  }
}

void main() {
  late MoodiaryDatabase database;
  late DiaryRepository diaries;

  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  setUp(() {
    database = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    diaries = DiaryRepository(database);
    final secure = MemorySecureKVStorage();
    getIt.registerSingleton<MoodiaryDatabase>(database);
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    getIt.registerSingleton<ISecureKVStorage>(secure);
    getIt.registerSingleton<DiaryRepository>(diaries);
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(database));
    getIt.registerSingleton<PlaceRepository>(PlaceRepository(database));
    getIt.registerSingleton<OpenDiaryRegistry>(OpenDiaryRegistry());
    getIt.registerSingleton<SyncPendingTracker>(SyncPendingTracker());
    getIt.registerSingleton<SyncDirtyTracker>(SyncDirtyTracker());
    final sync = _IdleSyncRunner();
    getIt.registerSingleton<SyncRunner>(
      sync,
      dispose: (_) => sync.status.dispose(),
    );
    getIt.registerSingleton<LlmProviderRepository>(
      LlmProviderRepository(database, secure),
    );
    MoodiaryKVs.assistantDisclaimerAccepted.set(true);
  });

  tearDown(() async {
    await getIt.reset();
    await database.close();
  });

  Finder navItem(Finder child) =>
      find.descendant(of: find.byType(MNavBar), matching: child);

  Future<GoRouter> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = createMobileRouter(
      navigatorKey: GlobalKey<NavigatorState>(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp.router(
            routerConfig: router,
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              af.AppFlowyEditorLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (context, child) =>
                // Match the application's current Material wrapper.
                // ignore: deprecated_member_use
                MaterialUiCompatibilityBridge(child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(tester.takeException(), isNull);
    return router;
  }

  Future<void> tapTab(WidgetTester tester, String label, int index) async {
    await tester.tap(navItem(find.text(label)));
    await tester.pumpAndSettle();
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, index);
    expect(tester.takeException(), isNull);
  }

  Future<void> tapAction(WidgetTester tester, String tooltip) async {
    final action = navItem(find.byTooltip(tooltip));
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> expectTabAndUnmount(
    WidgetTester tester,
    int index,
    String tooltip,
  ) async {
    expect(find.text(l10n.dailynotes.unsavedChanges), findsNothing);
    expect(find.byType(MobileRootShell), findsOneWidget);
    expect(tester.widget<MNavBar>(find.byType(MNavBar)).selectedIndex, index);
    expect(navItem(find.byTooltip(tooltip)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  Future<void> backToTab(
    WidgetTester tester,
    int index,
    String tooltip, {
    bool useToolbar = false,
  }) async {
    if (useToolbar) {
      await tester.tap(find.byType(BackButton));
    } else {
      await tester.binding.handlePopRoute();
    }
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, index, tooltip);
  }

  testWidgets('bottom diary action opens the real new diary route', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.app.homePageAddDiaryButton;
    await tapAction(tester, action);
    expect(
      GoRouterState.of(tester.element(find.byType(RichDiaryPage))).uri.path,
      NewDiaryRoute.path,
    );
    final page = tester.widget<RichDiaryPage>(find.byType(RichDiaryPage));
    expect(page.diary, isNull);
    expect(page.categoryId, isNull);
    await backToTab(tester, 0, action);
    expect(await diaries.getAllDiaries(), isEmpty);
  });

  testWidgets('bottom todo action opens a new task for the selected day', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.dailynotes.addTask;
    await tapTab(tester, l10n.dailynotes.todosTitle, 1);
    final today = DateTime.now();
    final day = today.day == 15 ? 14 : 15;
    final chosenDay = DateTime(today.year, today.month, day);
    await tester.tap(find.byTooltip(l10n.dailynotes.chooseDate));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(CalendarDatePicker),
        matching: find.text(day.toString()),
      ),
    );
    await tester.pumpAndSettle();
    await tapAction(tester, action);
    final page = tester.widget<DailyNotesTodoEditorPage>(
      find.byType(DailyNotesTodoEditorPage),
    );
    expect(page.task, isNull);
    expect(page.initialDueDate, taskCalendarDay(chosenDay));
    expect(page.store.tasks, isEmpty);
    await backToTab(tester, 1, action, useToolbar: true);
    expect(page.store.tasks, isEmpty);
  });

  testWidgets('untouched todo returns without an alert after focus moves', (
    tester,
  ) async {
    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);
    await tapAction(tester, text.addTask);
    final store = tester
        .widget<DailyNotesTodoEditorPage>(find.byType(DailyNotesTodoEditorPage))
        .store;
    await tester.tap(find.widgetWithText(TextField, text.todoDetails));
    await tester.pumpAndSettle();

    await backToTab(tester, 1, text.addTask);
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);
  });

  testWidgets('todo text and date edits retain the discard confirmation', (
    tester,
  ) async {
    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.todosTitle, 1);
    await tapAction(tester, text.addTask);
    final store = tester
        .widget<DailyNotesTodoEditorPage>(find.byType(DailyNotesTodoEditorPage))
        .store;
    final title = find
        .descendant(
          of: find.byType(DailyNotesTodoEditorPage),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(title, 'R10 unsaved task');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text(text.unsavedChanges), findsOneWidget);
    await tester.tap(find.text(text.keepEditing));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(title).controller!.text,
      'R10 unsaved task',
    );

    await tester.enterText(title, '');
    await tester.tap(find.byTooltip(text.clearDate));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(text.unsavedChanges), findsOneWidget);

    await tester.tap(find.text(text.discardChanges));
    await tester.pumpAndSettle();
    await expectTabAndUnmount(tester, 1, text.addTask);
    expect(store.tasks, isEmpty);
    expect(store.pendingOperationCount, 0);
  });

  testWidgets(
    'bottom notes action opens the editor in the selected nested folder',
    (tester) async {
      final seed = DailyNotesStore(database);
      await seed.open();
      final parent = await seed.createFolder('R10 parent');
      final child = await seed.createFolder('R10 nested', parentId: parent.id);
      seed.dispose();
      await mount(tester);
      final action = l10n.dailynotes.create;
      await tapTab(tester, l10n.dailynotes.notesTitle, 2);
      await tester.tap(find.text(l10n.dailynotes.allFolders));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(parent.id)),
          matching: find.byIcon(LucideIcons.chevronDown),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey(child.id)),
          matching: find.text('R10 nested'),
        ),
      );
      await tester.pumpAndSettle();
      await tapAction(tester, action);
      final page = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(page.note, isNull);
      expect(page.folderId, child.id);
      expect(page.store.notes, isEmpty);
      await backToTab(tester, 2, action);
      expect(page.store.notes, isEmpty);
    },
  );

  testWidgets('body-only note can be found by its displayed card title', (
    tester,
  ) async {
    const body = 'R065 synthetic body';
    final labels = l10n.dailynotes;
    await mount(tester);
    await tapTab(tester, labels.notesTitle, 2);
    expect(find.text(labels.noNotes), findsOneWidget);
    await tapAction(tester, labels.create);
    final editor = tester.widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor));
    await editor.editorState.insertText(0, body, path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byTooltip(labels.savedLocally), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();
    expect(find.text(labels.untitledNote), findsOneWidget);
    await tester.tap(find.byTooltip(labels.searchNotes));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), labels.untitledNote);
    await tester.pumpAndSettle();
    expect(find.text(body), findsOneWidget);
    await tester.tap(find.text(body));
    await tester.pumpAndSettle();
    final page = tester.widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage));
    expect(page.note!.id, page.store.notes.single.id);
    expect(page.note!.title.trim(), isEmpty);
    expect(page.note!.body, body);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('nested folder note survives save, return and reopen', (
    tester,
  ) async {
    const title = 'R012 synthetic title';
    const body = 'R012 synthetic body';
    const folderName = 'R012 child';
    final seed = DailyNotesStore(database);
    await seed.open();
    final parent = await seed.createFolder('R012 parent');
    final child = await seed.createFolder(folderName, parentId: parent.id);
    expect(seed.notes, isEmpty);
    seed.dispose();

    final text = l10n.dailynotes;
    await mount(tester);
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(ActionChip, folderName));
    await tester.pumpAndSettle();
    await tapAction(tester, text.create);

    final titleField = find.descendant(
      of: find.byKey(const ValueKey('note-document-header')),
      matching: find.byType(TextField),
    );
    af.EditorState editor() => tester
        .widget<af.AppFlowyEditor>(find.byType(af.AppFlowyEditor))
        .editorState;
    await tester.enterText(titleField, title);
    await editor().insertText(0, body, path: [0]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byTooltip(text.savedLocally), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.arrowLeft));
    await tester.pumpAndSettle();

    // The selected folder appears both in its chip and as the list heading.
    expect(find.text(folderName), findsNWidgets(2));
    expect(find.text(text.allNotes), findsOneWidget);
    await tester.ensureVisible(find.text(title));
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(titleField).controller!.text, title);
    expect(DailyNotesDocumentEnvelope.plainText(editor().document), body);

    final persisted = DailyNotesStore(database);
    await persisted.open();
    final note = persisted.notes.single;
    expect(
      note.id,
      tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note!
          .id,
    );
    expect(note.folderId, child.id);
    expect(note.title, title);
    expect(note.body, body);
    expect(persisted.notes.where((entry) => entry.folderId == null), isEmpty);
    persisted.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge bottom action uses the visible parent or root', (
    tester,
  ) async {
    const rootTitle = 'R013 root';
    const childTitle = 'R013 child';
    const secondRootTitle = 'R013 second root';
    const canceledTitle = 'R013 canceled';

    await mount(tester);
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    Finder dialogText(String value) =>
        find.descendant(of: dialog, matching: find.text(value));
    Finder topicTile(String value) => find.widgetWithText(ListTile, value);

    Future<void> openTopicDialog(String expectedTitle) async {
      await tapAction(tester, text.create);
      expect(dialog, findsOneWidget);
      expect(dialogText(expectedTitle), findsOneWidget);
      expect(find.byType(RichNoteEditorPage), findsNothing);
    }

    Future<void> typeTopic(String title) async {
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        title,
      );
      await tester.pumpAndSettle();
    }

    Future<void> pressDialog(String action) async {
      await tester.tap(dialogText(action));
      await tester.pumpAndSettle();
    }

    await openTopicDialog(text.newTopic);
    await typeTopic('   ');
    await pressDialog(text.confirm);
    expect(dialog, findsOneWidget);
    await typeTopic(rootTitle);
    await pressDialog(text.confirm);
    expect(dialog, findsNothing);
    expect(topicTile(rootTitle), findsOneWidget);

    await tester.tap(topicTile(rootTitle));
    await tester.pumpAndSettle();
    expect(find.text(text.subtopics), findsOneWidget);
    await openTopicDialog(text.newSubtopic);
    await typeTopic(canceledTitle);
    await pressDialog(text.cancel);
    expect(dialog, findsNothing);
    expect(topicTile(canceledTitle), findsNothing);

    await openTopicDialog(text.newSubtopic);
    await typeTopic(childTitle);
    await pressDialog(text.confirm);
    expect(dialog, findsNothing);
    expect(topicTile(childTitle), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text(text.rootTopics), findsOneWidget);
    expect(topicTile(childTitle), findsNothing);
    await openTopicDialog(text.newTopic);
    await typeTopic(secondRootTitle);
    await pressDialog(text.confirm);
    expect(topicTile(rootTitle), findsOneWidget);
    expect(topicTile(secondRootTitle), findsOneWidget);
    expect(topicTile(childTitle), findsNothing);

    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.topics, hasLength(3));
    final root = persisted.topics.singleWhere((t) => t.title == rootTitle);
    final child = persisted.topics.singleWhere((t) => t.title == childTitle);
    final secondRoot = persisted.topics.singleWhere(
      (t) => t.title == secondRootTitle,
    );
    expect(root.parentId, isNull);
    expect(child.parentId, root.id);
    expect(secondRoot.parentId, isNull);
    expect(persisted.notes, isEmpty);
    expect(persisted.pendingOperationCount, 3);
    persisted.dispose();
    await expectTabAndUnmount(tester, 2, text.create);
  });

  testWidgets(
    'topic detail groups are distinct and retain linked note identity',
    (tester) async {
      const parentTitle = 'R014 parent topic';
      const noteTitle = 'R014 existing linked note';
      final seed = DailyNotesStore(database);
      await seed.open();
      final parent = await seed.createTopic(parentTitle);
      for (var i = 0; i < 32; i++) {
        await seed.createTopic('R014 child $i', parentId: parent.id);
      }
      final children = seed.topics
          .where((t) => t.parentId == parent.id)
          .toList();
      final note = await seed.saveNote(
        title: noteTitle,
        body: 'R014 sample body',
      );
      await seed.linkNote(note.id, parent.id);
      seed.dispose();

      await mount(tester);
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();
      final text = l10n.dailynotes;
      await tapTab(tester, text.notesTitle, 2);
      await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
      await tester.pumpAndSettle();
      final childGroup = find.byKey(
        const ValueKey('knowledge-subtopics-group'),
      );
      final noteGroup = find.byKey(
        const ValueKey('knowledge-linked-notes-group'),
      );
      expect(childGroup, findsNothing);
      expect(noteGroup, findsNothing);
      await tester.tap(find.widgetWithText(ListTile, parentTitle));
      await tester.pumpAndSettle();

      expect(childGroup, findsOneWidget);
      expect(
        find.descendant(of: childGroup, matching: find.text(text.subtopics)),
        findsOneWidget,
      );
      final firstChild = find.descendant(
        of: childGroup,
        matching: find.widgetWithText(ListTile, children.first.title),
      );
      expect(firstChild.hitTestable(), findsOneWidget);
      expect(find.text(children.last.title, skipOffstage: false), findsNothing);
      await tester.tap(firstChild);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, children.first.title), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, parentTitle), findsOneWidget);

      final detailScroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      final endChild = find.descendant(
        of: childGroup,
        matching: find.widgetWithText(ListTile, children.last.title),
      );
      await tester.scrollUntilVisible(endChild, 280, scrollable: detailScroll);
      expect(endChild, findsOneWidget);
      final linkedNote = find.descendant(
        of: noteGroup,
        matching: find.text(noteTitle),
      );
      await tester.scrollUntilVisible(
        linkedNote,
        280,
        scrollable: detailScroll,
      );
      expect(
        find.descendant(of: noteGroup, matching: find.text(text.linkedNotes)),
        findsOneWidget,
      );
      expect(noteGroup, findsOneWidget);
      expect(linkedNote.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(linkedNote);
      await tester.pumpAndSettle();
      final editor = tester.widget<RichNoteEditorPage>(
        find.byType(RichNoteEditorPage),
      );
      expect(editor.note!.id, note.id);
      expect(editor.store.notes, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('ordinary note card keeps overflow count visible at 320 dp', (
    tester,
  ) async {
    const longA =
        'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    const longB =
        'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
    final store = DailyNotesStore(database);
    await store.open();
    await store.saveNote(title: 'R031 no tags', body: 'Body 0');
    await store.saveNote(
      title: 'R031 two tags',
      body: 'Body 2',
      tags: ['small-A', 'small-B'],
    );
    final target = await store.saveNote(
      title: 'R031 four tags',
      body: 'Body 4',
      tags: [longA, longB, 'folded-C', 'folded-D'],
    );
    store.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    await tapTab(tester, l10n.dailynotes.notesTitle, 2);
    final zero = find.widgetWithText(DailyNoteCard, 'R031 no tags');
    final two = find.widgetWithText(DailyNoteCard, 'R031 two tags');
    final four = find.widgetWithText(DailyNoteCard, 'R031 four tags');
    Finder tagText(Finder card) => find.descendant(
      of: card,
      matching: find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data?.startsWith('#') ?? false),
      ),
    );
    expect(tagText(zero), findsNothing);
    expect(tester.widget<Text>(tagText(two)).data, '#small-A  #small-B');
    final tag = tester.widget<Text>(tagText(four)).data!;
    expect(tag, startsWith('#$longA  #$longB'));
    expect(tag, isNot(contains('folded-C')));
    expect(tag, isNot(contains('folded-D')));
    final independent = find.descendant(of: four, matching: find.text('+2'));
    final rendered = find.descendant(
      of: tagText(four),
      matching: find.byType(RichText),
    );
    final paragraph = tester.renderObject<RenderParagraph>(rendered);
    final offset = tag.indexOf('+2');
    final separate = independent.evaluate().isNotEmpty;
    if (separate) {
      final counter = tester.getRect(independent);
      final labels = tester.getRect(tagText(four));
      final card = tester.getRect(four);
      expect(counter.width, greaterThan(0));
      expect(counter.left, greaterThanOrEqualTo(labels.right));
      expect(counter.right, lessThanOrEqualTo(card.right));
      expect(counter.center.dy, closeTo(labels.center.dy, 0.5));
      final counterParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: independent, matching: find.byType(RichText)),
      );
      expect(
        counterParagraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 2),
        ),
        isNotEmpty,
      );
    }
    final painted =
        offset >= 0 &&
        paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: offset, extentOffset: offset + 2),
                )
                .length >
            0;
    await tester.tap(find.text('R031 four tags'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RichNoteEditorPage>(find.byType(RichNoteEditorPage))
          .note
          ?.id,
      target.id,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(
      separate || painted,
      isTrue,
      reason: 'The +2 count must have its own visible paragraph or real selection box',
    );
  });

  testWidgets('knowledge root and ordinary note use matching title hierarchy', (
    tester,
  ) async {
    const rootTitle = 'R015 root topic with a long synthetic title';
    const noteTitle = 'R015 ordinary note with a long synthetic title';
    final seed = DailyNotesStore(database);
    await seed.open();
    final root = await seed.createTopic(rootTitle);
    const childTitle = 'R015 existing child';
    await seed.createTopic(childTitle, parentId: root.id);
    await seed.saveNote(title: noteTitle, body: 'R015 synthetic summary');
    seed.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    final noteFinder = find.text(noteTitle);
    final noteLabel = tester.widget<Text>(noteFinder);
    expect(noteLabel.maxLines, 1);
    TextStyle renderedStyle(Finder title) => tester
        .widget<RichText>(
          find.descendant(of: title, matching: find.byType(RichText)),
        )
        .text
        .style!;
    final ordinaryStyle = renderedStyle(noteFinder);

    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    final rootTile = find.widgetWithText(ListTile, rootTitle);
    final rootFinder = find.descendant(
      of: rootTile,
      matching: find.text(rootTitle),
    );
    final topicLabel = tester.widget<Text>(rootFinder);
    expect(topicLabel.maxLines, 1);
    expect(topicLabel.overflow, TextOverflow.ellipsis);
    final topicStyle = renderedStyle(rootFinder);
    expect(topicStyle.fontSize, ordinaryStyle.fontSize);
    expect(topicStyle.fontWeight, ordinaryStyle.fontWeight);
    expect(topicLabel.style, noteLabel.style);

    await tester.tap(rootTile);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, rootTitle), findsOneWidget);
    expect(
      find.byKey(const ValueKey('knowledge-subtopics-group')),
      findsOneWidget,
    );
    expect(find.widgetWithText(ListTile, childTitle), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('topic link result is brief until details are expanded', (
    tester,
  ) async {
    const topicTitle = 'R017 topic';
    const selectedTitle = 'R017 chosen note';
    const untouchedTitle = 'R017 untouched note';
    final seed = DailyNotesStore(database);
    await seed.open();
    final topic = await seed.createTopic(topicTitle);
    final selectedNote = await seed.saveNote(
      title: selectedTitle,
      body: 'R017',
    );
    await seed.saveNote(title: untouchedTitle, body: 'R017');
    seed.dispose();

    await mount(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    await tapTab(tester, text.notesTitle, 2);
    await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, topicTitle));
    await tester.pumpAndSettle();

    final link = find.widgetWithText(TextButton, text.linkNotes);
    final result = find.byKey(const ValueKey('topic-link-result'));
    Future<void> selectNote() async {
      await tester.tap(link);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, selectedTitle));
      await tester.pumpAndSettle();
    }

    await selectNote();
    await tester.tap(find.text(text.cancel));
    await tester.pumpAndSettle();
    expect(result, findsNothing);
    expect(find.text(text.noLinkedNotes), findsOneWidget);

    await selectNote();
    await tester.tap(find.text(text.confirm));
    await tester.pumpAndSettle();
    final persisted = DailyNotesStore(database);
    await persisted.open();
    expect(persisted.notesForTopic(topic.id).single.id, selectedNote.id);
    expect(persisted.notes, hasLength(2));
    persisted.dispose();

    expect(result, findsOneWidget);
    expect(
      find.descendant(
        of: result,
        matching: find.byWidgetPredicate((widget) {
          return widget is Text &&
              (widget.data?.contains(text.linked) ?? false) &&
              (widget.data?.contains('1') ?? false);
        }),
      ),
      findsOneWidget,
    );
    final details = find.byKey(const ValueKey('topic-link-result-details'));
    expect(details, findsOneWidget);
    Finder resultText(String title) =>
        find.descendant(of: result, matching: find.text(title));
    expect(resultText(selectedTitle).hitTestable(), findsNothing);
    await tester.tap(
      find.descendant(of: details, matching: find.text(text.linkedNotes)),
    );
    await tester.pumpAndSettle();
    expect(resultText(selectedTitle).hitTestable(), findsOneWidget);
    expect(resultText(untouchedTitle), findsNothing);
    await tester.tap(resultText(text.confirm));
    await tester.pumpAndSettle();
    expect(result, findsNothing);
    expect(find.text(selectedTitle).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'topic management safely unlinks selected relations with partial results',
    (tester) async {
      const topicTitle = 'Selected topic';
      var armed = false;
      var attempted = 0;
      final store = DailyNotesStore(
        database,
        beforeOutboxWrite: () async {
          if (armed && ++attempted == 2) {
            throw StateError('synthetic second-transaction failure');
          }
        },
      );
      addTearDown(store.dispose);
      await store.open();
      final topic = await store.createTopic(topicTitle);
      final other = await store.createTopic('Other topic');
      final first = await store.saveNote(title: 'Chosen alpha', body: 'A');
      final second = await store.saveNote(title: 'Chosen beta', body: 'B');
      final fixed = await store.saveNote(title: 'Untouched gamma', body: 'C');
      final originals = {first.id: 'A', second.id: 'B', fixed.id: 'C'};
      for (final note in [first, second, fixed]) {
        await store.linkNote(note.id, topic.id);
        await store.linkNote(note.id, other.id);
      }

      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesNotesPage(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = l10n.dailynotes;
      await tester.tap(find.widgetWithText(Tab, text.knowledgeBase));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, topicTitle));
      await tester.pumpAndSettle();

      final manage = find.byKey(const ValueKey('topic-links-manage'));
      final selection = find.byKey(const ValueKey('topic-links-select'));
      final confirmation = find.byKey(const ValueKey('topic-links-confirm'));
      final result = find.byKey(const ValueKey('topic-links-result'));
      Finder inside(Finder parent, Finder matching) =>
          find.descendant(of: parent, matching: matching);
      Finder action(Finder parent, String label) => inside(
        parent,
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      Future<void> tap(Finder target) async {
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> select(List<DailyNote> notes) async {
        await tap(manage);
        expect(selection, findsOneWidget);
        for (final note in notes) {
          await tap(
            inside(
              selection,
              find.widgetWithText(CheckboxListTile, note.title),
            ),
          );
        }
        await tap(action(selection, text.unlink));
        expect(confirmation, findsOneWidget);
        for (final note in notes) {
          expect(
            inside(confirmation, find.textContaining(note.title)),
            findsWidgets,
          );
        }
      }

      Set<String> idsFor(String topicId) =>
          store.notesForTopic(topicId).map((note) => note.id).toSet();
      final allIds = originals.keys.toSet();
      final pending = store.pendingOperationCount;
      await select([first, second]);
      expect(idsFor(topic.id), allIds);
      await tap(action(confirmation, text.cancel));
      expect(result, findsNothing);
      expect(idsFor(topic.id), allIds);
      expect(store.pendingOperationCount, pending);

      await select([first, second]);
      armed = true;
      await tap(action(confirmation, text.confirm));
      armed = false;
      expect(attempted, 2);
      expect(result, findsOneWidget);
      final kept = [
        first,
        second,
      ].singleWhere((n) => idsFor(topic.id).contains(n.id));
      final unlinked = [first, second].singleWhere((n) => n.id != kept.id);
      void expectCount(String tag, int count) {
        final f = inside(result, find.byKey(ValueKey('topic-links-$tag')));
        expect(f, findsOneWidget);
        final caption = tester.widget<Text>(f).data!;
        expect(
          RegExp(r'[0-9]+').allMatches(caption).map((m) => m.group(0)),
          contains('$count'),
        );
      }

      expectCount('success', 1);
      expectCount('failure', 1);
      expect(inside(result, find.textContaining(unlinked.title)), findsWidgets);
      final failureDetails = find.byKey(
        const ValueKey('topic-links-failure-details'),
      );
      expect(inside(result, failureDetails), findsOneWidget);
      expect(inside(result, find.textContaining(kept.title)), findsNothing);
      final realWriteFailure = find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == '本机关联写入失败，未确认解除。',
      );
      expect(inside(result, realWriteFailure), findsNothing);
      await tap(inside(failureDetails, find.text('查看失败详情')));
      expect(
        inside(failureDetails, find.textContaining(kept.title)),
        findsWidgets,
      );
      expect(inside(failureDetails, realWriteFailure), findsOneWidget);
      expect(
        inside(failureDetails, find.textContaining(unlinked.title)),
        findsNothing,
      );
      expect(
        inside(
          result,
          find.textContaining('synthetic second-transaction failure'),
        ),
        findsNothing,
      );
      await tap(inside(failureDetails, find.text('查看失败详情')));
      expect(inside(result, find.textContaining(kept.title)), findsNothing);
      expect(idsFor(topic.id), {fixed.id, kept.id});
      expect(idsFor(other.id), allIds);
      expect({for (final n in store.notes) n.id: n.body}, originals);
      expect(store.pendingOperationCount, pending + 1);
      await tap(
        inside(result, find.byWidgetPredicate((w) => w is ButtonStyleButton)),
      );
      expect(find.widgetWithText(AppBar, topicTitle), findsOneWidget);

      await select([kept]);
      await tap(action(confirmation, text.confirm));
      expectCount('success', 1);
      expectCount('failure', 0);
      expect(inside(result, failureDetails), findsNothing);
      expect(idsFor(topic.id), {fixed.id});
      expect(idsFor(other.id), allIds);
      expect({for (final n in store.notes) n.id: n.body}, originals);
      expect(store.pendingOperationCount, pending + 2);
      await tap(
        inside(result, find.byWidgetPredicate((w) => w is ButtonStyleButton)),
      );
      expect(find.widgetWithText(AppBar, topicTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('repeated confirm taps submit a pending unlink batch once', (
    tester,
  ) async {
    final store = _PausedUnlinkStore(database);
    addTearDown(store.dispose);
    await store.open();
    final topic = await store.createTopic('R026 topic');
    final first = await store.saveNote(title: 'R026 first', body: 'A');
    final second = await store.saveNote(title: 'R026 second', body: 'B');
    for (final note in [first, second]) {
      await store.linkNote(note.id, topic.id);
    }
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesNotesPage(store: store),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final text = l10n.dailynotes;
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(Tab, text.knowledgeBase));
    await tap(find.widgetWithText(ListTile, topic.title));
    await tap(find.byKey(const ValueKey('topic-links-manage')));
    for (final note in [first, second]) {
      await tap(find.widgetWithText(CheckboxListTile, note.title));
    }
    await tap(find.widgetWithText(TextButton, text.unlink));
    final confirm = find.descendant(
      of: find.byKey(const ValueKey('topic-links-confirm')),
      matching: find.widgetWithText(TextButton, text.confirm),
    );
    final position = tester.getCenter(confirm.hitTestable());
    await tester.tapAt(position);
    await tester.pump();
    expect(store.calls, hasLength(1));
    await tester.tapAt(position);
    await tester.pump();
    expect(store.calls, hasLength(1));
    expect(store.pendingOperationCount, pending);
    store.release.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic-links-result')), findsOneWidget);
    expect(
      store.calls,
      unorderedEquals([(first.id, topic.id), (second.id, topic.id)]),
    );
    expect(store.pendingOperationCount, pending + 2);
    expect(store.notesForTopic(topic.id), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('bottom assistant action opens the real new conversation route', (
    tester,
  ) async {
    await mount(tester);
    final action = l10n.assistant.newChat;
    await tapTab(tester, l10n.app.homeNavigatorAssistant, 3);
    expect(
      tester.widget<AssistantPage>(find.byType(AssistantPage)).homeActions,
      isNotNull,
    );
    await tapAction(tester, action);
    expect(
      GoRouterState.of(tester.element(find.byType(AssistantPage))).uri.path,
      AssistantConversationRoute.path,
    );
    final page = tester.widget<AssistantPage>(find.byType(AssistantPage));
    expect(page.homeActions, isNull);
    expect(page.initialSessionId, isNull);
    await backToTab(tester, 3, action);
  });
}
