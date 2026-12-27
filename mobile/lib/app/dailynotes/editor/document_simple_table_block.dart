import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/rich_document_guard.dart';
import 'document_simple_table.dart';
import 'document_simple_table_palette.dart';
import 'document_visible_text.dart';

/// Share the grid renderer without exposing preview-only row/column actions.
Map<String, af.BlockComponentBuilder> simpleTableBuilders(
  BuildContext context,
  af.EditorState editor,
  ValueChanged<DocumentSimpleTableEditResult> onFailure, {
  required FocusNode focusNode,
  required DocumentTableMode mode,
  required bool Function(Set<af.Node>)? canRemoveText,
}) {
  final paragraph =
      af.standardBlockComponentBuilderMap[af.ParagraphBlockKeys.type]!
          as af.ParagraphBlockComponentBuilder;
  final baseConfiguration = paragraph.configuration;
  final previewParagraph =
      af.ParagraphBlockComponentBuilder(
          showPlaceholder: paragraph.showPlaceholder,
          configuration: baseConfiguration.copyWith(
            textStyle: (node, {textSpan}) {
              final style = baseConfiguration.textStyle(
                node,
                textSpan: textSpan,
              );
              return _isHeaderCell(node)
                  ? style.merge(
                      documentSimpleTableHeaderTextStyle(
                        context.theme.typography.font,
                      ),
                    )
                  : style;
            },
          ),
        )
        ..showActions = paragraph.showActions
        ..actionBuilder = paragraph.actionBuilder
        ..actionTrailingBuilder = paragraph.actionTrailingBuilder;
  return {
    // The override is installed only on the unsaved table preview canvas.
    // Other paragraphs keep the SDK's original configuration and behavior.
    if (mode == DocumentTableMode.preview)
      af.ParagraphBlockKeys.type: previewParagraph,
    DocumentSimpleTableKeys.type: _TableBuilder(
      editor,
      onFailure,
      focusNode,
      mode,
      canRemoveText,
    ),
    DocumentSimpleTableKeys.row: _RowBuilder(editor),
    DocumentSimpleTableKeys.cell: _CellBuilder(editor),
  };
}

bool _isHeaderCell(af.Node node) {
  var cell = node.type == DocumentSimpleTableKeys.cell ? node : node.parent;
  while (cell != null && cell.type != DocumentSimpleTableKeys.cell) {
    cell = cell.parent;
  }
  final row = cell?.parent;
  final table = row?.parent;
  if (cell == null ||
      row?.type != DocumentSimpleTableKeys.row ||
      table?.type != DocumentSimpleTableKeys.type) {
    return false;
  }
  final attributes = table!.attributes;
  return (attributes[DocumentSimpleTableKeys.headerRow] == true &&
          table.children.isNotEmpty &&
          identical(table.children.first, row)) ||
      (attributes[DocumentSimpleTableKeys.headerColumn] == true &&
          row!.children.isNotEmpty &&
          identical(row.children.first, cell));
}

class _TableBuilder extends af.BlockComponentBuilder {
  _TableBuilder(
    this.editor,
    this.onFailure,
    this.focusNode,
    this.mode,
    this.canRemoveText,
  );
  final af.EditorState editor;
  final ValueChanged<DocumentSimpleTableEditResult> onFailure;
  final FocusNode focusNode;
  final DocumentTableMode mode;
  final bool Function(Set<af.Node>)? canRemoveText;

  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) =>
      _TableWidget(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        editor: editor,
        onFailure: onFailure,
        focusNode: focusNode,
        mode: mode,
        canRemoveText: canRemoveText,
      );

  @override
  af.BlockComponentValidate get validate =>
      (node) => inspectDocumentSimpleTable(node) != null;
}

class _TableWidget extends af.BlockComponentStatefulWidget {
  const _TableWidget({
    super.key,
    required super.node,
    required super.configuration,
    required this.editor,
    required this.onFailure,
    required this.focusNode,
    required this.mode,
    required this.canRemoveText,
  });
  final af.EditorState editor;
  final ValueChanged<DocumentSimpleTableEditResult> onFailure;
  final FocusNode focusNode;
  final DocumentTableMode mode;
  final bool Function(Set<af.Node>)? canRemoveText;

  @override
  State<_TableWidget> createState() => _TableWidgetState();
}

enum _AxisAction {
  before,
  after,
  append,
  duplicate,
  copyText,
  clear,
  delete,
  deleteTable,
  toggleHeader,
}

class _TableWidgetState extends State<_TableWidget>
    with
        WidgetsBindingObserver,
        af.SelectableMixin,
        af.BlockComponentConfigurable {
  final _tableKey = GlobalKey();
  final _scroll = ScrollController();
  bool _changing = false;
  af.Selection? _lastSelection;
  int _selectionRevision = 0;
  int _focusRevision = 0;
  int _editRevision = 0;
  int _lifecycleRevision = 0;

  @override
  af.Node get node => widget.node;
  @override
  af.BlockComponentConfiguration get configuration => widget.configuration;

  af.Selection? _snapshot(af.Selection? selection) => selection == null
      ? null
      : af.Selection(
          start: selection.start.copyWith(path: List.of(selection.start.path)),
          end: selection.end.copyWith(path: List.of(selection.end.path)),
        );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastSelection = _snapshot(widget.editor.selection);
    widget.editor.selectionNotifier.addListener(_selectionChanged);
    widget.editor.editableNotifier.addListener(_editableChanged);
    widget.focusNode.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(covariant _TableWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.editor, widget.editor)) {
      oldWidget.editor.selectionNotifier.removeListener(_selectionChanged);
      oldWidget.editor.editableNotifier.removeListener(_editableChanged);
      _selectionRevision++;
      _lastSelection = _snapshot(widget.editor.selection);
      widget.editor.selectionNotifier.addListener(_selectionChanged);
      widget.editor.editableNotifier.addListener(_editableChanged);
    }
    if (!identical(oldWidget.focusNode, widget.focusNode)) {
      oldWidget.focusNode.removeListener(_focusChanged);
      _focusRevision++;
      widget.focusNode.addListener(_focusChanged);
    }
  }

  void _selectionChanged() {
    if (_lastSelection != widget.editor.selection) {
      _selectionRevision++;
      _lastSelection = _snapshot(widget.editor.selection);
    }
  }

  void _editableChanged() => _editRevision++;

  void _focusChanged() => _focusRevision++;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _lifecycleRevision++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.editor.selectionNotifier.removeListener(_selectionChanged);
    widget.editor.editableNotifier.removeListener(_editableChanged);
    widget.focusNode.removeListener(_focusChanged);
    _scroll.dispose();
    super.dispose();
  }

  ({int row, int column, af.Node text})? _selectedCell() {
    final editor = widget.editor;
    final selection = editor.selection;
    if (selection == null || !selection.isCollapsed) return null;
    final span = simpleTableCellTextSpan(editor, selection);
    if (span == null ||
        !identical(span.node.parent?.parent?.parent, widget.node)) {
      return null;
    }
    final path = selection.start.path;
    final tableDepth = widget.node.path.length;
    if (path.length != tableDepth + 3) return null;
    return (
      row: path[tableDepth],
      column: path[tableDepth + 1],
      text: span.node,
    );
  }

  Future<void> _openAxisActions({
    required bool row,
    required int expectedIndex,
  }) async {
    if (_changing || !mounted) return;
    final editor = widget.editor;
    final table = widget.node;
    final focus = widget.focusNode;
    final route = ModalRoute.of(context);
    final keyboard = editor.service.keyboardService;
    final selection = _snapshot(editor.selection);
    final selected = _selectedCell();
    final shape = inspectDocumentSimpleTable(table);
    if (selection == null ||
        selected == null ||
        shape == null ||
        (row ? selected.row : selected.column) != expectedIndex ||
        !editor.editable ||
        editor.isDisposed ||
        !focus.hasFocus ||
        route?.isCurrent != true ||
        keyboard == null ||
        !keyboard.isInputSettled) {
      widget.onFailure(DocumentSimpleTableEditResult.staleContext);
      return;
    }
    final selectionRevision = _selectionRevision;
    final mode = widget.mode;
    final editRevision = _editRevision;
    final focusRevision = _focusRevision;
    final lifecycleRevision = _lifecycleRevision;
    final transactionRevision = editor.transactionRevision;
    final mutationRevision = editor.mutationRevision;
    final inputRevision = keyboard.inputRevision;
    final index = row ? selected.row : selected.column;
    final length = row ? shape.rows : shape.columns;
    if (mode == DocumentTableMode.note) {
      try {
        validateNoteTable(table.toJson());
      } on FormatException {
        widget.onFailure(DocumentSimpleTableEditResult.unsupportedContent);
        return;
      }
    }
    // An untitled note cannot persist an empty text projection. Consult the
    // owning editor again at execution time, even if the grid did not change.
    bool canRemove() {
      if (mode == DocumentTableMode.preview) return true;
      final cells = row
          ? table.children[index].children
          : table.children.map((r) => r.children[index]);
      return widget.canRemoveText?.call({
            for (final cell in cells) cell.children.single,
          }) ??
          false;
    }

    final removable = canRemove();
    final emptyHint = LocaleSettings.currentLocale == AppLocale.zh
        ? '请先填写笔记标题或在此范围外保留正文。'
        : 'Add a note title or keep text outside this selection.';
    final headerEnabled =
        table.attributes[row
            ? DocumentSimpleTableKeys.headerRow
            : DocumentSimpleTableKeys.headerColumn] ==
        true;

    bool canEdit() {
      try {
        if (!mounted ||
            !identical(widget.editor, editor) ||
            !identical(widget.node, table) ||
            !identical(widget.focusNode, focus) ||
            !identical(ModalRoute.of(context), route) ||
            route?.isCurrent != true ||
            !focus.hasFocus ||
            mode != widget.mode ||
            _editRevision != editRevision ||
            _focusRevision != focusRevision ||
            _lifecycleRevision != lifecycleRevision ||
            _selectionRevision != selectionRevision ||
            editor.isDisposed ||
            !editor.editable ||
            editor.selection != selection ||
            editor.transactionRevision != transactionRevision ||
            editor.mutationRevision != mutationRevision ||
            !identical(editor.service.keyboardService, keyboard) ||
            !keyboard.isInputSettled ||
            keyboard.inputRevision != inputRevision ||
            !identical(editor.document.nodeAtPath(table.path), table) ||
            !identical(
              editor.document.nodeAtPath(selection.start.path),
              selected.text,
            ) ||
            inspectDocumentSimpleTable(table) != shape) {
          return false;
        }
        final current = _selectedCell();
        return current != null &&
            current.row == selected.row &&
            current.column == selected.column;
      } catch (_) {
        // A removed or malformed table can no longer be a valid target.
        return false;
      }
    }

    _changing = true;
    try {
      final action = await showModalBottomSheet<_AxisAction>(
        context: context,
        requestFocus: false,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheet) {
          final text = sheet.l10n.dailynotes;
          return SafeArea(
            child: SingleChildScrollView(
              key: const ValueKey('simple-table-axis-actions-scroll'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    row
                        ? text.editorTableRowActions
                        : text.editorTableColumnActions,
                  ),
                  ListTile(
                    key: const ValueKey('simple-table-axis-before'),
                    leading: Icon(
                      row ? LucideIcons.arrowUp : LucideIcons.arrowLeft,
                    ),
                    title: Text(
                      row
                          ? text.editorTableInsertAbove
                          : text.editorTableInsertLeft,
                    ),
                    onTap: () => Navigator.pop(sheet, _AxisAction.before),
                  ),
                  ListTile(
                    key: const ValueKey('simple-table-axis-after'),
                    leading: Icon(
                      row ? LucideIcons.arrowDown : LucideIcons.arrowRight,
                    ),
                    title: Text(
                      row
                          ? text.editorTableInsertBelow
                          : text.editorTableInsertRight,
                    ),
                    onTap: () => Navigator.pop(sheet, _AxisAction.after),
                  ),
                  if (mode == DocumentTableMode.note && index + 1 < length)
                    ListTile(
                      key: const ValueKey('simple-table-axis-append'),
                      leading: const Icon(LucideIcons.plus),
                      title: Text(
                        row
                            ? text.editorTableAppendRow
                            : text.editorTableAppendColumn,
                      ),
                      onTap: () => Navigator.pop(sheet, _AxisAction.append),
                    ),
                  ListTile(
                    key: const ValueKey('simple-table-axis-duplicate'),
                    leading: const Icon(LucideIcons.copy),
                    title: Text(
                      row
                          ? text.editorTableDuplicateRow
                          : text.editorTableDuplicateColumn,
                    ),
                    onTap: () => Navigator.pop(sheet, _AxisAction.duplicate),
                  ),
                  if (mode == DocumentTableMode.preview)
                    ListTile(
                      key: const ValueKey('simple-table-axis-copy-text'),
                      leading: const Icon(LucideIcons.clipboard),
                      title: Text(
                        row
                            ? text.editorTableCopyRowText
                            : text.editorTableCopyColumnText,
                      ),
                      onTap: () => Navigator.pop(sheet, _AxisAction.copyText),
                    ),
                  ListTile(
                    key: const ValueKey('simple-table-axis-clear'),
                    leading: const Icon(LucideIcons.eraser),
                    title: Text(
                      row
                          ? text.editorTableClearRow
                          : text.editorTableClearColumn,
                    ),
                    enabled: removable,
                    subtitle: removable ? null : Text(emptyHint),
                    onTap: removable
                        ? () => Navigator.pop(sheet, _AxisAction.clear)
                        : null,
                  ),
                  ListTile(
                    key: const ValueKey('simple-table-axis-delete'),
                    leading: const Icon(LucideIcons.trash2),
                    title: Text(
                      row
                          ? text.editorTableDeleteRow
                          : text.editorTableDeleteColumn,
                    ),
                    subtitle: length == 1
                        ? Text(text.editorTablePreviewMinimum)
                        : removable
                        ? null
                        : Text(emptyHint),
                    enabled: length > 1 && removable,
                    onTap: length > 1 && removable
                        ? () => Navigator.pop(sheet, _AxisAction.delete)
                        : null,
                  ),
                  if (mode == DocumentTableMode.preview) ...[
                    ListTile(
                      key: const ValueKey('simple-table-axis-delete-table'),
                      leading: Icon(
                        LucideIcons.trash2,
                        color: sheet.theme.colors.error,
                      ),
                      title: Text(text.editorTableDeleteTable),
                      onTap: () =>
                          Navigator.pop(sheet, _AxisAction.deleteTable),
                    ),
                    if (index == 0)
                      SwitchListTile(
                        key: const ValueKey('simple-table-axis-header'),
                        title: Text(
                          row
                              ? text.editorTableHeaderRow
                              : text.editorTableHeaderColumn,
                        ),
                        value: headerEnabled,
                        onChanged: (_) =>
                            Navigator.pop(sheet, _AxisAction.toggleHeader),
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      );
      if (!mounted || action == null) return;
      if (!canEdit()) {
        widget.onFailure(DocumentSimpleTableEditResult.staleContext);
        return;
      }
      if (mode != DocumentTableMode.preview &&
          (action == _AxisAction.deleteTable ||
              action == _AxisAction.toggleHeader ||
              action == _AxisAction.copyText)) {
        return;
      }
      if ((action == _AxisAction.clear || action == _AxisAction.delete) &&
          !canRemove()) {
        widget.onFailure(DocumentSimpleTableEditResult.staleContext);
        return;
      }
      if (action == _AxisAction.deleteTable) {
        final confirmed = await showDialog<bool>(
          context: context,
          requestFocus: false,
          builder: (dialog) => AlertDialog(
            key: const ValueKey('simple-table-delete-dialog'),
            title: Text(dialog.l10n.dailynotes.editorTableDeleteConfirmTitle),
            content: Text(
              dialog.l10n.dailynotes.editorTableDeleteConfirmMessage,
            ),
            actions: [
              TextButton(
                key: const ValueKey('simple-table-delete-cancel'),
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(dialog.l10n.common.cancel),
              ),
              TextButton(
                key: const ValueKey('simple-table-delete-confirm'),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(dialog.l10n.common.delete),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        if (!canEdit()) {
          widget.onFailure(DocumentSimpleTableEditResult.staleContext);
          return;
        }
      }
      final commands = DocumentSimpleTableEditor(mode: mode);
      final result = switch ((row, action)) {
        (true, _AxisAction.before) => await commands.insertRow(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (true, _AxisAction.after || _AxisAction.append) =>
          await commands.insertRow(
            editor,
            table,
            action == _AxisAction.append ? length : index + 1,
            canEdit: canEdit,
          ),
        (true, _AxisAction.delete) => await commands.deleteRow(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (false, _AxisAction.before) => await commands.insertColumn(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (false, _AxisAction.after || _AxisAction.append) =>
          await commands.insertColumn(
            editor,
            table,
            action == _AxisAction.append ? length : index + 1,
            canEdit: canEdit,
          ),
        (false, _AxisAction.delete) => await commands.deleteColumn(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (true, _AxisAction.duplicate) => await commands.duplicateRow(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (false, _AxisAction.duplicate) => await commands.duplicateColumn(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (_, _AxisAction.copyText) => await commands.copyAxisText(
          editor,
          table,
          index,
          row: row,
          canEdit: canEdit,
          writeText: (text) => af.AppFlowyClipboard.setData(text: text),
        ),
        (true, _AxisAction.clear) => await commands.clearRow(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (false, _AxisAction.clear) => await commands.clearColumn(
          editor,
          table,
          index,
          canEdit: canEdit,
        ),
        (_, _AxisAction.deleteTable) => await commands.deleteTable(
          editor,
          table,
          confirmed: true,
          canEdit: canEdit,
        ),
        (_, _AxisAction.toggleHeader) => await commands.setHeader(
          editor,
          table,
          row: row,
          enabled: !headerEnabled,
          canEdit: canEdit,
        ),
      };
      if (mounted && result != DocumentSimpleTableEditResult.applied) {
        widget.onFailure(result);
      } else if (mounted &&
          action == _AxisAction.copyText &&
          route?.isCurrent == true) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.copied)),
        );
      }
    } finally {
      _changing = false;
    }
  }

  Future<void> _append({required bool column}) async {
    if (_changing || !mounted) return;
    _changing = true;
    try {
      final editor = widget.editor;
      final shape = inspectDocumentSimpleTable(node);
      if (shape == null) {
        widget.onFailure(DocumentSimpleTableEditResult.invalidTable);
        return;
      }
      bool canEdit() =>
          mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          !editor.isDisposed &&
          editor.editable &&
          identical(editor.document.nodeAtPath(node.path), node) &&
          (editor.service.keyboardService?.isInputSettled ?? false);
      if (!canEdit()) {
        widget.onFailure(DocumentSimpleTableEditResult.staleContext);
        return;
      }
      const commands = DocumentSimpleTableEditor();
      final result = column
          ? await commands.insertColumn(
              editor,
              node,
              shape.columns,
              canEdit: canEdit,
            )
          : await commands.insertRow(
              editor,
              node,
              shape.rows,
              canEdit: canEdit,
            );
      if (mounted && result != DocumentSimpleTableEditResult.applied) {
        widget.onFailure(result);
      }
    } finally {
      _changing = false;
    }
  }

  Widget _axisHandle({required bool row, required int index}) => SizedBox(
    width: 40,
    height: 40,
    child: IconButton(
      key: ValueKey(
        'simple-table-preview-${row ? 'row' : 'column'}-menu-$index',
      ),
      tooltip: row
          ? context.l10n.dailynotes.editorTableRowActions
          : context.l10n.dailynotes.editorTableColumnActions,
      icon: Icon(row ? LucideIcons.gripVertical : LucideIcons.gripHorizontal),
      iconSize: 18,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      onPressed: () =>
          unawaited(_openAxisActions(row: row, expectedIndex: index)),
    ),
  );

  // Keep both actions in reach even when the selected cell is several
  // screens from the right edge. Only the grid scrolls horizontally.
  Widget _noteActions() => ListenableBuilder(
    listenable: Listenable.merge([
      widget.editor.selectionNotifier,
      widget.editor.editableNotifier,
    ]),
    builder: (context, _) {
      if (!widget.editor.editable) return const SizedBox.shrink();
      final cell = _selectedCell();
      if (cell == null) return const SizedBox.shrink();
      final t = context.l10n.dailynotes;
      return Wrap(
        spacing: 8,
        children: [
          for (final row in [true, false])
            TextButton.icon(
              key: ValueKey(
                row ? 'note-table-row-actions' : 'note-table-column-actions',
              ),
              onPressed: () => unawaited(
                _openAxisActions(
                  row: row,
                  expectedIndex: row ? cell.row : cell.column,
                ),
              ),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(
                row ? t.editorTableRowActions : t.editorTableColumnActions,
              ),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final grid = SingleChildScrollView(
      key: const ValueKey('simple-table-document-scroll'),
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      child: ValueListenableBuilder<af.Selection?>(
        valueListenable: widget.editor.selectionNotifier,
        builder: (context, _, _) {
          if (widget.mode != DocumentTableMode.preview) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final row in node.children)
                  widget.editor.renderer.build(context, row),
              ],
            );
          }
          final selected = _selectedCell();
          final columns = node.children.first.children.length;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 40,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var column = 0; column < columns; column++)
                      SizedBox(
                        width: 160,
                        child: selected?.column == column
                            ? Center(
                                child: _axisHandle(row: false, index: column),
                              )
                            : null,
                      ),
                    const SizedBox(width: 40),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (index, tableRow) in node.children.indexed)
                        Row(
                          key: ObjectKey(tableRow),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            widget.editor.renderer.build(context, tableRow),
                            SizedBox(
                              width: 40,
                              child: selected?.row == index
                                  ? _axisHandle(row: true, index: index)
                                  : null,
                            ),
                          ],
                        ),
                    ],
                  ),
                  IconButton(
                    key: const ValueKey('simple-table-preview-add-column'),
                    tooltip: context.l10n.dailynotes.editorAddTableColumn,
                    onPressed: () => unawaited(_append(column: true)),
                    icon: const Icon(LucideIcons.plus),
                  ),
                ],
              ),
              IconButton(
                key: const ValueKey('simple-table-preview-add-row'),
                tooltip: context.l10n.dailynotes.editorAddTableRow,
                onPressed: () => unawaited(_append(column: false)),
                icon: const Icon(LucideIcons.plus),
              ),
            ],
          );
        },
      ),
    );
    final child = Padding(
      key: _tableKey,
      padding: padding,
      child: widget.mode == DocumentTableMode.note
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [grid, _noteActions()],
            )
          : grid,
    );
    return af.BlockSelectionContainer(
      node: node,
      delegate: this,
      listenable: widget.editor.selectionNotifier,
      remoteSelection: widget.editor.remoteSelections,
      blockColor: widget.editor.editorStyle.selectionColor,
      supportTypes: const [af.BlockSelectionType.block],
      child: child,
    );
  }

  RenderBox get _renderBox => context.findRenderObject()! as RenderBox;

  @override
  af.Position start() => af.Position(path: node.path, offset: 0);
  @override
  af.Position end() => af.Position(path: node.path, offset: 1);
  @override
  af.Position getPositionInOffset(Offset offset) => end();
  @override
  af.Selection getSelectionInRange(Offset start, Offset end) =>
      af.Selection.single(path: node.path, startOffset: 0, endOffset: 1);
  @override
  List<Rect> getRectsInSelection(
    af.Selection selection, {
    bool shiftWithBaseOffset = false,
  }) {
    final parent = context.findRenderObject();
    final table = _tableKey.currentContext?.findRenderObject();
    if (parent is RenderBox && table is RenderBox) {
      return [
        (shiftWithBaseOffset
                ? table.localToGlobal(Offset.zero, ancestor: parent)
                : Offset.zero) &
            table.size,
      ];
    }
    return [Offset.zero & _renderBox.size];
  }

  @override
  bool get shouldCursorBlink => false;
  @override
  af.CursorStyle get cursorStyle => af.CursorStyle.cover;
  @override
  Offset localToGlobal(Offset offset, {bool shiftWithBaseOffset = false}) =>
      _renderBox.localToGlobal(offset);
  @override
  Rect getBlockRect({bool shiftWithBaseOffset = false}) =>
      getRectsInSelection(af.Selection.invalid()).first;
  @override
  Rect? getCursorRectInPosition(
    af.Position position, {
    bool shiftWithBaseOffset = false,
  }) {
    final size = _renderBox.size;
    return Rect.fromLTWH(-size.width / 2, 0, size.width, size.height);
  }
}

class _RowBuilder extends af.BlockComponentBuilder {
  _RowBuilder(this.editor);
  final af.EditorState editor;
  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) => _RowWidget(
    key: context.node.key,
    node: context.node,
    configuration: configuration,
    editor: editor,
  );
  @override
  af.BlockComponentValidate get validate =>
      (node) =>
          node.children.isNotEmpty &&
          node.children.every(
            (cell) => cell.type == DocumentSimpleTableKeys.cell,
          );
}

class _RowWidget extends af.BlockComponentStatefulWidget {
  const _RowWidget({
    super.key,
    required super.node,
    required super.configuration,
    required this.editor,
  });
  final af.EditorState editor;
  @override
  State<_RowWidget> createState() => _RowWidgetState();
}

class _RowWidgetState extends State<_RowWidget> {
  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final cell in widget.node.children)
          widget.editor.renderer.build(context, cell),
      ],
    ),
  );
}

class _CellBuilder extends af.BlockComponentBuilder {
  _CellBuilder(this.editor);
  final af.EditorState editor;
  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) =>
      _CellWidget(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        editor: editor,
      );
  @override
  af.BlockComponentValidate get validate =>
      (node) => node.children.isNotEmpty;
}

class _CellWidget extends af.BlockComponentStatefulWidget {
  const _CellWidget({
    super.key,
    required super.node,
    required super.configuration,
    required this.editor,
  });
  final af.EditorState editor;
  @override
  State<_CellWidget> createState() => _CellWidgetState();
}

class _CellWidgetState extends State<_CellWidget> {
  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      width: 160,
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      decoration: BoxDecoration(
        color: _isHeaderCell(widget.node)
            ? documentSimpleTableHeaderColor(brightness)
            : null,
        border: Border.all(color: documentSimpleTableBorderColor(brightness)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final child in widget.node.children)
            widget.editor.renderer.build(context, child),
        ],
      ),
    );
  }
}
