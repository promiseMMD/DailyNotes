import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor/src/editor/editor_component/service/ime/delta_input_on_floating_cursor_update.dart';
import 'package:appflowy_editor/src/editor/util/platform_extension.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'ime/delta_input_impl.dart';

// handle software keyboard and hardware keyboard
class KeyboardServiceWidget extends StatefulWidget {
  const KeyboardServiceWidget({
    super.key,
    this.commandShortcutEvents = const [],
    this.characterShortcutEvents = const [],
    this.focusNode,
    this.contentInsertionConfiguration,
    required this.child,
  });

  final ContentInsertionConfiguration? contentInsertionConfiguration;
  final FocusNode? focusNode;
  final List<CommandShortcutEvent> commandShortcutEvents;
  final List<CharacterShortcutEvent> characterShortcutEvents;
  final Widget child;

  @override
  State<KeyboardServiceWidget> createState() => KeyboardServiceWidgetState();
}

@visibleForTesting
class KeyboardServiceWidgetState extends State<KeyboardServiceWidget>
    implements AppFlowyKeyboardService {
  late final SelectionGestureInterceptor interceptor;
  late final EditorState editorState;
  late final TextInputService textInputService;
  late final FocusNode focusNode;

  @override
  bool get isInputSettled => textInputService.isInputSettled;

  @override
  int get inputRevision => textInputService.inputRevision;

  final List<AppFlowyKeyboardServiceInterceptor> interceptors = [];

  // previous selection
  Selection? previousSelection;

  // use for IME only
  bool enableIMEShortcuts = true;

  // use for hardware keyboard only
  bool enableKeyboardShortcuts = true;

  @override
  void initState() {
    super.initState();

    editorState = Provider.of<EditorState>(context, listen: false);
    editorState.selectionNotifier.addListener(_onSelectionChanged);

    interceptor = SelectionGestureInterceptor(
      key: 'keyboard',
      canTap: (details) {
        enableIMEShortcuts = true;
        focusNode.requestFocus();
        textInputService.close();
        return true;
      },
    );
    editorState.service.selectionService
        .registerGestureInterceptor(interceptor);

    textInputService = buildTextInputService();
    editorState.editableNotifier.addListener(_onEditableChanged);

    focusNode = widget.focusNode ?? FocusNode(debugLabel: 'keyboard service');
    focusNode.addListener(_onFocusChanged);

    keepEditorFocusNotifier.addListener(_onKeepEditorFocusChanged);
  }

  @override
  void dispose() {
    editorState.selectionNotifier.removeListener(_onSelectionChanged);
    editorState.editableNotifier.removeListener(_onEditableChanged);
    editorState.service.selectionService.unregisterGestureInterceptor(
      'keyboard',
    );
    focusNode.removeListener(_onFocusChanged);
    if (widget.focusNode == null) {
      focusNode.dispose();
    }
    keepEditorFocusNotifier.removeListener(_onKeepEditorFocusChanged);
    super.dispose();
  }

  @override
  void disable({
    bool showCursor = false,
    UnfocusDisposition disposition = UnfocusDisposition.previouslyFocusedChild,
  }) {
    focusNode.unfocus(disposition: disposition);
  }

  @override
  void enable() {
    focusNode.requestFocus();
  }

  @override
  void enableShortcuts() {
    enableKeyboardShortcuts = true;
  }

  @override
  void disableShortcuts() {
    enableKeyboardShortcuts = false;
  }

  // Used in mobile only
  @override
  void closeKeyboard() {
    textInputService.close();
  }

  // Used in mobile only
  @override
  void enableKeyBoard(Selection selection) {
    if (editorState.editable && !editorState.isDisposed) {
      _attachTextInputService(selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child = widget.child;
    // if there is no command shortcut event, we don't need to handle hardware keyboard.
    // like in read-only mode.
    if (widget.commandShortcutEvents.isNotEmpty) {
      // the Focus widget is used to handle hardware keyboard.
      child = Focus(
        focusNode: focusNode,
        onKeyEvent: _onKeyEvent,
        child: child,
      );
    }

    // ignore the default behavior of the space key on web
    if (kIsWeb) {
      child = Shortcuts(
        shortcuts: {
          LogicalKeySet(LogicalKeyboardKey.space):
              const DoNothingAndStopPropagationIntent(),
        },
        child: child,
      );
    }

    return child;
  }

  @override
  void registerInterceptor(AppFlowyKeyboardServiceInterceptor interceptor) {
    interceptors.add(interceptor);
  }

  @override
  void unregisterInterceptor(AppFlowyKeyboardServiceInterceptor interceptor) {
    interceptors.remove(interceptor);
  }

  /// handle hardware keyboard
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (!enableKeyboardShortcuts) {
      return KeyEventResult.ignored;
    }

    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        !enableIMEShortcuts) {
      if (textInputService.composingTextRange != TextRange.empty) {
        return KeyEventResult.skipRemainingHandlers;
      }
      return KeyEventResult.ignored;
    }

    for (final shortcutEvent in widget.commandShortcutEvents) {
      // check if the shortcut event can respond to the raw key event
      if (shortcutEvent.canRespondToRawKeyEvent(event)) {
        // A command such as undo can mutate its history stack before apply()
        // notices the reading lock. Permit only known non-mutating commands.
        if (editorState.isDisposed ||
            (!editorState.editable && !_allowedInReadOnly(shortcutEvent))) {
          return KeyEventResult.handled;
        }
        final result = shortcutEvent.handler(editorState);
        if (result == KeyEventResult.handled) {
          AppFlowyEditorLog.keyboard.debug(
            'keyboard service - handled by command shortcut event: $shortcutEvent',
          );
          return KeyEventResult.handled;
        } else if (result == KeyEventResult.skipRemainingHandlers) {
          AppFlowyEditorLog.keyboard.debug(
            'keyboard service - skip by command shortcut event: $shortcutEvent',
          );
          return KeyEventResult.skipRemainingHandlers;
        }
        continue;
      }
    }

    return KeyEventResult.ignored;
  }

  bool _allowedInReadOnly(CommandShortcutEvent shortcut) =>
      shortcut.allowedInReadOnly ||
      identical(shortcut, copyCommand) ||
      identical(shortcut, selectAllCommand) ||
      identical(shortcut, openInlineLinkCommand) ||
      identical(shortcut, openLinksCommand) ||
      identical(shortcut, exitEditingCommand) ||
      identical(shortcut, homeCommand) ||
      identical(shortcut, endCommand) ||
      identical(shortcut, pageUpCommand) ||
      identical(shortcut, pageDownCommand) ||
      arrowLeftKeys.contains(shortcut) ||
      arrowRightKeys.contains(shortcut) ||
      arrowUpKeys.contains(shortcut) ||
      arrowDownKeys.contains(shortcut);

  void _onSelectionChanged() {
    // Selection and copy remain available in reading mode, but the mobile
    // input connection must not show the keyboard or accept edits. Retain
    // focus for selection handles and keyboard copy shortcuts.
    if (!editorState.editable) {
      if (textInputService.attached) {
        textInputService.close();
      }
      if (editorState.selection != null &&
          editorState.selectionUpdateReason == SelectionUpdateReason.uiEvent) {
        focusNode.requestFocus();
      }
      previousSelection = editorState.selection;
      return;
    }
    final doNotAttach = editorState
        .selectionExtraInfo?[selectionExtraInfoDoNotAttachTextService];
    if (doNotAttach == true) {
      return;
    }

    // attach the delta text input service if needed
    final selection = editorState.selection;

    enableIMEShortcuts = true;

    if (selection == null) {
      textInputService.close();
    } else {
      // For the deletion, we should attach the text input service immediately.
      _attachTextInputService(selection);
      _updateCaretPosition(selection);

      if (editorState.selectionUpdateReason == SelectionUpdateReason.uiEvent) {
        focusNode.requestFocus();
        AppFlowyEditorLog.editor.debug('keyboard service - request focus');
      } else {
        AppFlowyEditorLog.editor.debug(
          'keyboard service - selection changed: $selection',
        );
      }
    }

    previousSelection = selection;
  }

  void _onEditableChanged() {
    if (!editorState.editable && textInputService.attached) {
      textInputService.close();
    }
  }

  void _attachTextInputService(Selection selection) {
    final textEditingValue = _getCurrentTextEditingValue(selection);
    AppFlowyEditorLog.editor.debug(
      'keyboard service - attach text input service: $textEditingValue',
    );
    if (textEditingValue != null) {
      textInputService.attach(
        textEditingValue,
        TextInputConfiguration(
          viewId: View.of(context).viewId,
          enableDeltaModel: false,
          inputType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          inputAction: TextInputAction.newline,
          keyboardAppearance: Theme.of(context).brightness,
          allowedMimeTypes:
              widget.contentInsertionConfiguration?.allowedMimeTypes ?? [],
        ),
      );
      // disable shortcuts when the IME active
      enableIMEShortcuts = textEditingValue.composing == TextRange.empty;
    } else {
      enableIMEShortcuts = true;
    }
  }

  // This function is used to get the current text editing value of the editor
  // based on the given selection.
  TextEditingValue? _getCurrentTextEditingValue(Selection selection) {
    // Get all the editable nodes in the selection.
    final editableNodes = editorState
        .getNodesInSelection(selection)
        .where((element) => element.delta != null);

    // if the selection is inline and the selection is updated by ui event,
    // we should clear the composing range on Android.
    final shouldClearComposingRange =
        editorState.selectionType == SelectionType.inline &&
            editorState.selectionUpdateReason == SelectionUpdateReason.uiEvent;

    if (PlatformExtension.isAndroid && shouldClearComposingRange) {
      textInputService.clearComposingTextRange();
    }

    // Get the composing text range.
    final composingTextRange =
        textInputService.composingTextRange ?? TextRange.empty;
    if (editableNodes.isNotEmpty) {
      // Get the text by concatenating all the editable nodes in the selection.
      var text = editableNodes.fold<String>(
        '',
        (sum, editableNode) => '$sum${editableNode.delta!.toPlainText()}\n',
      );

      // Remove the last '\n'.
      text = text.substring(0, text.length - 1);

      return TextEditingValue(
        text: text,
        selection: TextSelection(
          baseOffset: selection.startIndex,
          extentOffset: selection.endIndex,
        ),
        composing: composingTextRange,
      );
    }
    return null;
  }

  void _onFocusChanged() {
    AppFlowyEditorLog.editor.debug(
      'keyboard service - focus changed: ${focusNode.hasFocus}}',
    );

    /// On web, we don't need to close the keyboard when the focus is lost.
    if (kIsWeb) {
      return;
    }

    // clear the selection when the focus is lost.
    if (!focusNode.hasFocus) {
      if (keepEditorFocusNotifier.shouldKeepFocus) {
        return;
      }

      final children =
          WidgetsBinding.instance.focusManager.primaryFocus?.children;
      if (children != null && !children.contains(focusNode)) {
        editorState.selection = null;
      }
      textInputService.close();
    }
  }

  void _onKeepEditorFocusChanged() {
    AppFlowyEditorLog.editor.debug(
      'keyboard service - on keep editor focus changed: ${keepEditorFocusNotifier.value}}',
    );

    if (!keepEditorFocusNotifier.shouldKeepFocus) {
      focusNode.requestFocus();
    }
  }

  // only verify on macOS.
  void _updateCaretPosition(Selection? selection) {
    if (selection == null || !selection.isCollapsed) {
      return;
    }
    final node = editorState.getNodeAtPath(selection.start.path);
    if (node == null) {
      return;
    }
    final renderBox = node.renderBox;
    final selectable = node.selectable;
    if (renderBox != null && selectable != null) {
      final size = renderBox.size;
      final transform = renderBox.getTransformTo(null);
      final rect = selectable.getCursorRectInPosition(
        selection.end,
        shiftWithBaseOffset: true,
      );
      if (rect != null) {
        textInputService.updateCaretPosition(size, transform, rect);
      }
    }
  }

  // Interceptors may be removed while an async input callback is waiting,
  // including when its owning editor is being replaced or disposed.
  Future<bool> _interceptInput(
    String operation,
    Future<bool> Function(AppFlowyKeyboardServiceInterceptor) dispatch,
  ) async {
    final snapshot = List.of(interceptors);
    bool invalid() =>
        !mounted ||
        editorState.isDisposed ||
        !listEquals(interceptors, snapshot);
    for (final interceptor in snapshot) {
      if (invalid()) return true;
      if (await dispatch(interceptor)) {
        AppFlowyEditorLog.input.info(
          'keyboard service $operation - intercepted by interceptor: $interceptor',
        );
        return true;
      }
    }
    // A newly added interceptor must also get a chance to guard future input;
    // don't apply an update that started under a different interceptor set.
    return invalid();
  }

  VoidCallback? _preflightNonDeltaInput(TextEditingDelta delta) {
    final snapshot = List.of(interceptors);
    for (final interceptor in snapshot) {
      if (!mounted ||
          editorState.isDisposed ||
          !listEquals(interceptors, snapshot)) {
        return null;
      }
      if (interceptor.shouldRejectNonDeltaInput(delta, editorState)) {
        if (!mounted ||
            editorState.isDisposed ||
            !listEquals(interceptors, snapshot)) {
          return null;
        }
        return () => interceptor.didRejectNonDeltaInput(editorState);
      }
    }
    return null;
  }

  NonDeltaTextInputService buildTextInputService() {
    return NonDeltaTextInputService(
      beforeSingleDelta: _preflightNonDeltaInput,
      onInsert: (insertion) async {
        if (await _interceptInput(
          'onInsert',
          (interceptor) => interceptor.interceptInsert(
            insertion,
            editorState,
            widget.characterShortcutEvents,
          ),
        )) {
          return false;
        }

        await onInsert(
          insertion,
          editorState,
          widget.characterShortcutEvents,
        );
        return true;
      },
      onDelete: (deletion) async {
        if (await _interceptInput(
          'onDelete',
          (interceptor) => interceptor.interceptDelete(
            deletion,
            editorState,
          ),
        )) {
          return false;
        }

        await onDelete(
          deletion,
          editorState,
          commandShortcutEvents: widget.commandShortcutEvents,
        );
        return true;
      },
      onReplace: (replacement) async {
        if (await _interceptInput(
          'onReplace',
          (interceptor) => interceptor.interceptReplace(
            replacement,
            editorState,
            widget.characterShortcutEvents,
          ),
        )) {
          return false;
        }

        await onReplace(
          replacement,
          editorState,
          widget.characterShortcutEvents,
        );
        return true;
      },
      onNonTextUpdate: (nonTextUpdate) async {
        if (await _interceptInput(
          'onNonTextUpdate',
          (interceptor) => interceptor.interceptNonTextUpdate(
            nonTextUpdate,
            editorState,
            widget.characterShortcutEvents,
          ),
        )) {
          return false;
        }

        await onNonTextUpdate(
          nonTextUpdate,
          editorState,
          widget.characterShortcutEvents,
        );
        return true;
      },
      onPerformAction: (action) async {
        if (await _interceptInput(
          'onPerformAction',
          (interceptor) => interceptor.interceptPerformAction(
            action,
            editorState,
          ),
        )) {
          return;
        }

        await onPerformAction(
          action,
          editorState,
        );
      },
      onFloatingCursor: (point) async {
        if (await _interceptInput(
          'onFloatingCursor',
          (interceptor) => interceptor.interceptFloatingCursor(
            point,
            editorState,
          ),
        )) {
          return;
        }

        await onFloatingCursorUpdate(
          point,
          editorState,
        );
      },
      contentInsertionConfiguration: widget.contentInsertionConfiguration,
    );
  }
}
