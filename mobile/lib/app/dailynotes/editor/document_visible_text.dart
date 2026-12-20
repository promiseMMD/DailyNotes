import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/widgets.dart';

import 'document_callout_model.dart';
import 'document_code_model.dart';
import 'document_simple_table.dart';
import 'document_text_safety.dart';
import 'document_toggle_block.dart';
import 'document_toggle_model.dart';

typedef DocumentTextSpan = ({af.Node node, int start, int end});

/// A preview table cell is eligible only when a selection stays within its
/// single direct paragraph in a top-level rectangular table. This is not a
/// storage guarantee and never authorizes cross-cell operations.
DocumentTextSpan? simpleTableCellTextSpan(
  af.EditorState editor,
  af.Selection selection,
) {
  if (editor.isDisposed ||
      editor.selectionType == af.SelectionType.block ||
      !selection.isSingle) {
    return null;
  }
  try {
    final normalized = selection.normalized;
    final node = editor.document.nodeAtPath(normalized.start.path);
    final cell = node?.parent;
    final row = cell?.parent;
    final table = row?.parent;
    if (node == null ||
        node.type != af.ParagraphBlockKeys.type ||
        node.children.isNotEmpty ||
        cell?.type != DocumentSimpleTableKeys.cell ||
        cell?.children.length != 1 ||
        !identical(cell?.children.single, node) ||
        row?.type != DocumentSimpleTableKeys.row ||
        table == null ||
        !identical(table.parent, editor.document.root) ||
        inspectDocumentSimpleTable(table) == null ||
        !isSafeDocumentTextRange(
          node,
          normalized.start.offset,
          normalized.end.offset,
        )) {
      return null;
    }
    return (
      node: node,
      start: normalized.start.offset,
      end: normalized.end.offset,
    );
  } catch (_) {
    return null;
  }
}

/// Finds text in document order, omitting descendants hidden by a folded
/// toggle. Unknown visible structures or malformed deltas are rejected rather
/// than being rewritten. A fold controller is required inside a toggle.
List<DocumentTextSpan>? visibleDocumentTextSpans(
  af.EditorState editor,
  af.Selection selection, {
  DocumentToggleController? folds,
  bool allowBlockSelection = false,
  bool allowSimpleTableCell = false,
  bool allowCodeBlock = false,
}) {
  if (editor.isDisposed ||
      (!allowBlockSelection &&
          editor.selectionType == af.SelectionType.block)) {
    return null;
  }
  if (allowSimpleTableCell) {
    final span = simpleTableCellTextSpan(editor, selection);
    if (span != null) return [span];
  }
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
    final normalized = selection.normalized;
    final first = editor.document.nodeAtPath(normalized.start.path);
    final last = editor.document.nodeAtPath(normalized.end.path);
    if (first == null || last == null) return null;
    final nodes = editor.getNodesInSelection(normalized);
    if (nodes.isEmpty ||
        !identical(nodes.first, first) ||
        !identical(nodes.last, last)) {
      return null;
    }
    final spans = <DocumentTextSpan>[];
    var length = 0;
    for (final node in nodes) {
      var ancestor = node.parent;
      var hidden = false;
      var unsupportedAncestor = false;
      while (ancestor != null && !identical(ancestor, editor.document.root)) {
        if (ancestor.type == DocumentToggleKeys.type) {
          if (folds == null) return null;
          hidden = hidden || folds.isCollapsed(ancestor);
        } else if (!supported.contains(ancestor.type)) {
          unsupportedAncestor = true;
        }
        ancestor = ancestor.parent;
      }
      if (!identical(ancestor, editor.document.root)) return null;
      if (hidden) {
        if (identical(node, first) || identical(node, last)) return null;
        continue;
      }
      if (unsupportedAncestor ||
          (!supported.contains(node.type) &&
              !(allowCodeBlock && node.type == DocumentCodeKeys.type))) {
        return null;
      }
      final delta = node.delta;
      if (delta == null) return null;
      final start = identical(node, first) ? normalized.start.offset : 0;
      final end = identical(node, last) ? normalized.end.offset : delta.length;
      if (!isSafeDocumentTextRange(node, start, end)) return null;
      spans.add((node: node, start: start, end: end));
      length += end - start;
    }
    if (spans.isEmpty || (!selection.isCollapsed && length == 0)) return null;
    return spans;
  } catch (_) {
    return null;
  }
}

bool visibleDocumentStyleActive(List<DocumentTextSpan> spans, String key) {
  var seen = false;
  for (final span in spans) {
    for (final operation in span.node.delta!.slice(span.start, span.end)) {
      if (operation is! af.TextInsert || operation.text.isEmpty) continue;
      seen = true;
      if (operation.attributes?[key] != true) return false;
    }
  }
  return seen;
}

/// Copies the visible text captured before the platform clipboard is awaited.
Future<void> copyVisibleDocumentText(
  af.EditorState editor,
  af.Selection selection, {
  DocumentToggleController? folds,
  bool allowSimpleTableCell = false,
}) async {
  if (editor.isDisposed ||
      editor.selection != selection ||
      selection.isCollapsed) {
    throw StateError('invalid_copy_context');
  }
  final spans = visibleDocumentTextSpans(
    editor,
    selection,
    folds: folds,
    allowBlockSelection: true,
    allowSimpleTableCell: allowSimpleTableCell,
    allowCodeBlock: true,
  );
  if (spans == null) throw StateError('invalid_copy_selection');
  final text = spans
      .map((span) => span.node.delta!.slice(span.start, span.end).toPlainText())
      .join('\n');
  await af.AppFlowyClipboard.setData(text: text);
}

af.CommandShortcutEvent documentVisibleCopyShortcut({
  required DocumentToggleController folds,
  required void Function(af.EditorState) onFailure,
  bool allowSimpleTableCell = false,
}) => af.CommandShortcutEvent(
  key: 'dailynotes copy visible text',
  command: 'ctrl+c',
  macOSCommand: 'cmd+c',
  getDescription: null,
  allowedInReadOnly: true,
  handler: (editor) {
    final selection = editor.selection;
    if (selection == null || selection.isCollapsed) {
      return KeyEventResult.ignored;
    }
    unawaited(
      copyVisibleDocumentText(
        editor,
        selection,
        folds: folds,
        allowSimpleTableCell: allowSimpleTableCell,
      ).catchError((Object _) => onFailure(editor)),
    );
    return KeyEventResult.handled;
  },
);

/// Formats exactly the validated visible spans in one independent undo step.
Future<void> formatVisibleDocumentText(
  af.EditorState editor,
  af.Selection selection,
  Map<String, dynamic> attributes, {
  DocumentToggleController? folds,
  bool allowSimpleTableCell = false,
}) async {
  if (!editor.editable || editor.selection != selection) {
    throw StateError('invalid_format_context');
  }
  final spans = visibleDocumentTextSpans(
    editor,
    selection,
    folds: folds,
    allowSimpleTableCell: allowSimpleTableCell,
  );
  if (spans == null || selection.isCollapsed) {
    throw StateError('invalid_format_selection');
  }
  final transaction = editor.transaction;
  for (final span in spans) {
    if (span.start == span.end) continue;
    transaction.formatText(
      span.node,
      span.start,
      span.end - span.start,
      attributes,
    );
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

Future<void> toggleVisibleDocumentStyle(
  af.EditorState editor,
  af.Selection selection,
  String key, {
  DocumentToggleController? folds,
  bool allowSimpleTableCell = false,
}) async {
  if (!editor.editable || editor.selection != selection) {
    throw StateError('invalid_format_context');
  }
  final spans = visibleDocumentTextSpans(
    editor,
    selection,
    folds: folds,
    allowSimpleTableCell: allowSimpleTableCell,
  );
  if (spans == null) throw StateError('invalid_format_selection');
  if (selection.isCollapsed) {
    await editor.toggleAttribute(
      key,
      selection: selection,
      selectionExtraInfo: {af.selectionExtraInfoDoNotAttachTextService: true},
    );
    return;
  }
  await formatVisibleDocumentText(
    editor,
    selection,
    {key: !visibleDocumentStyleActive(spans, key)},
    folds: folds,
    allowSimpleTableCell: allowSimpleTableCell,
  );
}

/// Prevent upstream hardware shortcuts from formatting hidden descendants.
List<af.CommandShortcutEvent> documentVisibleStyleShortcuts({
  required DocumentToggleController folds,
  required VoidCallback onBlocked,
  bool allowSimpleTableCell = false,
}) => [
  for (final (key, command) in <(String, String)>[
    (af.AppFlowyRichTextKeys.bold, 'b'),
    (af.AppFlowyRichTextKeys.italic, 'i'),
    (af.AppFlowyRichTextKeys.underline, 'u'),
    (af.AppFlowyRichTextKeys.strikethrough, 'shift+s'),
    (af.AppFlowyRichTextKeys.code, 'e'),
  ])
    af.CommandShortcutEvent(
      key: 'dailynotes visible text $key',
      command: 'ctrl+$command',
      macOSCommand: 'cmd+$command',
      getDescription: null,
      handler: (editor) {
        final selection = editor.selection;
        if (selection == null) return KeyEventResult.ignored;
        if (!editor.editable ||
            visibleDocumentTextSpans(
                  editor,
                  selection,
                  folds: folds,
                  allowSimpleTableCell: allowSimpleTableCell,
                ) ==
                null) {
          onBlocked();
          return KeyEventResult.handled;
        }
        unawaited(
          toggleVisibleDocumentStyle(
            editor,
            selection,
            key,
            folds: folds,
            allowSimpleTableCell: allowSimpleTableCell,
          ).catchError((Object _) => onBlocked()),
        );
        return KeyEventResult.handled;
      },
    ),
  af.CommandShortcutEvent(
    key: 'dailynotes visible text highlight',
    command: 'ctrl+shift+h',
    macOSCommand: 'cmd+shift+h',
    getDescription: null,
    handler: (editor) {
      final selection = editor.selection;
      if (selection == null) return KeyEventResult.ignored;
      if (selection.isCollapsed) return KeyEventResult.handled;
      final spans = visibleDocumentTextSpans(
        editor,
        selection,
        folds: folds,
        allowSimpleTableCell: allowSimpleTableCell,
      );
      if (!editor.editable || spans == null) {
        onBlocked();
        return KeyEventResult.handled;
      }
      var seen = false;
      var highlighted = true;
      for (final span in spans) {
        for (final operation in span.node.delta!.slice(span.start, span.end)) {
          if (operation is! af.TextInsert || operation.text.isEmpty) continue;
          seen = true;
          if (operation.attributes?[af.AppFlowyRichTextKeys.backgroundColor] ==
              null) {
            highlighted = false;
          }
        }
      }
      if (!seen) return KeyEventResult.handled;
      unawaited(
        formatVisibleDocumentText(
          editor,
          selection,
          {
            af.AppFlowyRichTextKeys.backgroundColor: highlighted
                ? null
                : '0x60ffce00',
          },
          folds: folds,
          allowSimpleTableCell: allowSimpleTableCell,
        ).catchError((Object _) => onBlocked()),
      );
      return KeyEventResult.handled;
    },
  ),
];
