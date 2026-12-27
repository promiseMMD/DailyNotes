import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_code_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_equation_model.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_toggle_model.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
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

  late MoodiaryDatabase db;
  late DailyNotesStore store;
  Future<void> openStore() async {
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    store = DailyNotesStore(db, clock: () => DateTime(2027, 3, 8, 13, 30));
    await store.open();
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
  }

  Future<int> changes() async =>
      (await db.customSelect('SELECT total_changes() AS n').getSingle())
          .read<int>('n');

  Future<DailyNote> save(String body, {DailyNote? prior}) {
    final document = Document(
      root: pageNode(
        children: [
          for (final line in body.split('\n')) paragraphNode(text: line),
        ],
      ),
    );
    return store.saveRichNote(
      id: prior?.id,
      expectedRevision: prior?.storageRevision,
      title: '计划',
      plainText: body,
      documentJson: jsonEncode(document.toJson()),
      documentVersion: 1,
    );
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey(key));
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> history(
    WidgetTester tester,
    DailyNote note, {
    Size size = const Size(360, 720),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            AppFlowyEditorLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          // Match the compatibility wrapper used by the mobile app.
          builder: (context, child) =>
              // ignore: deprecated_member_use
              MaterialUiCompatibilityBridge(child: child!),
          home: Scaffold(body: DailyNotesNotesPage(store: store)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, note.id);
    expect(find.byTooltip('解锁编辑'), findsOneWidget);
    await tap(tester, 'note-document-more');
    await tap(tester, 'note-document-history');
  }

  testWidgets(
    'DN-112 preview the verified old tree and retain the comparison selection',
    (tester) async {
      await openStore();
      Future<DailyNote> snapshot(List<Node> nodes, {DailyNote? prior}) async {
        final doc = Document(root: pageNode(children: nodes));
        final text = NodeIterator(document: doc, startNode: doc.root)
            .toList()
            .map(DocumentEquation.noteText)
            .whereType<String>()
            .join('\n');
        final raw = jsonEncode(doc.toJson());
        doc.dispose();
        return store.saveRichNote(
          id: prior?.id,
          expectedRevision: prior?.storageRevision,
          title: '计划',
          plainText: text,
          documentJson: raw,
          documentVersion: 1,
        );
      }

      final first = await snapshot([
        headingNode(level: 2, text: '早期提纲'),
        documentToggleNode(
          collapsed: true,
          delta: Delta()..insert('过程'),
          children: [
            todoListNode(checked: true, text: '旧任务'),
            documentCodeNode(
              language: 'python',
              delta: Delta()..insert('print(7)'),
            ),
          ],
        ),
      ]);
      final middle = await snapshot([
        paragraphNode(text: '推导'),
        DocumentEquation.node('x^2'),
      ], prior: first);
      final last = await save('最新草稿之外的正文', prior: middle);
      await save('同名但无关');
      final before = await changes();
      await history(tester, last);
      await tap(tester, 'note-select-version-3');
      await tap(tester, 'note-version-1');
      final title = tester.widget<Text>(find.text('早期提纲'));
      expect(
        (title.textSpan! as TextSpan).children!.first.style?.fontWeight,
        FontWeight.bold,
      );
      expect(find.text('Python'), findsNothing);
      await tester.tap(find.byTooltip(l10n.dailynotes.toggleExpand));
      await tester.pumpAndSettle();
      expect(find.text('Python'), findsOneWidget);
      expect(find.text('  [x] 旧任务'), findsOneWidget);
      expect(find.text('print(7)'), findsOneWidget);
      expect(find.text(last.body), findsNothing);
      expect(find.text('同名但无关'), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'note-version-2');
      expect(find.text('推导\nx^2'), findsOneWidget);
      expect(find.text(l10n.month.revisionPreviewScope), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'note-version-1');
      expect(find.text('Python'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('note-select-version-3')),
            )
            .value,
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final editor = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      expect(editor.editable, isFalse);
      expect(jsonEncode(editor.document.toJson()), last.documentJson);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-112 narrow timeline keeps the saved date readable through preview',
    (tester) async {
      await openStore();
      final first = await save('最早记录');
      final second = await save('中间记录', prior: first);
      final last = await save('最新记录', prior: second);
      final before = await changes();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await history(tester, last, size: const Size(320, 680));
      final row = find.byKey(const ValueKey('note-version-2'));
      await tester.scrollUntilVisible(
        row,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final stamp = find.descendant(
        of: row,
        matching: find.textContaining('13:30'),
      );
      final text = tester.widget<Text>(stamp).data!;
      final date = text.substring(0, text.indexOf('13:30')).trim();
      expect(date, contains('2027'));
      final boxes = tester
          .renderObject<RenderParagraph>(stamp)
          .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: date.length),
          );
      expect(boxes.map((b) => b.top).toSet(), hasLength(1), reason: text);
      final y = tester.getTopLeft(row).dy;
      await tester.tap(row.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('本机版本 2'), findsOneWidget);
      expect(find.text('中间记录'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(row).dy, closeTo(y, 1));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('解锁编辑'), findsOneWidget);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-112 DN-115 inspect and compare nonadjacent saves from a locked note',
    (tester) async {
      await openStore();
      final first = await save('首段\n第一版 📚\n末段');
      await save('同名的另一篇');
      final middle = await save('过渡稿', prior: first);
      final last = await save('首段\n第三版 🌱\n末段', prior: middle);
      final before = await changes();
      await history(tester, last);
      final firstRow = find.byKey(const ValueKey('note-version-1'));
      final lastRow = find.byKey(const ValueKey('note-version-3'));
      expect(
        tester.getTopLeft(lastRow).dy,
        lessThan(tester.getTopLeft(firstRow).dy),
      );
      await tap(tester, 'note-version-2');
      expect(find.text('过渡稿'), findsOneWidget);
      expect(find.text('本机版本 2'), findsOneWidget);
      expect(find.text('同名的另一篇'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'note-select-version-3');
      final compare = find.byKey(const ValueKey('note-compare'));
      expect(tester.widget<FilledButton>(compare).onPressed, isNull);
      await tap(tester, 'note-select-version-1');
      await tap(tester, 'note-compare');
      expect(find.text('本机版本 1'), findsOneWidget);
      expect(find.text('本机版本 3'), findsOneWidget);
      expect(find.text('第一版 📚'), findsOneWidget);
      expect(find.text('第三版 🌱'), findsOneWidget);
      expect(find.text('过渡稿'), findsNothing);
      expect(find.text('同名的另一篇'), findsNothing);
      expect(find.text('正文文字已更改'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.byKey(const ValueKey('note-select-version-1')),
            )
            .value,
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final editor = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      expect(editor.editable, isFalse);
      expect(jsonEncode(editor.document.toJson()), last.documentJson);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-115 navigate separated replacements, insertions and removals',
    (tester) async {
      await openStore();
      final first = await save('旧标题\n不变甲\n不变乙\n移除段落\n结尾');
      final last = await save('新标题🌱\n不变甲\n新增段落\n不变乙\n结尾', prior: first);
      final before = await changes();
      await history(tester, last);
      await tap(tester, 'note-select-version-2');
      await tap(tester, 'note-select-version-1');
      await tap(tester, 'note-compare');
      await tap(tester, 'note-review-changes');
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text('旧标题'), findsOneWidget);
      expect(find.text('新标题🌱'), findsOneWidget);
      expect(find.text('不变甲'), findsNothing);
      await tap(tester, 'note-next-change');
      expect(find.text('新增段落'), findsOneWidget);
      expect(find.text('此版本没有对应行'), findsOneWidget);
      expect(find.text('第 3 行'), findsOneWidget);
      await tap(tester, 'note-next-change');
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('移除段落'), findsOneWidget);
      expect(find.text('第 4 行'), findsOneWidget);
      expect(find.text('此版本没有对应行'), findsOneWidget);
      await tap(tester, 'note-previous-change');
      expect(find.text('新增段落'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('不变甲'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('note-compare')))
            .onPressed,
        isNotNull,
      );
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'DN-115 large changed ranges stay intact and are labelled as grouped',
    (tester) async {
      await openStore();
      String large(String label) => List.filled(501, label).join('\n');
      final first = await save(large('甲'));
      final second = await save(large('乙'), prior: first);
      final last = await save('当前版本', prior: second);
      final before = await changes();
      await history(tester, last);
      await tap(tester, 'note-select-version-1');
      await tap(tester, 'note-select-version-2');
      await tap(tester, 'note-compare');
      await tap(tester, 'note-review-changes');
      expect(find.text(l10n.dailynotes.noteLargeDifference), findsOneWidget);
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.text(large('甲')), findsOneWidget);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A mismatched historical payload never exposes another note or substitutes current text',
    (tester) async {
      await openStore();
      final first = await save('旧正文');
      final other = await save('不可串入的同名正文');
      final last = await save('新正文', prior: first);
      await db.customStatement(
        'UPDATE dn_outbox SET payload = ? WHERE entity_id = ? AND revision = 1',
        [jsonEncode(other.toJson()), first.id],
      );
      final before = await changes();
      await history(tester, last);
      await tap(tester, 'note-version-1');
      expect(find.text('此版本无法核实，未显示内容。'), findsOneWidget);
      expect(find.text('不可串入的同名正文'), findsNothing);
      expect(find.text('新正文'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, 'note-version-2');
      expect(find.text('新正文'), findsOneWidget);
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Formatting-only edits remain distinguishable without inventing a missing version',
    (tester) async {
      await openStore();
      final first = await save('同一段文字');
      final middle = await save('中间版本', prior: first);
      final doc = Document(
        root: pageNode(children: [headingNode(level: 1, text: first.body)]),
      );
      final last = await store.saveRichNote(
        id: first.id,
        expectedRevision: middle.storageRevision,
        title: first.title,
        plainText: first.body,
        documentJson: jsonEncode(doc.toJson()),
        documentVersion: 1,
      );
      // Simulate an unavailable event in this in-memory fixture, not a rebuilt revision.
      await db.customStatement(
        "UPDATE dn_outbox SET operation = 'unavailable' WHERE entity_id = ? AND revision = 2",
        [first.id],
      );
      final before = await changes();
      await history(tester, last);
      expect(find.byKey(const ValueKey('note-version-2')), findsNothing);
      await tap(tester, 'note-select-version-1');
      await tap(tester, 'note-select-version-3');
      await tap(tester, 'note-compare');
      expect(find.text(l10n.dailynotes.noteVersionFieldDoc), findsOneWidget);
      expect(find.text(l10n.dailynotes.noteVersionSame), findsNothing);
      expect(find.text(first.body), findsNWidgets(2));
      expect(await changes(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
