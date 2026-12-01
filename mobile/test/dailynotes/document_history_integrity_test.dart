import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter_test/flutter_test.dart';

void main() {
  af.EditorState editor() {
    final state = af.EditorState(
      document: af.Document(root: af.pageNode(children: [af.paragraphNode()])),
    );
    state.selection = af.Selection.collapsed(af.Position(path: [0]));
    return state;
  }

  String text(af.EditorState state) =>
      state.document.root.children.single.delta!.toPlainText();

  Future<void> append(af.EditorState state, String value) async {
    final node = state.document.root.children.single;
    final transaction = state.transaction
      ..insertText(node, node.delta!.length, value);
    await state.apply(transaction, skipHistoryDebounce: true);
  }

  testWidgets('multiple undo and redo steps remain independent', (
    tester,
  ) async {
    final state = editor();
    await append(state, 'A');
    await append(state, 'B');
    await append(state, 'C');
    expect(text(state), 'ABC');

    state.undoManager.undo();
    await tester.pump();
    expect(text(state), 'AB');
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), 'A');
    state.undoManager.redo();
    await tester.pump();
    expect(text(state), 'AB');
    // An operation-free transaction must not clear the remaining redo step.
    await state.apply(state.transaction, withUpdateSelection: false);
    state.undoManager.redo();
    await tester.pump();
    expect(text(state), 'ABC');
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), 'AB');
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), 'A');
    state.dispose();
  });

  testWidgets('a new edit after undo discards the old redo branch', (
    tester,
  ) async {
    final state = editor();
    await append(state, 'A');
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), isEmpty);
    expect(state.undoManager.redoStack.isNonEmpty, isTrue);
    await append(state, 'B');
    expect(state.undoManager.redoStack.isEmpty, isTrue);
    state.undoManager.redo();
    await tester.pump();
    expect(text(state), 'B');
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), isEmpty);
    state.dispose();
  });

  testWidgets('undo and redo cannot consume history while locked', (
    tester,
  ) async {
    final state = editor();
    await append(state, 'A');
    state.editable = false;
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), 'A');
    expect(state.undoManager.undoStack.isNonEmpty, isTrue);
    state.editable = true;
    state.undoManager.undo();
    await tester.pump();
    expect(text(state), isEmpty);
    state.editable = false;
    state.undoManager.redo();
    await tester.pump();
    expect(text(state), isEmpty);
    expect(state.undoManager.redoStack.isNonEmpty, isTrue);
    state.editable = true;
    state.undoManager.redo();
    await tester.pump();
    expect(text(state), 'A');
    state.dispose();
  });
}
