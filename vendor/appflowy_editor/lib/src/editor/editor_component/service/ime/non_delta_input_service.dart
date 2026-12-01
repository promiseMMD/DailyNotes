import 'dart:math';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor/src/editor/editor_component/service/ime/text_diff.dart';
import 'package:appflowy_editor/src/editor/editor_component/service/ime/text_input_service.dart';
import 'package:appflowy_editor/src/editor/util/platform_extension.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// string from flutter callback
const String _deleteBackwardSelectorName = 'deleteBackward:';

class NonDeltaTextInputService extends TextInputService with TextInputClient {
  NonDeltaTextInputService({
    required super.onInsert,
    required super.onDelete,
    required super.onReplace,
    required super.onNonTextUpdate,
    required super.onPerformAction,
    super.contentInsertionConfiguration,
    super.onFloatingCursor,
    this.beforeSingleDelta,
    @visibleForTesting this.debounceDuration,
  });

  /// A pure check before a single IME delta. A non-null callback rejects the
  /// entire update and is notified only after the old input value is restored.
  final VoidCallback? Function(TextEditingDelta)? beforeSingleDelta;

  /// Allows tests to exercise the mobile debounce on a desktop test runner.
  @visibleForTesting
  final Duration? debounceDuration;

  @override
  TextRange? composingTextRange;

  @override
  bool get attached => _textInputConnection?.attached ?? false;

  @override
  AutofillScope? get currentAutofillScope => throw UnimplementedError();

  @override
  TextEditingValue? get currentTextEditingValue => _currentTextEditingValue;

  TextEditingValue? _currentTextEditingValue;

  set currentTextEditingValue(TextEditingValue? newValue) {
    _currentTextEditingValue = newValue;
  }

  TextInputConnection? _textInputConnection;

  // Debounce has a global key map. Different editor instances must never
  // cancel one another's queued IME updates.
  static int _nextInputServiceId = 0;
  final String debounceKey = 'updateEditingValue-${_nextInputServiceId++}';

  bool _inputPending = false;
  int _inputInFlight = 0;
  bool _inputHasComposition = false;
  bool _inputUncertain = false;
  int _inputRevision = 0;

  @override
  bool get isInputSettled =>
      !_inputPending &&
      _inputInFlight == 0 &&
      !_inputHasComposition &&
      !_inputUncertain;

  @override
  int get inputRevision => _inputRevision;

  bool _hasComposition(TextRange range) =>
      range != TextRange.empty && (!range.isValid || !range.isCollapsed);

  void _noteConnectionChange() {
    _inputRevision++;
    if (_inputPending || _inputInFlight > 0 || _inputHasComposition) {
      // A cancelled/replaced update cannot be assumed to be in the document.
      // Keep the state conservative for this service's remaining lifetime.
      _inputUncertain = true;
    }
  }

  // when using gesture to move cursor on mobile, the floating cursor will be visible
  bool _isFloatingCursorVisible = false;

  @override
  Future<bool> apply(List<TextEditingDelta> deltas) async {
    final formattedDeltas = deltas.map((e) => e.format()).toList();
    bool willApply = true;
    for (final delta in formattedDeltas) {
      _updateComposing(delta);
      if (delta is TextEditingDeltaInsertion) {
        if (!(await onInsert(delta))) willApply = false;
      } else if (delta is TextEditingDeltaDeletion) {
        if (!(await onDelete(delta))) willApply = false;
      } else if (delta is TextEditingDeltaReplacement) {
        if (!(await onReplace(delta))) willApply = false;
      } else if (delta is TextEditingDeltaNonTextUpdate) {
        if (!(await onNonTextUpdate(delta))) willApply = false;
      }
    }
    return willApply;
  }

  @override
  void attach(
    TextEditingValue textEditingValue,
    TextInputConfiguration configuration,
  ) {
    final formattedValue = textEditingValue.format();
    if (!formattedValue.isValid() ||
        currentTextEditingValue == formattedValue) {
      return;
    }

    _noteConnectionChange();
    _inputHasComposition = _hasComposition(formattedValue.composing);

    if (_textInputConnection == null ||
        _textInputConnection!.attached == false) {
      _textInputConnection = TextInput.attach(
        this,
        configuration,
      );
    }

    Debounce.cancel(debounceKey);
    _inputPending = false;

    _textInputConnection!
      ..setEditingState(formattedValue)
      ..show();

    currentTextEditingValue = formattedValue;

    AppFlowyEditorLog.input.debug(
      'attach text editing value: $textEditingValue',
    );
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    _inputRevision++;
    final composing = value.composing;
    if (!value.isValid() ||
        (composing != TextRange.empty &&
            (!composing.isValid ||
                composing.start > composing.end ||
                composing.end > value.text.length))) {
      // Some malformed values can pass through the diff without throwing.
      // Preserve existing input behavior but do not certify the result.
      _inputUncertain = true;
    }
    if (_inputInFlight > 0 ||
        (_inputPending && currentTextEditingValue == value)) {
      // An overlapping or superseded event cannot be certified as reconciled
      // merely because an earlier callback eventually completes.
      _inputUncertain = true;
    }
    _inputHasComposition = _hasComposition(value.composing);
    if (currentTextEditingValue == value) {
      return;
    }

    if (PlatformExtension.isIOS && _isFloatingCursorVisible) {
      // on iOS, when using gesture to move cursor, this function will be called
      // which may cause the unneeded delta being applied
      // so we ignore the updateEditingValue event when the floating cursor is visible
      AppFlowyEditorLog.editor.debug(
        'ignore updateEditingValue event when the floating cursor is visible',
      );
      _inputUncertain = true;
      return;
    }

    late final List<TextEditingDelta> deltas;
    try {
      deltas = getTextEditingDeltas(currentTextEditingValue, value);
    } catch (_) {
      _inputUncertain = true;
      rethrow;
    }
    // On mobile, the IME will send a lot of updateEditingValue events, so we
    // need to debounce it to combine them together.
    _inputPending = true;
    Debounce.debounce(
      debounceKey,
      debounceDuration ??
          (PlatformExtension.isMobile
              ? const Duration(milliseconds: 10)
              : Duration.zero),
      () async {
        _inputPending = false;
        _inputInFlight++;
        _inputRevision++;
        try {
          final oldValue = _currentTextEditingValue?.copyWith();
          // This path rejects the entire update before any async interceptor
          // or document handler runs. Never use it to clear an existing
          // uncertainty or when another update might still be in flight.
          if (oldValue != null &&
              attached &&
              !_inputUncertain &&
              _inputInFlight == 1 &&
              deltas.length == 1 &&
              beforeSingleDelta != null) {
            final notifyRejection = beforeSingleDelta!(deltas.single.format());
            if (notifyRejection != null) {
              _inputHasComposition = _hasComposition(oldValue.composing);
              _textInputConnection!.setEditingState(oldValue);
              notifyRejection();
              return;
            }
          }
          currentTextEditingValue = value;
          final willApply = await apply(deltas);
          if (!willApply) {
            _inputUncertain = true;
            currentTextEditingValue = oldValue;
            _textInputConnection?.setEditingState(oldValue!);
          }
        } catch (_) {
          _inputUncertain = true;
          rethrow;
        } finally {
          _inputInFlight--;
          _inputRevision++;
        }
      },
    );
  }

  @override
  void close() {
    _noteConnectionChange();
    _inputHasComposition = false;
    keepEditorFocusNotifier.reset();
    currentTextEditingValue = null;
    composingTextRange = null;
    _textInputConnection?.close();
    _textInputConnection = null;
  }

  @override
  void updateCaretPosition(Size size, Matrix4 transform, Rect rect) {
    _textInputConnection
      ?..setEditableSizeAndTransform(size, transform)
      ..setCaretRect(rect)
      ..setComposingRect(rect.translate(0, rect.height));
  }

  @override
  void clearComposingTextRange() {
    _inputRevision++;
    composingTextRange = TextRange.empty;
  }

  @override
  void connectionClosed() {
    _noteConnectionChange();
    _inputHasComposition = false;
  }

  @override
  void insertTextPlaceholder(Size size) {}

  @override
  Future<void> performAction(TextInputAction action) async {
    AppFlowyEditorLog.editor.debug('performAction: $action');
    return onPerformAction(action);
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {
    AppFlowyEditorLog.editor.debug('performPrivateCommand: $action, $data');
  }

  @override
  void removeTextPlaceholder() {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void showToolbar() {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {
    switch (point.state) {
      case FloatingCursorDragState.Start:
        _isFloatingCursorVisible = true;
        break;
      case FloatingCursorDragState.Update:
        _isFloatingCursorVisible = true;
        break;
      case FloatingCursorDragState.End:
        _isFloatingCursorVisible = false;
        break;
    }

    onFloatingCursor?.call(point);
  }

  @override
  void didChangeInputControl(
    TextInputControl? oldControl,
    TextInputControl? newControl,
  ) {}

  @override
  void performSelector(String selectorName) {
    AppFlowyEditorLog.editor.debug('performSelector: $selectorName');

    final currentTextEditingValue = this.currentTextEditingValue?.unformat();
    if (currentTextEditingValue == null) {
      return;
    }

    if (selectorName == _deleteBackwardSelectorName) {
      final oldText = currentTextEditingValue.text;
      final selection = currentTextEditingValue.selection;
      final deleteRange = selection.isCollapsed
          ? TextRange(
              start: selection.start - 1,
              end: selection.end,
            )
          : selection;
      final deleteSelection = TextSelection(
        baseOffset: selection.baseOffset - 1,
        extentOffset: selection.extentOffset - 1,
      );

      if (!deleteRange.isValid) {
        return;
      }

      // valid the result
      onDelete(
        TextEditingDeltaDeletion(
          oldText: oldText,
          deletedRange: deleteRange,
          selection: deleteSelection,
          composing: TextRange.empty,
        ),
      );
    }
  }

  @override
  void insertContent(KeyboardInsertedContent content) {
    assert(
      contentInsertionConfiguration?.allowedMimeTypes
              .contains(content.mimeType) ??
          false,
    );
    contentInsertionConfiguration?.onContentInserted.call(content);
  }

  void _updateComposing(TextEditingDelta delta) {
    if (delta is TextEditingDeltaNonTextUpdate) {
      composingTextRange = delta.composing;
    } else {
      composingTextRange = composingTextRange != null &&
              composingTextRange!.start != -1 &&
              delta.composing.end != -1
          ? TextRange(
              start: composingTextRange!.start,
              end: delta.composing.end,
            )
          : delta.composing;
    }

    // solve the issue where the Chinese IME doesn't continue deleting after the input content has been deleted.
    if (PlatformExtension.isMacOS &&
        (composingTextRange?.isCollapsed ?? false)) {
      composingTextRange = TextRange.empty;
    }
  }
}

const String _whitespace = ' ';
const int _len = _whitespace.length;

extension on TextEditingValue {
  bool isValid() {
    if (selection.baseOffset < 0 ||
        selection.extentOffset < 0 ||
        selection.baseOffset > text.length ||
        selection.extentOffset > text.length) {
      return false;
    }
    return true;
  }

  // The IME will not report the backspace button if the cursor is at the beginning of the text.
  // Therefore, we need to add a transparent symbol at the start to ensure that we can capture the backspace event.
  TextEditingValue format() {
    final text = _whitespace + this.text;
    final selection = this.selection >> _len;

    TextRange composing = this.composing >> _len;
    final textLength = text.length;

    // check invalid composing
    if (composing.start > textLength || composing.end > textLength) {
      composing = TextRange.empty;
    }

    return TextEditingValue(
      text: text,
      selection: selection,
      composing: composing,
    );
  }

  TextEditingValue unformat() {
    return TextEditingValue(
      text: text << _len,
      selection: selection << _len,
      composing: composing << _len,
    );
  }
}

extension on TextEditingDelta {
  TextEditingDelta format() {
    if (this is TextEditingDeltaInsertion) {
      return (this as TextEditingDeltaInsertion).format();
    } else if (this is TextEditingDeltaDeletion) {
      return (this as TextEditingDeltaDeletion).format();
    } else if (this is TextEditingDeltaReplacement) {
      return (this as TextEditingDeltaReplacement).format();
    } else if (this is TextEditingDeltaNonTextUpdate) {
      return (this as TextEditingDeltaNonTextUpdate).format();
    }
    throw UnimplementedError();
  }
}

extension TextEditingDeltaInsertionExtension on TextEditingDeltaInsertion {
  TextEditingDeltaInsertion format() {
    final startWithSpace = oldText.startsWith(_whitespace);
    return TextEditingDeltaInsertion(
      oldText: startWithSpace ? oldText << _len : oldText,
      textInserted: textInserted,
      insertionOffset:
          startWithSpace ? insertionOffset - _len : insertionOffset,
      selection: startWithSpace ? selection << _len : selection,
      composing: startWithSpace ? composing << _len : composing,
    );
  }
}

extension on TextEditingDeltaDeletion {
  TextEditingDeltaDeletion format() => TextEditingDeltaDeletion(
        oldText: oldText << _len,
        deletedRange: deletedRange << _len,
        selection: selection << _len,
        composing: composing << _len,
      );
}

extension on TextEditingDeltaReplacement {
  TextEditingDeltaReplacement format() => TextEditingDeltaReplacement(
        oldText: oldText << _len,
        replacementText: replacementText,
        replacedRange: replacedRange << _len,
        selection: selection << _len,
        composing: composing << _len,
      );
}

extension on TextEditingDeltaNonTextUpdate {
  TextEditingDeltaNonTextUpdate format() => TextEditingDeltaNonTextUpdate(
        oldText: oldText << _len,
        selection: selection << _len,
        composing: composing << _len,
      );
}

extension on TextSelection {
  TextSelection operator <<(int shiftAmount) => shift(-shiftAmount);

  TextSelection operator >>(int shiftAmount) => shift(shiftAmount);

  TextSelection shift(int shiftAmount) => TextSelection(
        baseOffset: max(0, baseOffset + shiftAmount),
        extentOffset: max(0, extentOffset + shiftAmount),
      );
}

extension on TextRange {
  TextRange operator <<(int shiftAmount) => shift(-shiftAmount);

  TextRange operator >>(int shiftAmount) => shift(shiftAmount);

  TextRange shift(int shiftAmount) => !isValid
      ? this
      : TextRange(
          start: max(0, start + shiftAmount),
          end: max(0, end + shiftAmount),
        );
}

extension on String {
  String operator <<(int shiftAmount) => shift(shiftAmount);

  String shift(int shiftAmount) {
    if (shiftAmount > length) {
      return '';
    }
    return substring(shiftAmount);
  }
}
