import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:mui/mui.dart';

import 'document_simple_table.dart';

/// Conservative input protection for the unsaved table preview. It does not
/// establish the stronger IME and transaction guarantees needed for storage.
class DocumentSimpleTablePreviewGuard
    extends af.AppFlowyKeyboardServiceInterceptor {
  DocumentSimpleTablePreviewGuard({required this.onBlocked});

  final VoidCallback onBlocked;

  bool _inTable(af.Node? node) {
    var current = node;
    while (current != null) {
      if (current.type == DocumentSimpleTableKeys.type) return true;
      current = current.parent;
    }
    return false;
  }

  bool _touchesTable(af.EditorState editor, af.Selection selection) {
    try {
      final nodes = editor.getNodesInSelection(selection);
      return nodes.isEmpty || nodes.any(_inTable);
    } catch (_) {
      // Invalid cross-block selections must not reach an upstream mutation.
      return true;
    }
  }

  /// Character shortcuts can turn a cell paragraph into another block type.
  /// Let the input service insert the character literally inside a table while
  /// keeping the usual shortcuts available elsewhere in the preview document.
  af.CharacterShortcutEvent protectCharacterShortcut(
    af.CharacterShortcutEvent shortcut,
  ) {
    bool allowed(af.EditorState editor) {
      final selection = editor.selection;
      return selection == null || !_touchesTable(editor, selection);
    }

    return af.CharacterShortcutEvent(
      key: shortcut.key,
      character: shortcut.character,
      regExp: shortcut.regExp,
      handler: (editor) async =>
          allowed(editor) ? shortcut.execute(editor) : false,
      handlerWithCharacter: shortcut.handlerWithCharacter == null
          ? null
          : (editor, character) async => allowed(editor)
                ? shortcut.executeWithCharacter(editor, character)
                : false,
    );
  }

  bool _wouldReject(
    af.EditorState editor, {
    bool backward = false,
    bool forward = false,
    bool structural = false,
    String? inserted,
  }) {
    if (editor.isDisposed || !editor.editable) return false;
    final selection = editor.selection;
    if (selection == null) return false;
    final node = editor.document.nodeAtPath(selection.start.path);
    if (node == null) return true;
    final inside = _inTable(node);
    // The table and its row/cell containers have no text delta. A tap on a
    // border can select one of them; never pass text input to the SDK there.
    if (inside && node.delta == null) return true;
    if ((!selection.isSingle ||
            editor.selectionType == af.SelectionType.block) &&
        _touchesTable(editor, selection)) {
      return true;
    }
    if (inside &&
        (structural ||
            (inserted != null &&
                RegExp(r'[\r\n\u2028\u2029]').hasMatch(inserted)))) {
      return true;
    }
    if (!selection.isCollapsed) return false;
    if (backward && selection.start.offset == 0) {
      if (inside) return true;
      return _inTable(
        node.previousNodeWhere((candidate) => candidate.delta != null),
      );
    }
    if (forward && selection.start.offset == node.delta?.length) {
      if (inside) return true;
      return _inTable(
        node.findDownward((candidate) => candidate.delta != null),
      );
    }
    return false;
  }

  bool _reject(
    af.EditorState editor, {
    bool backward = false,
    bool forward = false,
    bool structural = false,
    String? inserted,
  }) {
    final rejected = _wouldReject(
      editor,
      backward: backward,
      forward: forward,
      structural: structural,
      inserted: inserted,
    );
    if (rejected) onBlocked();
    return rejected;
  }

  bool _backspace(TextEditingDeltaDeletion delta) =>
      delta.deletedRange.isCollapsed && !delta.composing.isValid;

  @override
  bool shouldRejectNonDeltaInput(
    TextEditingDelta delta,
    af.EditorState editorState,
  ) => switch (delta) {
    TextEditingDeltaInsertion() => _wouldReject(
      editorState,
      inserted: delta.textInserted,
    ),
    TextEditingDeltaReplacement() => _wouldReject(
      editorState,
      inserted: delta.replacementText,
    ),
    TextEditingDeltaDeletion() => _wouldReject(
      editorState,
      backward: _backspace(delta),
    ),
    _ => false,
  };

  @override
  void didRejectNonDeltaInput(af.EditorState editorState) => onBlocked();

  @override
  Future<bool> interceptInsert(
    TextEditingDeltaInsertion insertion,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState, inserted: insertion.textInserted);

  @override
  Future<bool> interceptReplace(
    TextEditingDeltaReplacement replacement,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState, inserted: replacement.replacementText);

  @override
  Future<bool> interceptDelete(
    TextEditingDeltaDeletion deletion,
    af.EditorState editorState,
  ) async => _reject(editorState, backward: _backspace(deletion));

  @override
  Future<bool> interceptPerformAction(
    TextInputAction action,
    af.EditorState editorState,
  ) async =>
      action == TextInputAction.newline &&
      _reject(editorState, structural: true);

  List<af.CommandShortcutEvent> shortcuts() => [
    for (final (name, command, macOSCommand, backward, forward, structural)
        in <(String, String, String, bool, bool, bool)>[
          (
            'backspace',
            'backspace, shift+backspace, ctrl+backspace',
            'backspace, shift+backspace, alt+backspace',
            true,
            false,
            false,
          ),
          (
            'delete',
            'delete, shift+delete, ctrl+delete',
            'delete, shift+delete, alt+delete',
            false,
            true,
            false,
          ),
          (
            'clipboard',
            'ctrl+x, ctrl+v, ctrl+shift+v',
            'cmd+x, cmd+v, cmd+shift+v',
            false,
            false,
            true,
          ),
          (
            'structure',
            'enter, shift+enter, tab, shift+tab',
            'enter, shift+enter, tab, shift+tab',
            false,
            false,
            true,
          ),
        ])
      af.CommandShortcutEvent(
        key: 'dailynotes preview table $name',
        command: command,
        macOSCommand: macOSCommand,
        getDescription: null,
        handler: (editor) =>
            _reject(
              editor,
              backward: backward,
              forward: forward,
              structural: structural,
            )
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
      ),
  ];
}
