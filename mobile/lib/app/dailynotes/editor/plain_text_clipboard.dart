import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;

import 'document_text_safety.dart';
import 'document_toggle_model.dart';

/// Result of an editor operation, not a claim that the document was saved.
enum PlainTextClipboardResult {
  applied,
  stale,
  unsupportedSelection,
  unsupportedFormatting,
  unsupportedText,
  emptyClipboard,
  clipboardFailed,
  commitUncertain,
}

/// Guarded clipboard operations for a single selected text block.
///
/// The caller must only permit mutation while its page, focus, lock and IME
/// state are safe. Its [canApply] and [contextRevision] checks must detect
/// changes even when a context later returns to its original state. The
/// isolated preview may exercise this with conservative observed input checks,
/// but undelivered platform input cannot yet be ruled out, so it must not be
/// enabled for persistent documents.
class PlainTextClipboardEditor {
  const PlainTextClipboardEditor({
    required this.readText,
    required this.writeText,
    this.timeout = const Duration(seconds: 10),
  });

  final Future<String?> Function() readText;
  final Future<void> Function(String text) writeText;
  final Duration timeout;

  Future<PlainTextClipboardResult> cut({
    required af.EditorState editor,
    required af.Selection selection,
    required bool Function() canApply,
    required int Function() contextRevision,
  }) async {
    if (editor.selectionType == af.SelectionType.block) {
      return PlainTextClipboardResult.unsupportedSelection;
    }
    final guard = _ClipboardGuard.open(
      editor: editor,
      selection: selection,
      canApply: canApply,
      contextRevision: contextRevision,
    );
    if (guard == null) return PlainTextClipboardResult.stale;
    try {
      final selected = guard.selection.normalized;
      if (!selected.isSingle || selected.isCollapsed || !guard.isTextNode) {
        return PlainTextClipboardResult.unsupportedSelection;
      }
      final delta = guard.node.delta!;
      final selectedDelta = delta.slice(
        selected.start.offset,
        selected.end.offset,
      );
      // The existing system clipboard integration writes plain text only.
      // Do not delete formatting that cannot be faithfully copied.
      if (selectedDelta.any(
        (operation) =>
            operation is! af.TextInsert ||
            (operation.attributes?.isNotEmpty ?? false),
      )) {
        return PlainTextClipboardResult.unsupportedFormatting;
      }
      final text = selectedDelta.toPlainText();
      if (text.isEmpty) return PlainTextClipboardResult.unsupportedSelection;
      try {
        await writeText(text).timeout(timeout);
      } catch (_) {
        return PlainTextClipboardResult.clipboardFailed;
      }
      if (!guard.valid) return PlainTextClipboardResult.stale;
      final transaction = editor.transaction
        ..deleteText(guard.node, selected.start.offset, selected.length);
      return await _apply(editor, transaction);
    } finally {
      await guard.dispose();
    }
  }

  Future<PlainTextClipboardResult> paste({
    required af.EditorState editor,
    required af.Selection selection,
    required bool Function() canApply,
    required int Function() contextRevision,
  }) async {
    if (editor.selectionType == af.SelectionType.block) {
      return PlainTextClipboardResult.unsupportedSelection;
    }
    final guard = _ClipboardGuard.open(
      editor: editor,
      selection: selection,
      canApply: canApply,
      contextRevision: contextRevision,
    );
    if (guard == null) return PlainTextClipboardResult.stale;
    try {
      final selected = guard.selection.normalized;
      if (!selected.isSingle || !guard.isTextNode) {
        return PlainTextClipboardResult.unsupportedSelection;
      }
      String? text;
      try {
        text = await readText().timeout(timeout);
      } catch (_) {
        return PlainTextClipboardResult.clipboardFailed;
      }
      if (!guard.valid) return PlainTextClipboardResult.stale;
      if (text == null || text.isEmpty) {
        return PlainTextClipboardResult.emptyClipboard;
      }
      if (!isWellFormedDocumentText(text)) {
        return PlainTextClipboardResult.unsupportedText;
      }
      // Unicode paragraph separators require an explicit format adapter.
      if (RegExp(r'[\u2028\u2029]').hasMatch(text)) {
        return PlainTextClipboardResult.unsupportedText;
      }
      final lines = text
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n');
      final delta = guard.node.delta!;
      final attributes = <String, dynamic>{
        if (editor.sliceUpcomingAttributes)
          ...?delta.sliceAttributes(selected.start.offset),
        if (selected.isCollapsed) ...editor.toggledStyle,
      };
      final transaction = editor.transaction;
      if (lines.length == 1) {
        transaction.replaceText(
          guard.node,
          selected.start.offset,
          selected.length,
          lines.single,
          attributes: attributes,
        );
      } else {
        // Only split a plain leaf paragraph in a known-safe container. Keep
        // its parent and siblings intact, including inside a toggle.
        if (!_canSplitParagraph(editor, guard.node)) {
          return PlainTextClipboardResult.unsupportedText;
        }
        // Keep the original node and its prefix; move the unchanged suffix,
        // including its rich-text attributes, into the final new paragraph.
        final suffix = af.Delta.fromJson(
          delta.slice(selected.end.offset).toJson(),
        );
        final nodes = <af.Node>[];
        for (var index = 1; index < lines.length; index++) {
          final next = af.Delta()
            ..insert(lines[index], attributes: {...attributes});
          if (index == lines.length - 1) next.addAll(suffix);
          nodes.add(af.paragraphNode(delta: next));
        }
        transaction
          ..replaceText(
            guard.node,
            selected.start.offset,
            delta.length - selected.start.offset,
            lines.first,
            attributes: attributes,
          )
          ..insertNodes(guard.node.path.next, nodes);
        final endPath = List<int>.of(guard.node.path);
        endPath[endPath.length - 1] += nodes.length;
        transaction.afterSelection = af.Selection.collapsed(
          af.Position(path: endPath, offset: lines.last.length),
        );
      }
      return await _apply(editor, transaction);
    } finally {
      await guard.dispose();
    }
  }

  bool _canSplitParagraph(af.EditorState editor, af.Node node) {
    if (node.type != af.ParagraphBlockKeys.type ||
        node.children.isNotEmpty ||
        node.attributes.keys.any((key) => key != af.ParagraphBlockKeys.delta)) {
      return false;
    }
    var parent = node.parent;
    if (identical(parent, editor.document.root)) return true;
    if (parent?.type != DocumentToggleKeys.type) return false;
    const safeContainers = {
      DocumentToggleKeys.type,
      af.ParagraphBlockKeys.type,
      af.BulletedListBlockKeys.type,
      af.NumberedListBlockKeys.type,
      af.TodoListBlockKeys.type,
    };
    while (parent != null && !identical(parent, editor.document.root)) {
      if (!safeContainers.contains(parent.type)) return false;
      parent = parent.parent;
    }
    return identical(parent, editor.document.root);
  }

  Future<PlainTextClipboardResult> _apply(
    af.EditorState editor,
    af.Transaction transaction,
  ) async {
    try {
      // A clipboard operation should undo independently of earlier typing.
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      await editor.apply(transaction, skipHistoryDebounce: true);
      return PlainTextClipboardResult.applied;
    } catch (_) {
      // Applying a transaction is not a persistence receipt; if an exception
      // arrives after the write starts, do not claim the content is unchanged.
      return PlainTextClipboardResult.commitUncertain;
    }
  }
}

class _ClipboardGuard {
  _ClipboardGuard._({
    required this.editor,
    required this.selection,
    required this.node,
    required this.canApply,
    required this.contextRevision,
    required this.initialContextRevision,
    required this.initialMutationRevision,
  }) {
    editor.selectionNotifier.addListener(_selectionChanged);
    editor.editableNotifier.addListener(_editableChanged);
    _transactions = editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after) _changed = true;
    });
  }

  static _ClipboardGuard? open({
    required af.EditorState editor,
    required af.Selection selection,
    required bool Function() canApply,
    required int Function() contextRevision,
  }) {
    if (editor.isDisposed ||
        !editor.editable ||
        editor.selection != selection) {
      return null;
    }
    try {
      if (!canApply()) return null;
      final node = editor.document.nodeAtPath(selection.start.path);
      if (node == null) return null;
      final snapshot = af.Selection(
        start: af.Position(
          path: List.of(selection.start.path),
          offset: selection.start.offset,
        ),
        end: af.Position(
          path: List.of(selection.end.path),
          offset: selection.end.offset,
        ),
      );
      return _ClipboardGuard._(
        editor: editor,
        selection: snapshot,
        node: node,
        canApply: canApply,
        contextRevision: contextRevision,
        initialContextRevision: contextRevision(),
        initialMutationRevision: editor.mutationRevision,
      );
    } catch (_) {
      return null;
    }
  }

  final af.EditorState editor;
  final af.Selection selection;
  final af.Node node;
  final bool Function() canApply;
  final int Function() contextRevision;
  final int initialContextRevision;
  final int initialMutationRevision;
  late final StreamSubscription<dynamic> _transactions;
  bool _changed = false;

  bool get isTextNode {
    try {
      if (!selection.isSingle) return false;
      final selected = selection.normalized;
      return isSafeDocumentTextRange(
        node,
        selected.start.offset,
        selected.end.offset,
      );
    } catch (_) {
      return false;
    }
  }

  void _selectionChanged() {
    if (editor.selection != selection) _changed = true;
  }

  void _editableChanged() {
    if (!editor.editable) _changed = true;
  }

  bool get valid {
    try {
      if (_changed ||
          editor.isDisposed ||
          !editor.editable ||
          editor.selectionType == af.SelectionType.block ||
          editor.mutationRevision != initialMutationRevision ||
          editor.selection != selection ||
          !identical(editor.document.nodeAtPath(selection.start.path), node) ||
          !isTextNode) {
        return false;
      }
      return contextRevision() == initialContextRevision && canApply();
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    editor.selectionNotifier.removeListener(_selectionChanged);
    editor.editableNotifier.removeListener(_editableChanged);
    await _transactions.cancel();
  }
}
