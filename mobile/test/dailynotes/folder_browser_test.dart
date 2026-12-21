import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/data/folder_alias.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_category_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  late MoodiaryDatabase db;
  late DailyNotesStore store;
  Directory? aliasTemp;
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());
  setUp(() async {
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    store = DailyNotesStore(db);
    await store.open();
  });
  tearDown(() async {
    store.dispose();
    await db.close();
    aliasTemp?.deleteSync(recursive: true);
    aliasTemp = null;
  });

  Future<void> mountNotes(
    WidgetTester tester, {
    DailyNotesStore? source,
    bool viaCategories = false,
  }) async {
    tester.view.physicalSize = const Size(430, 900);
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
          builder: (context, child) =>
              MaterialUiCompatibilityBridge(child: child!),
          home: viaCategories
              ? DailyNotesCategoryPage(store: source ?? store)
              : DailyNotesNotesPage(store: source ?? store),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('long Chinese tags keep +2 visible and searchable at 320dp 2x', (
    tester,
  ) async {
    const tags = [
      '这是一个很长的中文标签用于记录每一次跨城市旅行的沿途见闻',
      '这是另一个很长的中文标签用于整理每一季度的阅读计划和心得',
      '山间星空',
      '潮汐观测',
    ];
    final note = (await tester.runAsync(() async {
      await store.saveNote(title: '对照', body: '其他内容');
      return store.saveNote(title: '手记', body: '正文', tags: tags);
    }))!;
    Future<int?> writes() => tester.runAsync(() async => (await db.customSelect(
      'SELECT total_changes() AS n',
    ).getSingle()).read<int>('n'));
    final before = (await writes())!;
    await mountNotes(tester);
    tester.view.physicalSize = const Size(320, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    final card = find.widgetWithText(DailyNoteCard, note.title);
    Finder inside(Finder f) => find.descendant(of: card, matching: f);
    final labels = inside(find.text('#${tags[0]}  #${tags[1]}'));
    final counter = inside(find.text('+2'));
    await tester.ensureVisible(counter);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(counter);
    expect(rect.left, greaterThanOrEqualTo(tester.getRect(labels).right));
    expect(rect.right, lessThanOrEqualTo(tester.getRect(card).right));
    expect(rect.intersect(const Rect.fromLTWH(0, 0, 320, 800)), rect);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: counter, matching: find.byType(RichText)),
    );
    expect(rect.width, greaterThan(0));
    expect(rect.height, greaterThan(0));
    expect(paragraph.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(rect.width + 0.01));
    for (final tag in tags.skip(2)) {
      expect(inside(find.textContaining(tag)), findsNothing);
    }

    await tester.tap(find.byTooltip(l10n.dailynotes.searchNotes));
    await tester.pumpAndSettle();
    for (final tag in tags.skip(2)) {
      await tester.enterText(find.byType(TextField), '#$tag');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id, note.id);
      expect(inside(find.textContaining(tag)), findsNothing);
    }
    expect(await writes(), before);
  });

  testWidgets('opening and closing note search announce distinct actions', (
    tester,
  ) async {
    await mountNotes(tester);
    tester.view.physicalSize = const Size(320, 730);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final pending = store.pendingOperationCount;
    final labels = l10n.dailynotes;
    final open = find.byTooltip(labels.searchNotes);
    final close = find.byTooltip(labels.closeNotesSearch);
    final clear = find.byTooltip(labels.clearFolderSearch);
    final field = find.byType(TextField);
    for (final query in ['', 'synthetic keyword']) {
      expect(open.hitTestable(), findsOneWidget);
      expect(close, findsNothing);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(close.hitTestable(), findsOneWidget);
      expect(clear, findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      if (query.isNotEmpty) {
        await tester.enterText(field, query);
        await tester.pumpAndSettle();
        expect(clear.hitTestable(), findsOneWidget);
      }
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(open.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(store.pendingOperationCount, pending);
  });

  Future<void> openFolders(WidgetTester tester) async {
    await mountNotes(tester);
    await tester.tap(find.byTooltip(l10n.dailynotes.folderTree));
    await tester.pumpAndSettle();
  }

  testWidgets('large notes list builds rows on demand and searches old notes', (
    tester,
  ) async {
    await tester.runAsync(() async {
      var time = DateTime(2026, 12, 12, 10);
      store.dispose();
      store = DailyNotesStore(db, clock: () => time);
      await store.open();
      for (var i = 0; i < 48; i++) {
        time = time.add(const Duration(minutes: 1));
        await store.saveNote(
          title: 'List record ${i.toString().padLeft(2, '0')}',
          body: i == 0 ? 'specific old phrase' : 'general phrase',
        );
      }
    });
    await mountNotes(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.childrenDelegate, isA<SliverChildBuilderDelegate>());
    expect(find.widgetWithText(DailyNoteCard, 'List record 47'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(DailyNoteCard, 'List record 00'),
      550,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.widgetWithText(DailyNoteCard, 'List record 00'), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchNotes));
    await tester.pumpAndSettle();
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'specific old phrase');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(DailyNoteCard, 'List record 00'), findsOneWidget);
    expect(find.widgetWithText(DailyNoteCard, 'List record 47'), findsNothing);
    expect(store.notes, hasLength(48));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('note card shows the local day across midnight after reopen', (
    tester,
  ) async {
    var local = DateTime(2026, 12, 11, 23, 50);
    late DailyNote before, after;
    await tester.runAsync(() async {
      store.dispose();
      store = DailyNotesStore(db, clock: () => local);
      await store.open();
      before = await store.saveNote(title: 'Before midnight', body: 'First');
      local = DateTime(2026, 12, 12, 0, 10);
      after = await store.saveNote(title: 'After midnight', body: 'Second');
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
    });

    await mountNotes(tester);
    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(DailyNoteCard, 'Before midnight'),
        matching: find.text('12/11'),
      ),
      findsOneWidget,
      reason: 'note card date must follow the local calendar before midnight',
    );
    expect(
      find.descendant(
        of: find.widgetWithText(DailyNoteCard, 'After midnight'),
        matching: find.text('12/12'),
      ),
      findsOneWidget,
      reason: 'note card date must follow the local calendar after midnight',
    );
    expect(store.notes.map((note) => note.updatedAt), containsAll([
      before.updatedAt,
      after.updatedAt,
    ]));
    expect(after.updatedAt.isUtc, isTrue);
    expect(after.updatedAt.difference(before.updatedAt), const Duration(minutes: 20));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed folder creation keeps name for retry', (tester) async {
    var attempts = 0;
    store.dispose();
    final retryStore = store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (++attempts == 1) throw StateError('synthetic write failure');
      },
    );
    await retryStore.open();
    await mountNotes(tester, source: retryStore);
    final t = l10n.dailynotes;
    await tester.tap(find.text(t.newFolder));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final input = find.descendant(of: dialog, matching: find.byType(TextField));
    final confirm = find.descendant(of: dialog, matching: find.text(t.confirm));
    const name = 'ASML synthetic folder';
    await tester.enterText(input, name);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(retryStore.folders, isEmpty);
    expect(retryStore.pendingOperationCount, 0);
    expect(dialog, findsOneWidget);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      name,
    );
    expect(
      find.descendant(of: dialog, matching: find.text(t.saveFailed)),
      findsOneWidget,
    );

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(dialog, findsNothing);
    expect(retryStore.folders.single.name, name);
    expect(retryStore.pendingOperationCount, 1);
    final reopened = DailyNotesStore(db);
    try {
      await reopened.open();
      expect(reopened.folders.single.id, retryStore.folders.single.id);
    } finally {
      reopened.dispose();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('folder rename failure keeps typed name and original folder', (
    tester,
  ) async {
    var failNextWrite = false;
    store.dispose();
    final source = store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if (!failNextWrite) return;
        failNextWrite = false;
        throw StateError('synthetic rename write failure');
      },
    );
    await source.open();
    final folder = await source.createFolder('Before rename');
    final note = await source.saveNote(
      title: 'Original note',
      body: 'Original text',
      folderId: folder.id,
    );
    final pending = source.pendingOperationCount;
    await mountNotes(tester, source: source);
    final t = l10n.dailynotes;
    await tester.tap(find.byTooltip(t.folderTree));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.folderMore));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.rename));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final confirm = find.descendant(of: dialog, matching: find.text(t.confirm));
    final editable = find.descendant(
      of: dialog,
      matching: find.byType(EditableText),
    );
    String input() => tester.widget<EditableText>(editable).controller.text;
    expect(input(), 'Before rename');
    const edited = 'After rename';
    await tester.enterText(editable, edited);
    failNextWrite = true;
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(source.folders.single.name, 'Before rename');
    expect(source.pendingOperationCount, pending);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text(t.saveFailed)),
      findsOneWidget,
    );
    expect(input(), edited);

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(source.folders.single.id, folder.id);
    expect(source.folders.single.name, edited);
    expect(source.notes.single.id, note.id);
    expect(source.notes.single.folderId, folder.id);
    expect(source.pendingOperationCount, pending + 1);
    final reopened = DailyNotesStore(db);
    try {
      await reopened.open();
      expect(reopened.folders.single.id, folder.id);
      expect(reopened.folders.single.name, edited);
      expect(reopened.notes.single.folderId, folder.id);
    } finally {
      reopened.dispose();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed root and child topic creation keeps the same name', (
    tester,
  ) async {
    var attempts = 0;
    store.dispose();
    final retryStore = store = DailyNotesStore(
      db,
      beforeOutboxWrite: () async {
        if ((++attempts).isOdd) throw StateError('synthetic write failure');
      },
    );
    await retryStore.open();
    await mountNotes(tester, source: retryStore);
    final t = l10n.dailynotes;
    await tester.tap(find.widgetWithText(Tab, t.knowledgeBase));
    await tester.pumpAndSettle();
    final view = tester.state<DailyNotesNotesPageState>(
      find.byType(DailyNotesNotesPage),
    );

    Future<void> createWithRetry(String button, String title, int prior) async {
      final opener = find.byTooltip(button);
      if (opener.evaluate().isNotEmpty) {
        await tester.tap(opener);
      } else {
        unawaited(view.createInCurrentContext());
      }
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(button)),
        findsOneWidget,
      );
      final input = find.descendant(of: dialog, matching: find.byType(TextField));
      final confirm = find.descendant(of: dialog, matching: find.text(t.confirm));
      await tester.enterText(input, title);
      final before = attempts;
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(attempts, before + 1);
      expect(retryStore.topics, hasLength(prior));
      expect(retryStore.pendingOperationCount, prior);
      expect(dialog, findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        title,
      );
      expect(
        find.descendant(of: dialog, matching: find.text(t.saveFailed)),
        findsOneWidget,
      );

      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(attempts, before + 2);
      expect(dialog, findsNothing);
      expect(retryStore.topics, hasLength(prior + 1));
      expect(retryStore.pendingOperationCount, prior + 1);
      expect(find.widgetWithText(ListTile, title), findsOneWidget);
    }

    await createWithRetry(t.newTopic, 'Synthetic root', 0);
    final root = retryStore.topics.single;
    expect(root.parentId, isNull);
    await tester.tap(find.widgetWithText(ListTile, root.title));
    await tester.pumpAndSettle();
    await createWithRetry(t.newSubtopic, 'Synthetic child', 1);
    final reopened = DailyNotesStore(db);
    try {
      await reopened.open();
      final child = reopened.topics.singleWhere((topic) => topic.id != root.id);
      expect(child.title, 'Synthetic child');
      expect(child.parentId, root.id);
    } finally {
      reopened.dispose();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'tag search spans folders and restores the previous folder when cleared',
    (tester) async {
      await tester.runAsync(() async {
        final a = await store.createFolder('Alpha');
        final b = await store.createFolder('Beta');
        await store.saveNote(
          title: 'Alpha note',
          body: 'One',
          folderId: a.id,
          tags: ['shared'],
        );
        await store.saveNote(
          title: 'Beta note',
          body: 'Two',
          folderId: b.id,
          tags: ['shared'],
        );
        await store.saveNote(
          title: 'Other',
          body: 'Three',
          folderId: b.id,
          tags: ['different'],
        );
      });
      await mountNotes(tester);
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha note'), findsOneWidget);
      expect(find.text('Beta note'), findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotes.searchNotes));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
        isTrue,
        reason: 'opening note search is enough to start typing',
      );
      await tester.enterText(find.byType(TextField), '#shared');
      await tester.pumpAndSettle();
      expect(find.text('Alpha note'), findsOneWidget);
      expect(find.text('Beta note'), findsOneWidget);
      expect(find.text('Other'), findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotes.clearFolderSearch));
      await tester.pumpAndSettle();
      expect(find.text('Alpha note'), findsOneWidget);
      expect(find.text('Beta note'), findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotes.closeNotesSearch));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('Alpha note'), findsOneWidget);
      expect(find.text('Beta note'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  List<String> resultKeys(WidgetTester tester, String prefix) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      if (tile.key case ValueKey<String>(value: final key))
        if (key.startsWith(prefix)) key,
  ];

  testWidgets('DN-126 manage aliases, reopen SQLite and select the original folder', (
    tester,
  ) async {
    final temp = aliasTemp = Directory.systemTemp.createTempSync('dn-alias-');
    final file = File('${temp.path}/aliases.sqlite');
    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      await db.close();
      db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      store = DailyNotesStore(db);
      await store.open();
    }

    await reopen();
    final work = await store.createFolder('项目');
    final home = await store.createFolder('家庭');
    final first = await store.createFolder('资料', parentId: work.id);
    final second = await store.createFolder('资料', parentId: home.id);
    final literal = await store.createFolder('ABC 文档');
    final note = await store.saveNote(title: '图纸', body: '甲', folderId: first.id);
    await store.saveNote(title: '对照', body: '乙', folderId: second.id);
    final pending = store.pendingOperationCount;
    final t = l10n.dailynotes;
    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable());
      await tester.pumpAndSettle();
    }

    Future<void> query(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    Finder row(DailyFolder f) => find.byKey(ValueKey('folder-search-${f.id}'));
    Future<void> menu(DailyFolder f, String action) async {
      await tap(find.descendant(of: row(f), matching: find.byTooltip(t.folderMore)));
      await tap(find.text(action));
    }

    Future<void> submit(String name) async {
      await tester.enterText(find.byType(TextFormField), name);
      await tap(find.widgetWithText(TextButton, t.confirm));
    }

    await mountNotes(tester, viaCategories: true);
    await tap(find.text(l10n.dailynotesNavigation.manageNoteFolders));
    await tap(find.byTooltip(t.searchFolders));
    await query('资料');
    await menu(first, t.folderAliases);
    expect(find.text('项目 / 资料'), findsOneWidget);
    expect(find.text(t.folderAliasesLocal), findsOneWidget);
    await tap(find.text(t.addFolderAlias));
    await submit('   ');
    expect(find.text(t.folderAliasLength), findsOneWidget);
    expect(store.folderAliases, isEmpty);
    await submit('  初稿  ');
    final original = store.folderAliases.single;
    expect(original.name, '初稿');
    expect(original.revision, 1);
    await tap(find.byTooltip(t.editFolderAlias));
    await submit('ABC');
    final updated = store.folderAliases.single;
    expect(updated.id, original.id);
    expect(updated.revision, 2);
    expect(updated.folderId, first.id);
    await tap(find.text(t.addFolderAlias));
    await submit('abc');
    expect(find.text(t.folderAliasDuplicate), findsOneWidget);
    await tap(find.text(t.cancel));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await menu(second, t.folderAliases);
    await tap(find.text(t.addFolderAlias));
    await submit('abc');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(store.pendingOperationCount, pending);
    await menu(first, t.rename);
    await submit('施工图');
    expect(store.pendingOperationCount, pending + 1);

    await reopen();
    expect(store.folderAliases, contains(updated));
    await mountNotes(tester);
    await tap(find.byTooltip(t.folderTree));
    await tap(find.byTooltip(t.searchFolders));
    await query('初稿');
    expect(row(first), findsNothing);
    await query('aBc');
    expect(resultKeys(tester, 'folder-search-'), [
      'folder-search-${literal.id}',
      'folder-search-${first.id}',
      'folder-search-${second.id}',
    ]);
    expect(find.text('${t.folderTree} / 项目 / 施工图'), findsOneWidget);
    expect(find.text('${t.folderTree} / 家庭 / 资料'), findsOneWidget);
    await tap(row(first));
    expect(tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id, note.id);
    await tap(find.byTooltip(t.folderTree));
    await tap(find.byTooltip(t.searchFolders));
    await query('abc');
    await menu(first, t.folderAliases);
    await tap(find.byTooltip(t.removeFolderAlias));
    await tap(find.text(t.cancel));
    expect(store.folderAliases, contains(updated));
    await tap(find.byTooltip(t.removeFolderAlias));
    await tap(find.text(t.confirm));
    expect(find.text(t.folderAliasesEmpty), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(row(first), findsNothing);
    expect(row(second), findsOneWidget);

    await reopen();
    expect(store.folderAliases.single.folderId, second.id);
    expect(store.pendingOperationCount, pending + 1);
    expect(store.notes.singleWhere((n) => n.id == note.id).folderId, first.id);
    final rows = await db.customSelect(
      "SELECT id, revision, payload FROM dn_records WHERE kind = 'folderAlias'",
    ).get();
    final removed = rows.singleWhere((row) => row.read<String>('id') == original.id);
    expect(removed.read<int>('revision'), 3);
    final data = jsonDecode(removed.read<String>('payload')) as Map<String, dynamic>;
    expect(DateTime.parse(data['deletedAt'] as String).isUtc, isTrue);
  });

  test('DN-126 stale edit and removed folder cannot redirect aliases', () async {
    final f = await store.createFolder('目录');
    final path = store.folderPathSnapshot(f.id)!;
    await store.saveFolderAlias(path, 'first');
    final alias = store.folderAliases.single;
    final second = DailyNotesStore(db);
    addTearDown(second.dispose);
    await second.open();
    await second.saveFolderAlias(path, 'current', original: alias);
    await expectLater(
      store.removeFolderAlias(path, alias),
      throwsA(isA<FolderAliasConflict>()),
    );
    await store.refresh();
    expect(store.folderAliases.single.name, 'current');
    await second.removeFolder(await second.planFolderRemoval(f.id));
    await second.createFolder('目录');
    await expectLater(
      store.saveFolderAlias(path, 'stale'),
      throwsA(isA<FolderAliasConflict>()),
    );
    await store.refresh();
    expect(store.folderAliases, isEmpty);
  });

  testWidgets('literal slash names remain selectable beside paths', (
    tester,
  ) async {
    late DailyFolder literal, child;
    await tester.runAsync(() async {
      literal = await store.createFolder('Alpha/Project');
      final root = await store.createFolder('Alpha');
      child = await store.createFolder('Project', parentId: root.id);
    });
    final pending = store.pendingOperationCount;
    await openFolders(tester);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchFolders));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Alpha/Project');
    await tester.pumpAndSettle();
    expect(resultKeys(tester, 'folder-search-'), [
      'folder-search-${literal.id}',
      'folder-search-${child.id}',
    ]);
    expect(store.pendingOperationCount, pending);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('DN-327 narrow folder browser returns to the selected child', (
    tester,
  ) async {
    late DailyFolder branch, target;
    await tester.runAsync(() async {
      branch = await store.createFolder('山地观测');
      final other = await store.createFolder('平原观测');
      for (var i = 0; i < 16; i++) {
        await store.createFolder('资料$i', parentId: branch.id);
      }
      target = store.folders.lastWhere((f) => f.parentId == branch.id);
      await store.createFolder(target.name, parentId: other.id);
    });
    final pending = store.pendingOperationCount;
    await mountNotes(tester, viaCategories: true);
    tester.view.physicalSize = const Size(320, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    await tap(find.text(l10n.dailynotesNavigation.manageNoteFolders));
    final t = l10n.dailynotes;
    final clipped = tester
        .renderObject<RenderParagraph>(find.text(t.folderTree))
        .didExceedMaxLines;
    expect(find.byTooltip(t.searchFolders).hitTestable(), findsOneWidget);
    expect(find.byTooltip(t.newFolder).hitTestable(), findsOneWidget);
    await tap(find.text(branch.name));
    final row = find.byKey(ValueKey(target.id));
    await tester.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(row).dy;
    await tester.tap(find.text(target.name).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('${branch.name} / ${target.name}'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final visible = row.hitTestable().evaluate().length;
    expect((clipped, visible), (false, 1));
    expect(tester.getTopLeft(row).dy, closeTo(y, 1));
    expect(store.pendingOperationCount, pending);
  });

  for (final viaCategories in [false, true]) {
    testWidgets(
      'folder search is reachable after scrolling (categories=$viaCategories)',
      (tester) async {
        late DailyFolder target, child;
        late DailyNote note;
        await tester.runAsync(() async {
          final work = await store.createFolder('工作');
          final home = await store.createFolder('家庭');
          target = await store.createFolder('资料', parentId: work.id);
          child = await store.createFolder('项目', parentId: target.id);
          final other = await store.createFolder('资料', parentId: home.id);
          note = await store.saveNote(
            title: '清单',
            body: '甲',
            folderId: target.id,
          );
          await store.saveNote(title: '清单', body: '乙', folderId: other.id);
          for (var i = 0; i < 32; i++) {
            await store.createFolder('目录$i');
          }
        });
        final pending = store.pendingOperationCount;
        await mountNotes(tester, viaCategories: viaCategories);
        final labels = l10n.dailynotes;
        await tester.tap(
          viaCategories
              ? find.text(l10n.dailynotesNavigation.manageNoteFolders)
              : find.byTooltip(labels.folderTree),
        );
        await tester.pumpAndSettle();
        final list = find.byType(ListView);
        await tester.drag(list, const Offset(0, -650));
        await tester.pumpAndSettle();
        final scroll = find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(scroll.first).position.pixels,
          greaterThan(400),
        );
        expect(find.byType(TextField), findsNothing);
        await tester.tap(find.byTooltip(labels.searchFolders));
        await tester.pumpAndSettle();
        final input = find.byType(TextField).hitTestable();
        expect(input, findsOneWidget);
        await tester.enterText(input, '资料');
        await tester.pumpAndSettle();
        expect(find.text('${labels.folderTree} / 家庭 / 资料'), findsOneWidget);
        await tester.tap(
          find.text('${labels.folderTree} / 工作 / 资料').hitTestable(),
        );
        await tester.pumpAndSettle();
        if (viaCategories) {
          expect(find.byKey(ValueKey(child.id)).hitTestable(), findsOneWidget);
        } else {
          final card = tester.widget<DailyNoteCard>(find.byType(DailyNoteCard));
          expect(card.note.id, note.id);
        }
        expect(store.pendingOperationCount, pending);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('folder search spans the tree and displays complete paths', (
    tester,
  ) async {
    late DailyFolder exact, partial, nested;
    await tester.runAsync(() async {
      final a = await store.createFolder('Alpha');
      final b = await store.createFolder('Beta');
      exact = await store.createFolder('Project', parentId: a.id);
      partial = await store.createFolder('Project archive', parentId: b.id);
      nested = await store.createFolder('Documents', parentId: partial.id);
    });
    await openFolders(tester);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchFolders));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Project');
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('folder-search-${exact.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('folder-search-${partial.id}')), findsOneWidget);
    expect(find.textContaining('Alpha / Project'), findsOneWidget);
    expect(find.textContaining('Beta / Project archive'), findsNWidgets(2));
    final first = tester
        .getTopLeft(find.byKey(ValueKey('folder-search-${exact.id}')))
        .dy;
    final second = tester
        .getTopLeft(find.byKey(ValueKey('folder-search-${partial.id}')))
        .dy;
    expect(first, lessThan(second));
    final pending = store.pendingOperationCount;
    for (final query in [
      'Beta / Project archive',
      'Beta/Project archive',
      'Beta  /Project archive',
    ]) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(resultKeys(tester, 'folder-search-'), [
        'folder-search-${partial.id}',
        'folder-search-${nested.id}',
      ]);
      expect(
        find.textContaining('Beta / Project archive / Documents'),
        findsOneWidget,
      );
      expect(find.text(l10n.dailynotes.similarFolders), findsNothing);
    }
    expect(store.pendingOperationCount, pending);
    await tester.enterText(find.byType(TextField), 'no such folder');
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.noFolderMatches), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'no such folder',
    );
    await tester.tap(find.byTooltip(l10n.dailynotes.clearFolderSearch));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.noFolderMatches), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'folder removal previews impact and transfers contents only after confirmation',
    (tester) async {
      late DailyFolder folder, child;
      late DailyNote note;
      await tester.runAsync(() async {
        folder = await store.createFolder('Old');
        child = await store.createFolder('Child', parentId: folder.id);
        note = await store.saveNote(
          title: 'Preserved',
          body: 'Text',
          folderId: folder.id,
        );
      });
      await openFolders(tester);
      Future<void> showRemoval() async {
        await tester.tap(
          find.descendant(
            of: find.byKey(ValueKey(folder.id)),
            matching: find.byTooltip(l10n.dailynotes.folderMore),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.dailynotes.delete).last);
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      await showRemoval();
      expect(
        find.text(l10n.dailynotes.removeFolderTitle(name: 'Old')),
        findsOneWidget,
      );
      expect(find.textContaining('1 篇笔记'), findsOneWidget);
      await tester.tap(find.text(l10n.dailynotes.cancel).last);
      await tester.pumpAndSettle();
      expect(store.notes.single.folderId, folder.id);
      final result = find.byKey(ValueKey('promoted-folder-${child.id}'));
      expect(result, findsNothing);
      await showRemoval();
      await tester.tap(find.text(l10n.dailynotes.delete).last);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(store.folders.any((item) => item.id == folder.id), isFalse);
      expect(
        store.folders.singleWhere((item) => item.id == child.id).parentId,
        isNull,
      );
      expect(
        store.notes.singleWhere((item) => item.id == note.id).folderId,
        isNull,
      );
      expect(store.notes.single.body, 'Text');
      expect(tester.widget<ListTile>(result).enabled, isTrue);
      expect(
        find.descendant(of: result, matching: find.text('Child')),
        findsOneWidget,
      );

      // A same-name replacement must not inherit the result's open action.
      await tester.runAsync(() async {
        await store.removeFolder(await store.planFolderRemoval(child.id));
        await store.createFolder(child.name);
      });
      await tester.pumpAndSettle();
      final pending = store.pendingOperationCount;
      expect(tester.widget<ListTile>(result).enabled, isFalse);
      expect(tester.widget<ListTile>(result).onTap, isNull);
      expect(
        find.text(l10n.dailynotes.promotedFolderUnavailable),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip(l10n.common.close));
      await tester.pumpAndSettle();
      expect(result, findsNothing);
      expect(find.byKey(ValueKey(store.folders.single.id)), findsOneWidget);
      expect(store.pendingOperationCount, pending);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('folder removal identifies the full path of a same-name parent', (
    tester,
  ) async {
    late DailyFolder selected;
    late DailyNote note;
    await tester.runAsync(() async {
      final alpha = await store.createFolder('Alpha');
      final beta = await store.createFolder('Beta');
      final first = await store.createFolder('Projects', parentId: alpha.id);
      final second = await store.createFolder('Projects', parentId: beta.id);
      selected = await store.createFolder('Drafts', parentId: second.id);
      await store.createFolder('Drafts', parentId: first.id);
      note = await store.saveNote(
        title: 'Original',
        body: 'Original content',
        folderId: selected.id,
      );
    });
    await openFolders(tester);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchFolders));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Beta / Projects / Drafts');
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('folder-search-${selected.id}')),
        matching: find.byTooltip(l10n.dailynotes.folderMore),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.dailynotes.delete).last);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text(
          l10n.dailynotes.removeFolderImpact(
            notes: 1,
            trashed: 0,
            folders: 0,
            destination: 'Beta / Projects',
          ),
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.text(l10n.dailynotes.cancel)),
    );
    await tester.pumpAndSettle();
    expect(store.notes.single.id, note.id);
    expect(store.notes.single.folderId, selected.id);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('deep folders use a branch view with clickable ancestors', (
    tester,
  ) async {
    late DailyFolder a, b, c, d;
    await tester.runAsync(() async {
      a = await store.createFolder('A');
      b = await store.createFolder('B', parentId: a.id);
      c = await store.createFolder('C', parentId: b.id);
      d = await store.createFolder('D', parentId: c.id);
      await store.createFolder('E', parentId: d.id);
      await store.saveNote(title: 'Note in D', body: 'Content', folderId: d.id);
    });
    await openFolders(tester);
    for (final folder in [a, b, c]) {
      await tester.tap(
        find
            .descendant(
              of: find.byKey(ValueKey(folder.id)),
              matching: find.byIcon(LucideIcons.folder),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(l10n.dailynotes.enterFolderBranch));
    await tester.pumpAndSettle();
    expect(find.text('D'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('C'), findsOneWidget);
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(find.text('C'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('B'), findsOneWidget);
    for (final folder in [b, c]) {
      await tester.tap(
        find
            .descendant(
              of: find.byKey(ValueKey(folder.id)),
              matching: find.byIcon(LucideIcons.folder),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('D'));
    await tester.pumpAndSettle();
    expect(find.text('Note in D'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> openDeepPath(
    WidgetTester tester,
    List<DailyFolder> folders,
  ) async {
    await openFolders(tester);
    for (final group in [folders.take(3), folders.skip(3).take(3)]) {
      for (final folder in group) {
        await tester.tap(
          find
              .descendant(
                of: find.byKey(ValueKey(folder.id)),
                matching: find.byIcon(LucideIcons.folder),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(l10n.dailynotes.enterFolderBranch));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('…'));
    await tester.pumpAndSettle();
  }

  testWidgets('DN-126 collapsed path search selects a saved alias', (tester) async {
    store.dispose();
    store = DailyNotesStore(db);
    await store.open();
    final branch = <DailyFolder>[];
    for (final level in ['区域', '站点', '图集', '草案', '六月', '备查', '原件']) {
      branch.add(await store.createFolder(level, parentId: branch.lastOrNull?.id));
    }
    final other = await store.createFolder('合同', parentId: branch.first.id);
    final flat = await store.createFolder('区域 / 合同');
    await store.saveFolderAlias(store.folderPathSnapshot(flat.id)!, '文书');
    await store.saveFolderAlias(store.folderPathSnapshot(other.id)!, '文书');
    await openDeepPath(tester, branch);
    await tester.tap(find.byKey(const ValueKey('folder-path-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('folder-path-search')), '文书');
    await tester.pumpAndSettle();
    final t = l10n.dailynotes;
    expect(find.text('${t.folderTree} / 「区域 / 合同」'), findsOneWidget);
    expect(find.text('${t.folderTree} / 区域 / 合同'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('folder-path-result-${other.id}')));
    await tester.pumpAndSettle();
    expect(
      find.byTooltip(t.currentFolderMore(path: '区域 / 合同')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'DN-106/120 deep search matches full parent path and final pinyin by ID',
    (tester) async {
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
      final branch = <DailyFolder>[];
      for (final name in ['北线', '现场', '桥梁', '图纸', '归档', '六月', '书籍']) {
        branch.add(
          await store.createFolder(name, parentId: branch.lastOrNull?.id),
        );
      }
      final south = await store.createFolder('南线');
      final archive = await store.createFolder('归档', parentId: south.id);
      final month = await store.createFolder('六月', parentId: archive.id);
      final target = await store.createFolder('书籍', parentId: month.id);
      // A slash inside a single name must not stand in for two ancestors.
      final literal = await store.createFolder('南线 / 归档');
      final other = await store.createFolder('六月', parentId: literal.id);
      await store.createFolder('书籍', parentId: other.id);
      final note = await store.saveNote(
        title: '手记',
        body: '南线原件',
        folderId: target.id,
      );
      await store.saveNote(
        title: note.title,
        body: '北线原件',
        folderId: branch.last.id,
      );
      final pending = store.pendingOperationCount;
      final t = l10n.dailynotes;
      await openDeepPath(tester, branch);
      await tester.tap(find.byKey(const ValueKey('folder-path-search-toggle')));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('folder-path-search'));
      await tester.enterText(input, '归档/六月/shuji');
      await tester.pumpAndSettle();
      expect(find.text(t.similarFolders), findsNothing);
      await tester.enterText(input, '南线/归档 / 六月/SHU JI');
      await tester.pumpAndSettle();
      final hit = find.byKey(ValueKey('folder-suggestion-${target.id}'));
      expect(find.text(t.similarFolders), findsOneWidget);
      expect(hit.hitTestable(), findsNothing);
      await tester.tap(find.text(t.similarFolders));
      await tester.pumpAndSettle();
      expect(resultKeys(tester, 'folder-suggestion-'), [
        'folder-suggestion-${target.id}',
      ]);
      const path = '南线 / 归档 / 六月 / 书籍';
      expect(
        find.descendant(of: hit, matching: find.textContaining(path)),
        findsOneWidget,
      );
      await tester.tap(hit.hitTestable());
      await tester.pumpAndSettle();
      final current = find.byKey(ValueKey('current-folder-${target.id}'));
      expect(
        find.descendant(of: current, matching: find.text(path)),
        findsOneWidget,
      );
      await tester.tap(current.hitTestable());
      await tester.pumpAndSettle();
      final card = tester.widget<DailyNoteCard>(find.byType(DailyNoteCard));
      expect(card.note.id, note.id);
      expect(card.note.folderId, target.id);
      expect(store.pendingOperationCount, pending);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-079 collapsed path search opens and manages the selected leaf itself',
    (tester) async {
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
      final branch = <DailyFolder>[];
      for (final name in ['北线', '现场', '桥梁', '图纸', '归档', '六月', '资料']) {
        branch.add(
          await store.createFolder(name, parentId: branch.lastOrNull?.id),
        );
      }
      final target = branch.last;
      final south = await store.createFolder('南线');
      final other = await store.createFolder(target.name, parentId: south.id);
      final note = await store.saveNote(
        title: '图集',
        body: '北线原件',
        folderId: target.id,
      );
      await store.saveNote(title: note.title, body: '南线原件', folderId: other.id);
      final pending = store.pendingOperationCount;
      final t = l10n.dailynotes;
      await openDeepPath(tester, branch);
      await tester.tap(find.byKey(const ValueKey('folder-path-search-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('folder-path-search')),
        target.name,
      );
      await tester.pumpAndSettle();
      final hit = find.byKey(ValueKey('folder-path-result-${target.id}'));
      expect(
        find.byKey(ValueKey('folder-path-result-${other.id}')),
        findsOneWidget,
      );
      await tester.tap(hit);
      await tester.pumpAndSettle();

      final current = find.byKey(ValueKey('current-folder-${target.id}'));
      final path = branch.map((f) => f.name).join(' / ');
      expect(find.text(t.viewFolderNotes).hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: current, matching: find.text(path)).hitTestable(),
        findsOneWidget,
      );
      expect(store.pendingOperationCount, pending);
      await tester.tap(
        find.descendant(
          of: current,
          matching: find.byTooltip(t.currentFolderMore(path: path)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.rename));
      await tester.pumpAndSettle();
      expect(find.text(t.renameFolder), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '竣工资料');
      await tester.tap(find.widgetWithText(TextButton, t.confirm));
      await tester.pumpAndSettle();
      const updatedPath = '北线 / 现场 / 桥梁 / 图纸 / 归档 / 六月 / 竣工资料';
      final updated = find.descendant(
        of: current,
        matching: find.text(updatedPath),
      );
      await tester.tap(updated.hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        note.id,
      );
      final persisted = DailyNotesStore(db);
      addTearDown(persisted.dispose);
      await persisted.open();
      expect(persisted.folderPathSnapshot(target.id)!.path, updatedPath);
      expect(persisted.folderPathSnapshot(other.id)!.path, '南线 / 资料');
      expect(
        persisted.notes.singleWhere((n) => n.id == note.id).folderId,
        target.id,
      );
      expect(persisted.pendingOperationCount, pending + 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DN-079 category management rejects stale branch actions and can reopen the menu',
    (tester) async {
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
      final parent = await store.createFolder('项目');
      final target = await store.createFolder('资料', parentId: parent.id);
      final other = DailyNotesStore(db);
      await other.open();
      addTearDown(other.dispose);
      await mountNotes(tester, viaCategories: true);
      final t = l10n.dailynotes;
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      await tap(find.text(l10n.dailynotesNavigation.manageNoteFolders));
      await tap(find.text(parent.name));
      await tap(find.text(target.name));
      final current = find.byKey(ValueKey('current-folder-${target.id}'));
      expect(
        find.descendant(of: current, matching: find.text('项目 / 资料')),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(current).onTap, isNull);
      expect(find.text(t.viewFolderNotes), findsNothing);
      final more = find.descendant(
        of: current,
        matching: find.byIcon(LucideIcons.ellipsis),
      );
      await tap(more);
      await other.renameFolder(parent.id, '新项目');
      final pending = other.pendingOperationCount;
      await tap(find.text(t.rename));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(t.moveTargetChanged), findsOneWidget);
      expect(
        find.descendant(of: current, matching: find.text('新项目 / 资料')),
        findsOneWidget,
      );
      expect(store.pendingOperationCount, pending);
      await tap(more);
      await tap(find.text(t.newFolder));
      await tester.enterText(find.byType(TextFormField), '测量');
      await tap(find.widgetWithText(TextButton, t.confirm));
      await other.refresh();
      expect(
        other.folders.singleWhere((f) => f.name == '测量').parentId,
        target.id,
      );
      expect(other.pendingOperationCount, pending + 1);
      expect(find.text('测量'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'collapsed deep path opens an ancestor list for direct navigation',
    (tester) async {
      final folders = <DailyFolder>[];
      await tester.runAsync(() async {
        String? parent;
        for (final name in ['A', 'B', 'C', 'D', 'E', 'F', 'G']) {
          final folder = await store.createFolder(name, parentId: parent);
          folders.add(folder);
          parent = folder.id;
        }
      });
      await openDeepPath(tester, folders);
      expect(find.text('B'), findsOneWidget);
      await tester.tap(find.text('B'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(folders[2].id)), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'collapsed path search covers the tree and navigates to results',
    (tester) async {
      final folders = <DailyFolder>[];
      late DailyFolder other, exact, partial, destination;
      await tester.runAsync(() async {
        String? parent;
        for (final name in ['A', 'B', 'C', 'D', 'E', 'F', 'G']) {
          final folder = await store.createFolder(name, parentId: parent);
          folders.add(folder);
          parent = folder.id;
        }
        other = await store.createFolder('Other');
        partial = await store.createFolder(
          'Project archive',
          parentId: other.id,
        );
        exact = await store.createFolder('Project', parentId: other.id);
        destination = await store.createFolder(
          'Destination',
          parentId: exact.id,
        );
      });
      await openDeepPath(tester, folders);
      expect(find.byKey(const ValueKey('folder-path-search')), findsNothing);
      expect(
        find.byKey(ValueKey('folder-path-ancestor-${folders[1].id}')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('folder-path-search-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('folder-path-search')),
        'Project',
      );
      await tester.pumpAndSettle();
      final exactResult = find.byKey(
        ValueKey('folder-path-result-${exact.id}'),
      );
      final partialResult = find.byKey(
        ValueKey('folder-path-result-${partial.id}'),
      );
      expect(exactResult, findsOneWidget);
      expect(partialResult, findsOneWidget);
      expect(find.textContaining('Other / Project'), findsWidgets);
      expect(
        tester.getTopLeft(exactResult).dy,
        lessThan(tester.getTopLeft(partialResult).dy),
      );
      await tester.enterText(
        find.byKey(const ValueKey('folder-path-search')),
        'missing',
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.dailynotes.noFolderMatches), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('folder-path-search')))
            .controller!
            .text,
        'missing',
      );
      await tester.tap(find.byTooltip(l10n.dailynotes.clearFolderSearch));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('folder-path-ancestor-${folders[1].id}')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('folder-path-search')),
        'Projecq',
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.dailynotes.similarFolders), findsOneWidget);
      expect(
        find.byKey(ValueKey('folder-suggestion-${exact.id}')),
        findsNothing,
      );
      await tester.tap(find.text(l10n.dailynotes.similarFolders));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('folder-suggestion-${exact.id}')),
        findsOneWidget,
      );
      final pending = store.pendingOperationCount;
      for (final query in ['Other / Project', 'Other/Project']) {
        await tester.enterText(
          find.byKey(const ValueKey('folder-path-search')),
          query,
        );
        await tester.pumpAndSettle();
        expect(resultKeys(tester, 'folder-path-result-'), [
          'folder-path-result-${exact.id}',
          'folder-path-result-${partial.id}',
          'folder-path-result-${destination.id}',
        ]);
      }
      await tester.tap(exactResult);
      await tester.pumpAndSettle();
      expect(store.pendingOperationCount, pending);
      expect(find.byKey(ValueKey(destination.id)), findsOneWidget);
      expect(
        store.folders.singleWhere((folder) => folder.id == exact.id).parentId,
        other.id,
      );
      expect(
        store.folders
            .singleWhere((folder) => folder.id == destination.id)
            .parentId,
        exact.id,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-123 find an exact leaf after a typo in one parent and reopen it',
    (tester) async {
      store.dispose();
      store = DailyNotesStore(db);
      await store.open();
      final root = await store.createFolder('建筑');
      final project = await store.createFolder('场地改造', parentId: root.id);
      final target = await store.createFolder('测量图纸', parentId: project.id);
      final note = await store.saveNote(
        title: '现场标高',
        body: '复核高差',
        folderId: target.id,
      );
      final t = l10n.dailynotes;
      Future<void> search(String query, {required int expectedCount}) async {
        final pending = store.pendingOperationCount;
        await openFolders(tester);
        await tester.tap(find.byTooltip(t.searchFolders));
        await tester.pumpAndSettle();
        final input = find.byType(TextField);
        if (expectedCount == 1) {
          for (final invalid in ['建住/场地改早/测量图纸', '建筑/测量图纸']) {
            await tester.enterText(input, invalid);
            await tester.pumpAndSettle();
            expect(find.text(t.similarFolders), findsNothing);
          }
        }
        await tester.enterText(input, query);
        await tester.pumpAndSettle();
        expect(find.text(t.similarFolders), findsOneWidget);
        final hit = find.byKey(ValueKey('folder-suggestion-${target.id}'));
        expect(hit.hitTestable(), findsNothing);
        await tester.tap(find.text(t.similarFolders));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(input).controller!.text, query);
        final keys = resultKeys(tester, 'folder-suggestion-');
        expect(keys.first, 'folder-suggestion-${target.id}');
        expect(keys, hasLength(expectedCount));
        expect(
          find.descendant(
            of: hit,
            matching: find.text('${t.folderTree} / 建筑 / 场地改造 / 测量图纸'),
          ),
          findsOneWidget,
        );
        await tester.tap(hit.hitTestable());
        await tester.pumpAndSettle();
        final card = tester.widget<DailyNoteCard>(find.byType(DailyNoteCard));
        expect(card.note.id, note.id);
        expect(card.note.folderId, target.id);
        expect(store.pendingOperationCount, pending);
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        store = DailyNotesStore(db);
        await store.open();
      }

      await search('建筑/场地改早/测量图纸', expectedCount: 1);
      // Three unrelated name-only matches cannot crowd out this path.
      for (final name in ['测量图表', '测量图集', '测量图像']) {
        await store.createFolder(name);
      }
      await search('建住 / 场地改造 / 测量图纸', expectedCount: 3);
      expect(store.notes.single.body, note.body);
      expect(store.notes.single.folderId, target.id);
    },
  );

  testWidgets('similar folders are folded, limited and preserve tree order', (
    tester,
  ) async {
    final folders = <DailyFolder>[];
    await tester.runAsync(() async {
      for (final name in ['Stage', 'Stagw', 'Stagx', 'Stagy', 'Unrelated']) {
        folders.add(await store.createFolder(name));
      }
      await store.saveNote(
        title: 'Selected folder note',
        body: 'content',
        folderId: folders.first.id,
      );
    });
    await openFolders(tester);
    await tester.tap(find.byTooltip(l10n.dailynotes.searchFolders));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Stage');
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.similarFolders), findsNothing);
    await tester.enterText(find.byType(TextField), 'Stagf');
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.noFolderMatches), findsOneWidget);
    expect(find.text(l10n.dailynotes.similarFolders), findsOneWidget);
    expect(
      find.byKey(ValueKey('folder-suggestion-${folders.first.id}')),
      findsNothing,
    );
    await tester.tap(find.text(l10n.dailynotes.similarFolders));
    await tester.pumpAndSettle();
    for (final folder in folders.take(3)) {
      expect(
        find.byKey(ValueKey('folder-suggestion-${folder.id}')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(ValueKey('folder-suggestion-${folders[3].id}')),
      findsNothing,
    );
    expect(
      tester
          .getTopLeft(
            find.byKey(ValueKey('folder-suggestion-${folders[0].id}')),
          )
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(ValueKey('folder-suggestion-${folders[1].id}')),
            )
            .dy,
      ),
    );
    await tester.tap(
      find.byKey(ValueKey('folder-suggestion-${folders.first.id}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Selected folder note'), findsOneWidget);
    expect(store.folders, hasLength(5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'similar folder search handles Chinese text without changing it',
    (tester) async {
      late DailyFolder folder;
      await tester.runAsync(() async {
        folder = await store.createFolder('工艺资料');
        await store.createFolder('其他文件');
      });
      await openFolders(tester);
      await tester.tap(find.byTooltip(l10n.dailynotes.searchFolders));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '工艺资枓');
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dailynotes.similarFolders));
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('folder-suggestion-${folder.id}')),
        findsOneWidget,
      );
      expect(
        store.folders.singleWhere((item) => item.id == folder.id).name,
        '工艺资料',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
