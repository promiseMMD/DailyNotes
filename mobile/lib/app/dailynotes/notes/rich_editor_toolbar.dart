import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:mui/mui.dart';

import '../editor/document_callout_model.dart';
import '../editor/document_code_model.dart';
import '../editor/document_editor_back_controller.dart';
import '../editor/document_equation_block.dart';
import '../editor/document_equation_model.dart';
import '../editor/document_limits.dart';
import '../editor/document_simple_table.dart';
import '../editor/document_text_safety.dart';
import '../editor/document_toggle_block.dart';
import '../editor/document_toggle_model.dart';
import '../editor/document_toggle_nesting.dart';
import '../editor/document_visible_text.dart';
import '../editor/plain_text_clipboard.dart';

/// Mobile controls for the AppFlowy document. Business persistence remains in
/// the owning page; no command here reports a local save or submits a draft.
class RichEditorToolbar extends StatefulWidget {
  const RichEditorToolbar({
    super.key,
    required this.editor,
    required this.focusNode,
    required this.editable,
    required this.child,
    this.loadFonts,
    this.scrollController,
    this.showHistoryActionsInToolbar = true,
    this.backController,
    this.toggleNesting,
    this.tableMode = DocumentTableMode.disabled,
    this.enableToggleReorder = false,
    this.enableEquations = false,
    this.enableClipboardPreview = false,
    this.enableSelectionPaste = false,
    this.preserveAaLinkKeyboard = false,
  });

  final af.EditorState editor;
  final FocusNode focusNode;
  final af.EditorScrollController? scrollController;
  final bool editable;
  final bool showHistoryActionsInToolbar;
  final DocumentEditorBackController? backController;
  final DocumentToggleNesting? toggleNesting;
  final DocumentTableMode tableMode;
  final bool enableToggleReorder;
  final bool enableEquations;
  final bool enableClipboardPreview;
  final bool enableSelectionPaste;
  final bool preserveAaLinkKeyboard;
  final Widget child;

  /// Loads usable user-imported font families for the formatting picker.
  final Future<({List<String> families, bool hasUnavailable})> Function()?
  loadFonts;

  @override
  State<RichEditorToolbar> createState() => _RichEditorToolbarState();
}

class _SelectionSession {
  _SelectionSession(
    this.selection,
    this.startNode,
    this.endNode,
    this.revision,
    this.selectionRevision,
    this.transactionRevision,
    this.folds,
    this.foldRevision,
  );
  af.Selection selection;
  af.Node startNode;
  af.Node endNode;
  int revision;
  int selectionRevision;
  int transactionRevision;
  final DocumentToggleController? folds;
  int? foldRevision;
  bool expired = false;
}

// Use the same visible range as inline formatting so collapsed descendants
// are never changed by a link spanning several levels or toggle parents.
List<DocumentTextSpan>? _linkSpans(
  af.EditorState editor,
  af.Selection selection, {
  DocumentToggleNesting? nesting,
}) {
  try {
    final spans = visibleDocumentTextSpans(
      editor,
      selection,
      folds: nesting?.folds,
    );
    if (spans == null) return null;
    for (final span in spans) {
      for (final operation in span.node.delta!.slice(span.start, span.end)) {
        if (operation is! af.TextInsert) return null;
        final href = operation.attributes?[af.AppFlowyRichTextKeys.href];
        if (href != null && href is! String) return null;
      }
    }
    return spans;
  } catch (_) {
    return null;
  }
}

typedef _LinkInfo = ({String? existing, bool hasAny});

_LinkInfo? _linkSelectionInfo(
  af.EditorState editor,
  af.Selection selection, {
  DocumentToggleNesting? nesting,
}) {
  final spans = _linkSpans(editor, selection, nesting: nesting);
  if (spans == null) return null;
  // AppFlowy's lookup returns the first address it encounters. Only use
  // that behavior at a caret. Even one paragraph can contain mixed links.
  if (selection.isCollapsed) {
    final existing = editor.getDeltaAttributeValueInSelection<String>(
      af.AppFlowyRichTextKeys.href,
      selection,
    );
    return (existing: existing, hasAny: existing != null);
  }
  var first = true;
  var uniform = true;
  var hasAny = false;
  String? common;
  for (final span in spans) {
    for (final operation in span.node.delta!.slice(span.start, span.end)) {
      if (operation is! af.TextInsert || operation.text.isEmpty) continue;
      final value = operation.attributes?[af.AppFlowyRichTextKeys.href];
      final href = value is String && value.isNotEmpty ? value : null;
      hasAny = hasAny || href != null;
      if (first) {
        common = href;
        first = false;
      } else if (href != common) {
        uniform = false;
      }
    }
  }
  return (existing: uniform ? common : null, hasAny: hasAny);
}

String _selectedLinkText(af.EditorState editor, af.Selection selection) {
  final normalized = selection.normalized;
  final delta = editor.document.nodeAtPath(normalized.start.path)?.delta;
  if (!normalized.isSingle || delta == null || normalized.isCollapsed) {
    return '';
  }
  return delta
      .slice(normalized.start.offset, normalized.end.offset)
      .toPlainText();
}

/// Applies a link without losing unselected text or unrelated inline styles.
Future<void> _applyLink(
  af.EditorState editor,
  af.Selection selection,
  _LinkResult result, {
  DocumentToggleNesting? nesting,
}) async {
  final selected = selection.normalized;
  final spans = _linkSpans(editor, selection, nesting: nesting);
  if (spans == null) throw StateError('invalid_link_selection');
  if (!selected.isSingle) {
    final transaction = editor.transaction;
    for (final span in spans) {
      if (span.end == span.start) continue;
      transaction.formatText(span.node, span.start, span.end - span.start, {
        af.AppFlowyRichTextKeys.href: result.remove ? null : result.value,
      });
    }
    transaction.afterSelection = selection;
    transaction.selectionExtraInfo = {
      af.selectionExtraInfoDoNotAttachTextService: true,
    };
    if (editor.undoManager.undoStack.isNonEmpty) {
      editor.undoManager.undoStack.last.seal();
    }
    await editor.apply(transaction, skipHistoryDebounce: true);
    return;
  }
  final node = editor.document.nodeAtPath(selected.start.path);
  final delta = node?.delta;
  if (!selected.isSingle || node == null || delta == null) {
    throw StateError('invalid_link_selection');
  }
  if (result.remove) {
    if (selected.isCollapsed) throw StateError('invalid_link_selection');
    await editor.formatDelta(
      selection,
      {af.AppFlowyRichTextKeys.href: null},
      selectionExtraInfo: {af.selectionExtraInfoDoNotAttachTextService: true},
    );
    return;
  }
  final oldText = _selectedLinkText(editor, selected);
  if (oldText.length != selected.length) {
    throw StateError('unsupported_link_text');
  }
  final newText = result.text.isEmpty ? result.value : result.text;
  if (!selected.isCollapsed && oldText == newText) {
    await editor.formatDelta(
      selection,
      {af.AppFlowyRichTextKeys.href: result.value},
      selectionExtraInfo: {af.selectionExtraInfoDoNotAttachTextService: true},
    );
    return;
  }

  // Compare Unicode scalars, then convert lengths to the UTF-16 offsets used
  // by AppFlowy. This avoids splitting surrogate pairs in emoji or other text.
  final oldRunes = oldText.runes.toList();
  final newRunes = newText.runes.toList();
  var prefix = 0;
  while (prefix < oldRunes.length &&
      prefix < newRunes.length &&
      oldRunes[prefix] == newRunes[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < oldRunes.length - prefix &&
      suffix < newRunes.length - prefix &&
      oldRunes[oldRunes.length - 1 - suffix] ==
          newRunes[newRunes.length - 1 - suffix]) {
    suffix++;
  }
  final prefixLength = String.fromCharCodes(oldRunes.take(prefix)).length;
  final oldMiddleLength = String.fromCharCodes(
    oldRunes.skip(prefix).take(oldRunes.length - prefix - suffix),
  ).length;
  final newMiddle = String.fromCharCodes(
    newRunes.skip(prefix).take(newRunes.length - prefix - suffix),
  );
  final attributes = <String, dynamic>{};
  if (selected.isCollapsed) {
    if (editor.sliceUpcomingAttributes) {
      attributes.addAll(delta.sliceAttributes(selected.start.offset) ?? {});
    }
    attributes.addAll(editor.toggledStyle);
  } else {
    final relative = prefixLength < oldText.length
        ? prefixLength
        : prefixLength - 1;
    final at = selected.start.offset + relative;
    final source = delta.slice(at, at + 1);
    if (source.isNotEmpty) attributes.addAll(source.first.attributes ?? {});
  }
  final transaction = editor.transaction
    ..replaceText(
      node,
      selected.start.offset + prefixLength,
      oldMiddleLength,
      newMiddle,
      attributes: attributes,
    )
    ..formatText(node, selected.start.offset, newText.length, {
      af.AppFlowyRichTextKeys.href: result.value,
    });
  transaction.afterSelection = selected.isCollapsed
      ? af.Selection.collapsed(
          af.Position(
            path: selected.start.path,
            offset: selected.start.offset + newText.length,
          ),
        )
      : af.Selection.single(
          path: selected.start.path,
          startOffset: selected.start.offset,
          endOffset: selected.start.offset + newText.length,
        );
  transaction.selectionExtraInfo = {
    af.selectionExtraInfoDoNotAttachTextService: true,
  };
  if (editor.undoManager.undoStack.isNonEmpty) {
    editor.undoManager.undoStack.last.seal();
  }
  await editor.apply(transaction, skipHistoryDebounce: true);
}

class _ToolbarAction {
  const _ToolbarAction(
    this.id,
    this.label,
    this.icon,
    this.onPressed, {
    this.selected = false,
  });
  final String id;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
}

typedef _LinkResult = ({bool remove, String value, String text});

class _FormatLinkRoute extends ModalBottomSheetRoute<_LinkResult> {
  _FormatLinkRoute({
    required super.builder,
    required super.capturedThemes,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    required this.onCovered,
  }) : super(
         isScrollControlled: true,
         requestFocus: false,
         useSafeArea: true,
         showDragHandle: true,
       );

  final VoidCallback onCovered;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute != null) onCovered();
  }
}

enum _InsertBlock {
  h1,
  h2,
  h3,
  paragraph,
  todo,
  quote,
  bullet,
  numbered,
  toggle,
  toggleH1,
  toggleH2,
  toggleH3,
  divider,
  callout,
  code,
  simpleTable,
  equation,
}

enum _FormatSubpanel { color, font }

bool _styleActive(
  af.EditorState editor,
  af.Selection selection,
  String key, {
  DocumentToggleController? folds,
  bool allowSimpleTableCell = false,
}) {
  if (selection.isCollapsed && editor.toggledStyle.containsKey(key)) {
    return editor.toggledStyle[key] == true;
  }
  var selected = selection;
  if (selection.isCollapsed) {
    final offset = selection.start.offset;
    if (offset <= 0) return false;
    final text = editor.document
        .nodeAtPath(selection.start.path)
        ?.delta
        ?.toPlainText();
    if (text == null || offset > text.length) return false;
    var previous = offset - 1;
    final unit = text.codeUnitAt(previous);
    if (unit >= 0xDC00 && unit <= 0xDFFF && previous > 0) {
      final high = text.codeUnitAt(previous - 1);
      if (high >= 0xD800 && high <= 0xDBFF) previous--;
    }
    selected = af.Selection.single(
      path: selection.start.path,
      startOffset: previous,
      endOffset: offset,
    );
  }
  final spans = visibleDocumentTextSpans(
    editor,
    selected,
    folds: folds,
    allowSimpleTableCell: allowSimpleTableCell,
  );
  return spans != null && visibleDocumentStyleActive(spans, key);
}

bool _blockTypeActive(
  af.EditorState editor,
  af.Selection selection,
  String type, {
  int? level,
}) {
  final nodes = editor.getNodesInSelection(selection);
  return nodes.isNotEmpty &&
      nodes.every(
        (node) =>
            node.type == type &&
            (type != af.HeadingBlockKeys.type ||
                node.attributes[af.HeadingBlockKeys.level] == level),
      );
}

bool _blockAlignActive(
  af.EditorState editor,
  af.Selection selection,
  String align, {
  DocumentToggleController? folds,
}) {
  final spans = visibleDocumentTextSpans(editor, selection, folds: folds);
  return spans != null &&
      spans.every(
        (span) =>
            (span.node.attributes[af.blockComponentAlign] ?? 'left') == align,
      );
}

/// Null is the default style. A mixed or unsupported selection is unknown,
/// rather than silently presenting it as the default.
({bool known, String? value}) _currentInlineString(
  af.EditorState editor,
  af.Selection selection,
  String key, {
  DocumentToggleController? folds,
}) {
  ({bool known, String? value}) valueOf(Object? value) => switch (value) {
    null => (known: true, value: null),
    final String text => (known: true, value: text),
    _ => (known: false, value: null),
  };
  if (selection.isCollapsed) {
    if (editor.toggledStyle.containsKey(key)) {
      return valueOf(editor.toggledStyle[key]);
    }
    if (!editor.sliceUpcomingAttributes) return (known: true, value: null);
    final node = editor.document.nodeAtPath(selection.start.path);
    final delta = node?.delta;
    if (delta == null) return (known: false, value: null);
    return valueOf(delta.sliceAttributes(selection.start.offset)?[key]);
  }
  final spans = visibleDocumentTextSpans(editor, selection, folds: folds);
  if (spans == null) return (known: false, value: null);
  var seen = false;
  String? value;
  for (final span in spans) {
    for (final op in span.node.delta!.slice(span.start, span.end)) {
      if (op is! af.TextInsert || op.length == 0) continue;
      final current = valueOf(op.attributes?[key]);
      if (!current.known || (seen && current.value != value)) {
        return (known: false, value: null);
      }
      seen = true;
      value = current.value;
    }
  }
  return (known: seen, value: value);
}

af.Selection? _selectionSnapshot(af.Selection? selection) => selection == null
    ? null
    : af.Selection(
        start: af.Position(
          path: List.of(selection.start.path),
          offset: selection.start.offset,
        ),
        end: af.Position(
          path: List.of(selection.end.path),
          offset: selection.end.offset,
        ),
      );

class _RichEditorToolbarState extends State<RichEditorToolbar>
    with WidgetsBindingObserver {
  static const _keyboardToolbarHeight = 42.0;
  // Reserve a usable horizontal target for each button before showing a
  // shortcut. The toolbar's existing height is a separate design constraint.
  static const _minToolbarSlotWidth = 48.0;
  late StreamSubscription<dynamic> _transactions;
  int _revision = 0;
  int _selectionRevision = 0;
  af.Selection? _observedSelection;
  bool _busy = false;
  late final bool Function() _handleEditorBack = _handleFormatBack;
  _SelectionSession? _formatSession;
  af.EditorState? _formatEditor;
  FocusNode? _formatFocus;
  ModalRoute<dynamic>? _formatRoute;
  LocalHistoryEntry? _formatHistory;
  TransitionRoute<dynamic>? _formatChildRoute;
  _FormatSubpanel? _formatSubpanel;
  int _formatSubpanelRevision = 0;
  LocalHistoryEntry? _formatSubpanelHistory;
  LocalHistoryEntry? _formatMenuHistory;
  LocalHistoryEntry? _formatInlineHistory;
  final MenuController _formatMoreController = MenuController();
  final MenuController _formatInlineController = MenuController();
  bool _formatKeyboardWasVisible = false;
  bool _formatNeedsInputReconnect = false;
  Timer? _formatRefreshTimer;
  bool _disposing = false;
  double _formatHeight = 280;
  double _formatCollapsedHeight = 280;
  bool _formatExpanded = false;
  double? _formatAnchorBottom;
  int _formatAnchorRevision = 0;
  int _focusRevision = 0;
  int _lifecycleRevision = 0;
  int _formatFocusRevision = 0;
  int _editableRevision = 0;
  int _formatEditableRevision = 0;
  int _routeRevision = 0;
  int _formatRouteRevision = 0;
  ModalRoute<dynamic>? _observedRoute;
  bool? _observedRouteCurrent;
  final _contentKey = GlobalKey();
  bool _geometryQueued = false;
  ({
    Offset position,
    double width,
    double height,
    bool editable,
    _SelectionSession session,
  })?
  _floating;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.backController?.attach(_handleEditorBack);
    widget.focusNode.addListener(_focusChanged);
    widget.scrollController?.offsetNotifier.addListener(
      _scheduleFloatingGeometry,
    );
    _observedSelection = _selectionSnapshot(widget.editor.selection);
    widget.editor.selectionNotifier.addListener(_selectionChanged);
    widget.editor.editableNotifier.addListener(_editorEditableChanged);
    widget.toggleNesting?.folds.addListener(_foldsChanged);
    _listenTransactions();
  }

  void _listenTransactions() {
    _transactions = widget.editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after) {
        _revision++;
        _scheduleFormatRefresh();
        _scheduleFloatingGeometry();
        if (mounted) setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant RichEditorToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.backController, widget.backController)) {
      oldWidget.backController?.detach(_handleEditorBack);
      widget.backController?.attach(_handleEditorBack);
    }
    if (!identical(oldWidget.focusNode, widget.focusNode)) {
      _focusRevision++;
      _scheduleFormatInvalidation();
      oldWidget.focusNode.removeListener(_focusChanged);
      widget.focusNode.addListener(_focusChanged);
    }
    if (!identical(oldWidget.scrollController, widget.scrollController)) {
      oldWidget.scrollController?.offsetNotifier.removeListener(
        _scheduleFloatingGeometry,
      );
      widget.scrollController?.offsetNotifier.addListener(
        _scheduleFloatingGeometry,
      );
      _floating = null;
      _scheduleFloatingGeometry();
    }
    if (!identical(
      oldWidget.toggleNesting?.folds,
      widget.toggleNesting?.folds,
    )) {
      oldWidget.toggleNesting?.folds.removeListener(_foldsChanged);
      widget.toggleNesting?.folds.addListener(_foldsChanged);
      _floating = null;
      _scheduleFloatingGeometry();
    }
    if (!identical(oldWidget.editor, widget.editor)) {
      _scheduleFormatInvalidation();
      oldWidget.editor.selectionNotifier.removeListener(_selectionChanged);
      oldWidget.editor.editableNotifier.removeListener(_editorEditableChanged);
      _transactions.cancel();
      _revision++;
      _selectionRevision++;
      _floating = null;
      _scheduleFloatingGeometry();
      _observedSelection = _selectionSnapshot(widget.editor.selection);
      widget.editor.selectionNotifier.addListener(_selectionChanged);
      widget.editor.editableNotifier.addListener(_editorEditableChanged);
      _listenTransactions();
    }
    if (oldWidget.editable != widget.editable) {
      _editableRevision++;
      _scheduleFormatInvalidation();
      _floating = null;
      _scheduleFloatingGeometry();
    }
  }

  @override
  void dispose() {
    _disposing = true;
    widget.backController?.detach(_handleEditorBack);
    _closeFormatPanel(restoreKeyboard: false);
    WidgetsBinding.instance.removeObserver(this);
    widget.focusNode.removeListener(_focusChanged);
    widget.toggleNesting?.folds.removeListener(_foldsChanged);
    widget.scrollController?.offsetNotifier.removeListener(
      _scheduleFloatingGeometry,
    );
    widget.editor.selectionNotifier.removeListener(_selectionChanged);
    widget.editor.editableNotifier.removeListener(_editorEditableChanged);
    _transactions.cancel();
    super.dispose();
  }

  void _focusChanged() {
    _focusRevision++;
    _scheduleFloatingGeometry();
    if (mounted) setState(() {});
  }

  void _foldsChanged() {
    if (!mounted) return;
    _scheduleFloatingGeometry();
    // A selection callback can expand an ancestor during a parent's build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _editorEditableChanged() {
    if (!mounted) return;
    _editableRevision++;
    _scheduleFormatInvalidation();
    _floating = null;
    _scheduleFloatingGeometry();
    final editor = widget.editor;
    // The editor may update its editable flag during its parent's build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(widget.editor, editor)) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final current = route?.isCurrent;
    if (!identical(route, _observedRoute) ||
        (_observedRouteCurrent != null && current != _observedRouteCurrent)) {
      final child = _formatChildRoute;
      final expectedChildTransition =
          identical(route, _formatRoute) &&
          child != null &&
          ((current == false && child.isCurrent) ||
              (current == true && !child.isCurrent));
      if (!expectedChildTransition) _routeRevision++;
    }
    _observedRoute = route;
    _observedRouteCurrent = current;
    _scheduleFloatingGeometry();
  }

  @override
  void didChangeMetrics() {
    _scheduleFloatingGeometry();
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _focusRevision++;
      _lifecycleRevision++;
    }
  }

  void _selectionChanged() {
    // AppFlowy's PropertyValueNotifier also notifies for unchanged values.
    // Count actual changes, including an away-and-back sequence, instead.
    final current = widget.editor.selection;
    if (_observedSelection != current) {
      _selectionRevision++;
      _observedSelection = _selectionSnapshot(current);
      _scheduleFormatRefresh();
    }
    // The SDK may notify with the same selection when a drag ends.
    _scheduleFloatingGeometry();
    if (mounted) setState(() {});
  }

  // While the keyboard remains open, a user can keep typing or move the
  // caret. Follow the latest settled selection only in the current Aa main
  // panel; child routes and in-flight commands retain their captured session.
  void _scheduleFormatRefresh([int attempt = 0]) {
    final session = _formatSession;
    if (session == null || _formatRefreshTimer?.isActive == true) return;
    final delay = Duration(milliseconds: attempt < 10 ? 80 : 500);
    _formatRefreshTimer = Timer(delay, () {
      _formatRefreshTimer = null;
      if (!mounted ||
          !identical(_formatSession, session) ||
          !identical(_formatEditor, widget.editor) ||
          !identical(_formatFocus, widget.focusNode) ||
          !_editable ||
          !widget.focusNode.hasFocus ||
          _formatFocusRevision != _focusRevision ||
          _formatEditableRevision != _editableRevision ||
          _formatRouteRevision != _routeRevision ||
          _formatRoute?.isCurrent != true ||
          _formatChildRoute != null ||
          _formatInlineController.isOpen ||
          _formatMoreController.isOpen ||
          _busy ||
          session.expired ||
          widget.editor.transactionRevision - session.transactionRevision !=
              _revision - session.revision ||
          !identical(session.folds, widget.toggleNesting?.folds) ||
          session.foldRevision != widget.toggleNesting?.folds.revision) {
        return;
      }
      if (!(widget.editor.service.keyboardService?.isInputSettled ?? true)) {
        // Some Android IMEs finish composing without sending a new selection
        // event. Keep a bounded, low-frequency check for a delayed commit.
        if (attempt < 130) _scheduleFormatRefresh(attempt + 1);
        return;
      }
      final refreshed = _capture();
      if (refreshed == null || !_canFormatText(refreshed.selection)) return;
      if (_sessionValid(session)) {
        if (_formatSubpanel != null) setState(() {});
        return;
      }
      // A selection-only change while a subpanel is open must not revive an
      // asynchronously loaded picker for a different range. Actual input has
      // a document transaction and can safely establish a fresh session.
      if (_formatSubpanel != null && _revision == session.revision) return;
      // Replace the session so an old button callback cannot act on a newer
      // selection. The editor itself stays mounted and keeps its input.
      final rects = widget.editor.selectionRects();
      setState(() {
        _formatSession = refreshed;
        _formatAnchorBottom = rects.isEmpty
            ? null
            : rects.map((rect) => rect.bottom).reduce((a, b) => a > b ? a : b);
        _formatAnchorRevision++;
      });
    });
  }

  bool get _editable =>
      widget.editable && widget.editor.editable && !widget.editor.isDisposed;

  List<DocumentTextSpan>? _linkSpansFor(af.Selection selection) =>
      _linkSpans(widget.editor, selection, nesting: widget.toggleNesting);

  bool _isSimpleTableCell(af.Selection selection) =>
      widget.tableMode.enabled &&
      simpleTableCellTextSpan(widget.editor, selection) != null;

  bool _canUsePreviewClipboard(af.Selection selection) =>
      widget.enableClipboardPreview && _canPasteText(selection);

  bool _canPasteText(af.Selection selection) =>
      (widget.enableClipboardPreview || widget.enableSelectionPaste) &&
      _editable &&
      selection.isSingle &&
      widget.editor.selectionType != af.SelectionType.block &&
      !_isSimpleTableCell(selection) &&
      _canFormatText(selection);

  bool get _floatingEligible {
    if (!mounted ||
        widget.editor.isDisposed ||
        _busy ||
        !widget.focusNode.hasFocus ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final dragMode = widget.editor.selectionExtraInfo?['selection_drag_mode']
        ?.toString();
    if (dragMode == 'MobileSelectionDragMode.leftSelectionHandle' ||
        dragMode == 'MobileSelectionDragMode.rightSelectionHandle' ||
        widget.editor.selectionExtraInfo?[af
                .selectionExtraInfoDisableFloatingToolbar] ==
            true) {
      return false;
    }
    final selection = widget.editor.selection;
    return selection != null &&
        !selection.isCollapsed &&
        _validSelection(selection, allowReadOnly: true) &&
        (_canFormatText(selection) || _copyableText(selection));
  }

  void _scheduleFloatingGeometry() {
    if (_geometryQueued || !mounted) return;
    _geometryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _geometryQueued = false;
      if (!mounted) return;
      final session = _floatingEligible ? _capture(allowReadOnly: true) : null;
      final box = _contentKey.currentContext?.findRenderObject();
      if (session == null ||
          box is! RenderBox ||
          !box.attached ||
          !box.hasSize) {
        if (_floating != null) setState(() => _floating = null);
        return;
      }
      final origin = box.localToGlobal(Offset.zero);
      // With the keyboard open the bottom area belongs to the fixed toolbar,
      // so the floating menu must fit inside the remaining editor surface.
      final toolbarHeight = _editable && View.of(context).viewInsets.bottom > 0
          ? _keyboardToolbarHeight
          : 0.0;
      final contentHeight = (box.size.height - toolbarHeight).clamp(
        0.0,
        box.size.height,
      );
      final bounds = origin & Size(box.size.width, contentHeight);
      final visible = widget.editor
          .selectionRects()
          .where((r) => !r.isEmpty && r.overlaps(bounds))
          .toList();
      if (visible.isEmpty) {
        if (_floating != null) setState(() => _floating = null);
        return;
      }
      final first = visible.reduce((a, b) => a.top <= b.top ? a : b);
      final last = visible.reduce((a, b) => a.bottom >= b.bottom ? a : b);
      const itemWidth = 42.0;
      const itemHeight = 44.0;
      const gap = 8.0;
      final editable = _editable;
      final baseItemCount = !editable || !_canFormatText(session.selection)
          ? 2
          : _isSimpleTableCell(session.selection)
          ? 4
          : _linkSpansFor(session.selection) != null
          ? 6
          : 5;
      final clipboardItems = widget.enableClipboardPreview ? 2 : 1;
      final itemCount =
          baseItemCount +
          (_canPasteText(session.selection) ? clipboardItems : 0);
      final maxColumns = (bounds.width / itemWidth).floor();
      if (maxColumns < 1) {
        if (_floating != null) setState(() => _floating = null);
        return;
      }
      // Keep every selection action available without squeezing icons into
      // unusably narrow columns. Balance the rows when the surface is narrow.
      final rows = (itemCount / maxColumns.clamp(1, itemCount)).ceil();
      final columns = (itemCount / rows).ceil();
      final width = columns * itemWidth;
      final height = rows * itemHeight;
      final above = first.top - bounds.top - height - gap;
      final below = last.bottom - bounds.top + gap;
      final double? top = above >= 0
          ? above
          : below + height <= bounds.height
          ? below
          : null;
      if (top == null || width < 42) {
        if (_floating != null) setState(() => _floating = null);
        return;
      }
      final left = (first.center.dx - bounds.left - width / 2).clamp(
        0.0,
        bounds.width - width,
      );
      final position = Offset(left, top);
      final previous = _floating;
      if (previous == null ||
          previous.position != position ||
          previous.width != width ||
          previous.height != height ||
          previous.editable != editable ||
          previous.session.revision != session.revision ||
          previous.session.selectionRevision != session.selectionRevision ||
          previous.session.transactionRevision != session.transactionRevision) {
        setState(
          () => _floating = (
            position: position,
            width: width,
            height: height,
            editable: editable,
            session: session,
          ),
        );
      }
    });
  }

  void _floatingAction(
    _SelectionSession session,
    VoidCallback action, {
    bool requiresEditing = true,
  }) {
    if (!_floatingEligible ||
        !_sessionValid(session, allowReadOnly: !requiresEditing)) {
      if (mounted) _selectionExpired();
      return;
    }
    action();
  }

  Widget _surface(Widget child, bool showFloating) {
    if (showFloating) _scheduleFloatingGeometry();
    final floating = _floating;
    final valid =
        showFloating &&
        floating != null &&
        floating.editable == _editable &&
        _sessionValid(floating.session, allowReadOnly: true);
    return Stack(
      key: _contentKey,
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (_) {
            _scheduleFloatingGeometry();
            return false;
          },
          child: child,
        ),
        if (valid)
          Positioned(
            left: floating.position.dx,
            top: floating.position.dy,
            width: floating.width,
            height: floating.height,
            child: Material(
              key: const ValueKey('rich-selection-menu'),
              color: context.theme.colors.surface,
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: Wrap(
                children: [
                  if (_editable &&
                      _canFormatText(floating.session.selection) &&
                      !_isSimpleTableCell(floating.session.selection))
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        'format',
                        context.l10n.editor.toolbar.format,
                        LucideIcons.caseSensitive,
                        floating.session,
                        _openFormat,
                      ),
                    ),
                  if (_editable && _canFormatText(floating.session.selection))
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        'bold',
                        context.l10n.editor.toolbar.bold,
                        LucideIcons.bold,
                        floating.session,
                        () => _quick(
                          (s) => _toggle(s, af.AppFlowyRichTextKeys.bold),
                        ),
                      ),
                    ),
                  if (_editable && _canFormatText(floating.session.selection))
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        'italic',
                        context.l10n.editor.toolbar.italic,
                        LucideIcons.italic,
                        floating.session,
                        () => _quick(
                          (s) => _toggle(s, af.AppFlowyRichTextKeys.italic),
                        ),
                      ),
                    ),
                  if (_editable &&
                      _linkSpansFor(floating.session.selection) != null)
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        'link',
                        context.l10n.editor.toolbar.link,
                        LucideIcons.link,
                        floating.session,
                        _openLink,
                      ),
                    ),
                  if (_canUsePreviewClipboard(floating.session.selection))
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        'cut-preview',
                        context.l10n.dailynotes.editorCutPlainText,
                        LucideIcons.scissors,
                        floating.session,
                        () => unawaited(_runClipboard(cut: true)),
                      ),
                    ),
                  SizedBox(
                    width: 42,
                    height: 44,
                    child: _floatingButton(
                      'copy',
                      MaterialLocalizations.of(context).copyButtonLabel,
                      LucideIcons.copy,
                      floating.session,
                      _copyVisibleSelection,
                      requiresEditing: false,
                    ),
                  ),
                  if (_canPasteText(floating.session.selection))
                    SizedBox(
                      width: 42,
                      height: 44,
                      child: _floatingButton(
                        widget.enableClipboardPreview
                            ? 'paste-preview'
                            : 'paste-plain-text',
                        context.l10n.dailynotes.editorPastePlainText,
                        LucideIcons.clipboardPaste,
                        floating.session,
                        () => unawaited(_runClipboard(cut: false)),
                      ),
                    ),
                  SizedBox(
                    width: 42,
                    height: 44,
                    child: _floatingButton(
                      'select-all',
                      MaterialLocalizations.of(context).selectAllButtonLabel,
                      Icons.select_all,
                      floating.session,
                      () => af.selectAllCommand.execute(widget.editor),
                      requiresEditing: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _floatingButton(
    String id,
    String tooltip,
    IconData icon,
    _SelectionSession session,
    VoidCallback action, {
    bool requiresEditing = true,
  }) => IconButton(
    key: ValueKey('rich-floating-$id'),
    tooltip: tooltip,
    iconSize: 20,
    padding: EdgeInsets.zero,
    icon: Icon(icon),
    onPressed: () =>
        _floatingAction(session, action, requiresEditing: requiresEditing),
  );

  bool _validSelection(af.Selection? selection, {bool allowReadOnly = false}) {
    if (widget.editor.isDisposed ||
        (!allowReadOnly && !_editable) ||
        selection == null) {
      return false;
    }
    bool validPosition(af.Position position) {
      final node = widget.editor.document.nodeAtPath(position.path);
      final delta = node?.delta;
      return delta != null &&
          position.offset >= 0 &&
          position.offset <= delta.length;
    }

    return validPosition(selection.start) && validPosition(selection.end);
  }

  _SelectionSession? _capture({bool allowReadOnly = false}) {
    final selection = widget.editor.selection;
    if (!_validSelection(selection, allowReadOnly: allowReadOnly)) return null;
    final saved = _selectionSnapshot(selection)!;
    return _SelectionSession(
      saved,
      widget.editor.document.nodeAtPath(saved.start.path)!,
      widget.editor.document.nodeAtPath(saved.end.path)!,
      _revision,
      _selectionRevision,
      widget.editor.transactionRevision,
      widget.toggleNesting?.folds,
      widget.toggleNesting?.folds.revision,
    );
  }

  bool _sessionValid(_SelectionSession session, {bool allowReadOnly = false}) =>
      _anchorValid(session, allowReadOnly: allowReadOnly) &&
      widget.editor.selection == session.selection &&
      session.selectionRevision == _selectionRevision;

  bool _anchorValid(_SelectionSession session, {bool allowReadOnly = false}) =>
      mounted &&
      !session.expired &&
      _validSelection(session.selection, allowReadOnly: allowReadOnly) &&
      session.revision == _revision &&
      session.transactionRevision == widget.editor.transactionRevision &&
      identical(session.folds, widget.toggleNesting?.folds) &&
      session.foldRevision == widget.toggleNesting?.folds.revision &&
      identical(
        widget.editor.document.nodeAtPath(session.selection.start.path),
        session.startNode,
      ) &&
      identical(
        widget.editor.document.nodeAtPath(session.selection.end.path),
        session.endNode,
      );

  Future<bool> _runSession(
    _SelectionSession session,
    Future<void> Function(af.Selection selection) command, {
    bool allowMovedSelection = false,
  }) async {
    if (_busy || !_sessionValid(session)) return false;
    final editor = widget.editor;
    final before = _revision;
    final selectionBefore = _selectionRevision;
    final transactionBefore = editor.transactionRevision;
    setState(() => _busy = true);
    try {
      await command(session.selection);
      if (!mounted || !_editable || !identical(widget.editor, editor)) {
        return false;
      }
      final selection = widget.editor.selection;
      // A command can generate at most one document transaction. If anything
      // else changed concurrently, never reuse the old menu selection.
      if (_revision < before ||
          _revision > before + 1 ||
          !identical(session.folds, widget.toggleNesting?.folds) ||
          editor.transactionRevision - transactionBefore !=
              _revision - before ||
          _selectionRevision < selectionBefore ||
          _selectionRevision >
              selectionBefore + (allowMovedSelection ? 1 : 0) ||
          !_validSelection(selection) ||
          (!allowMovedSelection && selection != session.selection)) {
        session.expired = true;
        return false;
      }
      session.selection = selection!;
      session.startNode = widget.editor.document.nodeAtPath(
        selection.start.path,
      )!;
      session.endNode = widget.editor.document.nodeAtPath(selection.end.path)!;
      session.revision = _revision;
      session.selectionRevision = _selectionRevision;
      session.transactionRevision = editor.transactionRevision;
      session.foldRevision = widget.toggleNesting?.folds.revision;
      return true;
    } catch (_) {
      session.expired = true;
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _copyableText(af.Selection selection) {
    return visibleDocumentTextSpans(
          widget.editor,
          selection,
          folds: widget.toggleNesting?.folds,
          allowBlockSelection: true,
          allowCodeBlock: true,
          allowSimpleTableCell: widget.tableMode.enabled,
        ) !=
        null;
  }

  void _copyVisibleSelection() {
    final editor = widget.editor;
    final selection = editor.selection;
    if (selection == null) return;
    unawaited(
      copyVisibleDocumentText(
        editor,
        selection,
        folds: widget.toggleNesting?.folds,
        allowSimpleTableCell: widget.tableMode.enabled,
      ).catchError((Object error, StackTrace stack) {
        logger.e(
          'Unable to copy selected text',
          error: error,
          stackTrace: stack,
        );
        if (mounted && identical(widget.editor, editor)) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(context.l10n.dailynotes.editorCopyFailed)),
          );
        }
      }),
    );
  }

  Future<void> _runClipboard({required bool cut}) async {
    final session = _capture();
    if (_busy ||
        session == null ||
        !_canPasteText(session.selection) ||
        (cut && !widget.enableClipboardPreview) ||
        (cut && session.selection.isCollapsed) ||
        _formatSession != null) {
      return;
    }
    final editor = widget.editor;
    final focus = widget.focusNode;
    final route = ModalRoute.of(context);
    final keyboard = editor.service.keyboardService;
    if (keyboard == null ||
        !keyboard.isInputSettled ||
        !focus.hasFocus ||
        route?.isCurrent != true) {
      _showPreviewClipboardResult(PlainTextClipboardResult.stale);
      return;
    }
    final inputRevision = keyboard.inputRevision;
    final focusRevision = _focusRevision;
    final routeRevision = _routeRevision;
    final lifecycleRevision = _lifecycleRevision;
    final editableRevision = _editableRevision;
    bool canApply() =>
        mounted &&
        !_disposing &&
        identical(widget.editor, editor) &&
        identical(widget.focusNode, focus) &&
        focus.hasFocus &&
        _focusRevision == focusRevision &&
        _routeRevision == routeRevision &&
        _lifecycleRevision == lifecycleRevision &&
        _editableRevision == editableRevision &&
        identical(ModalRoute.of(context), route) &&
        route?.isCurrent == true &&
        _formatSession == null &&
        identical(editor.service.keyboardService, keyboard) &&
        keyboard.inputRevision == inputRevision &&
        keyboard.isInputSettled &&
        _sessionValid(session) &&
        (!cut || widget.enableClipboardPreview) &&
        _canPasteText(session.selection);

    final clipboard = PlainTextClipboardEditor(
      readText: () async =>
          (await Clipboard.getData(Clipboard.kTextPlain))?.text,
      writeText: (text) => Clipboard.setData(ClipboardData(text: text)),
    );
    setState(() {
      _busy = true;
      _floating = null;
    });
    PlainTextClipboardResult result;
    try {
      result = cut
          ? await clipboard.cut(
              editor: editor,
              selection: session.selection,
              canApply: canApply,
              contextRevision: () => keyboard.inputRevision,
            )
          : await clipboard.paste(
              editor: editor,
              selection: session.selection,
              canApply: canApply,
              contextRevision: () => keyboard.inputRevision,
            );
    } catch (_) {
      // An unexpected failure may occur after the document transaction began.
      result = PlainTextClipboardResult.commitUncertain;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted &&
        identical(widget.editor, editor) &&
        identical(ModalRoute.of(context), route) &&
        route?.isCurrent == true &&
        result != PlainTextClipboardResult.applied) {
      _showPreviewClipboardResult(result);
    }
  }

  void _showPreviewClipboardResult(PlainTextClipboardResult result) {
    final text = context.l10n.dailynotes;
    final message = switch (result) {
      PlainTextClipboardResult.applied => null,
      PlainTextClipboardResult.unsupportedFormatting =>
        text.editorClipboardFormatting,
      PlainTextClipboardResult.emptyClipboard => text.editorClipboardEmpty,
      PlainTextClipboardResult.clipboardFailed => text.editorClipboardFailed,
      PlainTextClipboardResult.unsupportedText =>
        text.editorClipboardUnsupportedText,
      PlainTextClipboardResult.commitUncertain => text.editorClipboardUncertain,
      _ => text.editorClipboardUnavailable,
    };
    if (message != null) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  bool _textOnly(af.Selection selection) {
    const supported = {
      af.ParagraphBlockKeys.type,
      af.HeadingBlockKeys.type,
      af.TodoListBlockKeys.type,
      af.BulletedListBlockKeys.type,
      af.NumberedListBlockKeys.type,
      af.QuoteBlockKeys.type,
      DocumentCalloutKeys.type,
      DocumentToggleKeys.type,
    };
    try {
      final nodes = widget.editor.getNodesInSelection(selection);
      return nodes.isNotEmpty &&
          nodes.every(
            (node) => supported.contains(node.type) && node.delta != null,
          );
    } catch (_) {
      return false;
    }
  }

  bool _canFormatText(af.Selection selection) =>
      _textOnly(selection) &&
      visibleDocumentTextSpans(
            widget.editor,
            selection,
            folds: widget.toggleNesting?.folds,
            allowSimpleTableCell: widget.tableMode.enabled,
          ) !=
          null;

  bool _canConvert(af.Selection selection) {
    if (!_textOnly(selection) || _isSimpleTableCell(selection)) return false;
    final nodes = widget.editor.getNodesInSelection(selection);
    // AppFlowy's conversion replaces each selected node. Never replace an
    // ancestor and descendant in the same transaction.
    return nodes.isNotEmpty &&
        nodes.every(
          (node) =>
              node.type != DocumentToggleKeys.type &&
              node.type != DocumentCalloutKeys.type,
        ) &&
        nodes.every((node) => identical(node.parent, nodes.first.parent));
  }

  Future<void> _toggle(af.Selection selection, String key) =>
      toggleVisibleDocumentStyle(
        widget.editor,
        selection,
        key,
        folds: widget.toggleNesting?.folds,
        allowSimpleTableCell: widget.tableMode.enabled,
      );

  Future<void> _convert(
    af.Selection selection,
    String type, {
    int? level,
  }) async {
    if (!_canConvert(selection)) return;
    final nodes = widget.editor.getNodesInSelection(selection);
    final selected = nodes.every(
      (node) =>
          node.type == type &&
          (type != af.HeadingBlockKeys.type ||
              node.attributes[af.HeadingBlockKeys.level] == level),
    );
    final destination = selected && type != af.ParagraphBlockKeys.type
        ? af.ParagraphBlockKeys.type
        : type;
    await widget.editor.formatNode(selection, (node) {
      final attrs = {...node.attributes}
        ..remove(af.HeadingBlockKeys.level)
        ..remove(af.TodoListBlockKeys.checked);
      if (destination == af.HeadingBlockKeys.type) {
        attrs[af.HeadingBlockKeys.level] = level;
      }
      if (destination == af.TodoListBlockKeys.type) {
        attrs[af.TodoListBlockKeys.checked] =
            node.type == af.TodoListBlockKeys.type
            ? (node.attributes[af.TodoListBlockKeys.checked] ?? false)
            : false;
      }
      return node.copyWith(type: destination, attributes: attrs);
    }, selectionExtraInfo: {af.selectionExtraInfoDoNotAttachTextService: true});
  }

  Future<void> _color(af.Selection selection, String key, String? color) async {
    if (!_canFormatText(selection) || widget.editor.selection != selection) {
      throw StateError('invalid_format_selection');
    }
    if (selection.isCollapsed) {
      widget.editor.updateToggledStyle(key, color);
    } else {
      await formatVisibleDocumentText(widget.editor, selection, {
        key: color,
      }, folds: widget.toggleNesting?.folds);
    }
  }

  Future<void> _align(af.Selection selection, String value) async {
    final editor = widget.editor;
    final spans = visibleDocumentTextSpans(
      editor,
      selection,
      folds: widget.toggleNesting?.folds,
    );
    if (!_editable || editor.selection != selection || spans == null) {
      throw StateError('invalid_format_selection');
    }
    final transaction = editor.transaction;
    for (final span in spans) {
      transaction.updateNode(span.node, {
        ...span.node.attributes,
        af.blockComponentAlign: value,
      });
    }
    transaction.afterSelection = selection;
    transaction.selectionExtraInfo = {
      af.selectionExtraInfoDoNotAttachTextService: true,
    };
    if (editor.undoManager.undoStack.isNonEmpty) {
      editor.undoManager.undoStack.last.seal();
    }
    await editor.apply(transaction, skipHistoryDebounce: true);
  }

  bool _canIndent() =>
      (widget.toggleNesting?.canIndent(widget.editor) ?? false) ||
      (!(widget.toggleNesting?.blocksUnsafeFallback(
                widget.editor,
                indent: true,
              ) ??
              false) &&
          af.isIndentable(widget.editor));

  bool _canOutdent() =>
      (widget.toggleNesting?.canOutdent(widget.editor) ?? false) ||
      (!(widget.toggleNesting?.blocksUnsafeFallback(widget.editor) ?? false) &&
          af.isOutdentable(widget.editor));

  Future<void> _indent(af.Selection selection) async {
    if (widget.editor.selection != selection) return;
    final nesting = widget.toggleNesting;
    if (nesting != null && nesting.canIndent(widget.editor)) {
      await nesting.indent(widget.editor);
    } else if (!(nesting?.blocksUnsafeFallback(widget.editor, indent: true) ??
            false) &&
        af.isIndentable(widget.editor)) {
      af.indentCommand.execute(widget.editor);
    }
  }

  Future<void> _outdent(af.Selection selection) async {
    if (widget.editor.selection != selection) return;
    final nesting = widget.toggleNesting;
    if (nesting != null && nesting.canOutdent(widget.editor)) {
      await nesting.outdent(widget.editor);
    } else if (!(nesting?.blocksUnsafeFallback(widget.editor) ?? false) &&
        af.isOutdentable(widget.editor)) {
      af.outdentCommand.execute(widget.editor);
    }
  }

  // Code accepts sibling blocks, never inline formatting or conversion.
  bool _codeCaret(af.Selection selection) {
    if (!selection.isCollapsed || selection.start.path.length != 1) {
      return false;
    }
    final node = widget.editor.document.nodeAtPath(selection.start.path);
    return node != null &&
        node.type == DocumentCodeKeys.type &&
        node.children.isEmpty &&
        visibleDocumentTextSpans(
              widget.editor,
              selection,
              allowCodeBlock: true,
            ) !=
            null;
  }

  static const _listTypes = {
    af.BulletedListBlockKeys.type,
    af.NumberedListBlockKeys.type,
    af.TodoListBlockKeys.type,
  };

  // Inspect the live subtree, including hidden children. A fold travels with
  // its node, never by copying visible text or changing the stored flag.
  bool _sortableBlock(af.Node node, {required bool insideToggle}) {
    final toggle = node.type == DocumentToggleKeys.type;
    if (toggle &&
        (!widget.enableToggleReorder || widget.toggleNesting == null)) {
      return false;
    }
    if (toggle ||
        _listTypes.contains(node.type) ||
        (insideToggle && node.type == af.ParagraphBlockKeys.type)) {
      return node.children.every(
        (child) => _sortableBlock(child, insideToggle: toggle || insideToggle),
      );
    }
    if (node.children.isNotEmpty) return false;
    return switch (node.type) {
      af.ParagraphBlockKeys.type ||
      af.QuoteBlockKeys.type ||
      af.HeadingBlockKeys.type => true,
      DocumentCodeKeys.type =>
        identical(node.parent, widget.editor.document.root) &&
            node.attributes.keys.every(
              (key) =>
                  key == DocumentCodeKeys.delta ||
                  key == DocumentCodeKeys.language,
            ),
      DocumentCalloutKeys.type =>
        identical(node.parent, widget.editor.document.root) &&
            isSupportedCalloutData(node.attributes),
      _ => false,
    };
  }

  af.Node? _moveTarget(af.Selection selection, int step) {
    if (!selection.isCollapsed || selection.start.path.isEmpty) return null;
    final document = widget.editor.document;
    final current = document.nodeAtPath(selection.start.path);
    if (current == null) return null;
    final neighbour = step < 0 ? current.previous : current.next;
    if (neighbour == null || !identical(current.parent, neighbour.parent)) {
      return null;
    }
    var parent = current.parent;
    var insideToggle = false;
    while (!identical(parent, document.root)) {
      if (parent == null) return null;
      if (parent.type == DocumentToggleKeys.type) {
        final folds = widget.toggleNesting?.folds;
        if (!widget.enableToggleReorder ||
            folds == null ||
            folds.isCollapsed(parent)) {
          return null;
        }
        insideToggle = true;
      } else if (!_listTypes.contains(parent.type)) {
        return null;
      }
      parent = parent.parent;
    }
    return _sortableBlock(current, insideToggle: insideToggle) &&
            _sortableBlock(neighbour, insideToggle: insideToggle)
        ? neighbour
        : null;
  }

  Future<void> _moveBlock(int step) async {
    final session = _capture();
    if (session == null || _formatSession != null) return;
    await _runSession(session, (selection) async {
      final editor = widget.editor;
      final target = _moveTarget(selection, step);
      if (target == null ||
          !(_canFormatText(selection) || _codeCaret(selection)) ||
          editor.service.keyboardService?.isInputSettled != true) {
        _selectionExpired();
        return;
      }
      bool safe(af.Node node) =>
          isSafeDocumentTextRange(node, 0, 0) && node.children.every(safe);
      if (!safe(session.startNode) || !safe(target)) {
        _selectionExpired();
        return;
      }

      // Always move the later sibling before the earlier one. Both paths
      // come from the same revision and retain their entire parent prefix.
      final destination = target.path;
      final transaction = editor.transaction
        ..moveNode(
          step < 0 ? destination : selection.start.path,
          step < 0 ? session.startNode : target,
        )
        ..afterSelection = af.Selection.collapsed(
          selection.start.copyWith(path: destination),
        );
      await _applyBlockTransaction(transaction);
    }, allowMovedSelection: true);
  }

  Future<void> _quick(
    Future<void> Function(af.Selection) command, {
    bool allowMovedSelection = false,
  }) async {
    final session = _formatSession ?? _capture();
    if (session == null || _busy || !_canFormatText(session.selection)) return;
    if (_formatSession != null && !_formatValid(session)) return;
    await _runSession(
      session,
      command,
      allowMovedSelection: allowMovedSelection,
    );
  }

  Future<void> _openInsert() async {
    if (_formatSession != null) _closeFormatPanel(restoreKeyboard: false);
    final session = _capture();
    if (session == null ||
        !session.selection.isCollapsed ||
        !(_canFormatText(session.selection) || _codeCaret(session.selection))) {
      return;
    }
    final chosen = await showModalBottomSheet<_InsertBlock>(
      context: context,
      requestFocus: false,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => _InsertSheet(
        enableEquations:
            widget.enableEquations && session.selection.end.path.length == 1,
        tableMode: session.selection.end.path.length == 1
            ? widget.tableMode
            : DocumentTableMode.disabled,
        onSelect: (item) => Navigator.pop(sheet, item),
      ),
    );
    if (chosen == null || !mounted) return;
    if (session.startNode.type == DocumentCodeKeys.type &&
        (!_sessionValid(session) ||
            !_codeCaret(session.selection) ||
            widget.editor.service.keyboardService?.isInputSettled != true)) {
      _selectionExpired();
      return;
    }
    if (chosen == _InsertBlock.equation) {
      await _insertEquation(session);
      return;
    }
    final success = await _runSession(
      session,
      (selection) => _insert(selection, chosen),
      allowMovedSelection: true,
    );
    if (!success && mounted) _selectionExpired();
  }

  Future<void> _insertEquation(_SelectionSession session) async {
    final editor = widget.editor;
    final target = session.endNode;
    final editableRevision = _editableRevision;
    final focusRevision = _focusRevision;
    final route = ModalRoute.of(context);
    // The SDK clears the body selection once when the source field takes
    // keyboard focus. Any real movement, edit, relock or fold invalidates it.
    bool clearedByFocus() =>
        _focusRevision > focusRevision &&
        editor.selection == null &&
        _selectionRevision == session.selectionRevision + 1;
    bool current() =>
        mounted &&
        widget.enableEquations &&
        _editableRevision == editableRevision &&
        identical(editor, widget.editor) &&
        !editor.isDisposed &&
        (_sessionValid(session) ||
            (clearedByFocus() && _anchorValid(session))) &&
        (editor.service.keyboardService?.isInputSettled ?? true);
    if (!current() || session.selection.end.path.length != 1) {
      _selectionExpired();
      return;
    }
    // Keep the original blank paragraph as the typing position after
    // the formula. Don't replace any text or descendants.
    final reuse =
        target.type == af.ParagraphBlockKeys.type &&
        target.delta?.isEmpty == true &&
        target.children.isEmpty;
    final index = session.selection.end.path.single + (reuse ? 0 : 1);
    final source = await editDocumentEquation(
      context,
      editor: editor,
      isCurrent: current,
      index: index,
      addParagraph: !reuse,
    );
    if (!mounted || route?.isCurrent != true) return;
    if (!current()) {
      if (source != null) _selectionExpired();
      return;
    }
    if (clearedByFocus()) {
      editor.selection = session.selection;
      session.selectionRevision = _selectionRevision;
    }
    if (source == null) return;
    final success = await _runSession(session, (_) async {
      final transaction = editor.transaction
        ..insertNodes(
          [index],
          [DocumentEquation.node(source), if (!reuse) af.paragraphNode()],
        )
        ..afterSelection = af.Selection.collapsed(
          af.Position(path: [index + 1]),
        );
      await _applyBlockTransaction(transaction);
    }, allowMovedSelection: true);
    if (!success && mounted) _selectionExpired();
  }

  Future<void> _insert(af.Selection selection, _InsertBlock item) async {
    final path = selection.end.path;
    final current = widget.editor.document.nodeAtPath(path);
    if (current == null || current.delta == null) {
      throw StateError('invalid_selection');
    }
    if (item == _InsertBlock.simpleTable) {
      if (!widget.tableMode.enabled ||
          path.length != 1 ||
          !(widget.editor.service.keyboardService?.isInputSettled ?? true)) {
        throw StateError('invalid_table_context');
      }
      final emptyParagraph =
          current.type == af.ParagraphBlockKeys.type &&
          current.delta!.isEmpty &&
          current.children.isEmpty &&
          current.attributes.keys.every((key) => key == af.blockComponentDelta);
      final nextPath = [...path]..last += 1;
      final tablePath = emptyParagraph ? path : nextPath;
      final blocks = [
        createDocumentSimpleTable(),
        if (current.next == null) af.paragraphNode(),
      ];
      if (widget.tableMode == DocumentTableMode.note) {
        // An older note can already be near the limit. Don't leave an
        // unsavable table in it when the user presses +.
        final root = widget.editor.document.root.toJson();
        final children = List.of(root['children'] as List);
        children.replaceRange(
          tablePath.last,
          tablePath.last + (emptyParagraph ? 1 : 0),
          blocks.map((block) => block.toJson()),
        );
        try {
          DocumentLimits.checkStructuredNote({
            'document': {...root, 'children': children},
          });
        } on FormatException {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(context.l10n.dailynotes.editorTablePreviewTooLarge),
            ),
          );
          return;
        }
      }
      final transaction = widget.editor.transaction
        ..insertNodes(nextPath, blocks);
      if (emptyParagraph) transaction.deleteNode(current);
      transaction.afterSelection = af.Selection.collapsed(
        af.Position(path: [...tablePath, 0, 0, 0]),
      );
      await _applyBlockTransaction(transaction);
      return;
    }
    if (item == _InsertBlock.code || item == _InsertBlock.callout) {
      if (!(widget.editor.service.keyboardService?.isInputSettled ?? true)) {
        throw StateError('unsettled_block_input');
      }
      final emptyParagraph =
          current.type == af.ParagraphBlockKeys.type &&
          current.delta!.isEmpty &&
          current.children.isEmpty &&
          current.attributes.keys.every((key) => key == af.blockComponentDelta);
      final nextPath = [...path]..last += 1;
      final blockPath = emptyParagraph ? path : nextPath;
      final transaction = widget.editor.transaction
        ..insertNodes(nextPath, [
          item == _InsertBlock.code
              ? documentCodeNode()
              : documentCalloutNode(),
          if (current.next == null) af.paragraphNode(),
        ]);
      if (emptyParagraph) transaction.deleteNode(current);
      transaction.afterSelection = af.Selection.collapsed(
        af.Position(path: blockPath),
      );
      await _applyBlockTransaction(transaction);
      return;
    }
    if (item == _InsertBlock.divider) {
      // An empty paragraph is already the editable block after the divider.
      // Reuse it, including any attributes and descendants, instead of
      // inserting another blank line or leaving the caret on the divider.
      final reuseCurrent =
          current.type == af.ParagraphBlockKeys.type && current.delta!.isEmpty;
      final insertedPath = reuseCurrent ? path : ([...path]..last += 1);
      final next = reuseCurrent ? current : current.next;
      final reuseNext =
          next?.type == af.ParagraphBlockKeys.type &&
          next?.delta?.isEmpty == true;
      final transaction = widget.editor.transaction;
      transaction.insertNodes(insertedPath, [
        af.dividerNode(),
        if (!reuseNext) af.paragraphNode(),
      ]);
      transaction.afterSelection = af.Selection.collapsed(
        af.Position(path: [...insertedPath]..last += 1),
      );
      await _applyBlockTransaction(transaction);
      return;
    }
    final block = switch (item) {
      _InsertBlock.h1 => af.headingNode(level: 1),
      _InsertBlock.h2 => af.headingNode(level: 2),
      _InsertBlock.h3 => af.headingNode(level: 3),
      _InsertBlock.paragraph => af.paragraphNode(),
      _InsertBlock.todo => af.todoListNode(checked: false),
      _InsertBlock.quote => af.quoteNode(),
      _InsertBlock.bullet => af.bulletedListNode(),
      _InsertBlock.numbered => af.numberedListNode(),
      _InsertBlock.toggle => documentToggleNode(),
      _InsertBlock.toggleH1 => documentToggleNode(level: 1),
      _InsertBlock.toggleH2 => documentToggleNode(level: 2),
      _InsertBlock.toggleH3 => documentToggleNode(level: 3),
      _InsertBlock.divider => throw StateError('unreachable'),
      _InsertBlock.callout ||
      _InsertBlock.code => throw StateError('unreachable'),
      _InsertBlock.equation ||
      _InsertBlock.simpleTable => throw StateError('unreachable'),
    };
    final emptyParagraph =
        current.type == af.ParagraphBlockKeys.type &&
        current.delta!.isEmpty &&
        current.children.isEmpty &&
        current.attributes.keys.every(
          (key) => key == af.ParagraphBlockKeys.delta,
        );
    final nextPath = [...path]..last += 1;
    final transaction = widget.editor.transaction..insertNode(nextPath, block);
    if (emptyParagraph) transaction.deleteNode(current);
    transaction.afterSelection = af.Selection.collapsed(
      af.Position(path: emptyParagraph ? path : nextPath),
    );
    await _applyBlockTransaction(transaction);
  }

  Future<void> _applyBlockTransaction(af.Transaction transaction) async {
    // Each structural change is one undo step, separate from preceding typing.
    if (widget.editor.undoManager.undoStack.isNonEmpty) {
      widget.editor.undoManager.undoStack.last.seal();
    }
    await widget.editor.apply(transaction, skipHistoryDebounce: true);
  }

  bool _formatValid(_SelectionSession session) =>
      identical(_formatSession, session) &&
      identical(_formatEditor, widget.editor) &&
      identical(_formatFocus, widget.focusNode) &&
      (_formatRoute?.isCurrent == true ||
          (_formatRoute?.isActive == true &&
              _formatChildRoute?.isCurrent == true)) &&
      _formatRouteRevision == _routeRevision &&
      _formatFocusRevision == _focusRevision &&
      _formatEditableRevision == _editableRevision &&
      !_busy &&
      _sessionValid(session);

  void _scheduleFormatInvalidation() {
    final session = _formatSession;
    if (session == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(_formatSession, session) &&
          (!_editable ||
              !identical(_formatEditor, widget.editor) ||
              !identical(_formatFocus, widget.focusNode) ||
              _formatEditableRevision != _editableRevision)) {
        _closeFormatPanel(restoreKeyboard: false);
      }
    });
  }

  bool _handleFormatBack() {
    if (_formatSession == null) return false;
    final child = _formatChildRoute;
    if (child != null) {
      if (child.isCurrent) {
        child.navigator?.pop();
      } else if (_formatRoute?.isCurrent == true) {
        // A child can already be closed while its keyboard response is still
        // pending. Let a second back cancel the parent session immediately.
        _closeFormatPanel(restoreKeyboard: false);
      }
      return true;
    }
    if (_formatInlineController.isOpen) {
      _formatInlineController.close();
      return true;
    }
    if (_formatMoreController.isOpen) {
      _formatMoreController.close();
      return true;
    }
    if (_formatSubpanel != null) {
      _closeFormatSubpanel();
      return true;
    }
    _closeFormatPanel(restoreKeyboard: false);
    return true;
  }

  void _formatChildCovered(TransitionRoute<dynamic> child) {
    if (!identical(_formatChildRoute, child)) return;
    _routeRevision++;
  }

  void _openFormatSubpanel(_FormatSubpanel subpanel) {
    final session = _formatSession;
    final route = _formatRoute;
    if (session == null ||
        !_formatValid(session) ||
        route?.isCurrent != true ||
        _formatChildRoute != null ||
        _formatSubpanel != null) {
      return;
    }
    final revision = ++_formatSubpanelRevision;
    _formatSubpanel = subpanel;
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!identical(_formatSubpanelHistory, entry)) return;
        _formatSubpanelHistory = null;
        _closeFormatSubpanel(revision: revision);
      },
    );
    _formatSubpanelHistory = entry;
    route!.addLocalHistoryEntry(entry);
    setState(() {});
    _scheduleFormatRefresh();
  }

  void _closeFormatSubpanel({int? revision}) {
    if (_formatSubpanel == null ||
        (revision != null && revision != _formatSubpanelRevision)) {
      return;
    }
    final history = _formatSubpanelHistory;
    _formatSubpanelHistory = null;
    _formatSubpanel = null;
    _formatSubpanelRevision++;
    history?.remove();
    if (mounted && !_disposing) setState(() {});
    _scheduleFormatRefresh();
  }

  bool _formatSubpanelValid(
    _SelectionSession session,
    _FormatSubpanel subpanel,
    int revision,
  ) =>
      _formatSubpanel == subpanel &&
      _formatSubpanelRevision == revision &&
      _formatValid(session) &&
      (widget.editor.service.keyboardService?.isInputSettled ?? true);

  void _closeFormatPanel({required bool restoreKeyboard}) {
    final session = _formatSession;
    if (session == null) return;
    final shouldRestore =
        restoreKeyboard &&
        _formatKeyboardWasVisible &&
        _formatNeedsInputReconnect &&
        widget.focusNode.hasFocus &&
        _formatValid(session);
    final reconnectInput = _formatNeedsInputReconnect;
    _formatRefreshTimer?.cancel();
    _formatRefreshTimer = null;
    _formatNeedsInputReconnect = false;
    _formatSession = null;
    _formatEditor = null;
    _formatFocus = null;
    _formatRoute = null;
    _formatAnchorBottom = null;
    final child = _formatChildRoute;
    final subpanelHistory = _formatSubpanelHistory;
    final history = _formatHistory;
    final menuHistory = _formatMenuHistory;
    final inlineHistory = _formatInlineHistory;
    _formatChildRoute = null;
    _formatSubpanelHistory = null;
    _formatSubpanel = null;
    _formatSubpanelRevision++;
    _formatHistory = null;
    _formatMenuHistory = null;
    _formatInlineHistory = null;
    menuHistory?.remove();
    inlineHistory?.remove();
    subpanelHistory?.remove();
    if (_formatMoreController.isOpen) _formatMoreController.close();
    if (_formatInlineController.isOpen) _formatInlineController.close();
    if (child != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = child.navigator;
        if (navigator != null && navigator.mounted && child.isActive) {
          navigator.removeRoute(child);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    }
    history?.remove();
    if (!_disposing && mounted) {
      setState(() {});
      _scheduleFloatingGeometry();
    }
    if (shouldRestore) {
      if (reconnectInput) {
        widget.editor.service.keyboardService?.enableKeyBoard(
          session.selection,
        );
      }
      unawaited(
        SystemChannels.textInput
            .invokeMethod<void>('TextInput.show')
            .catchError(
              (Object error, StackTrace stack) => logger.e(
                'Unable to restore the editor keyboard',
                error: error,
                stackTrace: stack,
              ),
            ),
      );
    }
  }

  void _openFormat() {
    if (_formatSession != null) {
      _handleFormatBack();
      return;
    }
    final session = _capture();
    final route = ModalRoute.of(context);
    if (session == null ||
        !_canFormatText(session.selection) ||
        route?.isCurrent != true ||
        !widget.focusNode.hasFocus) {
      return;
    }
    final editor = widget.editor;
    final focus = widget.focusNode;
    final initialRects = editor.selectionRects();
    final initialBottom = initialRects.isEmpty
        ? null
        : initialRects
              .map((rect) => rect.bottom)
              .reduce((a, b) => a > b ? a : b);
    final focusRevision = _focusRevision;
    final editableRevision = _editableRevision;
    final routeRevision = _routeRevision;
    final view = View.of(context);
    final keyboardHeight = view.viewInsets.bottom / view.devicePixelRatio;
    final keyboardWasVisible = keyboardHeight > 0;
    final initialHeight = MediaQuery.sizeOf(context).height * .5;
    if (!mounted ||
        !identical(editor, widget.editor) ||
        !identical(focus, widget.focusNode) ||
        !focus.hasFocus ||
        _focusRevision != focusRevision ||
        _editableRevision != editableRevision ||
        _routeRevision != routeRevision ||
        route?.isCurrent != true ||
        !_sessionValid(session)) {
      return;
    }
    _formatSession = session;
    _formatEditor = editor;
    _formatFocus = focus;
    _formatRoute = route;
    _formatFocusRevision = focusRevision;
    _formatEditableRevision = editableRevision;
    _formatRouteRevision = routeRevision;
    _formatKeyboardWasVisible = keyboardWasVisible;
    _formatNeedsInputReconnect = false;
    _formatHeight = initialHeight;
    _formatCollapsedHeight = initialHeight;
    _formatExpanded = false;
    _formatAnchorBottom = initialBottom;
    _formatAnchorRevision++;
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!identical(_formatHistory, entry)) return;
        _formatHistory = null;
        _closeFormatPanel(restoreKeyboard: false);
      },
    );
    _formatHistory = entry;
    route!.addLocalHistoryEntry(entry);
    if (mounted) setState(() => _floating = null);
  }

  Future<void> _openColor() async {
    if (_formatSession != null) {
      _openFormatSubpanel(_FormatSubpanel.color);
      return;
    }
    final session = _capture();
    if (session == null || !_canFormatText(session.selection)) return;
    final keyboardWasVisible =
        View.of(context).viewInsets.bottom > 0 && widget.focusNode.hasFocus;
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!mounted || !_sessionValid(session)) return;
    final done = await showModalBottomSheet<bool>(
      context: context,
      requestFocus: false,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _QuickColorSheet(
        editor: widget.editor,
        folds: widget.toggleNesting?.folds,
        valid: () => _sessionValid(session) && !_busy,
        execute: (command) => _runSession(session, command),
        color: _color,
      ),
    );
    if (done == true &&
        keyboardWasVisible &&
        mounted &&
        widget.focusNode.hasFocus &&
        ModalRoute.of(context)?.isCurrent == true &&
        _sessionValid(session)) {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }
  }

  void _openFormatFonts() {
    _openFormatSubpanel(_FormatSubpanel.font);
  }

  Future<void> _openFormatLink() async {
    final session = _formatSession;
    if (session == null ||
        !_formatValid(session) ||
        _formatChildRoute != null ||
        _formatSubpanel != null) {
      return;
    }
    final editor = widget.editor;
    final linkInfo = _linkSelectionInfo(
      editor,
      session.selection,
      nesting: widget.toggleNesting,
    );
    if (linkInfo == null) return;
    final folds = widget.toggleNesting?.folds;
    final foldRevision = folds?.revision;
    final initialText = _selectedLinkText(editor, session.selection);
    final focus = widget.focusNode;
    final lifecycleRevision = _lifecycleRevision;
    final initialFocusRevision = _focusRevision;
    final navigator = Navigator.of(context);
    final localizations = MaterialLocalizations.of(context);
    late final _FormatLinkRoute child;
    child = _FormatLinkRoute(
      onCovered: () => _formatChildCovered(child),
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(
        localizations.bottomSheetLabel,
      ),
      builder: (_) => _LinkDialog(
        key: const ValueKey('rich-format-link-sheet'),
        existing: linkInfo.existing,
        hasLink: linkInfo.hasAny,
        initialText: initialText,
        allowTextEditing: session.selection.isSingle,
        asSheet: true,
        autofocusAddress: !widget.preserveAaLinkKeyboard,
      ),
    );
    _formatChildRoute = child;
    final result = await navigator.push(child);
    await child.completed;
    if (!mounted ||
        !identical(_formatSession, session) ||
        !identical(_formatChildRoute, child)) {
      return;
    }

    bool focusCanReturn() {
      final primary = FocusManager.instance.primaryFocus;
      return primary == null || focus.hasFocus || primary is FocusScopeNode;
    }

    bool contextIsCurrent() =>
        mounted &&
        identical(_formatSession, session) &&
        identical(_formatChildRoute, child) &&
        identical(widget.editor, editor) &&
        identical(widget.focusNode, focus) &&
        identical(widget.toggleNesting?.folds, folds) &&
        folds?.revision == foldRevision &&
        _linkSpansFor(session.selection) != null &&
        _formatRoute?.isCurrent == true &&
        _routeRevision == _formatRouteRevision &&
        _editableRevision == _formatEditableRevision &&
        _lifecycleRevision == lifecycleRevision &&
        focusCanReturn() &&
        !_busy &&
        !session.expired &&
        _revision == session.revision &&
        editor.transactionRevision == session.transactionRevision &&
        _validSelection(session.selection) &&
        identical(
          editor.document.nodeAtPath(session.selection.start.path),
          session.startNode,
        ) &&
        identical(
          editor.document.nodeAtPath(session.selection.end.path),
          session.endNode,
        );

    final selectionUnchanged =
        _selectionRevision == session.selectionRevision &&
        editor.selection == session.selection;
    final selectionClearedByFocus =
        _selectionRevision == session.selectionRevision + 1 &&
        editor.selection == null &&
        _focusRevision > initialFocusRevision;
    if (!contextIsCurrent() ||
        (!selectionUnchanged && !selectionClearedByFocus)) {
      final notify = result != null && _formatRoute?.isCurrent == true;
      _formatChildRoute = null;
      _closeFormatPanel(restoreKeyboard: false);
      if (notify && mounted) _selectionExpired();
      return;
    }

    // No field was focused. Leave the editor's existing input connection alone.
    if (widget.preserveAaLinkKeyboard &&
        result == null &&
        selectionUnchanged &&
        _focusRevision == initialFocusRevision &&
        focus.hasFocus &&
        _sessionValid(session)) {
      setState(() => _formatChildRoute = null);
      return;
    }
    if (selectionClearedByFocus) {
      unawaited(
        editor.updateSelectionWithReason(
          session.selection,
          extraInfo: {
            af.selectionExtraInfoDoNotAttachTextService: true,
            af.selectionExtraInfoDisableFloatingToolbar: true,
          },
        ),
      );
      session.selectionRevision = _selectionRevision;
    }
    _formatNeedsInputReconnect |= _focusRevision != initialFocusRevision;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    } catch (error, stack) {
      logger.e(
        'Unable to hide the link keyboard',
        error: error,
        stackTrace: stack,
      );
      if (mounted && identical(_formatSession, session)) {
        final notify = result != null && _formatRoute?.isCurrent == true;
        _formatChildRoute = null;
        _closeFormatPanel(restoreKeyboard: false);
        if (notify && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.l10n.dailynotes.editorLinkApplyFailed),
            ),
          );
        }
      }
      return;
    }
    if (!contextIsCurrent() || !_sessionValid(session)) {
      if (mounted && identical(_formatSession, session)) {
        _formatChildRoute = null;
        _closeFormatPanel(restoreKeyboard: false);
      }
      return;
    }
    focus.requestFocus();
    await WidgetsBinding.instance.endOfFrame;
    if (!contextIsCurrent() || !_sessionValid(session) || !focus.hasFocus) {
      if (mounted && identical(_formatSession, session)) {
        _formatChildRoute = null;
        _closeFormatPanel(restoreKeyboard: false);
      }
      return;
    }
    _formatFocusRevision = _focusRevision;
    _formatChildRoute = null;
    if (result != null) {
      final success = await _runSession(
        session,
        (selection) => _applyLink(
          editor,
          selection,
          result,
          nesting: widget.toggleNesting,
        ),
        allowMovedSelection: !result.remove,
      );
      if (!success && mounted) _selectionExpired();
    }
    if (mounted && identical(_formatSession, session)) setState(() {});
  }

  Future<void> _openLink() async {
    if (_formatSession != null) _closeFormatPanel(restoreKeyboard: false);
    final session = _capture();
    if (session == null || !_textOnly(session.selection)) {
      return;
    }
    final editor = widget.editor;
    final linkInfo = _linkSelectionInfo(
      editor,
      session.selection,
      nesting: widget.toggleNesting,
    );
    if (linkInfo == null) return;
    final folds = widget.toggleNesting?.folds;
    final foldRevision = folds?.revision;
    final initialText = _selectedLinkText(editor, session.selection);
    final result = await showDialog<_LinkResult>(
      context: context,
      builder: (_) => _LinkDialog(
        existing: linkInfo.existing,
        hasLink: linkInfo.hasAny,
        initialText: initialText,
        allowTextEditing: session.selection.isSingle,
      ),
    );
    if (!mounted || !identical(widget.editor, editor)) return;
    if (!identical(widget.toggleNesting?.folds, folds) ||
        folds?.revision != foldRevision ||
        _linkSpansFor(session.selection) == null) {
      if (result != null) _selectionExpired();
      return;
    }
    // AppFlowy's keyboard service clears the selection when the dialog's
    // input takes focus. Restore only that one expected blur transition: any
    // document, node, route, or additional selection change invalidates it.
    if (widget.editor.selection == null &&
        _selectionRevision == session.selectionRevision + 1 &&
        _revision == session.revision &&
        widget.editor.transactionRevision == session.transactionRevision &&
        _editable &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(
          widget.editor.document.nodeAtPath(session.selection.start.path),
          session.startNode,
        ) &&
        identical(
          widget.editor.document.nodeAtPath(session.selection.end.path),
          session.endNode,
        )) {
      widget.editor.selection = session.selection;
      session.selectionRevision = _selectionRevision;
    }
    if (result == null) return;
    final success = await _runSession(
      session,
      (selection) => _applyLink(
        widget.editor,
        selection,
        result,
        nesting: widget.toggleNesting,
      ),
      allowMovedSelection: !result.remove,
    );
    if (!success && mounted) {
      _selectionExpired();
    } else if (mounted &&
        _sessionValid(session) &&
        ModalRoute.of(context)?.isCurrent == true) {
      widget.focusNode.requestFocus();
    }
  }

  void _selectionExpired() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.dailynotes.editorSelectionChanged)),
    );
  }

  Widget _button(
    String key,
    String tooltip,
    IconData icon,
    VoidCallback? onPressed, {
    bool selected = false,
  }) => SizedBox(
    width: 42,
    height: 42,
    child: IconButton(
      key: ValueKey('rich-toolbar-$key'),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      iconSize: 20,
      icon: Icon(icon),
      isSelected: selected,
      style: selected
          ? IconButton.styleFrom(
              backgroundColor: context.theme.colors.secondaryContainer,
            )
          : null,
      onPressed: onPressed,
    ),
  );

  _SelectionSession? _overflowSession;
  List<_ToolbarAction>? _openOverflowActions;

  void _openFormatOverflow(List<_ToolbarAction> actions) {
    final session = _formatSession;
    final route = _formatRoute;
    if (session == null || !_formatValid(session) || route?.isCurrent != true) {
      return;
    }
    _overflowSession = _capture();
    _openOverflowActions = List.of(actions);
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!identical(_formatMenuHistory, entry)) return;
        _formatMenuHistory = null;
        if (_formatMoreController.isOpen) _formatMoreController.close();
      },
    );
    _formatMenuHistory = entry;
    route!.addLocalHistoryEntry(entry);
  }

  void _closeFormatOverflow() {
    final history = _formatMenuHistory;
    _formatMenuHistory = null;
    history?.remove();
    _overflowSession = null;
    _openOverflowActions = null;
  }

  void _openFormatInlineMenu() {
    final session = _formatSession;
    final route = _formatRoute;
    if (session == null || !_formatValid(session) || route?.isCurrent != true) {
      return;
    }
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!identical(_formatInlineHistory, entry)) return;
        _formatInlineHistory = null;
        if (_formatInlineController.isOpen) _formatInlineController.close();
      },
    );
    _formatInlineHistory = entry;
    route!.addLocalHistoryEntry(entry);
  }

  void _closeFormatInlineMenu() {
    final history = _formatInlineHistory;
    _formatInlineHistory = null;
    history?.remove();
  }

  void _invokeOverflowAction(
    String id,
    _SelectionSession? session,
    List<_ToolbarAction>? menuActions, {
    _SelectionSession? fromFormat,
  }) {
    if (session == null ||
        _busy ||
        !_sessionValid(session) ||
        (fromFormat != null && !_formatValid(fromFormat)) ||
        (_formatSession != null && !_formatValid(_formatSession!)) ||
        ModalRoute.of(context)?.isCurrent != true) {
      if (mounted) _selectionExpired();
      return;
    }
    final action = menuActions?.where((item) => item.id == id).firstOrNull;
    action?.onPressed?.call();
  }

  Widget _editorColumn(Widget? toolbar) {
    final session = _formatSession;
    final hasPanel =
        session != null && _editable && identical(_formatEditor, widget.editor);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : _formatHeight + _keyboardToolbarHeight + 48;
        // Leave a usable editor viewport when the keyboard and panel share
        // the screen; the panel expands when more space becomes available.
        final keyboardVisible = View.of(context).viewInsets.bottom > 0;
        final editorReserve = keyboardVisible
            ? (available * .3).clamp(48.0, 160.0)
            : 48.0;
        final maxPanel =
            (available -
                    (toolbar == null ? 0 : _keyboardToolbarHeight) -
                    editorReserve)
                .clamp(0.0, available);
        final minPanel = maxPanel < 160 ? maxPanel : 160.0;
        final height = _formatHeight.clamp(0.0, maxPanel);
        final subpanelRevision = _formatSubpanelRevision;
        void closeSubpanel() {
          if (identical(_formatSession, session)) {
            _closeFormatSubpanel(revision: subpanelRevision);
          }
        }

        return Column(
          children: [
            Expanded(child: widget.child),
            ?toolbar,
            if (session != null && hasPanel && height >= 64)
              SizedBox(
                key: const ValueKey('rich-format-panel'),
                height: height,
                child: switch (_formatSubpanel) {
                  _FormatSubpanel.color => KeyedSubtree(
                    key: ObjectKey(session),
                    child: Material(
                      child: _QuickColorSheet(
                        key: const ValueKey('rich-format-color-sheet'),
                        editor: widget.editor,
                        folds: widget.toggleNesting?.folds,
                        valid: () => _formatSubpanelValid(
                          session,
                          _FormatSubpanel.color,
                          subpanelRevision,
                        ),
                        execute: (command) => _runSession(session, command),
                        color: _color,
                        onClose: closeSubpanel,
                      ),
                    ),
                  ),
                  _FormatSubpanel.font => KeyedSubtree(
                    key: ObjectKey(session),
                    child: _FormatFontPage(
                      editor: widget.editor,
                      folds: widget.toggleNesting?.folds,
                      valid: () => _formatSubpanelValid(
                        session,
                        _FormatSubpanel.font,
                        subpanelRevision,
                      ),
                      execute: (command) => _runSession(session, command),
                      color: _color,
                      loadFonts: widget.loadFonts,
                      onClose: closeSubpanel,
                    ),
                  ),
                  null => _FormatSheet(
                    key: ObjectKey(session),
                    editor: widget.editor,
                    folds: widget.toggleNesting?.folds,
                    valid: () => _formatValid(session),
                    execute: (command) => _runSession(session, command),
                    executeMove: (command) => _runSession(
                      session,
                      command,
                      allowMovedSelection: true,
                    ),
                    toggle: _toggle,
                    convert: _convert,
                    align: _align,
                    scrollController: widget.scrollController,
                    canConvert: () => _canConvert(session.selection),
                    linkInfo: (selection) => _linkSelectionInfo(
                      widget.editor,
                      selection,
                      nesting: widget.toggleNesting,
                    ),
                    canIndent: _canIndent,
                    canOutdent: _canOutdent,
                    indent: _indent,
                    outdent: _outdent,
                    anchorBottom: _formatAnchorBottom,
                    anchorRevision: _formatAnchorRevision,
                    expanded: _formatExpanded,
                    onClose: () => _closeFormatPanel(restoreKeyboard: true),
                    onToggleExpanded: () {
                      if (!_formatValid(session)) return;
                      final current = _formatHeight.clamp(minPanel, maxPanel);
                      final rects = widget.editor.selectionRects();
                      setState(() {
                        _formatAnchorBottom = rects.isEmpty
                            ? null
                            : rects
                                  .map((rect) => rect.bottom)
                                  .reduce((a, b) => a > b ? a : b);
                        _formatAnchorRevision++;
                        if (_formatExpanded) {
                          _formatExpanded = false;
                          _formatHeight = _formatCollapsedHeight.clamp(
                            minPanel,
                            maxPanel,
                          );
                        } else {
                          _formatCollapsedHeight = current;
                          _formatExpanded = true;
                          _formatHeight = maxPanel;
                        }
                      });
                    },
                    onResize: (delta) {
                      if (!_formatValid(session)) return;
                      final current = _formatHeight.clamp(minPanel, maxPanel);
                      final next = (current - delta).clamp(minPanel, maxPanel);
                      if ((next - current).abs() <= .1 &&
                          !(delta < 0 && !_formatExpanded)) {
                        return;
                      }
                      final rects = widget.editor.selectionRects();
                      setState(() {
                        _formatAnchorBottom = rects.isEmpty
                            ? null
                            : rects
                                  .map((rect) => rect.bottom)
                                  .reduce((a, b) => a > b ? a : b);
                        _formatAnchorRevision++;
                        _formatHeight = next;
                        if (delta < 0 && !_formatExpanded) {
                          _formatCollapsedHeight = current;
                          _formatExpanded = true;
                        } else if (delta > 0 &&
                            _formatExpanded &&
                            next < _formatCollapsedHeight) {
                          _formatExpanded = false;
                          _formatCollapsedHeight = next;
                        }
                      });
                    },
                    openColor: _openColor,
                    openFonts: _openFormatFonts,
                    openLink: _openFormatLink,
                    inlineMenuController: _formatInlineController,
                    onInlineMenuOpen: _openFormatInlineMenu,
                    onInlineMenuClose: _closeFormatInlineMenu,
                  ),
                },
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final selection = widget.editor.selection;
    final keyboard = View.of(context).viewInsets.bottom > 0;
    final hasPanel =
        _formatSession != null &&
        _editable &&
        identical(_formatEditor, widget.editor);
    final show =
        _editable &&
        widget.focusNode.hasFocus &&
        _validSelection(selection) &&
        (keyboard || hasPanel);
    final showFloating = !hasPanel && _floatingEligible;
    // Keep the editor at the same position in the tree across mode changes.
    if (!show) {
      return _surface(_editorColumn(null), showFloating);
    }
    final selected = selection!;
    final isRange = !selected.isCollapsed;
    final node = widget.editor.document.nodeAtPath(selected.start.path);
    final isList =
        node != null &&
        (_listTypes.contains(node.type) ||
            node.type == DocumentToggleKeys.type);
    final canText =
        !_busy &&
        _canFormatText(selected) &&
        (_formatSession == null || _formatValid(_formatSession!));
    final inSimpleTableCell = _isSimpleTableCell(selected);
    final canAdvancedText = canText && !inSimpleTableCell;
    final canBlock = canAdvancedText && selected.isSingle;
    final canStructure =
        canBlock || (!_busy && !hasPanel && _codeCaret(selected));
    final canConvertBlock = canBlock && _canConvert(selected);
    final canClipboard = !_busy && _canUsePreviewClipboard(selected);
    final linkEligible = _linkSpansFor(selected) != null;
    final canToggleIndent =
        widget.toggleNesting?.canIndent(widget.editor) ?? false;
    final canToggleOutdent =
        widget.toggleNesting?.canOutdent(widget.editor) ?? false;
    final actions = <_ToolbarAction>[
      _ToolbarAction(
        'todo',
        l10n.editor.toolbar.taskList,
        LucideIcons.listTodo,
        !isRange && canConvertBlock
            ? () => _quick((s) => _convert(s, af.TodoListBlockKeys.type))
            : null,
      ),
      _ToolbarAction(
        'bullet',
        l10n.editor.toolbar.bulletList,
        LucideIcons.list,
        !isRange && canConvertBlock
            ? () => _quick((s) => _convert(s, af.BulletedListBlockKeys.type))
            : null,
      ),
      _ToolbarAction(
        'numbered',
        l10n.editor.toolbar.orderedList,
        LucideIcons.listOrdered,
        !isRange && canConvertBlock
            ? () => _quick((s) => _convert(s, af.NumberedListBlockKeys.type))
            : null,
      ),
      _ToolbarAction(
        'outdent',
        l10n.editor.toolbar.outdent,
        LucideIcons.outdent,
        !isRange && (isList || canToggleOutdent) && canBlock && _canOutdent()
            ? () => _quick(_outdent, allowMovedSelection: true)
            : null,
      ),
      _ToolbarAction(
        'indent',
        l10n.editor.toolbar.indent,
        LucideIcons.indent,
        !isRange && (isList || canToggleIndent) && canBlock && _canIndent()
            ? () => _quick(_indent, allowMovedSelection: true)
            : null,
      ),
      for (final (id, label, icon, attribute) in [
        (
          'bold',
          l10n.editor.toolbar.bold,
          LucideIcons.bold,
          af.AppFlowyRichTextKeys.bold,
        ),
        (
          'italic',
          l10n.editor.toolbar.italic,
          LucideIcons.italic,
          af.AppFlowyRichTextKeys.italic,
        ),
        (
          'underline',
          l10n.editor.toolbar.underline,
          LucideIcons.underline,
          af.AppFlowyRichTextKeys.underline,
        ),
        (
          'strike',
          l10n.editor.toolbar.strike,
          LucideIcons.strikethrough,
          af.AppFlowyRichTextKeys.strikethrough,
        ),
      ])
        _ToolbarAction(
          id,
          label,
          icon,
          canText ? () => _quick((s) => _toggle(s, attribute)) : null,
          selected: _styleActive(
            widget.editor,
            selected,
            attribute,
            folds: widget.toggleNesting?.folds,
            allowSimpleTableCell: widget.tableMode.enabled,
          ),
        ),
      _ToolbarAction(
        'code',
        l10n.editor.toolbar.inlineCode,
        LucideIcons.code,
        canText
            ? () => _quick((s) => _toggle(s, af.AppFlowyRichTextKeys.code))
            : null,
        selected: _styleActive(
          widget.editor,
          selected,
          af.AppFlowyRichTextKeys.code,
          folds: widget.toggleNesting?.folds,
          allowSimpleTableCell: widget.tableMode.enabled,
        ),
      ),
      _ToolbarAction(
        'color',
        l10n.dailynotes.editorTextColor,
        LucideIcons.baseline,
        canAdvancedText ? _openColor : null,
      ),
      if (widget.enableClipboardPreview && !hasPanel) ...[
        _ToolbarAction(
          'cut-preview',
          l10n.dailynotes.editorCutPlainText,
          LucideIcons.scissors,
          canClipboard && isRange
              ? () => unawaited(_runClipboard(cut: true))
              : null,
        ),
        _ToolbarAction(
          'paste-preview',
          l10n.dailynotes.editorPastePlainText,
          LucideIcons.clipboardPaste,
          canClipboard
              ? () => unawaited(_runClipboard(cut: false))
              : null,
        ),
      ],
      if (linkEligible)
        _ToolbarAction(
          'link',
          l10n.editor.toolbar.link,
          LucideIcons.link,
          canText ? _openLink : null,
        ),
      if (!hasPanel && canStructure)
        for (final step in const [-1, 1])
          if (_moveTarget(selected, step) != null)
            _ToolbarAction(
              step < 0 ? 'moveUp' : 'moveDown',
              step < 0
                  ? l10n.editor.toolbar.moveUp
                  : l10n.editor.toolbar.moveDown,
              step < 0 ? LucideIcons.arrowUp : LucideIcons.arrowDown,
              () => _moveBlock(step),
            ),
      if (widget.showHistoryActionsInToolbar)
        _ToolbarAction(
          'undo',
          l10n.editor.toolbar.undo,
          LucideIcons.undo2,
          !_busy && !widget.editor.undoManager.undoStack.isEmpty
              ? () {
                  if (_editable) af.undoCommand.execute(widget.editor);
                }
              : null,
        ),
      if (widget.showHistoryActionsInToolbar)
        _ToolbarAction(
          'redo',
          l10n.editor.toolbar.redo,
          LucideIcons.redo2,
          !_busy && !widget.editor.undoManager.redoStack.isEmpty
              ? () {
                  if (_editable) af.redoCommand.execute(widget.editor);
                }
              : null,
        ),
    ];
    // Context mappings are provisional; all other applicable actions remain
    // accessible in More. Screens with top history actions omit duplicates.
    final quickCandidates = isRange
        ? <String>['bold', 'italic', 'underline', if (linkEligible) 'link']
        : isList || canToggleIndent || canToggleOutdent
        ? <String>['outdent', 'indent', 'todo', 'bullet']
        : <String>['todo', 'bullet', 'numbered', 'bold'];
    final eligibleQuickIds = quickCandidates
        .where((id) => actions.firstWhere((a) => a.id == id).onPressed != null)
        .toList();
    final insertAction = _ToolbarAction(
      'insert',
      l10n.editor.toolbar.insert,
      LucideIcons.plus,
      !isRange && canStructure ? _openInsert : null,
    );
    final formatAction = _ToolbarAction(
      'format',
      l10n.editor.toolbar.format,
      LucideIcons.caseSensitive,
      canAdvancedText ? _openFormat : null,
      selected: hasPanel,
    );
    final closeAction = _ToolbarAction(
      'close',
      l10n.editor.toolbar.hideKeyboard,
      LucideIcons.chevronDown,
      () {
        if (_formatSession != null) {
          _closeFormatPanel(restoreKeyboard: false);
        }
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      },
    );
    return _surface(
      _editorColumn(
        Material(
          key: const ValueKey('rich-keyboard-toolbar'),
          color: context.theme.colors.surface,
          child: SizedBox(
            height: _keyboardToolbarHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxSlots = eligibleQuickIds.length + 4;
                final slots = constraints.maxWidth.isFinite
                    ? (constraints.maxWidth / _minToolbarSlotWidth)
                          .floor()
                          .clamp(1, maxSlots)
                    : maxSlots;
                final showInsert = slots >= 2;
                final showFormat = slots >= 3;
                final showClose = slots >= 4;
                final quickCount = (slots - 4).clamp(
                  0,
                  eligibleQuickIds.length,
                );
                final quickIds = eligibleQuickIds.take(quickCount).toSet();
                final visible = [
                  for (final id in eligibleQuickIds.take(quickCount))
                    actions.firstWhere((a) => a.id == id),
                ];
                final overflow = [
                  if (!showInsert) insertAction,
                  if (!showFormat) formatAction,
                  ...actions.where((action) => !quickIds.contains(action.id)),
                  if (!showClose) closeAction,
                ];
                final menuFormatSession = hasPanel ? _formatSession : null;
                Widget button(_ToolbarAction action) => Expanded(
                  key: ValueKey('rich-toolbar-slot-${action.id}'),
                  child: _button(
                    action.id,
                    action.label,
                    action.icon,
                    action.onPressed,
                    selected: action.selected,
                  ),
                );
                return Row(
                  children: [
                    if (showInsert) button(insertAction),
                    if (showFormat) button(formatAction),
                    for (final action in visible) button(action),
                    Expanded(
                      key: const ValueKey('rich-toolbar-slot-more'),
                      child: hasPanel
                          ? MenuAnchor(
                              controller: _formatMoreController,
                              consumeOutsideTap: true,
                              onOpen: () => _openFormatOverflow(overflow),
                              onClose: _closeFormatOverflow,
                              menuChildren: [
                                for (final action in overflow)
                                  MenuItemButton(
                                    key: ValueKey('rich-overflow-${action.id}'),
                                    requestFocusOnHover: false,
                                    closeOnActivate: false,
                                    onPressed: action.onPressed == null
                                        ? null
                                        : () {
                                            final session = _overflowSession;
                                            final menuActions =
                                                _openOverflowActions;
                                            _formatMoreController.close();
                                            _invokeOverflowAction(
                                              action.id,
                                              session,
                                              menuActions,
                                              fromFormat: menuFormatSession,
                                            );
                                          },
                                    leadingIcon: Icon(action.icon, size: 20),
                                    trailingIcon: action.selected
                                        ? const Icon(
                                            LucideIcons.check,
                                            size: 18,
                                          )
                                        : null,
                                    child: Text(action.label),
                                  ),
                              ],
                              builder: (context, controller, _) => IconButton(
                                key: const ValueKey('rich-toolbar-more'),
                                tooltip: l10n.common.more,
                                icon: const Icon(LucideIcons.ellipsis),
                                iconSize: 20,
                                padding: EdgeInsets.zero,
                                onPressed:
                                    menuFormatSession != null &&
                                        _formatValid(menuFormatSession)
                                    ? () {
                                        if (!_formatValid(menuFormatSession)) {
                                          return;
                                        }
                                        if (controller.isOpen) {
                                          controller.close();
                                        } else {
                                          controller.open();
                                        }
                                      }
                                    : null,
                              ),
                            )
                          : PopupMenuButton<String>(
                              key: const ValueKey('rich-toolbar-more'),
                              tooltip: l10n.common.more,
                              icon: const Icon(LucideIcons.ellipsis),
                              iconSize: 20,
                              padding: EdgeInsets.zero,
                              requestFocus: false,
                              onOpened: () {
                                _overflowSession = _capture();
                                _openOverflowActions = List.of(overflow);
                              },
                              onCanceled: () {
                                _overflowSession = null;
                                _openOverflowActions = null;
                              },
                              onSelected: (id) {
                                final session = _overflowSession;
                                final menuActions = _openOverflowActions;
                                _overflowSession = null;
                                _openOverflowActions = null;
                                _invokeOverflowAction(id, session, menuActions);
                              },
                              itemBuilder: (_) => [
                                for (final action in overflow)
                                  PopupMenuItem<String>(
                                    key: ValueKey('rich-overflow-${action.id}'),
                                    value: action.id,
                                    enabled: action.onPressed != null,
                                    child: Row(
                                      children: [
                                        Icon(action.icon, size: 20),
                                        const SizedBox(width: 12),
                                        Expanded(child: Text(action.label)),
                                        if (action.selected)
                                          const Icon(
                                            LucideIcons.check,
                                            size: 18,
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    if (showClose) button(closeAction),
                  ],
                );
              },
            ),
          ),
        ),
      ),
      showFloating,
    );
  }
}

// Values and order are taken from AppFlowy 0.15.1's mobile color panel:
// https://github.com/AppFlowy-IO/AppFlowy/blob/0.15.1/frontend/appflowy_flutter/lib/plugins/document/presentation/editor_plugins/mobile_toolbar_v3/aa_menu/_color_list.dart
// Saved values from earlier DailyNotes builds remain untouched until edited.
List<(String, String?, Color)> _editorColors(BuildContext context, String key) {
  final t = context.l10n.dailynotes;
  if (key == af.AppFlowyRichTextKeys.textColor) {
    final choices = <(String, String?)>[
      (t.editorColorDefault, null),
      (t.editorColorRed, '0xffdb3636'),
      (t.editorColorOrange, '0xffea8f06'),
      (t.editorColorGreen, '0xff18a166'),
      (t.editorColorBlue, '0xff205eee'),
      (t.editorColorPurple, '0xffc619c9'),
    ];
    return [
      for (final (label, value) in choices)
        (
          label,
          value,
          value == null
              ? context.theme.colors.onSurface
              : Color(int.parse(value)),
        ),
    ];
  }
  const light = <String>[
    '0xffe8e0ff',
    '0xffffe6fd',
    '0xffffdae6',
    '0xffffefe3',
    '0xfff5ffdc',
    '0xffddffd6',
    '0xffdefff1',
    '0xffe1fbff',
    '0xffffadad',
    '0xffffe088',
    '0xffa7df4a',
    '0xffd4c0ff',
    '0xfffdb2fe',
    '0xffffd18b',
    '0xff65e7f0',
    '0xff71e6b4',
    '0xff80f1ff',
  ];
  const dark = <String>[
    '0xff8b80ad',
    '0xff987195',
    '0xff906d78',
    '0xffa68b77',
    '0xff88936d',
    '0xff72936b',
    '0xff6b9483',
    '0xff658b90',
    '0xff95405a',
    '0xffa6784d',
    '0xff6e9234',
    '0xff6455a2',
    '0xff924f83',
    '0xffa48f34',
    '0xff29a3ac',
    '0xff2e9f84',
    '0xff405ea6',
  ];
  final values = context.theme.colors.brightness == Brightness.dark
      ? dark
      : light;
  return [
    (t.editorColorDefault, null, context.theme.colors.surface),
    for (var i = 0; i < values.length; i++)
      (
        '${t.editorHighlightColor} ${i + 1}',
        values[i],
        Color(int.parse(values[i])),
      ),
  ];
}

bool _samePaletteColor(String? current, String? value) {
  if (current == value || (value == null && current == '')) return true;
  if (current == null || value == null) return false;
  final currentColor = af.ColorExtension(current).tryToColor();
  final paletteColor = af.ColorExtension(value).tryToColor();
  return currentColor != null && currentColor == paletteColor;
}

class _QuickColorSheet extends StatefulWidget {
  const _QuickColorSheet({
    super.key,
    required this.editor,
    required this.folds,
    required this.valid,
    required this.execute,
    required this.color,
    this.onClose,
  });
  final af.EditorState editor;
  final DocumentToggleController? folds;
  final bool Function() valid;
  final Future<bool> Function(_FormatCommand) execute;
  final Future<void> Function(af.Selection, String, String?) color;
  final VoidCallback? onClose;

  @override
  State<_QuickColorSheet> createState() => _QuickColorSheetState();
}

class _QuickColorSheetState extends State<_QuickColorSheet> {
  late final StreamSubscription<dynamic> _changes;
  bool _running = false;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    widget.editor.selectionNotifier.addListener(_changed);
    _changes = widget.editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after) _changed();
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.editor.selectionNotifier.removeListener(_changed);
    _changes.cancel();
    super.dispose();
  }

  Future<void> _select(String key, String? value) async {
    if (!mounted ||
        _running ||
        _expired ||
        !widget.valid() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _running = true);
    final success = await widget.execute(
      (selection) => widget.color(selection, key, value),
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _expired = !success;
    });
  }

  void _close() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      final close = widget.onClose;
      if (close == null) {
        Navigator.pop(context, true);
      } else {
        close();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final valid =
        !_expired && ModalRoute.isCurrentOf(context) == true && widget.valid();
    final enabled = !_running && valid;
    Widget palette(String key, String identifier) {
      final selection = widget.editor.selection;
      final current = valid && selection != null
          ? _currentInlineString(
              widget.editor,
              selection,
              key,
              folds: widget.folds,
            )
          : (known: false, value: null);
      final textPalette = key == af.AppFlowyRichTextKeys.textColor;
      return GridView.count(
        key: ValueKey('rich-color-grid-$identifier'),
        crossAxisCount: 6,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        children: [
          for (final (label, value, color) in _editorColors(context, key))
            Builder(
              builder: (context) {
                final selected =
                    current.known && _samePaletteColor(current.value, value);
                final checkColor = value == null
                    ? context.theme.colors.onSurface
                    : color.computeLuminance() > .5
                    ? (context.theme.colors.brightness == Brightness.dark
                          ? context.theme.colors.onInverseSurface
                          : context.theme.colors.onSurface)
                    : (context.theme.colors.brightness == Brightness.dark
                          ? context.theme.colors.onSurface
                          : context.theme.colors.onInverseSurface);
                return Tooltip(
                  message: label,
                  child: Semantics(
                    button: true,
                    selected: selected,
                    enabled: enabled,
                    child: InkWell(
                      key: ValueKey(
                        'rich-quick-color-$identifier-${value ?? 'default'}',
                      ),
                      onTap: enabled ? () => _select(key, value) : null,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        margin: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: textPalette
                              ? context.theme.colors.surface
                              : color,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? context.theme.colors.primary
                                : context.theme.colors.outline,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: textPalette
                            ? Text(
                                'A',
                                key: selected
                                    ? const ValueKey(
                                        'rich-quick-color-selected-text',
                                      )
                                    : null,
                                style: context
                                    .theme
                                    .typography
                                    .titleLarge
                                    .onSurface
                                    .copyWith(color: color),
                              )
                            : selected
                            ? Icon(
                                LucideIcons.check,
                                key: const ValueKey(
                                  'rich-quick-color-selected-background',
                                ),
                                size: 20,
                                color: checkColor,
                              )
                            : null,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (widget.onClose != null)
                  IconButton(
                    key: const ValueKey('rich-color-back'),
                    tooltip: t.editorBackToFormat,
                    icon: const Icon(LucideIcons.arrowLeft),
                    onPressed: _close,
                  ),
                Expanded(
                  child: Text(
                    t.editorTextColor,
                    style: context.theme.typography.titleMedium.onSurface,
                  ),
                ),
                TextButton(
                  key: const ValueKey('rich-color-done'),
                  onPressed: _close,
                  child: Text(t.editorFormatDone),
                ),
              ],
            ),
            if (!valid && !_running) Text(t.editorSelectionChanged),
            palette(af.AppFlowyRichTextKeys.textColor, 'text'),
            const SizedBox(height: 18),
            Text(
              t.editorHighlightColor,
              style: context.theme.typography.titleMedium.onSurface,
            ),
            const SizedBox(height: 8),
            palette(af.AppFlowyRichTextKeys.backgroundColor, 'background'),
          ],
        ),
      ),
    );
  }
}

class _InsertSheet extends StatelessWidget {
  const _InsertSheet({
    required this.onSelect,
    required this.tableMode,
    required this.enableEquations,
  });
  final ValueChanged<_InsertBlock> onSelect;
  final DocumentTableMode tableMode;
  final bool enableEquations;
  @override
  Widget build(BuildContext context) {
    final e = context.l10n.editor.toolbar;
    final t = context.l10n.dailynotes;
    final entries = <(_InsertBlock, String, IconData)>[
      (_InsertBlock.h1, t.editorHeading1, LucideIcons.heading1),
      (_InsertBlock.h2, t.editorHeading2, LucideIcons.heading2),
      (_InsertBlock.h3, t.editorHeading3, LucideIcons.heading3),
      (_InsertBlock.paragraph, e.paragraph, LucideIcons.type),
      (_InsertBlock.todo, e.taskList, LucideIcons.listTodo),
      if (tableMode == DocumentTableMode.note)
        (_InsertBlock.simpleTable, e.table, LucideIcons.table),
      (_InsertBlock.quote, e.quote, LucideIcons.quote),
      (_InsertBlock.bullet, e.bulletList, LucideIcons.list),
      (_InsertBlock.numbered, e.orderedList, LucideIcons.listOrdered),
      (_InsertBlock.toggle, t.editorToggle, LucideIcons.chevronRight),
      (_InsertBlock.toggleH1, t.editorToggleHeading1, LucideIcons.heading1),
      (_InsertBlock.toggleH2, t.editorToggleHeading2, LucideIcons.heading2),
      (_InsertBlock.toggleH3, t.editorToggleHeading3, LucideIcons.heading3),
      (_InsertBlock.divider, e.divider, LucideIcons.minus),
      (_InsertBlock.callout, t.editorCallout, LucideIcons.pin),
      (_InsertBlock.code, t.editorCodeBlock, LucideIcons.code),
      if (enableEquations)
        (_InsertBlock.equation, t.editorEquation, LucideIcons.sigma),
      if (tableMode == DocumentTableMode.preview)
        (
          _InsertBlock.simpleTable,
          t.editorSimpleTablePreview,
          LucideIcons.table,
        ),
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: Column(
        children: [
          ListTile(
            title: Text(e.insert),
            trailing: IconButton(
              tooltip: context.l10n.common.close,
              icon: const Icon(LucideIcons.x),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: entries.length,
              itemBuilder: (context, i) {
                final (kind, label, icon) = entries[i];
                return ListTile(
                  key: ValueKey('rich-insert-${kind.name}'),
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => onSelect(kind),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({
    super.key,
    required this.existing,
    required this.hasLink,
    required this.initialText,
    required this.allowTextEditing,
    this.asSheet = false,
    this.autofocusAddress = true,
  });
  final String? existing;
  final bool hasLink;
  final String initialText;
  final bool allowTextEditing;
  final bool asSheet;
  final bool autofocusAddress;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final TextEditingController _controller;
  late final TextEditingController _textController;
  String? _error;
  String? _textError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.existing ?? '');
    _textController = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _save() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (widget.allowTextEditing &&
        RegExp(r'[\r\n\u2028\u2029]').hasMatch(_textController.text)) {
      setState(
        () => _textError = context.l10n.dailynotes.editorLinkTextInvalid,
      );
      return;
    }
    var value = _controller.text.trim();
    final parsed = Uri.tryParse(value);
    if (parsed != null && !parsed.hasScheme) value = 'https://$value';
    final uri = Uri.tryParse(value);
    final valid =
        uri != null &&
        !value.contains(RegExp(r'\s')) &&
        (({'http', 'https'}.contains(uri.scheme) && uri.host.isNotEmpty) ||
            ({'mailto', 'tel'}.contains(uri.scheme) && uri.path.isNotEmpty));
    if (!valid) {
      setState(() => _error = context.l10n.dailynotes.editorLinkInvalid);
      return;
    }
    Navigator.pop(context, (
      remove: false,
      value: value,
      text: _textController.text,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final title = Text(context.l10n.editor.toolbar.link);
    final textField = TextField(
      key: const ValueKey('rich-link-text'),
      controller: _textController,
      maxLines: 1,
      decoration: InputDecoration(
        labelText: context.l10n.editor.toolbar.linkText,
        errorText: _textError,
      ),
    );
    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.hasLink && widget.existing == null) ...[
          Text(context.l10n.dailynotes.editorLinkMixedHint),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const ValueKey('rich-link-address'),
          controller: _controller,
          autofocus: widget.autofocusAddress,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: context.l10n.dailynotes.editorLinkAddress,
            errorText: _error,
          ),
        ),
      ],
    );
    final actions = <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.common.cancel),
      ),
      if (widget.hasLink)
        TextButton(
          key: const ValueKey('rich-link-remove'),
          onPressed: () =>
              Navigator.pop(context, (remove: true, value: '', text: '')),
          child: Text(context.l10n.dailynotes.editorLinkRemove),
        ),
      TextButton(
        key: const ValueKey('rich-link-save'),
        onPressed: _save,
        child: Text(context.l10n.common.save),
      ),
    ];
    if (!widget.asSheet) {
      return AlertDialog(
        title: title,
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.allowTextEditing) ...[
                textField,
                const SizedBox(height: 12),
              ] else ...[
                Text(context.l10n.dailynotes.editorLinkMultipleBlocksHint),
                const SizedBox(height: 12),
              ],
              field,
            ],
          ),
        ),
        actions: actions,
      );
    }
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DefaultTextStyle(
                style: context.theme.typography.titleLarge.onSurface,
                child: title,
              ),
              const SizedBox(height: 16),
              if (widget.allowTextEditing)
                textField
              else
                Text(context.l10n.dailynotes.editorLinkMultipleBlocksHint),
              const SizedBox(height: 12),
              field,
              const SizedBox(height: 12),
              Wrap(alignment: WrapAlignment.end, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _FormatCommand = Future<void> Function(af.Selection selection);
typedef _FormatOption = ({double width, Widget child});

class _FormatSheet extends StatefulWidget {
  const _FormatSheet({
    super.key,
    required this.editor,
    required this.folds,
    required this.valid,
    required this.execute,
    required this.executeMove,
    required this.toggle,
    required this.convert,
    required this.align,
    required this.scrollController,
    required this.canConvert,
    required this.linkInfo,
    required this.canIndent,
    required this.canOutdent,
    required this.indent,
    required this.outdent,
    required this.anchorBottom,
    required this.anchorRevision,
    required this.expanded,
    required this.onClose,
    required this.onToggleExpanded,
    required this.onResize,
    required this.openColor,
    required this.openFonts,
    required this.openLink,
    required this.inlineMenuController,
    required this.onInlineMenuOpen,
    required this.onInlineMenuClose,
  });
  final af.EditorState editor;
  final DocumentToggleController? folds;
  final af.EditorScrollController? scrollController;
  final bool Function() valid;
  final bool Function() canConvert;
  final _LinkInfo? Function(af.Selection) linkInfo;
  final bool Function() canIndent;
  final bool Function() canOutdent;
  final Future<void> Function(af.Selection) indent;
  final Future<void> Function(af.Selection) outdent;
  final double? anchorBottom;
  final int anchorRevision;
  final bool expanded;
  final VoidCallback onClose;
  final VoidCallback onToggleExpanded;
  final ValueChanged<double> onResize;
  final VoidCallback openColor;
  final VoidCallback openFonts;
  final VoidCallback openLink;
  final MenuController inlineMenuController;
  final VoidCallback onInlineMenuOpen;
  final VoidCallback onInlineMenuClose;
  final Future<bool> Function(_FormatCommand) execute;
  final Future<bool> Function(_FormatCommand) executeMove;
  final Future<void> Function(af.Selection, String) toggle;
  final Future<void> Function(af.Selection, String, {int? level}) convert;
  final Future<void> Function(af.Selection, String) align;

  @override
  State<_FormatSheet> createState() => _FormatSheetState();
}

class _FormatSheetState extends State<_FormatSheet> {
  bool _running = false;
  bool _expired = false;
  late final StreamSubscription<dynamic> _changes;
  final _surfaceKey = GlobalKey();
  final _inlineCodeItemKey = GlobalKey();
  final _contentController = ScrollController();
  bool _longPressCodeSelected = false;
  bool _visibilityScheduled = false;
  bool _adjustingScroll = false;
  bool _anchorPending = true;
  double? _pendingAnchor;
  double? _openingAnchor;
  double? _lastSelectionBottom;
  double? _lastViewInset;
  Size? _lastViewSize;

  @override
  void didUpdateWidget(covariant _FormatSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchorRevision != widget.anchorRevision) {
      _pendingAnchor = widget.anchorBottom;
      _anchorPending = true;
      _openingAnchor = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityScheduled || widget.scrollController == null) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (!mounted ||
          _adjustingScroll ||
          !widget.valid() ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final box = _surfaceKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final sheet = box.localToGlobal(Offset.zero) & box.size;
      final rectangles = widget.editor
          .selectionRects()
          .where(
            (rect) =>
                rect.right > sheet.left &&
                rect.left < sheet.right &&
                rect.top < sheet.bottom &&
                rect.bottom > 0,
          )
          .toList();
      if (rectangles.isEmpty) return;
      final bottom = rectangles
          .map((rect) => rect.bottom)
          .reduce((a, b) => a > b ? a : b);
      final limit =
          sheet.top - _RichEditorToolbarState._keyboardToolbarHeight - 8;
      final anchor = _pendingAnchor;
      final desired = _anchorPending && anchor != null
          ? (anchor < limit ? anchor : limit)
          : limit;
      final delta = _anchorPending && anchor != null
          ? bottom - desired
          : bottom > limit
          ? bottom - limit
          : 0.0;
      _anchorPending = false;
      if (delta.abs() <= .5) {
        _lastSelectionBottom = bottom;
        return;
      }
      final scroll = widget.scrollController!;
      if (scroll.shrinkWrap) {
        if (!scroll.scrollController.hasClients) return;
      } else if (!scroll.itemScrollController.isAttached) {
        return;
      }
      _adjustingScroll = true;
      final movement = scroll.shrinkWrap
          ? scroll.animateTo(
              offset: scroll.scrollController.offset + delta,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
            )
          : scroll.scrollOffsetController.animateScroll(
              offset: delta,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
            );
      unawaited(
        movement
            .catchError((Object error, StackTrace stack) {
              if (mounted) {
                logger.e(
                  'Unable to reveal editor selection',
                  error: error,
                  stackTrace: stack,
                );
              }
            })
            .whenComplete(() {
              _adjustingScroll = false;
              if (!mounted || !widget.valid()) return;
              final now = widget.editor.selectionRects();
              if (now.isEmpty) return;
              final newBottom = now
                  .map((rect) => rect.bottom)
                  .reduce((a, b) => a > b ? a : b);
              _lastSelectionBottom = newBottom;
              // Retry after progress or when another resize happened while
              // this scroll adjustment was still in flight.
              if (_anchorPending ||
                  (newBottom > limit && bottom - newBottom > .5)) {
                _scheduleVisibilityCheck();
                WidgetsBinding.instance.scheduleFrame();
              }
            }),
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _pendingAnchor = widget.anchorBottom;
    _openingAnchor = widget.anchorBottom;
    widget.editor.selectionNotifier.addListener(_contextChanged);
    _changes = widget.editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after) _contextChanged();
    });
  }

  void _contextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.editor.selectionNotifier.removeListener(_contextChanged);
    _contentController.dispose();
    _changes.cancel();
    super.dispose();
  }

  Future<void> _perform(_FormatCommand command, {bool move = false}) async {
    if (_running || _expired || !widget.valid()) {
      if (mounted) setState(() => _expired = true);
      return;
    }
    setState(() => _running = true);
    final success = await (move
        ? widget.executeMove(command)
        : widget.execute(command));
    if (!mounted) return;
    setState(() {
      _running = false;
      _expired = !success;
    });
  }

  Widget _icon(
    String tooltip,
    IconData icon,
    VoidCallback? onPressed, {
    bool selected = false,
  }) => SizedBox(
    width: 48,
    child: IconButton(
      key: ValueKey('rich-format-$tooltip'),
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      isSelected: selected,
      style: selected
          ? IconButton.styleFrom(
              backgroundColor: context.theme.colors.secondaryContainer,
            )
          : null,
      onPressed: onPressed,
    ),
  );

  void _showInlineMenu() {
    if (!mounted || _running || _expired || !widget.valid()) return;
    if (!widget.inlineMenuController.isOpen) widget.inlineMenuController.open();
  }

  void _applyInlineCode() {
    if (!mounted || _running || _expired || !widget.valid()) return;
    if (widget.inlineMenuController.isOpen) widget.inlineMenuController.close();
    unawaited(_perform((s) => widget.toggle(s, af.AppFlowyRichTextKeys.code)));
  }

  Widget _linkAndCode({
    required bool enabled,
    required _LinkInfo? linkInfo,
    required bool codeSelected,
  }) {
    final linkSelected = linkInfo?.existing != null;
    final e = context.l10n.editor.toolbar;
    final controller = widget.inlineMenuController;
    return MenuAnchor(
      controller: controller,
      onOpen: widget.onInlineMenuOpen,
      onClose: widget.onInlineMenuClose,
      menuChildren: [
        KeyedSubtree(
          key: _inlineCodeItemKey,
          child: MenuItemButton(
            key: ValueKey('rich-format-${e.inlineCode}'),
            onPressed: enabled ? _applyInlineCode : null,
            leadingIcon: const Icon(LucideIcons.code, size: 20),
            trailingIcon: codeSelected ? const Icon(LucideIcons.check) : null,
            child: Text(e.inlineCode),
          ),
        ),
      ],
      builder: (context, _, _) => GestureDetector(
        key: const ValueKey('rich-format-link-code'),
        behavior: HitTestBehavior.opaque,
        onLongPressStart: enabled
            ? (_) {
                if (!widget.valid()) return;
                _longPressCodeSelected = true;
                _showInlineMenu();
              }
            : null,
        onLongPressMoveUpdate: enabled
            ? (details) {
                final box = _inlineCodeItemKey.currentContext
                    ?.findRenderObject();
                if (box is! RenderBox || !box.attached || !box.hasSize) return;
                final left = box.localToGlobal(Offset.zero).dx;
                _longPressCodeSelected =
                    details.globalPosition.dx >= left &&
                    details.globalPosition.dx <= left + box.size.width;
              }
            : null,
        onLongPressUp: enabled
            ? () {
                if (_longPressCodeSelected) {
                  _applyInlineCode();
                } else if (controller.isOpen) {
                  controller.close();
                }
                _longPressCodeSelected = false;
              }
            : null,
        onLongPressCancel: () {
          _longPressCodeSelected = false;
          if (controller.isOpen) controller.close();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 48,
              child: Tooltip(
                message: e.link,
                triggerMode: TooltipTriggerMode.manual,
                child: Semantics(
                  label: e.link,
                  child: IconButton(
                    key: const ValueKey('rich-format-link'),
                    icon: const Icon(LucideIcons.link, size: 20),
                    isSelected: linkSelected,
                    style: linkSelected
                        ? IconButton.styleFrom(
                            backgroundColor:
                                context.theme.colors.secondaryContainer,
                          )
                        : null,
                    onPressed: enabled && linkInfo != null
                        ? widget.openLink
                        : null,
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 48,
              child: Tooltip(
                message: e.inlineCode,
                triggerMode: TooltipTriggerMode.manual,
                child: Semantics(
                  label: e.inlineCode,
                  child: IconButton(
                    key: const ValueKey('rich-format-code-more'),
                    icon: const Icon(LucideIcons.chevronDown, size: 16),
                    onPressed: enabled ? _showInlineMenu : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _blockButton({
    required String label,
    required String keyName,
    required bool selected,
    required VoidCallback? onPressed,
    required double width,
  }) => SizedBox(
    width: width,
    child: Semantics(
      key: ValueKey('rich-format-$keyName'),
      label: label,
      button: true,
      enabled: onPressed != null,
      selected: selected,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: TextButton(
          onPressed: onPressed,
          style: selected
              ? TextButton.styleFrom(
                  backgroundColor: context.theme.colors.secondaryContainer,
                )
              : null,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final e = l10n.editor.toolbar;
    final t = l10n.dailynotes;
    final selectionValid = !_expired && widget.valid();
    final enabled = !_running && selectionValid;
    final canBlock = enabled && widget.canConvert();
    final selection = selectionValid ? widget.editor.selection : null;
    bool blockSelected(String type, {int? level}) =>
        selection != null &&
        _blockTypeActive(widget.editor, selection, type, level: level);
    bool aligned(String value) =>
        selection != null &&
        _blockAlignActive(widget.editor, selection, value, folds: widget.folds);
    final view = View.of(context);
    final inset = view.viewInsets.bottom / view.devicePixelRatio;
    final viewSize = MediaQuery.sizeOf(context);
    final previousInset = _lastViewInset;
    if (previousInset == null && inset == 0) _openingAnchor = null;
    if ((previousInset != null && previousInset != inset) ||
        (_lastViewSize != null && _lastViewSize != viewSize)) {
      _pendingAnchor = previousInset != null && inset < previousInset
          ? _openingAnchor ?? _lastSelectionBottom ?? widget.anchorBottom
          : _lastSelectionBottom ?? widget.anchorBottom;
      _anchorPending = true;
      if (inset == 0) _openingAnchor = null;
    }
    _lastViewInset = inset;
    _lastViewSize = viewSize;
    _scheduleVisibilityCheck();
    final textScale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      2.0,
    );
    final headingWidth = 56.0 * textScale;
    final paragraphWidth = 96.0 * textScale;
    final fontWidth = 112.0 * textScale;
    _FormatOption option(Widget child, {double width = 48}) =>
        (width: width, child: child);

    // The specification leaves individual positions open. Keep each group
    // stable and move its trailing actions into the expanded area as needed.
    final groups = <List<_FormatOption>>[
      [
        option(
          _icon(
            e.bold,
            LucideIcons.bold,
            enabled
                ? () => _perform(
                    (s) => widget.toggle(s, af.AppFlowyRichTextKeys.bold),
                  )
                : null,
            selected:
                selection != null &&
                _styleActive(
                  widget.editor,
                  selection,
                  af.AppFlowyRichTextKeys.bold,
                  folds: widget.folds,
                ),
          ),
        ),
        option(
          _icon(
            e.italic,
            LucideIcons.italic,
            enabled
                ? () => _perform(
                    (s) => widget.toggle(s, af.AppFlowyRichTextKeys.italic),
                  )
                : null,
            selected:
                selection != null &&
                _styleActive(
                  widget.editor,
                  selection,
                  af.AppFlowyRichTextKeys.italic,
                  folds: widget.folds,
                ),
          ),
        ),
        option(
          _icon(
            e.underline,
            LucideIcons.underline,
            enabled
                ? () => _perform(
                    (s) => widget.toggle(s, af.AppFlowyRichTextKeys.underline),
                  )
                : null,
            selected:
                selection != null &&
                _styleActive(
                  widget.editor,
                  selection,
                  af.AppFlowyRichTextKeys.underline,
                  folds: widget.folds,
                ),
          ),
        ),
        option(
          _icon(
            e.strike,
            LucideIcons.strikethrough,
            enabled
                ? () => _perform(
                    (s) =>
                        widget.toggle(s, af.AppFlowyRichTextKeys.strikethrough),
                  )
                : null,
            selected:
                selection != null &&
                _styleActive(
                  widget.editor,
                  selection,
                  af.AppFlowyRichTextKeys.strikethrough,
                  folds: widget.folds,
                ),
          ),
        ),
        option(
          _icon(
            e.taskList,
            LucideIcons.listTodo,
            canBlock
                ? () => _perform(
                    (s) => widget.convert(s, af.TodoListBlockKeys.type),
                  )
                : null,
            selected: blockSelected(af.TodoListBlockKeys.type),
          ),
        ),
        option(
          _icon(
            e.bulletList,
            LucideIcons.list,
            canBlock
                ? () => _perform(
                    (s) => widget.convert(s, af.BulletedListBlockKeys.type),
                  )
                : null,
            selected: blockSelected(af.BulletedListBlockKeys.type),
          ),
        ),
        option(
          _icon(
            e.orderedList,
            LucideIcons.listOrdered,
            canBlock
                ? () => _perform(
                    (s) => widget.convert(s, af.NumberedListBlockKeys.type),
                  )
                : null,
            selected: blockSelected(af.NumberedListBlockKeys.type),
          ),
        ),
        option(
          _icon(
            e.quote,
            LucideIcons.quote,
            canBlock
                ? () =>
                      _perform((s) => widget.convert(s, af.QuoteBlockKeys.type))
                : null,
            selected: blockSelected(af.QuoteBlockKeys.type),
          ),
        ),
      ],
      [
        for (final level in [1, 2, 3])
          option(
            _blockButton(
              label: 'H$level',
              keyName: 'heading-$level',
              selected: blockSelected(af.HeadingBlockKeys.type, level: level),
              onPressed: canBlock
                  ? () => _perform(
                      (s) => widget.convert(
                        s,
                        af.HeadingBlockKeys.type,
                        level: level,
                      ),
                    )
                  : null,
              width: headingWidth,
            ),
            width: headingWidth,
          ),
        option(
          _blockButton(
            label: e.paragraph,
            keyName: 'paragraph',
            selected: blockSelected(af.ParagraphBlockKeys.type),
            onPressed: canBlock
                ? () => _perform(
                    (s) => widget.convert(s, af.ParagraphBlockKeys.type),
                  )
                : null,
            width: paragraphWidth,
          ),
          width: paragraphWidth,
        ),
        option(
          _icon(
            e.outdent,
            LucideIcons.outdent,
            enabled && widget.canOutdent()
                ? () => _perform(widget.outdent, move: true)
                : null,
          ),
        ),
        option(
          _icon(
            e.indent,
            LucideIcons.indent,
            enabled && widget.canIndent()
                ? () => _perform(widget.indent, move: true)
                : null,
          ),
        ),
      ],
      [
        option(
          _icon(
            t.editorAlignLeft,
            LucideIcons.alignLeft,
            enabled ? () => _perform((s) => widget.align(s, 'left')) : null,
            selected: aligned('left'),
          ),
        ),
        option(
          _icon(
            t.editorAlignCenter,
            LucideIcons.alignCenter,
            enabled ? () => _perform((s) => widget.align(s, 'center')) : null,
            selected: aligned('center'),
          ),
        ),
        option(
          _icon(
            t.editorAlignRight,
            LucideIcons.alignRight,
            enabled ? () => _perform((s) => widget.align(s, 'right')) : null,
            selected: aligned('right'),
          ),
        ),
        option(
          SizedBox(
            width: fontWidth,
            child: TextButton.icon(
              key: const ValueKey('rich-format-font'),
              onPressed: enabled ? widget.openFonts : null,
              icon: const Icon(LucideIcons.type, size: 20),
              label: Text(
                t.editorFont,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          width: fontWidth,
        ),
        option(
          _icon(
            t.editorTextColor,
            LucideIcons.baseline,
            enabled ? widget.openColor : null,
          ),
        ),
        option(
          _linkAndCode(
            enabled: enabled,
            linkInfo: selection == null ? null : widget.linkInfo(selection),
            codeSelected:
                selection != null &&
                _styleActive(
                  widget.editor,
                  selection,
                  af.AppFlowyRichTextKeys.code,
                  folds: widget.folds,
                ),
          ),
          width: 96,
        ),
      ],
    ];

    return KeyedSubtree(
      key: const ValueKey('rich-format-main'),
      child: Material(
        key: _surfaceKey,
        color: context.theme.colors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final available = (constraints.maxWidth - 24).clamp(
              0.0,
              double.infinity,
            );
            final rows = <List<_FormatOption>>[];
            final overflow = <_FormatOption>[];
            for (final group in groups) {
              final row = <_FormatOption>[];
              var width = 0.0;
              var full = false;
              for (final item in group) {
                if (!full && width + item.width <= available) {
                  row.add(item);
                  width += item.width;
                } else {
                  full = true;
                  overflow.add(item);
                }
              }
              rows.add(row);
            }
            return Column(
              children: [
                Semantics(
                  label: e.format,
                  onIncrease: enabled ? () => widget.onResize(-80) : null,
                  onDecrease: enabled ? () => widget.onResize(80) : null,
                  child: GestureDetector(
                    key: const ValueKey('rich-format-drag-handle'),
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: enabled
                        ? (details) => widget.onResize(details.delta.dy)
                        : null,
                    child: SizedBox(
                      height: 20,
                      width: double.infinity,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: context.theme.colors.outline,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          e.format,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (overflow.isNotEmpty)
                        IconButton(
                          key: const ValueKey('rich-format-expand'),
                          tooltip: widget.expanded
                              ? t.editorFormatCollapse
                              : t.editorFormatExpand,
                          icon: Icon(
                            widget.expanded
                                ? LucideIcons.chevronUp
                                : LucideIcons.chevronDown,
                          ),
                          onPressed: enabled ? widget.onToggleExpanded : null,
                        ),
                      TextButton(
                        key: const ValueKey('rich-format-done'),
                        onPressed: widget.onClose,
                        child: Text(t.editorFormatDone),
                      ),
                    ],
                  ),
                ),
                if (!selectionValid && !_running)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(t.editorSelectionChanged),
                  ),
                Expanded(
                  child: ListView(
                    controller: _contentController,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (var index = 0; index < rows.length; index++) ...[
                        if (index > 0) const Divider(height: 1),
                        SizedBox(
                          height: 48,
                          child: Row(
                            key: ValueKey('rich-format-common-row-$index'),
                            children: [
                              for (final item in rows[index]) item.child,
                            ],
                          ),
                        ),
                      ],
                      if (widget.expanded && overflow.isNotEmpty) ...[
                        const Divider(height: 1),
                        Wrap(
                          key: const ValueKey('rich-format-extra'),
                          children: [
                            for (final item in overflow)
                              SizedBox(
                                width: item.width.clamp(0.0, available),
                                height: 48,
                                child: item.child,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FormatFontPage extends StatefulWidget {
  const _FormatFontPage({
    required this.editor,
    required this.folds,
    required this.valid,
    required this.execute,
    required this.color,
    required this.loadFonts,
    required this.onClose,
  });

  final af.EditorState editor;
  final DocumentToggleController? folds;
  final bool Function() valid;
  final Future<bool> Function(_FormatCommand) execute;
  final Future<void> Function(af.Selection, String, String?) color;
  final Future<({List<String> families, bool hasUnavailable})> Function()?
  loadFonts;
  final VoidCallback onClose;

  @override
  State<_FormatFontPage> createState() => _FormatFontPageState();
}

class _FormatFontPageState extends State<_FormatFontPage> {
  late final StreamSubscription<dynamic> _changes;
  bool _loading = true;
  bool _loadFailed = false;
  bool _running = false;
  bool _expired = false;
  List<String> _importedFonts = [];

  @override
  void initState() {
    super.initState();
    widget.editor.selectionNotifier.addListener(_changed);
    _changes = widget.editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after) _changed();
    });
    unawaited(_load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final catalog =
          await (widget.loadFonts?.call() ??
              Future.value((families: <String>[], hasUnavailable: false)));
      if (!mounted) return;
      setState(() {
        _importedFonts = catalog.families;
        _loadFailed = catalog.hasUnavailable;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _select(String? family) async {
    if (!mounted ||
        _running ||
        _expired ||
        !widget.valid() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _running = true);
    final success = await widget.execute(
      (selection) =>
          widget.color(selection, af.AppFlowyRichTextKeys.fontFamily, family),
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _expired = !success;
    });
    if (success &&
        widget.valid() &&
        ModalRoute.of(context)?.isCurrent == true) {
      widget.onClose();
    }
  }

  void _close() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      widget.onClose();
    }
  }

  @override
  void dispose() {
    widget.editor.selectionNotifier.removeListener(_changed);
    _changes.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final valid =
        !_expired && ModalRoute.isCurrentOf(context) == true && widget.valid();
    final enabled = !_running && valid;
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final options = <(String, String?)>[
      (t.editorFontDefault, null),
      (t.editorFontSans, ios ? 'Helvetica' : 'sans-serif'),
      (t.editorFontSerif, ios ? 'Georgia' : 'serif'),
      (t.editorFontMono, ios ? 'Menlo' : 'monospace'),
      for (final family in _importedFonts.toSet()) (family, family),
    ];
    final selection = widget.editor.selection;
    final current = enabled && selection != null
        ? _currentInlineString(
            widget.editor,
            selection,
            af.AppFlowyRichTextKeys.fontFamily,
            folds: widget.folds,
          )
        : (known: false, value: null);
    final seen = <String?>{};
    final uniqueOptions = options.where((option) => seen.add(option.$2));
    return Material(
      key: const ValueKey('rich-format-font-page'),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: t.editorBackToFormat,
                icon: const Icon(LucideIcons.arrowLeft),
                onPressed: _close,
              ),
              Expanded(
                child: Text(
                  t.editorFont,
                  style: context.theme.typography.titleMedium.onSurface,
                ),
              ),
              TextButton(
                key: const ValueKey('rich-font-done'),
                onPressed: _close,
                child: Text(t.editorFormatDone),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_loadFailed)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(t.editorFontLoadFailed),
                  ),
                if (!valid && !_running)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(t.editorSelectionChanged),
                  ),
                for (final (label, family) in uniqueOptions)
                  ListTile(
                    key: ValueKey('rich-font-${family ?? 'default'}'),
                    selected: current.known && current.value == family,
                    trailing: current.known && current.value == family
                        ? const Icon(LucideIcons.check)
                        : null,
                    title: Text(
                      label,
                      style: context.theme.typography.bodyLarge.onSurface
                          .copyWith(fontFamily: family),
                    ),
                    onTap: enabled ? () => _select(family) : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
