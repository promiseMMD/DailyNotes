import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_simple_table.dart';
import 'document_simple_table_palette.dart';

/// Experimental simple-table rendering for the isolated, unsaved preview.
/// Persisted documents must not use these builders until cell editing and
/// every supported operation can be validated without losing data.
Map<String, af.BlockComponentBuilder> simpleTablePreviewBuilders(
  af.EditorState editor,
  ValueChanged<DocumentSimpleTableEditResult> onFailure,
) => {
  DocumentSimpleTableKeys.type: _TableBuilder(editor, onFailure),
  DocumentSimpleTableKeys.row: _RowBuilder(editor),
  DocumentSimpleTableKeys.cell: _CellBuilder(editor),
};

class _TableBuilder extends af.BlockComponentBuilder {
  _TableBuilder(this.editor, this.onFailure);
  final af.EditorState editor;
  final ValueChanged<DocumentSimpleTableEditResult> onFailure;

  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) =>
      _TableWidget(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        editor: editor,
        onFailure: onFailure,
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
  });
  final af.EditorState editor;
  final ValueChanged<DocumentSimpleTableEditResult> onFailure;

  @override
  State<_TableWidget> createState() => _TableWidgetState();
}

class _TableWidgetState extends State<_TableWidget>
    with af.SelectableMixin, af.BlockComponentConfigurable {
  final _tableKey = GlobalKey();
  final _scroll = ScrollController();
  bool _changing = false;

  @override
  af.Node get node => widget.node;
  @override
  af.BlockComponentConfiguration get configuration => widget.configuration;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final child = Padding(
      key: _tableKey,
      padding: padding,
      child: SingleChildScrollView(
        key: const ValueKey('simple-table-document-scroll'),
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final row in node.children)
                      widget.editor.renderer.build(context, row),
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
        ),
      ),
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
  Widget build(BuildContext context) => Container(
    width: 160,
    constraints: const BoxConstraints(minHeight: 36),
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
    decoration: BoxDecoration(
      border: Border.all(
        color: documentSimpleTableBorderColor(Theme.of(context).brightness),
      ),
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
