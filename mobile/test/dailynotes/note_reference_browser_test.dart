import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/rich_note_editor_page.dart';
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

  Future<void> openPage(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          builder: (_, child) =>
              // ignore: deprecated_member_use
              MaterialUiCompatibilityBridge(child: child!),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  EditorState activeEditor(WidgetTester tester) =>
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

  testWidgets(
    'DN-237 browse other notes without losing the failed edit, then retry the original',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var fail = false;
      var writes = 0;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          writes++;
          if (fail) throw StateError('simulated write failure');
        },
      );
      await store.open();
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final folder = await store.createFolder('野外资料');
      final archived = await store.saveNote(title: '已归档', body: '林地');
      await store.setNoteArchived(archived.id, archived: true);
      final removed = await store.saveNote(title: '已移除', body: '林地');
      await store.deleteNote(removed.id);
      final other = await store.saveNote(title: '路线', body: '从西门进入');
      final target = await store.saveNote(
        title: '路线',
        body: '第一段\n林地\n从北门进入',
        folderId: folder.id,
        tags: ['实地'],
      );
      final original = await store.saveNote(title: '考察计划', body: '周末');
      final pending = store.pendingOperationCount;
      await openPage(tester, DailyNotesNotesPage(store: store));
      await tap(tester, find.text(original.title));
      expect(find.text('只读查阅其他笔记'), findsNothing);
      await tap(tester, find.byTooltip('解锁编辑'));
      final editor = activeEditor(tester);
      fail = true;
      await editor.insertText(2, '出发', path: [0]);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.textContaining('保存失败'), findsOneWidget);
      expect(store.notes.singleWhere((n) => n.id == original.id).body, '周末');
      final attempted = writes;
      await tap(tester, find.text('只读查阅其他笔记'));
      expect(find.byType(DailyNoteCard), findsNWidgets(2));
      expect(find.text('路线'), findsNWidgets(2));
      expect(find.text('野外资料'), findsOneWidget);
      expect(find.text('已归档'), findsNothing);
      expect(find.text('已移除'), findsNothing);
      expect(find.text('考察计划'), findsNothing);
      await tester.enterText(find.byType(TextField), '#实地');
      await tester.pumpAndSettle();
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        target.id,
      );
      await tap(tester, find.text('路线'));
      expect(find.text('从北门进入'), findsOneWidget);
      expect(find.text('从西门进入'), findsNothing);
      expect(find.byTooltip('解锁编辑'), findsNothing);
      expect(find.byType(AppFlowyEditor), findsNothing);
      expect(find.byType(AppFlowyEditor, skipOffstage: false), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '#实地',
      );
      await tap(tester, find.text('路线'));
      await tap(tester, find.text('返回原稿'));
      expect(activeEditor(tester), same(editor));
      expect(editor.document.toJson().toString(), contains('周末出发'));
      expect(find.textContaining('保存失败'), findsOneWidget);
      expect(find.byTooltip('本机已保存'), findsNothing);
      expect(writes, attempted);
      expect(store.pendingOperationCount, pending);
      fail = false;
      await tap(tester, find.text('重试'));
      expect(find.byTooltip('本机已保存'), findsOneWidget);
      expect(find.text('只读查阅其他笔记'), findsNothing);
      expect(writes, attempted + 1);
      final fresh = DailyNotesStore(db);
      await fresh.open();
      addTearDown(fresh.dispose);
      DailyNote read(String id) =>
          fresh.unarchivedNotes.singleWhere((n) => n.id == id);
      expect(read(original.id).body, '周末出发');
      expect(read(target.id).toJson(), target.toJson());
      expect(read(other.id).toJson(), other.toJson());
      expect(fresh.pendingOperationCount, pending + 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-237 a reference that leaves the list cannot expose a namesake or replace a new draft',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var fail = false;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (fail) throw StateError('simulated write failure');
        },
      );
      await store.open();
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      final target = await store.saveNote(title: '计划', body: '北线资料');
      final other = await store.saveNote(title: '计划', body: '南线资料');
      await openPage(tester, RichNoteEditorPage(store: store));
      final editor = activeEditor(tester);
      fail = true;
      await editor.insertText(0, '新稿第一行', path: [0]);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tap(tester, find.text('只读查阅其他笔记'));
      await tap(tester, find.text('北线资料'));
      expect(find.text('北线资料'), findsOneWidget);
      await store.setNoteArchived(target.id, archived: true);
      await tester.pumpAndSettle();
      expect(find.text('这篇笔记已不在普通笔记列表中。'), findsOneWidget);
      expect(find.text('北线资料'), findsNothing);
      expect(find.text('南线资料'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<DailyNoteCard>(find.byType(DailyNoteCard)).note.id,
        other.id,
      );
      await store.setNoteArchived(other.id, archived: true);
      await tester.pumpAndSettle();
      expect(find.text('暂无其他可查阅的笔记。'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(activeEditor(tester), same(editor));
      expect(editor.editable, isTrue);
      expect(store.unarchivedNotes, isEmpty);
      fail = false;
      await editor.insertText(5, '续写', path: [0]);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(store.unarchivedNotes.single.body, '新稿第一行续写');
      expect(store.archivedNotes, hasLength(2));
      expect(find.byTooltip('本机已保存'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
