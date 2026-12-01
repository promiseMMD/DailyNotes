import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:mui/mui.dart';

import 'document_toggle_block.dart';
import 'document_toggle_model.dart';

/// Protects hidden toggle content when the editor's generic merge/delete
/// commands cannot safely distinguish it from visible selected content.
class DocumentToggleEditGuard extends af.AppFlowyKeyboardServiceInterceptor {
  DocumentToggleEditGuard({required this.folds, required this.onBlocked});

  final DocumentToggleController folds;
  final VoidCallback onBlocked;

  bool _crossesToggle(af.EditorState editor) {
    final selection = editor.selection;
    if (editor.isDisposed ||
        !editor.editable ||
        selection == null ||
        selection.isSingle ||
        editor.selectionType == af.SelectionType.block) {
      return false;
    }
    try {
      for (final node in editor.getNodesInSelection(selection)) {
        af.Node? current = node;
        while (current != null) {
          if (current.type == DocumentToggleKeys.type) return true;
          current = current.parent;
        }
      }
      return false;
    } catch (_) {
      // An invalid multi-block range must not fall through to a deletion.
      return true;
    }
  }

  bool _folded(af.Node node) =>
      node.type == DocumentToggleKeys.type &&
      node.children.isNotEmpty &&
      folds.isCollapsed(node);

  bool _insideFolded(af.Node node) {
    var ancestor = node.parent;
    while (ancestor != null) {
      if (_folded(ancestor)) return true;
      ancestor = ancestor.parent;
    }
    return false;
  }

  bool _backwardHitsHidden(af.EditorState editor) {
    final selection = editor.selection;
    if (selection == null ||
        !selection.isCollapsed ||
        selection.start.offset != 0) {
      return false;
    }
    final node = editor.document.nodeAtPath(selection.start.path);
    if (node == null || node.delta == null) return false;
    if (_folded(node)) return true;
    // The SDK first outdents a last, empty-child node; that does not merge it
    // with the preceding hidden descendant.
    if (node.next == null &&
        node.children.isEmpty &&
        node.parent?.parent != null &&
        node.parent?.delta != null) {
      return false;
    }
    final previous = node.previousNodeWhere(
      (candidate) => candidate.delta != null,
    );
    return previous != null && _insideFolded(previous);
  }

  bool _forwardHitsHidden(af.EditorState editor) {
    final selection = editor.selection;
    if (selection == null || !selection.isCollapsed) return false;
    final node = editor.document.nodeAtPath(selection.start.path);
    final delta = node?.delta;
    if (node == null ||
        delta == null ||
        selection.start.offset != delta.length) {
      return false;
    }
    if (_folded(node)) return true;
    final next = node.findDownward((candidate) => candidate.delta != null);
    return next != null && (_folded(next) || _insideFolded(next));
  }

  bool _wouldReject(
    af.EditorState editor, {
    bool backward = false,
    bool forward = false,
  }) {
    if (editor.isDisposed || !editor.editable) return false;
    return _crossesToggle(editor) ||
        (backward && _backwardHitsHidden(editor)) ||
        (forward && _forwardHitsHidden(editor));
  }

  bool _reject(
    af.EditorState editor, {
    bool backward = false,
    bool forward = false,
  }) {
    final blocked = _wouldReject(editor, backward: backward, forward: forward);
    if (blocked) onBlocked();
    return blocked;
  }

  bool _isProtectedBackspace(
    TextEditingDeltaDeletion deletion,
    af.EditorState editor,
  ) {
    final boundary =
        deletion.deletedRange.isCollapsed && !deletion.composing.isValid;
    final selection = editor.selection;
    final node = selection == null
        ? null
        : editor.document.nodeAtPath(selection.start.path);
    final headingShortcut =
        selection?.isCollapsed == true &&
        selection?.start.offset == 0 &&
        node?.type == DocumentToggleKeys.type &&
        node?.attributes[DocumentToggleKeys.level] is int;
    return boundary && !headingShortcut;
  }

  @override
  bool shouldRejectNonDeltaInput(
    TextEditingDelta delta,
    af.EditorState editorState,
  ) {
    if (delta is TextEditingDeltaInsertion ||
        delta is TextEditingDeltaReplacement) {
      return _wouldReject(editorState);
    }
    if (delta is TextEditingDeltaDeletion) {
      return _wouldReject(
        editorState,
        backward: _isProtectedBackspace(delta, editorState),
      );
    }
    return false;
  }

  @override
  void didRejectNonDeltaInput(af.EditorState editorState) => onBlocked();

  List<af.CommandShortcutEvent> shortcuts() => [
    af.CommandShortcutEvent(
      key: 'dailynotes protect toggle backspace',
      command: 'backspace, shift+backspace, ctrl+backspace',
      macOSCommand: 'backspace, shift+backspace, alt+backspace',
      getDescription: null,
      handler: (editor) => _reject(editor, backward: true)
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
    ),
    af.CommandShortcutEvent(
      key: 'dailynotes protect toggle delete',
      command: 'delete, shift+delete, ctrl+delete',
      macOSCommand: 'delete, shift+delete, alt+delete',
      getDescription: null,
      handler: (editor) => _reject(editor, forward: true)
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
    ),
    af.CommandShortcutEvent(
      key: 'dailynotes protect toggle clipboard selection',
      command: 'ctrl+x, ctrl+v, ctrl+shift+v',
      macOSCommand: 'cmd+x, cmd+v, cmd+shift+v',
      getDescription: null,
      handler: (editor) =>
          _reject(editor) ? KeyEventResult.handled : KeyEventResult.ignored,
    ),
  ];

  @override
  Future<bool> interceptInsert(
    TextEditingDeltaInsertion insertion,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState);

  @override
  Future<bool> interceptDelete(
    TextEditingDeltaDeletion deletion,
    af.EditorState editorState,
  ) async {
    // Non-collapsed ranges and composing updates are handled as ordinary
    // in-block text deletion by the SDK. A collapsed range instead invokes
    // its backspace shortcut chain at the current block boundary.
    // Preserve the earlier shortcut that removes only a toggle heading level.
    return _reject(
      editorState,
      backward: _isProtectedBackspace(deletion, editorState),
    );
  }

  @override
  Future<bool> interceptReplace(
    TextEditingDeltaReplacement replacement,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState);
}
