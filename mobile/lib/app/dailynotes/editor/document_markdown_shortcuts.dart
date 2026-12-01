import 'package:appflowy_editor/appflowy_editor.dart' as af;

import 'document_text_safety.dart';

/// Protect the structural Markdown conversions that replace the source node.
/// The upstream handlers can drop its metadata, promote children to siblings,
/// or delete the subtree. Let the keyboard insert a literal character when a
/// conversion cannot preserve that information.
List<af.CharacterShortcutEvent> safeDocumentCharacterShortcuts(
  Iterable<af.CharacterShortcutEvent> shortcuts,
) {
  final blockConversions = <af.CharacterShortcutEvent>[
    af.formatAsteriskToBulletedList,
    af.formatMinusToBulletedList,
    af.formatNumberToNumberedList,
    af.formatDoubleQuoteToQuote,
    af.formatSignToHeading,
    af.formatEmptyBracketsToUncheckedBox,
    af.formatHyphenEmptyBracketsToUncheckedBox,
    af.formatFilledBracketsToCheckedBox,
    af.formatHyphenFilledBracketsToCheckedBox,
  ];
  final dividers = <af.CharacterShortcutEvent>[
    af.convertMinusesToDivider,
    af.convertStarsToDivider,
    af.convertUnderscoreToDivider,
  ];

  return [
    for (final shortcut in shortcuts)
      if (blockConversions.any((event) => identical(event, shortcut)) ||
          dividers.any((event) => identical(event, shortcut)))
        _protectConversion(
          shortcut,
          divider: dividers.any((event) => identical(event, shortcut)),
        )
      else if (identical(shortcut, af.formatDoubleHyphenEmDash))
        _protectDividerFallback(shortcut)
      else
        shortcut,
  ];
}

af.CharacterShortcutEvent _protectConversion(
  af.CharacterShortcutEvent shortcut, {
  required bool divider,
}) {
  Future<bool> execute(af.EditorState editor, [String? character]) async {
    final selection = editor.selection;
    if (selection == null || !selection.isCollapsed) return false;
    // Every supported marker except a numbered list is at most six code
    // units long. Avoid repeatedly scanning the whole paragraph for ordinary
    // spaces and divider characters in long documents.
    final offset = selection.start.offset;
    if ((divider && offset > 2) ||
        (!divider &&
            !identical(shortcut, af.formatNumberToNumberedList) &&
            offset > 6)) {
      return false;
    }
    if (_canConvert(editor, divider: divider)) {
      return character == null
          ? shortcut.execute(editor)
          : shortcut.executeWithCharacter(editor, character);
    }
    if (!divider &&
        _canConvert(editor, divider: false, allowKnownMetadata: true)) {
      return _convertKeepingMetadata(editor, shortcut);
    }
    return false;
  }

  return af.CharacterShortcutEvent(
    key: shortcut.key,
    character: shortcut.character,
    regExp: shortcut.regExp,
    handler: execute,
    handlerWithCharacter: shortcut.handlerWithCharacter == null
        ? null
        : (editor, character) => execute(editor, character),
  );
}

// Once a divider conversion was rejected, the following upstream shortcut
// would otherwise turn the last two dashes into an em dash instead of typing
// the third dash. Keep ordinary double-dash replacement everywhere else.
af.CharacterShortcutEvent _protectDividerFallback(
  af.CharacterShortcutEvent shortcut,
) => af.CharacterShortcutEvent(
  key: shortcut.key,
  character: shortcut.character,
  regExp: shortcut.regExp,
  handler: (editor) async {
    final selection = editor.selection;
    if (selection == null ||
        !selection.isCollapsed ||
        selection.start.offset > 2) {
      return shortcut.execute(editor);
    }
    try {
      final node = editor.document.nodeAtPath(selection.start.path);
      if (node?.delta?.toPlainText() == '--' &&
          !_canConvert(editor, divider: true)) {
        return false;
      }
    } catch (_) {
      return false;
    }
    return shortcut.execute(editor);
  },
);

bool _canConvert(
  af.EditorState editor, {
  required bool divider,
  bool allowKnownMetadata = false,
}) {
  if (editor.isDisposed || !editor.editable) return false;
  final selection = editor.selection;
  if (selection == null ||
      !selection.isCollapsed ||
      editor.selectionType == af.SelectionType.block) {
    return false;
  }
  try {
    final node = editor.document.nodeAtPath(selection.start.path);
    if (node == null ||
        node.type != af.ParagraphBlockKeys.type ||
        node.children.isNotEmpty ||
        node.attributes.keys.any(
          (key) =>
              key != af.blockComponentDelta &&
              (!allowKnownMetadata ||
                  !const {
                    af.blockComponentAlign,
                    af.blockComponentBackgroundColor,
                    af.blockComponentTextDirection,
                  }.contains(key)),
        )) {
      return false;
    }
    final delta = node.delta;
    final offset = selection.start.offset;
    if (delta == null ||
        !isSafeDocumentTextRange(node, 0, delta.length) ||
        !isSafeDocumentTextRange(node, offset, offset)) {
      return false;
    }
    if (divider &&
        (offset != delta.length ||
            delta.any(
              (operation) => operation.attributes?.isNotEmpty ?? false,
            ))) {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// The upstream conversion recreates the node without paragraph metadata.
/// For the common shared block attributes, make the same single transaction
/// while carrying those attributes to the new text block.
Future<bool> _convertKeepingMetadata(
  af.EditorState editor,
  af.CharacterShortcutEvent shortcut,
) async {
  final selection = editor.selection!;
  final node = editor.document.nodeAtPath(selection.start.path)!;
  final delta = node.delta!;
  final prefix = delta.toPlainText().substring(0, selection.start.offset);
  String? type;
  final extra = <String, dynamic>{};

  if ((identical(shortcut, af.formatAsteriskToBulletedList) && prefix == '*') ||
      (identical(shortcut, af.formatMinusToBulletedList) && prefix == '-')) {
    type = af.BulletedListBlockKeys.type;
  } else if (identical(shortcut, af.formatNumberToNumberedList)) {
    final match = RegExp(r'^(\d+)\.$').firstMatch(prefix);
    if (match != null) {
      final number = int.tryParse(match.group(1)!);
      var previous = node.previous;
      var count = 0;
      int? startNumber;
      while (previous != null &&
          previous.type == af.NumberedListBlockKeys.type) {
        final stored = previous.attributes[af.NumberedListBlockKeys.number];
        if (stored != null && stored is! int) return false;
        startNumber = stored as int?;
        count++;
        previous = previous.previous;
      }
      if (startNumber != null &&
          (number == null || number != startNumber + count)) {
        return false;
      }
      type = af.NumberedListBlockKeys.type;
      extra[af.NumberedListBlockKeys.number] = number;
    }
  } else if (identical(shortcut, af.formatDoubleQuoteToQuote) &&
      (prefix == '"' || prefix == '“')) {
    type = af.QuoteBlockKeys.type;
  } else if (identical(shortcut, af.formatSignToHeading) &&
      RegExp(r'^#{1,6}$').hasMatch(prefix)) {
    type = af.HeadingBlockKeys.type;
    extra[af.HeadingBlockKeys.level] = prefix.length;
  } else if ((identical(shortcut, af.formatEmptyBracketsToUncheckedBox) &&
          prefix == '[]') ||
      (identical(shortcut, af.formatHyphenEmptyBracketsToUncheckedBox) &&
          prefix == '-[]')) {
    type = af.TodoListBlockKeys.type;
    extra[af.TodoListBlockKeys.checked] = false;
  } else if ((identical(shortcut, af.formatFilledBracketsToCheckedBox) &&
          prefix == '[x]') ||
      (identical(shortcut, af.formatHyphenFilledBracketsToCheckedBox) &&
          prefix == '-[x]')) {
    type = af.TodoListBlockKeys.type;
    extra[af.TodoListBlockKeys.checked] = true;
  }
  if (type == null) return false;

  final replacement = node.copyWith(
    type: type,
    attributes: {
      ...node.attributes,
      ...extra,
      af.blockComponentDelta: delta
          .compose(af.Delta()..delete(prefix.length))
          .toJson(),
    },
  );
  final transaction = editor.transaction
    ..insertNode(node.path, replacement)
    ..deleteNode(node)
    ..afterSelection = af.Selection.collapsed(
      af.Position(path: node.path, offset: 0),
    );
  await editor.apply(transaction);
  return true;
}
