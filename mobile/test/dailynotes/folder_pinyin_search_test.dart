import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });

  testWidgets('explicit aliases from both sources reveal distinct full paths', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final work = await store.createFolder('工作');
    final workWeekly = await store.createFolder('周报', parentId: work.id);
    final life = await store.createFolder('生活');
    final lifeWeekly = await store.createFolder('周报', parentId: life.id);
    final archive = await store.createFolder('归档');
    final workNote = await store.saveNote(
      title: 'Work weekly fixture',
      body: 'W',
      folderId: workWeekly.id,
    );
    final lifeNote = await store.saveNote(
      title: 'Life weekly fixture',
      body: 'L',
      folderId: lifeWeekly.id,
    );
    await store.saveNote(
      title: 'Archive fixture',
      body: 'A',
      folderId: archive.id,
    );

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
          home: DailyNotesNotesPage(
            store: store,
            // Same alias word, different sources, different folders.
            builtInFolderAliases: {
              'Weekly': [workWeekly.id],
              '周报': [archive.id, workWeekly.id],
            },
            userFolderAliases: {
              ' weekly ': [lifeWeekly.id, 'missing-folder-id'],
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = l10n.dailynotes;
    final field = find.widgetWithText(TextField, text.searchFolders);
    Finder row(String id) => find.byKey(ValueKey('folder-search-$id'));
    // ASSUMPTION A2: the row shows the full path; separator not hard-coded.
    Finder pathText(String id, List<String> parts) => find.descendant(
      of: row(id),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            parts.every(widget.text.toPlainText().contains),
      ),
    );
    Future<void> tap(Finder control) async {
      expect(control.hitTestable(), findsOneWidget);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    Future<void> openSearch() async {
      await tap(find.text(text.allFolders));
      await tap(find.byTooltip(text.searchFolders));
    }

    Future<void> search(String query) async {
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
    }

    void expectOnlyNote(DailyNote original) {
      final card = find.widgetWithText(DailyNoteCard, original.title);
      expect(card, findsOneWidget);
      expect(tester.widget<DailyNoteCard>(card).note.id, original.id);
      expect(find.byType(DailyNoteCard), findsOneWidget);
    }

    await openSearch();

    // Literal hits keep their order; alias-only folder is appended once.
    await search('周报');
    expect(row(workWeekly.id), findsOneWidget);
    expect(row(lifeWeekly.id), findsOneWidget);
    expect(row(archive.id), findsOneWidget);
    final workY = tester.getTopLeft(row(workWeekly.id)).dy;
    final lifeY = tester.getTopLeft(row(lifeWeekly.id)).dy;
    final archiveY = tester.getTopLeft(row(archive.id)).dy;
    expect(workY, lessThan(lifeY));
    expect(lifeY, lessThan(archiveY));

    // Exact-only: a prefix of the alias matches nothing extra.
    await search('week');
    expect(row(workWeekly.id), findsNothing);
    expect(row(lifeWeekly.id), findsNothing);

    // Cross-source alias: both folders listed in tree order with full paths.
    await search('WEEKLY');
    expect(find.text(text.noFolderMatches), findsNothing);
    expect(find.text(text.similarFolders), findsNothing);
    expect(row(workWeekly.id).hitTestable(), findsOneWidget);
    expect(row(lifeWeekly.id).hitTestable(), findsOneWidget);
    expect(row(archive.id), findsNothing);
    expect(
      tester.getTopLeft(row(workWeekly.id)).dy,
      lessThan(tester.getTopLeft(row(lifeWeekly.id)).dy),
    );
    expect(pathText(workWeekly.id, ['工作', '周报']), findsWidgets);
    expect(pathText(lifeWeekly.id, ['生活', '周报']), findsWidgets);
    expect(pathText(lifeWeekly.id, ['工作']), findsNothing);

    // Manual choice by visible path; no auto-navigation happened above.
    await tap(row(lifeWeekly.id));
    expectOnlyNote(lifeNote);

    // ASSUMPTION A4: browser can be reopened after a selection.
    await openSearch();
    await search('weekly');
    await tap(row(workWeekly.id));
    expectOnlyNote(workNote);
  });

  testWidgets('literal and whole-pinyin folder searches select the same IDs', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final parent = await store.createFolder('设备');
    final books = await store.createFolder('书籍', parentId: parent.id);
    final homonym = await store.createFolder('书记');
    final other = await store.createFolder('光刻');
    final note = await store.saveNote(
      title: 'Books fixture',
      body: 'A',
      folderId: books.id,
    );
    final otherNote = await store.saveNote(
      title: 'Lithography fixture',
      body: 'B',
      folderId: other.id,
    );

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
    final field = find.widgetWithText(TextField, text.searchFolders);
    Future<void> tap(Finder control) async {
      expect(control.hitTestable(), findsOneWidget);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    Future<void> openSearch() async {
      await tap(find.text(text.allFolders));
      await tap(find.byTooltip(text.searchFolders));
    }

    Future<void> search(String query) async {
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
    }

    void expectOnlyNote(DailyNote original) {
      final card = find.widgetWithText(DailyNoteCard, original.title);
      expect(card, findsOneWidget);
      expect(tester.widget<DailyNoteCard>(card).note.id, original.id);
      expect(find.byType(DailyNoteCard), findsOneWidget);
    }

    Future<void> pickFullPinyin(
      String query,
      String id,
      DailyNote original,
    ) async {
      await openSearch();
      await search(query);
      expect(find.byKey(ValueKey('folder-search-$id')), findsNothing);
      final suggestion = find.byKey(ValueKey('folder-suggestion-$id'));
      expect(suggestion.hitTestable(), findsNothing);
      expect(find.text(text.noFolderMatches), findsOneWidget);
      await tap(find.text(text.similarFolders));
      if (id == books.id) {
        expect(
          find.byKey(ValueKey('folder-suggestion-${homonym.id}')).hitTestable(),
          findsOneWidget,
        );
      }
      await tap(suggestion);
      expectOnlyNote(original);
    }

    await openSearch();
    await search('   ');
    expect(find.text(text.noFolderMatches), findsNothing);
    expect(find.text(text.similarFolders), findsNothing);
    await search('zqqxzvx');
    expect(find.text(text.noFolderMatches), findsOneWidget);
    expect(find.text(text.similarFolders), findsNothing);
    await search('sj');
    expect(find.text(text.similarFolders), findsNothing);
    await search('书籍');
    expect(find.text(text.similarFolders), findsNothing);
    await tap(find.byKey(ValueKey('folder-search-${books.id}')));
    expectOnlyNote(note);

    await pickFullPinyin('SHU JI', books.id, note);
    await pickFullPinyin('shuji', books.id, note);
    await pickFullPinyin('guangke', other.id, otherNote);
    expect(store.notes.map((n) => n.id).toSet(), {note.id, otherNote.id});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
