import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_archive_page.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_drawer.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

Widget _app(Widget home) => TranslationProvider(
  child: MaterialApp(
    theme: buildMuiTheme(brightness: Brightness.light),
    localizationsDelegates: const [
      AppFlowyEditorLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
      GlobalMuiLocalizations.delegate,
    ],
    builder: (context, child) => MaterialUiCompatibilityBridge(child: child!),
    home: home,
  ),
);

Future<void> _menu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('note-document-more')));
  await tester.pumpAndSettle();
}

Future<void> _archiveAction(WidgetTester tester) async {
  await _menu(tester);
  await tester.tap(find.byKey(const ValueKey('note-document-archive')));
  await tester.pumpAndSettle();
}

Future<void> _unlock(WidgetTester tester) async {
  await tester.tap(find.byTooltip('解锁编辑'));
  await tester.pumpAndSettle();
}

class _DelayedStore extends DailyNotesStore {
  _DelayedStore(super.database);
  final gate = Completer<void>();
  int archiveRequests = 0;

  @override
  Future<void> setNoteArchived(String id, {required bool archived}) async {
    archiveRequests++;
    await gate.future;
    await super.setNoteArchived(id, archived: archived);
  }
}

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  testWidgets('DN-274 archive topic opens original folder and returns', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await tester.binding.setSurfaceSize(const Size(400, 920));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await store.open();
    final root = await store.createFolder('Projects');
    final other = await store.createFolder('Personal');
    final folder = await store.createFolder('Trips', parentId: root.id);
    final namesake = await store.createFolder('Trips', parentId: other.id);
    final child = await store.createFolder('Maps', parentId: folder.id);
    await store.createFolder('Empty', parentId: folder.id);
    final topic = await store.createTopic('Routes');
    Future<DailyNote> archive(String body, String? folderId) async {
      final n = await store.saveNote(title: 'Plan', body: body, folderId: folderId);
      await store.setNoteArchived(n.id, archived: true);
      return n;
    }

    final source = await archive('Source', folder.id);
    final peer = await archive('Peer', folder.id);
    final nested = await archive('Nested', child.id);
    await archive('Wrong branch', namesake.id);
    await archive('Loose', null);
    await store.saveNote(title: 'Plan', body: 'Active', folderId: folder.id);
    await store.linkNote(source.id, topic.id);
    final pending = store.pendingOperationCount;
    final shell = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(
      _app(Scaffold(key: shell, drawer: DailyNotesDrawer(store: store))),
    );
    shell.currentState!.openDrawer();
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    Future<void> location() async {
      await _menu(tester);
      await tap(find.byKey(const ValueKey('note-archived-folder')));
    }

    await tap(find.text('归档管理'));
    await tap(find.text('Loose'));
    await location();
    expect(find.text(l10n.dailynotes.uncategorized), findsOneWidget);
    expect(find.text('Projects'), findsNothing);
    await tap(find.text('Loose'));
    await back();
    await tap(find.widgetWithText(Tab, '知识库'));
    await tap(find.text('Routes'));
    await tap(find.text('Source'));
    final editor = find.byType(RichNoteEditorPage);
    final original = tester.state(editor);
    await location();
    expect(find.text('Projects / Trips'), findsOneWidget);
    for (final hidden in ['Active', 'Wrong branch', 'Nested', 'Empty', 'Loose']) {
      expect(find.text(hidden), findsNothing);
    }
    await tap(find.text('Peer'));
    expect(tester.widget<RichNoteEditorPage>(editor).note!.id, peer.id);
    await back();
    await tap(find.text('Maps'));
    expect(find.text('Projects / Trips / Maps'), findsOneWidget);
    expect(find.text('Source'), findsNothing);
    await tap(find.text('Nested'));
    expect(tester.widget<RichNoteEditorPage>(editor).note!.id, nested.id);
    await back();
    await store.setNoteArchived(nested.id, archived: false);
    await tester.tap(find.text('Nested').hitTestable());
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(find.text('Maps'), findsNothing);
    expect(find.text('Projects / Trips'), findsOneWidget);
    await tap(find.text('Source'));
    expect(tester.state(editor), same(original));
    expect(find.byTooltip('解锁编辑'), findsOneWidget);
    await back();
    expect(find.text('Source'), findsOneWidget);
    expect(find.text('Peer'), findsNothing);
    expect(store.archivedNotes.singleWhere((n) => n.id == source.id).folderId, folder.id);
    expect(store.pendingOperationCount, pending);
  });

  testWidgets('DN-273 archived note opens its direct topic paths and peers', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await tester.binding.setSurfaceSize(const Size(400, 920));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await store.open();
    final root = await store.createTopic('Projects');
    final leaf = await store.createTopic('Trips', parentId: root.id);
    final other = await store.createTopic('Trips');
    final source = await store.saveNote(title: 'Plan', body: 'Source');
    final peer = await store.saveNote(title: 'Plan', body: 'Peer');
    final active = await store.saveNote(title: 'Plan', body: 'Private');
    for (final n in [source, peer, active]) {
      await store.linkNote(n.id, leaf.id);
    }
    await store.linkNote(source.id, other.id);
    await store.setNoteArchived(source.id, archived: true);
    await store.setNoteArchived(peer.id, archived: true);
    final pending = store.pendingOperationCount;
    final shell = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(
      _app(Scaffold(key: shell, drawer: DailyNotesDrawer(store: store))),
    );
    shell.currentState!.openDrawer();
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tap(find.text('归档管理'));
    await tap(find.text('Source'));
    final editor = find.byType(RichNoteEditorPage);
    final original = tester.state(editor);
    await _menu(tester);
    await tap(find.byKey(const ValueKey('note-archived-topics')));
    expect(find.text('Trips'), findsOneWidget);
    expect(find.text('Projects'), findsNothing);
    await tap(find.text('Projects / Trips'));
    expect(find.text('Private'), findsNothing);
    await tap(find.text('Peer'));
    expect(tester.widget<RichNoteEditorPage>(editor).note!.id, peer.id);
    expect(find.byTooltip('解锁编辑'), findsOneWidget);
    await back();
    expect(find.text('Peer'), findsOneWidget);
    expect(store.pendingOperationCount, pending);
    // A stale card must not open a note that just left the archive.
    await store.setNoteArchived(peer.id, archived: false);
    await tester.tap(find.text('Peer').hitTestable());
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(find.text('Peer'), findsNothing);
    await tap(find.text('Source'));
    expect(tester.state(editor), same(original));
    expect(find.byTooltip('解锁编辑'), findsOneWidget);
    await back();
    expect(find.text('Source'), findsOneWidget);
    expect(store.topicsForNote(source.id).map((t) => t.id), unorderedEquals([leaf.id, other.id]));
    expect(store.isNoteArchived(peer.id), isFalse);
    expect(store.isNoteArchived(source.id), isTrue);
    expect(store.pendingOperationCount, pending);
  });

  testWidgets('archive from note, browse folder and restore nearest path', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    getIt.registerSingleton<DiaryRepository>(DiaryRepository(db));
    getIt.registerSingleton<CategoryRepository>(CategoryRepository(db));
    final store = DailyNotesStore(db);
    await store.open();
    final root = await store.createFolder('Projects');
    final child = await store.createFolder('2026', parentId: root.id);
    await store.createFolder('No archived notes');
    final topic = await store.createTopic('Reference');
    final source = EditorState(
      document: Document(
        root: pageNode(children: [paragraphNode(text: 'original text')]),
      ),
    );
    final document = jsonEncode(source.document.toJson());
    source.dispose();
    final note = await store.saveRichNote(
      title: 'Child note',
      plainText: 'original text',
      documentJson: document,
      documentVersion: 1,
      folderId: child.id,
    );
    final retained = await store.saveNote(
      title: 'Root archived',
      body: 'root',
      folderId: root.id,
    );
    await store.setNoteArchived(retained.id, archived: true);
    await store.saveNote(title: 'Normal note', body: 'normal');
    await store.linkNote(note.id, topic.id);
    final pending = store.pendingOperationCount;
    final shell = GlobalKey<ScaffoldState>();
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await getIt.unregister<DiaryRepository>();
      await getIt.unregister<CategoryRepository>();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      _app(
        Scaffold(
          key: shell,
          drawer: DailyNotesDrawer(store: store),
          body: DailyNotesNotesPage(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Child note'), findsOneWidget);
    expect(find.text('Root archived'), findsNothing);
    await tester.tap(find.text('Child note'));
    await tester.pumpAndSettle();
    await _menu(tester);
    expect(
      tester
          .widget<SimpleDialogOption>(
            find.byKey(const ValueKey('note-document-archive')),
          )
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _unlock(tester);
    final editor = tester
        .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
        .editorState;
    editor.selection = Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: 4,
    );
    await tester.pumpAndSettle();
    final selection = editor.selection;
    await _archiveAction(tester);
    expect(find.byType(RichNoteEditorPage), findsOneWidget);
    expect(store.isNoteArchived(note.id), isTrue);
    expect(
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState,
      same(editor),
    );
    expect(editor.selection, selection);
    expect(
      store.notes.firstWhere((n) => n.id == note.id).documentJson,
      document,
    );
    expect(store.topicsForNote(note.id).single.id, topic.id);
    expect(store.pendingOperationCount, pending);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Child note'), findsNothing);
    expect(find.text('Normal note'), findsOneWidget);
    shell.currentState!.openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('归档管理'));
    await tester.pumpAndSettle();
    expect(find.byType(DailyNotesArchivePage), findsOneWidget);
    expect(find.text('日记'), findsOneWidget);
    expect(find.text('长期记录'), findsOneWidget);
    await tester.tap(find.text('日记'));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.dailynotesNavigation.archiveDiaryEmpty),
      findsOneWidget,
    );
    await tester.tap(find.text('笔记'));
    await tester.pumpAndSettle();
    expect(find.text('No archived notes'), findsNothing);
    await tester.tap(find.byKey(ValueKey('archive-folder-${root.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('知识库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('普通笔记'));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('archive-folder-${child.id}')), findsOneWidget);
    expect(
      find.byKey(ValueKey('archive-folder-note-${retained.id}')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('archive-folder-${child.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('archive-folder-note-${note.id}')));
    await tester.pumpAndSettle();
    await _unlock(tester);
    await _menu(tester);
    expect(find.text('取消归档'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('note-document-archive')));
    await tester.pumpAndSettle();
    expect(find.byType(RichNoteEditorPage), findsOneWidget);
    expect(store.isNoteArchived(note.id), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('archive-folder-${child.id}')), findsNothing);
    expect(
      find.byKey(ValueKey('archive-folder-note-${retained.id}')),
      findsOneWidget,
    );
    expect(store.notes.firstWhere((n) => n.id == note.id).folderId, child.id);
    expect(store.topicsForNote(note.id).single.id, topic.id);
    await tester.binding
        .handlePopRoute(); // return from root folder to the archive root
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute(); // return to ordinary notes
    await tester.pumpAndSettle();
    expect(find.text('Child note'), findsOneWidget);
  });

  testWidgets(
    'DN-272 archived cards identify the same original in folder and topic',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await store.open();
      final folder = await store.createFolder('行程');
      final root = await store.createTopic('旅行');
      final leaf = await store.createTopic('海岛', parentId: root.id);
      const tags = ['这是一条很长很长很长的标签', '路线', '交通', '秋天'];
      final target = await store.saveNote(
        title: '计划',
        body: '山间\n路线',
        folderId: folder.id,
        tags: tags,
      );
      final other = await store.saveNote(
        title: '计划',
        body: '码头路线',
        folderId: folder.id,
      );
      final active = await store.saveNote(
        title: '计划',
        body: '未归档路线',
        folderId: folder.id,
      );
      for (final note in [target, other]) {
        await store.setNoteArchived(note.id, archived: true);
      }
      await store.linkNote(target.id, root.id);
      await store.linkNote(other.id, leaf.id);
      await store.linkNote(active.id, root.id);
      final pending = store.pendingOperationCount;
      final shell = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        _app(
          Scaffold(
            key: shell,
            drawer: DailyNotesDrawer(store: store),
          ),
        ),
      );
      shell.currentState!.openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text('归档管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('行程'));
      await tester.pumpAndSettle();
      expect(find.text('计划'), findsNWidgets(2));
      expect(find.text('码头路线'), findsOneWidget);

      Future<void> openMountainNote() async {
        expect(find.text('未归档路线'), findsNothing);
        final excerpt = find.text('山间 路线');
        final card = find.ancestor(
          of: excerpt,
          matching: find.byType(DailyNoteCard),
        );
        expect(card, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('#${tags.first}  #路线')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('+2')),
          findsOneWidget,
        );
        expect(find.textContaining('#交通'), findsNothing);
        await tester.ensureVisible(excerpt);
        await tester.tap(excerpt);
        await tester.pumpAndSettle();
        final page = tester.widget<RichNoteEditorPage>(
          find.byType(RichNoteEditorPage),
        );
        expect(page.note?.id, target.id);
        expect(page.note?.body, target.body);
        expect(page.note?.tags, tags);
        expect(find.byTooltip('解锁编辑'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await openMountainNote();
      await tester.tap(find.widgetWithText(Tab, '知识库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('旅行'));
      await tester.pumpAndSettle();
      Finder section(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byType(DecoratedSliver),
      );
      final children = section(l10n.dailynotes.subtopics);
      final linked = section(l10n.dailynotes.linkedNotes);
      expect(
        find.descendant(of: children, matching: find.text('海岛')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: children, matching: find.byType(DailyNoteCard)),
        findsNothing,
      );
      expect(
        find.descendant(of: linked, matching: find.text('山间 路线')),
        findsOneWidget,
      );
      expect(find.text('码头路线'), findsNothing);
      await openMountainNote();
      await tester.tap(find.text('海岛'));
      await tester.pumpAndSettle();
      expect(find.text('码头路线'), findsOneWidget);
      expect(find.text('山间 路线'), findsNothing);
      expect(store.isNoteArchived(target.id), isTrue);
      expect(store.pendingOperationCount, pending);
    },
  );

  testWidgets(
    'knowledge archive keeps only eligible paths and original links',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final root = await store.createTopic('Root');
      final leaf = await store.createTopic('Leaf', parentId: root.id);
      final hidden = await store.createTopic('Hidden', parentId: root.id);
      final alternate = await store.createTopic('Alternate');
      final childNote = await store.saveNote(
        title: 'Linked child',
        body: 'child',
      );
      final rootNote = await store.saveNote(title: 'Linked root', body: 'root');
      final normal = await store.saveNote(
        title: 'Not archived',
        body: 'normal',
      );
      await store.linkNote(childNote.id, leaf.id);
      await store.linkNote(childNote.id, alternate.id);
      await store.linkNote(rootNote.id, root.id);
      await store.linkNote(normal.id, hidden.id);
      await store.setNoteArchived(childNote.id, archived: true);
      await store.setNoteArchived(rootNote.id, archived: true);
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(_app(DailyNotesArchivePage(store: store)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('知识库'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('archive-topic-${root.id}')), findsOneWidget);
      expect(
        find.byKey(ValueKey('archive-topic-${alternate.id}')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ValueKey('archive-topic-${root.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('archive-topic-${leaf.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('archive-topic-${hidden.id}')), findsNothing);
      expect(
        find.byKey(ValueKey('archive-topic-note-${rootNote.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('archive-topic-note-${childNote.id}')),
        findsNothing,
      );
      await tester.tap(find.byKey(ValueKey('archive-topic-${leaf.id}')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('archive-topic-note-${childNote.id}')),
      );
      await tester.pumpAndSettle();
      await _unlock(tester);
      await _archiveAction(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('archive-topic-${leaf.id}')), findsNothing);
      expect(
        find.byKey(ValueKey('archive-topic-note-${rootNote.id}')),
        findsOneWidget,
      );
      expect(store.topicsForNote(childNote.id).map((t) => t.id).toSet(), {
        leaf.id,
        alternate.id,
      });
      expect(store.unarchivedNotesForTopic(leaf.id).single.id, childNote.id);
      expect(store.archivedNotesForTopic(root.id).single.id, rootNote.id);
    },
  );

  testWidgets(
    'failed archive and unarchive keep committed state and report failure',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      await store.open();
      final note = await store.saveNote(title: 'Keep', body: 'body');
      final pending = store.pendingOperationCount;
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(
        _app(RichNoteEditorPage(store: store, note: note)),
      );
      await tester.pumpAndSettle();
      await _unlock(tester);
      await db.customStatement(
        "CREATE TRIGGER fail_archive BEFORE INSERT ON dn_metadata WHEN NEW.key LIKE 'archive:note:%' BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      await _archiveAction(tester);
      expect(find.text('归档失败，请重试'), findsOneWidget);
      expect(store.isNoteArchived(note.id), isFalse);
      expect(store.unarchivedNotes.single.id, note.id);
      expect(store.pendingOperationCount, pending);
      await db.customStatement('DROP TRIGGER fail_archive');
      await tester.pump(const Duration(seconds: 5));
      await _archiveAction(tester);
      expect(store.isNoteArchived(note.id), isTrue);
      await db.customStatement(
        "CREATE TRIGGER fail_unarchive BEFORE DELETE ON dn_metadata WHEN OLD.key LIKE 'archive:note:%' BEGIN SELECT RAISE(ABORT, 'disk'); END",
      );
      await tester.pump(const Duration(seconds: 5));
      await _archiveAction(tester);
      expect(find.text('取消归档失败，请重试'), findsOneWidget);
      expect(store.isNoteArchived(note.id), isTrue);
      expect(store.archivedNotes.single.id, note.id);
      expect(find.byType(RichNoteEditorPage), findsOneWidget);
      expect(store.pendingOperationCount, pending);
    },
  );

  testWidgets('DN-275 retry unarchive in place without stale results', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime.utc(2026, 12, 1);
    final store = DailyNotesStore(db, clock: () => now);
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await store.open();
    final folder = await store.createFolder('在途');
    final notes = <DailyNote>[];
    // Leave enough rows below the target to keep the original scroll offset
    // reachable even after unarchiving removes a row from the list.
    for (var i = 0; i < 22; i++) {
      now = now.add(const Duration(minutes: 1));
      final note = await store.saveNote(
        title: '车次',
        body: '行程 #$i',
        folderId: folder.id,
      );
      notes.add(note);
      await store.setNoteArchived(note.id, archived: true);
    }
    final pending = store.pendingOperationCount;
    final target = notes[15];
    final row = find.byKey(ValueKey('archive-folder-note-${target.id}'));
    final list = find.byKey(PageStorageKey('archive-folders-${folder.id}'));
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position
        .pixels;
    Future<void> reject() => db.customStatement('''
      CREATE TRIGGER fail_unarchive BEFORE DELETE ON dn_metadata
      WHEN OLD.key LIKE 'archive:note:%'
      BEGIN SELECT RAISE(ABORT, 'synthetic rejection'); END
    ''');
    Future<void> allow() => db.customStatement('DROP TRIGGER fail_unarchive');
    await tester.pumpWidget(_app(DailyNotesArchivePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('archive-folder-${folder.id}')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      row.hitTestable(),
      175,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    await tester.pumpAndSettle();
    final originalOffset = offset();
    expect(originalOffset, greaterThan(0));
    final text = l10n.dailynotes;
    await reject();
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    await _unlock(tester);
    await _archiveAction(tester);
    expect(find.text(text.unarchiveFailed), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(text.unarchiveFailed), findsNothing);
    expect(offset(), closeTo(originalOffset, 1));
    expect(store.isNoteArchived(target.id), isTrue);
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    await _unlock(tester);
    EditorState editor() =>
        tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    final original = editor();
    original.selection = Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: 2,
    );
    await tester.pumpAndSettle();
    final selection = original.selection;
    await _archiveAction(tester);
    expect(store.isNoteArchived(target.id), isTrue);
    expect(editor(), same(original));
    expect(editor().selection, selection);
    expect(find.text(text.unarchiveFailed), findsOneWidget);
    expect(find.text(text.unarchiveSucceeded), findsNothing);

    // Retry through the same document menu before the failure fades out.
    await allow();
    await _archiveAction(tester);
    expect(store.isNoteArchived(target.id), isFalse);
    expect(find.text(text.unarchiveFailed), findsNothing);
    expect(find.text(text.unarchiveSucceeded), findsOneWidget);
    expect(editor(), same(original));
    expect(editor().selection, selection);
    // A subsequent failure must also replace a success immediately. Keep
    // the retry local to the unlocked document, even across lock changes.
    await _archiveAction(tester);
    expect(find.text(text.archiveSucceeded), findsOneWidget);
    await reject();
    await _archiveAction(tester);
    expect(find.text(text.archiveSucceeded), findsNothing);
    expect(find.text(text.unarchiveFailed), findsOneWidget);
    expect(store.isNoteArchived(target.id), isTrue);
    final retry = find.byKey(const ValueKey('note-retry-archive'));
    expect(retry.hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip(text.lockEditing));
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    await allow();
    await _unlock(tester);
    expect(store.isNoteArchived(target.id), isTrue);
    await tester.tap(retry.hitTestable());
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(find.text(text.unarchiveSucceeded), findsOneWidget);
    expect(find.text(text.unarchiveFailed), findsNothing);
    expect(editor(), same(original));
    expect(store.unarchivedNotes.single.id, target.id);
    expect(store.unarchivedNotes.single.body, target.body);
    expect(store.unarchivedNotes.single.folderId, folder.id);
    expect(store.pendingOperationCount, pending);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(text.unarchiveSucceeded), findsNothing);
    expect(list, findsOneWidget);
    expect(offset(), closeTo(originalOffset, 1));
    expect(row, findsNothing);
    expect(store.archivedNotes, hasLength(notes.length - 1));
  });

  testWidgets('in-flight archive cannot be submitted twice', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = _DelayedStore(db);
    await store.open();
    final note = await store.saveNote(title: 'Keep', body: 'body');
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      if (!store.gate.isCompleted) store.gate.complete();
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _unlock(tester);
    final title = find.byType(TextField).first;
    await tester.tap(title);
    await tester.pump();
    final titleFocus = tester
        .widget<EditableText>(
          find.descendant(of: title, matching: find.byType(EditableText)).first,
        )
        .focusNode;
    expect(titleFocus.hasFocus, isTrue);
    await _archiveAction(tester);
    expect(titleFocus.hasFocus, isTrue);
    expect(store.archiveRequests, 1);
    expect(store.isNoteArchived(note.id), isFalse);
    await _menu(tester);
    expect(
      tester
          .widget<SimpleDialogOption>(
            find.byKey(const ValueKey('note-document-archive')),
          )
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    store.gate.complete();
    await tester.pumpAndSettle();
    expect(store.archiveRequests, 1);
    expect(store.isNoteArchived(note.id), isTrue);
  });

  testWidgets('archive does not hide a failed content save', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var failSave = false;
    final store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (failSave) throw StateError('disk');
      },
    );
    await store.open();
    final note = await store.saveNote(title: 'Keep', body: 'original');
    final pending = store.pendingOperationCount;
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(RichNoteEditorPage(store: store, note: note)));
    await tester.pumpAndSettle();
    await _unlock(tester);
    final editor = tester
        .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
        .editorState;
    failSave = true;
    await editor.insertText(8, ' unsaved', path: [0]);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，请重试'), findsWidgets);
    await _archiveAction(tester);
    expect(store.isNoteArchived(note.id), isTrue);
    expect(find.text('保存失败，请重试'), findsWidgets);
    expect(editor.document.toJson().toString(), contains('unsaved'));
    expect(store.archivedNotes.single.body, 'original');
    expect(store.pendingOperationCount, pending);
  });

  testWidgets('ordinary knowledge and link picker hide archived notes', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final topic = await store.createTopic('Knowledge root');
    final archived = await store.saveNote(title: 'Archived link', body: 'a');
    final linked = await store.saveNote(title: 'Visible link', body: 'v');
    final candidate = await store.saveNote(
      title: 'Visible candidate',
      body: 'c',
    );
    await store.linkNote(archived.id, topic.id);
    await store.linkNote(linked.id, topic.id);
    await store.setNoteArchived(archived.id, archived: true);
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(DailyNotesNotesPage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('知识库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Knowledge root'));
    await tester.pumpAndSettle();
    expect(find.text('Visible link'), findsOneWidget);
    expect(find.text('Archived link'), findsNothing);
    await tester.tap(find.text('关联已有笔记'));
    await tester.pumpAndSettle();
    expect(find.text('Archived link'), findsNothing);
    expect(find.text('Visible candidate'), findsOneWidget);
    expect(store.notesForTopic(topic.id).map((n) => n.id).toSet(), {
      archived.id,
      linked.id,
    });
    expect(store.unarchivedNotes.map((n) => n.id), contains(candidate.id));
  });

  testWidgets('a surviving archive topic keeps its scroll position', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime.utc(2026, 12, 1);
    final store = DailyNotesStore(db, clock: () => now);
    await store.open();
    final root = await store.createTopic('Scroll root');
    final leaf = await store.createTopic('Scroll topic', parentId: root.id);
    final notes = <DailyNote>[];
    for (var index = 0; index < 23; index++) {
      now = now.add(const Duration(minutes: 1));
      final note = await store.saveNote(
        title: 'Saved note $index',
        body: 'Body',
      );
      await store.linkNote(note.id, leaf.id);
      await store.setNoteArchived(note.id, archived: true);
      notes.add(note);
    }
    await tester.binding.setSurfaceSize(const Size(430, 720));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(DailyNotesArchivePage(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('知识库'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('archive-topic-${root.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('archive-topic-${leaf.id}')));
    await tester.pumpAndSettle();

    final list = find.byKey(
      PageStorageKey('archive-topics-${root.id}/${leaf.id}'),
    );
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)),
        )
        .position;
    position().jumpTo(270);
    await tester.pumpAndSettle();
    final previous = position().pixels;
    final target = notes[15];
    final row = find.byKey(ValueKey('archive-topic-note-${target.id}'));
    await tester.tap(row.hitTestable());
    await tester.pumpAndSettle();
    await _unlock(tester);
    await _archiveAction(tester);
    expect(find.byType(RichNoteEditorPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(list, findsOneWidget);
    expect(row, findsNothing);
    expect(position().pixels, closeTo(previous, 1));
    expect(store.archivedNotesForTopic(leaf.id), hasLength(22));

    await tester.tap(find.widgetWithText(Tab, '普通笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '知识库'));
    await tester.pumpAndSettle();
    expect(position().pixels, closeTo(previous, 1));
  });

  testWidgets('archive rejects a deleted note before repaint', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    final a = await store.saveNote(title: 'Same', body: 'Body A');
    final b = await store.saveNote(title: 'Same', body: 'Body B');
    await store.setNoteArchived(a.id, archived: true);
    await store.setNoteArchived(b.id, archived: true);
    await tester.pumpWidget(_app(DailyNotesArchivePage(store: store)));
    await tester.pumpAndSettle();
    Finder row(String id) => find.byKey(ValueKey('archive-folder-note-$id'));
    expect(find.text('Same'), findsNWidgets(2));
    await tester.runAsync(() => store.deleteNote(a.id));
    final pending = store.pendingOperationCount;
    // Tap the old tile before the scheduled rebuild.
    await tester.tap(row(a.id).hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(RichNoteEditorPage, skipOffstage: false), findsNothing);
    expect(store.pendingOperationCount, pending);
    await tester.tap(row(b.id).hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<RichNoteEditorPage>(
      find.byType(RichNoteEditorPage),
    );
    expect(editor.note?.id, b.id);
    expect(editor.note?.body, 'Body B');
    expect(store.pendingOperationCount, pending);
  });

  testWidgets('refresh reads changes from a second store and restores path', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    await store.open();
    final folder = await store.createFolder('Remote folder');
    final note = await store.saveNote(
      title: 'Remote archive',
      body: 'content',
      folderId: folder.id,
    );
    final other = DailyNotesStore(db);
    await other.open();
    await tester.binding.setSurfaceSize(const Size(430, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      other.dispose();
      await db.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(_app(DailyNotesArchivePage(store: store)));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('archive-folder-${folder.id}')), findsNothing);
    await other.setNoteArchived(note.id, archived: true);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('archive-folder-${folder.id}')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('archive-folder-note-${note.id}')),
      findsOneWidget,
    );
    await other.setNoteArchived(note.id, archived: false);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('archive-folder-note-${note.id}')),
      findsNothing,
    );
    expect(find.text('这里还没有已归档的笔记。'), findsOneWidget);
    expect(store.isNoteArchived(note.id), isFalse);
  });
}
