import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:flutter_math_fork/flutter_math.dart' as tex;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_equation_model.dart';
import 'document_limits.dart';
import 'document_text_safety.dart';

/// Preflight the exact replacement without touching the document or history.
/// Failures leave the editor page and its source intact.
Future<String?> editDocumentEquation(
  BuildContext context, {
  required af.EditorState editor,
  required bool Function() isCurrent,
  required int index,
  required bool addParagraph,
  String? original,
}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (page) => _EquationPage(
        initial: original ?? '',
        validate: (source) {
          final t = page.l10n.dailynotes;
          if (!isCurrent()) return t.editorEquationChanged;
          final root = editor.document.root.toJson();
          final children = List.of(root['children'] as List)
            ..replaceRange(index, index + (original == null ? 0 : 1), [
              DocumentEquation.node(source).toJson(),
              if (addParagraph) af.paragraphNode().toJson(),
            ]);
          try {
            DocumentLimits.checkStructuredNote({
              'document': {...root, 'children': children},
            });
          } on FormatException {
            return t.editorEquationLarge;
          }
          return null;
        },
      ),
    ),
  );
}

// Bound parsing work, including macro expansion. Never truncate a stored
// formula. A renderer failure falls back to the source on the reading page.
String? _inputError(BuildContext context, String source) {
  final t = context.l10n.dailynotes;
  if (source.length > 2048) return t.editorEquationLimit;
  if (source.trim().isEmpty) return t.editorEquationEmpty;
  if (!isWellFormedDocumentText(source)) return t.editorEquationInvalid;
  var depth = 0;
  for (final match in RegExp(r'[{}]').allMatches(source)) {
    if (match[0] == '{') {
      if (++depth > 48) return t.editorEquationLimit;
    } else if (depth > 0) {
      depth--;
    }
  }
  return null;
}

tex.Math _math(
  BuildContext context,
  String source, {
  required bool preview,
  required Widget Function() fallback,
}) => tex.Math.tex(
  source,
  key: ValueKey(preview ? 'equation-preview' : 'equation-rendered'),
  settings: const tex.TexParserSettings(
    maxExpand: 128,
    strict: tex.Strict.error,
  ),
  textStyle: context.theme.typography.bodyLarge.onSurface.copyWith(
    fontSize: 20,
  ),
  onErrorFallback: (_) => fallback(),
);

Widget _scrollable(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
    child: child,
  ),
);

class _EquationPage extends StatefulWidget {
  const _EquationPage({required this.initial, required this.validate});
  final String initial;
  final String? Function(String source) validate;

  @override
  State<_EquationPage> createState() => _EquationPageState();
}

class _EquationPageState extends State<_EquationPage> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;
  String? _failedRender;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final source = _controller.text;
    final inputError = _inputError(context, source);
    final preview = inputError == null
        ? _math(
            context,
            source,
            preview: true,
            fallback: () {
              _failedRender = source;
              return Text(t.editorEquationInvalid);
            },
          )
        : null;
    final error =
        _error ??
        inputError ??
        (preview?.parseError != null ? t.editorEquationInvalid : null);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: t.cancel,
          icon: const Icon(LucideIcons.x),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(t.editorEquation),
        actions: [
          // Composition can finish without changing the text. Observe the
          // full value so Done is re-enabled as soon as the IME confirms it.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, value, _) {
              final composing =
                  value.composing.isValid && !value.composing.isCollapsed;
              return TextButton(
                key: const ValueKey('equation-apply'),
                onPressed: error != null || composing || source != value.text
                    ? null
                    : () {
                        if (ModalRoute.of(context)?.isCurrent != true ||
                            value != _controller.value) {
                          return;
                        }
                        final failure = _failedRender == source
                            ? t.editorEquationInvalid
                            : widget.validate(source);
                        if (failure != null) {
                          setState(() => _error = failure);
                          return;
                        }
                        Navigator.pop(context, source);
                      },
                child: Text(t.editorFormatDone),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('equation-source'),
                controller: _controller,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                minLines: 2,
                maxLines: 5,
                textDirection: TextDirection.ltr,
                style: context.theme.typography.bodyLarge.onSurface.copyWith(
                  fontFamily: 'monospace',
                ),
                decoration: InputDecoration(
                  labelText: t.editorEquationSource,
                  hintText: r'\frac{a}{b} + x^2',
                  border: const OutlineInputBorder(),
                  errorText: error,
                  errorMaxLines: 4,
                ),
                onChanged: (_) => setState(() {
                  _error = null;
                  _failedRender = null;
                }),
              ),
              if (preview != null && preview.parseError == null) ...[
                const SizedBox(height: 20),
                Text(
                  t.editorEquationPreview,
                  style: context.theme.typography.labelLarge.onSurface,
                ),
                const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.theme.colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(child: _scrollable(preview)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DocumentEquationBuilder extends af.BlockComponentBuilder {
  DocumentEquationBuilder(this.editor);
  final af.EditorState editor;

  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) =>
      _EquationBlock(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        editor: editor,
      );

  @override
  af.BlockComponentValidate get validate =>
      (node) =>
          node.children.isEmpty && DocumentEquation.supports(node.attributes);
}

class _EquationBlock extends af.BlockComponentStatefulWidget {
  const _EquationBlock({
    super.key,
    required super.node,
    required super.configuration,
    required this.editor,
  });
  final af.EditorState editor;

  @override
  State<_EquationBlock> createState() => _EquationBlockState();
}

class _EquationBlockState extends State<_EquationBlock>
    with af.SelectableMixin, af.BlockComponentConfigurable {
  @override
  af.Node get node => widget.node;
  @override
  af.BlockComponentConfiguration get configuration => widget.configuration;
  String get _source => node.attributes[DocumentEquation.formula] as String;

  Future<void> _edit() async {
    final editor = widget.editor;
    final target = node;
    final revision = editor.transactionRevision;
    final path = List.of(target.path);
    final original = _source;
    final route = ModalRoute.of(context);
    var lockChanged = false;
    void invalidate() => lockChanged = true;
    bool current() =>
        mounted &&
        !lockChanged &&
        identical(widget.editor, editor) &&
        !editor.isDisposed &&
        editor.editable &&
        path.length == 1 &&
        revision == editor.transactionRevision &&
        identical(target, node) &&
        identical(editor.document.nodeAtPath(path), target) &&
        _source == original &&
        (editor.service.keyboardService?.isInputSettled ?? true);
    if (!current() || route?.isCurrent != true) return;
    editor.editableNotifier.addListener(invalidate);
    try {
      final updated = await editDocumentEquation(
        context,
        editor: editor,
        isCurrent: current,
        index: path.single,
        addParagraph: false,
        original: original,
      );
      if (updated == null ||
          updated == original ||
          !current() ||
          route?.isCurrent != true) {
        return;
      }
      final transaction = editor.transaction
        ..updateNode(target, {DocumentEquation.formula: updated});
      if (editor.undoManager.undoStack.isNonEmpty) {
        editor.undoManager.undoStack.last.seal();
      }
      await editor.apply(
        transaction,
        withUpdateSelection: false,
        skipHistoryDebounce: true,
      );
    } finally {
      editor.editableNotifier.removeListener(invalidate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final t = context.l10n.dailynotes;
    final error = _inputError(context, source);
    Widget fallback() => Text('${error ?? t.editorEquationInvalid}\n$source');
    final equation = error == null
        ? _scrollable(
            _math(context, source, preview: false, fallback: fallback),
          )
        : fallback();
    final editor = widget.editor;
    return af.BlockSelectionContainer(
      node: node,
      delegate: this,
      listenable: editor.selectionNotifier,
      remoteSelection: editor.remoteSelections,
      blockColor: editor.editorStyle.selectionColor,
      supportTypes: const [af.BlockSelectionType.block],
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(
              child: Center(
                child: Semantics(
                  label: '${t.editorEquation}  $source',
                  child: equation,
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: editor.editableNotifier,
              builder: (context, editable, _) => editable
                  ? IconButton(
                      key: const ValueKey('equation-edit'),
                      tooltip: t.editorEquationEdit,
                      icon: const Icon(LucideIcons.pencil, size: 18),
                      onPressed: _edit,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  af.Position start() => af.Position(path: node.path);
  @override
  af.Position end() => af.Position(path: node.path, offset: 1);
  @override
  af.Position getPositionInOffset(Offset offset) => end();
  @override
  af.Selection getSelectionInRange(Offset start, Offset end) =>
      af.Selection.single(path: node.path, startOffset: 0, endOffset: 1);
  @override
  List<Rect> getRectsInSelection(
    af.Selection selection, {
    bool shiftWithBaseOffset = false,
  }) => [getBlockRect(shiftWithBaseOffset: shiftWithBaseOffset)];
  @override
  bool get shouldCursorBlink => false;
  @override
  af.CursorStyle get cursorStyle => af.CursorStyle.cover;
  @override
  Offset localToGlobal(Offset offset, {bool shiftWithBaseOffset = false}) =>
      (context.findRenderObject()! as RenderBox).localToGlobal(offset);
  @override
  Rect getBlockRect({bool shiftWithBaseOffset = false}) =>
      Offset.zero & (context.findRenderObject()! as RenderBox).size;
  @override
  Rect getCursorRectInPosition(
    af.Position position, {
    bool shiftWithBaseOffset = false,
  }) => getBlockRect();
}
