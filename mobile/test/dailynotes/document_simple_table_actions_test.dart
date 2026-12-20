import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_canvas.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_history_actions.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table.dart';
import 'package:moodiary_mobile/app/dailynotes/editor/document_simple_table_palette.dart';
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

  Widget app(
    Widget home, {
    Brightness brightness = Brightness.light,
    MuiFontConfig font = const MuiFontConfig(),
  }) => TranslationProvider(
    child: MaterialApp(
      theme: buildMuiTheme(brightness: brightness, font: font),
      localizationsDelegates: const [
        af.AppFlowyEditorLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
        GlobalMuiLocalizations.delegate,
      ],
      // ignore: deprecated_member_use
      builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
      home: home,
    ),
  );

  Future<({af.EditorState editor, af.Node table, FocusNode focus})> mount(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    Size size = const Size(430, 900),
    double keyboardInset = 300,
    MuiFontConfig font = const MuiFontConfig(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final table = createDocumentSimpleTable();
    for (final (row, values) in [
      ['A', 'B'],
      ['C', 'D'],
    ].indexed) {
      for (final (column, value) in values.indexed) {
        table.children[row].children[column].children.single.updateAttributes({
          af.blockComponentDelta: (af.Delta()..insert(value)).toJson(),
        });
      }
    }
    final editor = af.EditorState(
      document: af.Document(
        root: af.pageNode(
          children: [
            table,
            af.paragraphNode(text: 'outside'),
          ],
        ),
      ),
    );
    final focus = FocusNode();
    final scroll = af.EditorScrollController(editorState: editor);
    addTearDown(() {
      scroll.dispose();
      editor.dispose();
      focus.dispose();
    });
    await tester.pumpWidget(
      app(
        Scaffold(
          appBar: AppBar(
            actions: [DocumentHistoryActions(editor: editor, editable: true)],
          ),
          body: DailyNotesDocumentCanvas(
            editor: editor,
            focusNode: focus,
            scrollController: scroll,
            editable: true,
            autoFocus: true,
            tableMode: DocumentTableMode.preview,
            showHistoryActionsInToolbar: false,
          ),
        ),
        brightness: brightness,
        font: font,
      ),
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 0, 0, 0], offset: 1),
    );
    focus.requestFocus();
    await tester.pumpAndSettle();
    return (editor: editor, table: table, focus: focus);
  }

  String cell(af.Node table, int row, int column) =>
      table.children[row].children[column].children.single.delta!.toPlainText();

  Future<void> openAxis(
    WidgetTester tester, {
    required bool row,
    required int index,
  }) async {
    final handle = find.byKey(
      ValueKey('simple-table-preview-${row ? 'row' : 'column'}-menu-$index'),
    );
    expect(handle, findsOneWidget);
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-axis-delete')),
      findsOneWidget,
    );
  }

  Future<void> choose(WidgetTester tester, String action) async {
    final target = find.byKey(ValueKey('simple-table-axis-$action'));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Color? cellColor(WidgetTester tester, af.Node table, int row, int column) {
    final cell = table.children[row].children[column];
    final containers = tester.widgetList<Container>(
      find.descendant(
        of: find.byKey(cell.key),
        matching: find.byType(Container),
      ),
    );
    return (containers.first.decoration as BoxDecoration?)?.color;
  }

  TextStyle? cellTextStyle(
    WidgetTester tester,
    af.Node table,
    int row,
    int column,
    String text,
  ) {
    final paragraph = table.children[row].children[column].children.single;
    final richText = tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byKey(paragraph.key),
            matching: find.byType(RichText),
          ),
        )
        .firstWhere((widget) => widget.text.toPlainText() == text);
    TextStyle? findStyle(InlineSpan span) {
      if (span is! TextSpan) return null;
      if (span.text == text) return span.style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        final style = findStyle(child);
        if (style != null) return style;
      }
      return null;
    }

    return findStyle(richText.text);
  }

  FontWeight? cellTextWeight(
    WidgetTester tester,
    af.Node table,
    int row,
    int column,
    String text,
  ) => cellTextStyle(tester, table, row, column, text)?.fontWeight;

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets('header row and column render and undo in $brightness theme', (
      tester,
    ) async {
      final mounted = await mount(tester, brightness: brightness);
      final editor = mounted.editor;
      final table = mounted.table;
      final header = documentSimpleTableHeaderColor(brightness);
      final before = jsonEncode(editor.document.toJson());
      expect(cellColor(tester, table, 0, 0), isNull);
      expect(cellTextWeight(tester, table, 0, 0, 'A'), isNot(FontWeight.bold));

      await openAxis(tester, row: true, index: 0);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('simple-table-axis-header')),
            )
            .value,
        isFalse,
      );
      await choose(tester, 'header');
      expect(table.attributes[DocumentSimpleTableKeys.headerRow], isTrue);
      expect(cellColor(tester, table, 0, 0), header);
      expect(cellColor(tester, table, 0, 1), header);
      expect(cellColor(tester, table, 1, 0), isNull);
      expect(cellTextWeight(tester, table, 0, 0, 'A'), FontWeight.bold);
      expect(cellTextWeight(tester, table, 1, 0, 'C'), isNot(FontWeight.bold));
      editor.undoManager.undo();
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);
      expect(cellColor(tester, table, 0, 0), isNull);
      editor.undoManager.redo();
      await tester.pumpAndSettle();
      expect(cellColor(tester, table, 0, 1), header);

      await openAxis(tester, row: false, index: 0);
      await choose(tester, 'header');
      expect(table.attributes[DocumentSimpleTableKeys.headerColumn], isTrue);
      expect(cellColor(tester, table, 1, 0), header);
      expect(cellColor(tester, table, 1, 1), isNull);
      expect(cellTextWeight(tester, table, 1, 0, 'C'), FontWeight.bold);
      expect(cellTextWeight(tester, table, 1, 1, 'D'), isNot(FontWeight.bold));

      await openAxis(tester, row: true, index: 0);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('simple-table-axis-header')),
            )
            .value,
        isTrue,
      );
      await choose(tester, 'header');
      expect(table.attributes[DocumentSimpleTableKeys.headerRow], isFalse);
      expect(cellColor(tester, table, 0, 0), header);
      expect(cellColor(tester, table, 0, 1), isNull);
      expect(cellTextWeight(tester, table, 0, 1, 'B'), isNot(FontWeight.bold));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('header bold follows the configured variable font axis', (
    tester,
  ) async {
    final mounted = await mount(
      tester,
      font: const MuiFontConfig(wghtAxis: {'Regular': 380, 'Bold': 760}),
    );
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'header');
    final style = cellTextStyle(tester, mounted.table, 0, 0, 'A');
    expect(style?.fontWeight, FontWeight.bold);
    expect(style?.fontVariations, [const FontVariation('wght', 760)]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stale selection prevents toggling a header', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final before = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 0, 0], offset: 1),
    );
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'header');
    expect(jsonEncode(editor.document.toJson()), before);
    expect(
      mounted.table.attributes[DocumentSimpleTableKeys.headerRow],
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('duplicate row and column keep formatted cells independent', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = table.children[0].children[0].children.single;
    original.updateAttributes({
      af.blockComponentDelta:
          (af.Delta()..insert('A', attributes: {'bold': true})).toJson(),
    });
    final before = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'duplicate');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    final copied = table.children[1].children[0].children.single;
    expect(copied, isNot(same(original)));
    expect(copied.delta!.toPlainText(), 'A');
    expect(copied.delta!.first.attributes?['bold'], isTrue);
    expect(cell(table, 2, 1), 'D');
    expect(editor.selection!.start.path, [0, 0, 0, 0]);

    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'duplicate');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(cell(table, 0, 1), 'A');
    expect(cell(table, 1, 1), 'A');
    expect(cell(table, 2, 1), 'C');
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    editor.undoManager.redo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the axis menu scrolls on a short phone screen', (tester) async {
    final mounted = await mount(
      tester,
      size: const Size(320, 600),
      keyboardInset: 240,
    );
    await openAxis(tester, row: true, index: 0);
    expect(
      find.byKey(const ValueKey('simple-table-axis-actions-scroll')),
      findsOneWidget,
    );
    final header = find.byKey(const ValueKey('simple-table-axis-header'));
    await tester.ensureVisible(header);
    await tester.pumpAndSettle();
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(mounted.table.attributes[DocumentSimpleTableKeys.headerRow], isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('copying a complex axis shows a reason and preserves it', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final table = mounted.table;
    table.children[0].children[1].insert(af.paragraphNode(text: 'extra'));
    await tester.pumpAndSettle();
    final before = jsonEncode(mounted.editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'duplicate');
    expect(jsonEncode(mounted.editor.document.toJson()), before);
    expect(find.text('表格包含暂不支持此操作的复杂内容。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('row and column clear have distinct labels and undo', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final before = jsonEncode(editor.document.toJson());

    await openAxis(tester, row: true, index: 0);
    expect(find.text('清空当前行内容'), findsOneWidget);
    expect(find.text('删除当前行'), findsOneWidget);
    await choose(tester, 'clear');
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect([cell(table, 0, 0), cell(table, 0, 1)], ['', '']);
    expect([cell(table, 1, 0), cell(table, 1, 1)], ['C', 'D']);
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);

    await openAxis(tester, row: false, index: 0);
    expect(find.text('清空当前列内容'), findsOneWidget);
    expect(find.text('删除当前列'), findsOneWidget);
    await choose(tester, 'clear');
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect([cell(table, 0, 0), cell(table, 1, 0)], ['', '']);
    expect([cell(table, 0, 1), cell(table, 1, 1)], ['B', 'D']);
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    await tester.tap(find.byKey(const ValueKey('document-top-redo')));
    await tester.pumpAndSettle();
    expect([cell(table, 0, 0), cell(table, 1, 0)], ['', '']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('row and column copy clearly state the plain text format', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final mounted = await mount(tester);
    final before = jsonEncode(mounted.editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    expect(find.text('复制当前行纯文本'), findsOneWidget);
    await choose(tester, 'copy-text');
    expect(copied, ['A\nB']);
    expect(jsonEncode(mounted.editor.document.toJson()), before);
    expect(mounted.editor.undoManager.undoStack.isEmpty, isTrue);

    await openAxis(tester, row: false, index: 0);
    expect(find.text('复制当前列纯文本'), findsOneWidget);
    await choose(tester, 'copy-text');
    expect(copied, ['A\nB', 'A\nC']);
    expect(jsonEncode(mounted.editor.document.toJson()), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('clipboard failure does not change the table', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard-unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final mounted = await mount(tester);
    final before = jsonEncode(mounted.editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'copy-text');
    expect(jsonEncode(mounted.editor.document.toJson()), before);
    expect(find.text(l10n.dailynotes.editorClipboardFailed), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('clear refuses complex content and stale selection', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    table.children[0].children[1].insert(af.paragraphNode(text: 'extra'));
    await tester.pumpAndSettle();
    final before = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'clear');
    expect(jsonEncode(editor.document.toJson()), before);
    expect(find.text('表格包含暂不支持此操作的复杂内容。'), findsOneWidget);

    await openAxis(tester, row: false, index: 0);
    final selection = editor.selection!;
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 0, 0], offset: 1),
    );
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'clear');
    expect(jsonEncode(editor.document.toJson()), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'deleting a whole table requires confirmation and supports undo',
    (tester) async {
      final mounted = await mount(tester);
      final editor = mounted.editor;
      final before = jsonEncode(editor.document.toJson());
      await openAxis(tester, row: true, index: 0);
      await choose(tester, 'delete-table');
      expect(
        find.byKey(const ValueKey('simple-table-delete-dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('附件引用'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('simple-table-delete-cancel')),
      );
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);

      await openAxis(tester, row: true, index: 0);
      await choose(tester, 'delete-table');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);

      await openAxis(tester, row: true, index: 0);
      await choose(tester, 'delete-table');
      await tester.tap(
        find.byKey(const ValueKey('simple-table-delete-confirm')),
      );
      await tester.pumpAndSettle();
      expect(editor.document.root.children, hasLength(1));
      expect(
        editor.document.root.children.single.delta!.toPlainText(),
        'outside',
      );
      await tester.tap(find.byKey(const ValueKey('document-top-undo')));
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);
      await tester.tap(find.byKey(const ValueKey('document-top-redo')));
      await tester.pumpAndSettle();
      expect(
        editor.document.root.children.single.delta!.toPlainText(),
        'outside',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('selection changes invalidate a pending table deletion', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final before = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'delete-table');
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 1, 0], offset: 1),
    );
    editor.selection = selection;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('simple-table-delete-confirm')));
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    expect(inspectDocumentSimpleTable(mounted.table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('remote edits invalidate a pending table deletion', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'delete-table');
    final changed = mounted.table.children[1].children[1].children.single;
    await editor.apply(
      editor.transaction..insertText(changed, 1, '!'),
      isRemote: true,
    );
    final afterRemote = jsonEncode(editor.document.toJson());
    await tester.tap(find.byKey(const ValueKey('simple-table-delete-confirm')));
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), afterRemote);
    expect(cell(mounted.table, 1, 1), 'D!');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keyboard deletion cannot bypass whole-table confirmation', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final before = jsonEncode(editor.document.toJson());
    editor.selection = af.Selection.single(
      path: [0],
      startOffset: 0,
      endOffset: 1,
    );
    editor.selectionType = af.SelectionType.block;
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    expect(inspectDocumentSimpleTable(mounted.table), (rows: 2, columns: 2));
    expect(
      find.byKey(const ValueKey('simple-table-delete-dialog')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('row and column actions preserve other cells and undo', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'before');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 2, 1), 'D');
    expect(editor.selection!.start.path, [0, 1, 0, 0]);

    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'after');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 1, 1), '');
    expect(cell(table, 1, 2), 'B');
    expect(cell(table, 2, 2), 'D');

    await openAxis(tester, row: true, index: 1);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 3));
    expect(cell(table, 1, 0), 'C');
    expect(editor.selection!.start.path, [0, 1, 0, 0]);
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
    expect(cell(table, 1, 0), 'A');
    editor.undoManager.redo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 3));
    editor.undoManager.undo();
    await tester.pumpAndSettle();

    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
    expect(cell(table, 1, 1), 'B');
    expect(cell(table, 2, 1), 'D');
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(cell(table, 1, 0), 'A');
    expect(cell(table, 2, 0), 'C');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the last row and column cannot be deleted', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 2));
    await openAxis(tester, row: false, index: 0);
    await choose(tester, 'delete');
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 1));
    expect(cell(table, 0, 0), 'D');
    final before = jsonEncode(editor.document.toJson());
    for (final row in [true, false]) {
      await openAxis(tester, row: row, index: 0);
      final delete = tester.widget<ListTile>(
        find.byKey(const ValueKey('simple-table-axis-delete')),
      );
      expect(delete.enabled, isFalse);
      expect(delete.onTap, isNull);
      expect(find.text('表格至少需要保留一行和一列。'), findsOneWidget);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('simple-table-axis-delete'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(jsonEncode(editor.document.toJson()), before);
    }
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'clear');
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 1));
    expect(cell(table, 0, 0), isEmpty);
    await tester.tap(find.byKey(const ValueKey('document-top-undo')));
    await tester.pumpAndSettle();
    expect(jsonEncode(editor.document.toJson()), before);
    await openAxis(tester, row: true, index: 0);
    await choose(tester, 'delete-table');
    await tester.tap(find.byKey(const ValueKey('simple-table-delete-confirm')));
    await tester.pumpAndSettle();
    expect(
      editor.document.root.children.single.delta!.toPlainText(),
      'outside',
    );
    editor.undoManager.undo();
    await tester.pumpAndSettle();
    expect(inspectDocumentSimpleTable(table), (rows: 1, columns: 1));
    expect(cell(table, 0, 0), 'D');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a menu cannot delete after selection changes away and back', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 1, 0], offset: 1),
    );
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a stale row handle cannot open actions for another row', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final original = jsonEncode(editor.document.toJson());
    final oldAction = tester
        .widget<IconButton>(
          find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
        )
        .onPressed!;
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 0, 0], offset: 1),
    );
    await tester.pumpAndSettle();
    oldAction();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-axis-delete')),
      findsNothing,
    );
    expect(jsonEncode(editor.document.toJson()), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('backgrounding invalidates an open row menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('focus loss and return invalidate an open row menu', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final original = jsonEncode(editor.document.toJson());
    final selection = editor.selection!;
    await openAxis(tester, row: true, index: 0);
    mounted.focus.unfocus();
    await tester.pump();
    mounted.focus.requestFocus();
    editor.selection = selection;
    await tester.pump();
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a remote edit invalidates an open column menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    await openAxis(tester, row: false, index: 0);
    final changed = table.children[1].children[1].children.single;
    final transaction = editor.transaction..insertText(changed, 1, '!');
    await editor.apply(transaction, isRemote: true);
    final afterRemote = jsonEncode(editor.document.toJson());
    await choose(tester, 'delete');
    expect(jsonEncode(editor.document.toJson()), afterRemote);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(cell(table, 1, 1), 'D!');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing the table while its menu is open is harmless', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    await openAxis(tester, row: true, index: 0);
    final transaction = editor.transaction
      ..deleteNode(mounted.table)
      ..afterSelection = af.Selection.collapsed(af.Position(path: [0]));
    await editor.apply(transaction);
    await tester.pump();
    await choose(tester, 'delete');
    expect(editor.document.root.children, hasLength(1));
    expect(
      editor.document.root.children.single.delta!.toPlainText(),
      'outside',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('IME composition invalidates an open row menu', (tester) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    final table = mounted.table;
    final original = jsonEncode(editor.document.toJson());
    await openAxis(tester, row: true, index: 0);
    final current = tester.testTextInput.editingState!;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: current['text'] as String,
        selection: TextSelection(
          baseOffset: current['selectionBase'] as int,
          extentOffset: current['selectionExtent'] as int,
        ),
        composing: const TextRange(start: 1, end: 2),
      ),
    );
    expect(editor.service.keyboardService!.isInputSettled, isFalse);
    await choose(tester, 'after');
    expect(jsonEncode(editor.document.toJson()), original);
    expect(inspectDocumentSimpleTable(table), (rows: 2, columns: 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('row and column handles follow the selected cell', (
    tester,
  ) async {
    final mounted = await mount(tester);
    final editor = mounted.editor;
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
      findsOneWidget,
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [0, 1, 1, 0], offset: 1),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-column-menu-1')),
      findsOneWidget,
    );
    editor.selection = af.Selection.collapsed(
      af.Position(path: [1], offset: 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('simple-table-preview-row-menu-1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('simple-table-preview-column-menu-1')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('simulated Android can insert a row below and column left', (
    tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final mounted = await mount(tester);
      final editor = mounted.editor;
      final table = mounted.table;
      await openAxis(tester, row: true, index: 0);
      await choose(tester, 'after');
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 2));
      expect(cell(table, 0, 0), 'A');
      expect(cell(table, 2, 1), 'D');
      await openAxis(tester, row: false, index: 0);
      await choose(tester, 'before');
      expect(inspectDocumentSimpleTable(table), (rows: 3, columns: 3));
      expect(cell(table, 0, 1), 'A');
      expect(cell(table, 2, 2), 'D');
      expect(editor.selection!.start.path, [0, 0, 1, 0]);
    } finally {
      try {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    }
  });
}
