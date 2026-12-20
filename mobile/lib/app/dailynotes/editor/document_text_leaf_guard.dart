import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:mui/mui.dart';

import 'document_callout_model.dart';
import 'document_code_model.dart';
import 'document_equation_model.dart';
import 'document_text_safety.dart';

bool _isProtectedLeaf(af.Node? node) =>
    node?.type == DocumentEquation.type ||
    node?.type == DocumentCodeKeys.type ||
    node?.type == DocumentCalloutKeys.type;

/// Equations are atomic. Code and callouts have one field. Never merge their
/// boundaries or run a structural shortcut that drops their block metadata.
class DocumentTextLeafGuard extends af.AppFlowyKeyboardServiceInterceptor {
  DocumentTextLeafGuard({required this.onBlocked});

  final VoidCallback onBlocked;

  bool _touchesLeaf(af.EditorState editor, af.Selection selection) {
    try {
      final nodes = editor.getNodesInSelection(selection);
      return nodes.isEmpty || nodes.any(_isProtectedLeaf);
    } catch (_) {
      return true;
    }
  }

  af.CharacterShortcutEvent protectCharacterShortcut(
    af.CharacterShortcutEvent shortcut,
  ) {
    bool allowed(af.EditorState editor) {
      final selection = editor.selection;
      return selection == null || !_touchesLeaf(editor, selection);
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
  }) {
    if (editor.isDisposed || !editor.editable) return false;
    final selection = editor.selection;
    if (selection == null) return false;
    final node = editor.document.nodeAtPath(selection.start.path);
    if (node == null) return true;
    final protected = _isProtectedLeaf(node);
    if ((!selection.isSingle ||
            editor.selectionType == af.SelectionType.block) &&
        _touchesLeaf(editor, selection)) {
      return true;
    }
    if (protected &&
        (node.delta == null || node.children.isNotEmpty || structural)) {
      return true;
    }
    if (!selection.isCollapsed) return false;
    if (backward && selection.start.offset == 0) {
      return protected ||
          _isProtectedLeaf(
            node.previousNodeWhere(
              (candidate) =>
                  candidate.delta != null ||
                  candidate.type == DocumentEquation.type,
            ),
          );
    }
    if (forward && selection.start.offset == node.delta?.length) {
      return protected ||
          _isProtectedLeaf(
            node.findDownward(
              (candidate) =>
                  candidate.delta != null ||
                  candidate.type == DocumentEquation.type,
            ),
          );
    }
    return false;
  }

  bool _reject(
    af.EditorState editor, {
    bool backward = false,
    bool forward = false,
    bool structural = false,
  }) {
    final blocked = _wouldReject(
      editor,
      backward: backward,
      forward: forward,
      structural: structural,
    );
    if (blocked) onBlocked();
    return blocked;
  }

  bool _backspace(TextEditingDeltaDeletion delta) =>
      delta.deletedRange.isCollapsed && !delta.composing.isValid;

  bool _canRemoveEmptyLeaf(af.EditorState editor) {
    if (editor.isDisposed ||
        !editor.editable ||
        editor.selectionType == af.SelectionType.block) {
      return false;
    }
    final selection = editor.selection;
    if (selection == null ||
        !selection.isCollapsed ||
        selection.start.offset != 0) {
      return false;
    }
    final node = editor.document.nodeAtPath(selection.start.path);
    return node != null &&
        _isProtectedLeaf(node) &&
        node.parent != null &&
        node.children.isEmpty &&
        node.delta?.isEmpty == true &&
        (node.type == DocumentCalloutKeys.type
            ? isSupportedCalloutData(node.attributes)
            : node.attributes.keys.every(
                (key) =>
                    key == DocumentCodeKeys.delta ||
                    key == DocumentCodeKeys.language,
              )) &&
        isSafeDocumentTextRange(node, 0, 0);
  }

  Future<void> _removeEmptyLeaf(af.EditorState editor) async {
    if (!_canRemoveEmptyLeaf(editor)) return;
    final path = List<int>.of(editor.selection!.start.path);
    final node = editor.document.nodeAtPath(path)!;
    final transaction = editor.transaction
      ..insertNode(path, af.paragraphNode())
      ..deleteNode(node)
      ..afterSelection = af.Selection.collapsed(af.Position(path: path));
    if (editor.undoManager.undoStack.isNonEmpty) {
      editor.undoManager.undoStack.last.seal();
    }
    try {
      await editor.apply(transaction, skipHistoryDebounce: true);
    } catch (_) {
      onBlocked();
    }
  }

  @override
  bool shouldRejectNonDeltaInput(
    TextEditingDelta delta,
    af.EditorState editorState,
  ) => switch (delta) {
    TextEditingDeltaInsertion() ||
    TextEditingDeltaReplacement() => _wouldReject(editorState),
    TextEditingDeltaDeletion() =>
      _backspace(delta) && _canRemoveEmptyLeaf(editorState)
          ? false
          : _wouldReject(editorState, backward: _backspace(delta)),
    _ => false,
  };

  @override
  void didRejectNonDeltaInput(af.EditorState editorState) => onBlocked();

  @override
  Future<bool> interceptInsert(
    TextEditingDeltaInsertion insertion,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState);

  @override
  Future<bool> interceptReplace(
    TextEditingDeltaReplacement replacement,
    af.EditorState editorState,
    List<af.CharacterShortcutEvent> characterShortcutEvents,
  ) async => _reject(editorState);

  @override
  Future<bool> interceptDelete(
    TextEditingDeltaDeletion deletion,
    af.EditorState editorState,
  ) async {
    if (_backspace(deletion) && _canRemoveEmptyLeaf(editorState)) {
      await _removeEmptyLeaf(editorState);
      return true;
    }
    return _reject(editorState, backward: _backspace(deletion));
  }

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
            'shift+enter, tab, shift+tab',
            'shift+enter, tab, shift+tab',
            false,
            false,
            true,
          ),
          (
            'heading conversion',
            'ctrl+shift+t, ctrl+shift+g, ctrl+shift+j, ctrl+shift+b',
            'cmd+shift+t, cmd+shift+g, cmd+shift+j, cmd+shift+b',
            false,
            false,
            true,
          ),
        ])
      af.CommandShortcutEvent(
        key: 'dailynotes text leaf $name',
        command: command,
        macOSCommand: macOSCommand,
        getDescription: null,
        handler: (editor) {
          if (backward && _canRemoveEmptyLeaf(editor)) {
            if (!(editor.service.keyboardService?.isInputSettled ?? true)) {
              onBlocked();
              return KeyEventResult.handled;
            }
            unawaited(_removeEmptyLeaf(editor));
            return KeyEventResult.handled;
          }
          return _reject(
                editor,
                backward: backward,
                forward: forward,
                structural: structural,
              )
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        },
      ),
  ];
}

/// Keep newlines inside the leaf. Only code inherits the preceding indent.
final documentTextLeafEnter = af.CharacterShortcutEvent(
  key: 'dailynotes text leaf enter',
  character: '\n',
  handler: (editor) async {
    final selection = editor.selection;
    if (selection == null || !selection.isSingle) return false;
    final selected = selection.normalized;
    final node = editor.document.nodeAtPath(selected.start.path);
    if (node == null || !_isProtectedLeaf(node)) return false;
    if (editor.isDisposed ||
        !editor.editable ||
        editor.selectionType == af.SelectionType.block ||
        node.delta == null ||
        !isSafeDocumentTextRange(
          node,
          selected.start.offset,
          selected.end.offset,
        )) {
      return true;
    }
    final offset = selected.start.offset;
    var replacement = '\n';
    if (node.type == DocumentCodeKeys.type) {
      final text = node.delta!.toPlainText();
      final lineStart = offset == 0
          ? 0
          : text.lastIndexOf('\n', offset - 1) + 1;
      final nextNewline = text.indexOf('\n', offset);
      final line = text.substring(
        lineStart,
        nextNewline < 0 ? text.length : nextNewline,
      );
      final spaces = RegExp(r'^[ \t]*').firstMatch(line)!.group(0)!.length;
      replacement = '\n${' ' * spaces}';
    }
    final transaction = editor.transaction
      ..replaceText(
        node,
        offset,
        selected.end.offset - offset,
        replacement,
        attributes: {},
      )
      ..afterSelection = af.Selection.collapsed(
        af.Position(path: node.path, offset: offset + replacement.length),
      );
    await editor.apply(transaction, skipHistoryDebounce: true);
    return true;
  },
);
