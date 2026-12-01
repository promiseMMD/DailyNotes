import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter/services.dart';
import 'package:mui/mui.dart';

import 'document_text_safety.dart';

/// Convert a text block to a paragraph at its start without discarding shared
/// or unknown block attributes. Recognized type-specific values have no
/// meaning on a paragraph; unrecognized values and child data stay intact.
final documentSafeConvertToParagraph = af.CommandShortcutEvent(
  key: 'dailynotes preserve block data when converting to paragraph',
  command: 'backspace',
  getDescription: null,
  handler: (editor) {
    final selection = editor.selection;
    if (editor.isDisposed ||
        !editor.editable ||
        editor.selectionType == af.SelectionType.block ||
        selection == null ||
        !selection.isCollapsed ||
        selection.start.offset != 0) {
      return KeyEventResult.ignored;
    }
    final node = editor.document.nodeAtPath(selection.start.path);
    if (node == null ||
        !const {
          af.HeadingBlockKeys.type,
          af.QuoteBlockKeys.type,
          af.BulletedListBlockKeys.type,
          af.NumberedListBlockKeys.type,
          af.TodoListBlockKeys.type,
        }.contains(node.type)) {
      return KeyEventResult.ignored;
    }
    af.Delta? delta;
    try {
      delta = node.delta;
    } catch (_) {
      return KeyEventResult.handled;
    }
    if (delta == null || !isSafeDocumentTextRange(node, 0, delta.length)) {
      // Never fall through to the SDK's lossy replacement for invalid data.
      return KeyEventResult.handled;
    }
    final attributes = node.attributes;
    switch (node.type) {
      case af.HeadingBlockKeys.type:
        final level = attributes[af.HeadingBlockKeys.level];
        if (level == null || (level is int && level >= 1 && level <= 6)) {
          attributes.remove(af.HeadingBlockKeys.level);
        }
      case af.TodoListBlockKeys.type:
        final checked = attributes[af.TodoListBlockKeys.checked];
        if (checked == null || checked is bool) {
          attributes.remove(af.TodoListBlockKeys.checked);
        }
      case af.NumberedListBlockKeys.type:
        final number = attributes[af.NumberedListBlockKeys.number];
        if (number == null || number is int) {
          attributes.remove(af.NumberedListBlockKeys.number);
        }
    }
    final replacement = node.copyWith(
      type: af.ParagraphBlockKeys.type,
      attributes: attributes,
    );
    final transaction = editor.transaction
      ..insertNode(node.path, replacement)
      ..deleteNode(node)
      ..afterSelection = selection;
    unawaited(editor.apply(transaction));
    return KeyEventResult.handled;
  },
);

/// Empty top-level lists call the SDK's paragraph conversion directly on Enter,
/// so route that one case through the same protected command as Backspace.
List<af.CharacterShortcutEvent> safeDocumentListNewlineShortcuts(
  Iterable<af.CharacterShortcutEvent> shortcuts,
) => [
  for (final shortcut in shortcuts)
    if (identical(shortcut, af.insertNewLineAfterBulletedList) ||
        identical(shortcut, af.insertNewLineAfterNumberedList) ||
        identical(shortcut, af.insertNewLineAfterTodoList))
      _protectEmptyListNewline(shortcut)
    else
      shortcut,
];

af.CharacterShortcutEvent _protectEmptyListNewline(
  af.CharacterShortcutEvent shortcut,
) => af.CharacterShortcutEvent(
  key: shortcut.key,
  character: shortcut.character,
  regExp: shortcut.regExp,
  handler: (editor) async {
    if (HardwareKeyboard.instance.isShiftPressed ||
        editor.isDisposed ||
        !editor.editable) {
      return shortcut.execute(editor);
    }
    final selection = editor.selection;
    if (selection != null &&
        selection.isCollapsed &&
        selection.start.offset == 0 &&
        selection.start.path.length == 1) {
      final node = editor.document.nodeAtPath(selection.start.path);
      final matches =
          (identical(shortcut, af.insertNewLineAfterBulletedList) &&
              node?.type == af.BulletedListBlockKeys.type) ||
          (identical(shortcut, af.insertNewLineAfterNumberedList) &&
              node?.type == af.NumberedListBlockKeys.type) ||
          (identical(shortcut, af.insertNewLineAfterTodoList) &&
              node?.type == af.TodoListBlockKeys.type);
      if (matches) {
        try {
          if (node?.delta?.isEmpty == true) {
            return documentSafeConvertToParagraph.execute(editor) !=
                KeyEventResult.ignored;
          }
        } catch (_) {
          // The SDK's following newline handlers cannot safely decode it.
          return true;
        }
      }
    }
    return shortcut.execute(editor);
  },
);
