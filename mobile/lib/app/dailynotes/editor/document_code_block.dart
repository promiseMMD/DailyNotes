import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_components/moodiary_components.dart'
    show TextSpanRenderer, codeHighlighter, darkCodeTheme, lightCodeTheme;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_code_language.dart';
import 'document_code_model.dart';
import 'document_text_safety.dart';

class DocumentCodeBuilder extends af.BlockComponentBuilder {
  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) =>
      _DocumentCodeWidget(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
      );

  @override
  af.BlockComponentValidate get validate =>
      (node) => node.delta != null;
}

class _DocumentCodeWidget extends af.BlockComponentStatefulWidget {
  const _DocumentCodeWidget({
    super.key,
    required super.node,
    required super.configuration,
  });

  @override
  State<_DocumentCodeWidget> createState() => _DocumentCodeWidgetState();
}

class _DocumentCodeWidgetState extends State<_DocumentCodeWidget>
    with
        af.SelectableMixin,
        af.DefaultSelectableMixin,
        af.BlockComponentConfigurable,
        af.BlockComponentBackgroundColorMixin,
        af.NestedBlockComponentStatefulWidgetMixin,
        af.BlockComponentTextDirectionMixin,
        af.BlockComponentAlignMixin {
  @override
  final forwardKey = GlobalKey(debugLabel: 'code-rich-text');

  @override
  GlobalKey<State<StatefulWidget>> get containerKey => node.key;

  @override
  final blockComponentKey = GlobalKey(debugLabel: 'code-component');

  @override
  af.BlockComponentConfiguration get configuration => widget.configuration;

  @override
  af.Node get node => widget.node;

  bool _choosingLanguage = false;

  Future<void> _chooseLanguage() async {
    final editor = editorState;
    final target = node;
    final route = ModalRoute.of(context);
    if (_choosingLanguage ||
        editor.isDisposed ||
        !editor.editable ||
        route?.isCurrent != true ||
        !(editor.service.keyboardService?.isInputSettled ?? true)) {
      return;
    }
    final revision = editor.transactionRevision;
    final path = [...target.path];
    final current = target.attributes[DocumentCodeKeys.language] as String?;
    var lockChanged = false;
    void invalidate() => lockChanged = true;
    editor.editableNotifier.addListener(invalidate);
    _choosingLanguage = true;
    try {
      final choice = await Navigator.of(context)
          .push<DocumentCodeLanguageChoice>(
            MaterialPageRoute(
              builder: (_) => DocumentCodeLanguagePage(current: current),
            ),
          );
      if (choice == null ||
          choice.language == current ||
          !mounted ||
          !identical(ModalRoute.of(context), route) ||
          route?.isCurrent != true) {
        return;
      }
      if (lockChanged ||
          editor.isDisposed ||
          !editor.editable ||
          !identical(editorState, editor) ||
          !identical(node, target) ||
          revision != editor.transactionRevision ||
          !identical(editor.document.nodeAtPath(path), target) ||
          !(editor.service.keyboardService?.isInputSettled ?? true)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.editorCodeChanged)),
        );
        return;
      }
      final transaction = editor.transaction
        ..updateNode(target, {DocumentCodeKeys.language: choice.language});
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
      _choosingLanguage = false;
    }
  }

  // Selection and copy controls rebuild independently of text changes.
  // Only keep the current block's last rendering; never cache user code globally.
  ({String source, String language, TextStyle style, bool dark})? _renderKey;
  TextSpan? _highlighted;

  // Syntax colors are presentation only. Never replace the editor's delta or
  // discard inline attributes, and keep expensive parsing off long documents.
  TextSpan _decorate(TextSpan span, TextStyle style, String? language) {
    final plain = span.updateTextStyle(style);
    if (language == null ||
        language.isEmpty ||
        language == 'plaintext' ||
        codeHighlighter.getLanguage(language) == null ||
        node.delta!.length > 8192 ||
        node.delta!.any((op) => op.attributes?.isNotEmpty == true)) {
      return plain;
    }
    final source = span.toPlainText();
    if (source.isEmpty) return plain;
    final key = (
      source: source,
      language: language,
      style: style,
      dark: context.theme.isDark,
    );
    if (key == _renderKey) return _highlighted ?? plain;
    _renderKey = key;
    _highlighted = null;
    final theme = key.dark ? darkCodeTheme : lightCodeTheme;
    try {
      final renderer = TextSpanRenderer(style, theme);
      codeHighlighter
          .highlight(code: source, language: language)
          .render(renderer);
      final rendered = renderer.span;
      if (rendered != null && rendered.toPlainText() == source) {
        final result = TextSpan(style: style, children: [rendered]);
        _highlighted = result;
        return result;
      }
    } catch (_) {
      // A grammar failure must not make the code unreadable or uneditable.
    }
    return plain;
  }

  Widget _languageHeader(BuildContext context, String? language) {
    final label = Text(
      documentCodeLanguageLabel(context, language),
      style: context.theme.typography.labelMedium.onSurface,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: editorState.editableNotifier,
      builder: (context, editable, _) {
        if (!editable) return label;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: context.l10n.dailynotes.editorCodeLanguage,
            child: TextButton(
              key: ValueKey('code-language-${node.id}'),
              onPressed: _chooseLanguage,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: label),
                  const SizedBox(width: 6),
                  const Icon(LucideIcons.chevronDown, size: 16),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _copy() async {
    final delta = node.delta;
    if (delta == null || !isSafeDocumentTextRange(node, 0, delta.length)) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final strings = context.l10n.dailynotes;
    try {
      await af.AppFlowyClipboard.setData(text: delta.toPlainText());
      if (mounted) {
        messenger?.showSnackBar(SnackBar(content: Text(strings.copied)));
      }
    } catch (_) {
      if (mounted) {
        messenger?.showSnackBar(
          SnackBar(content: Text(strings.editorCopyFailed)),
        );
      }
    }
  }

  // Code blocks are validated as leaves. A single rich-text field retains
  // multiline selection and IME behaviour without flattening the document.
  @override
  Widget build(BuildContext context) => buildComponent(context);

  @override
  Widget buildComponent(
    BuildContext context, {
    bool withBackgroundColor = true,
  }) {
    final direction = calculateTextDirection(
      layoutDirection: Directionality.maybeOf(context),
    );
    final textStyle = context.theme.typography.bodyMedium.onSurface.copyWith(
      fontFamily: 'monospace',
    );
    final language = node.attributes[DocumentCodeKeys.language] as String?;
    final child = Container(
      decoration: BoxDecoration(
        color: context.theme.colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            // A moved block keeps its GlobalKey. Recreate only the tooltip
            // portals at the new path so undo never reuses their old
            // traversal parents. The text field and its selection stay put.
            key: ValueKey(node.path.join('/')),
            children: [
              Expanded(child: _languageHeader(context, language)),
              IconButton(
                key: ValueKey('code-copy-${node.id}'),
                tooltip: context.l10n.editor.toolbar.copyCode,
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.copy),
                onPressed: () => unawaited(_copy()),
              ),
            ],
          ),
          af.AppFlowyRichText(
            key: forwardKey,
            delegate: this,
            node: node,
            editorState: editorState,
            placeholderText: placeholderText,
            textSpanDecorator: (span) => _decorate(span, textStyle, language),
            placeholderTextSpanDecorator: (span) =>
                span.updateTextStyle(textStyle),
            textDirection: direction,
            textAlign: alignment?.toTextAlign ?? textAlign,
            cursorColor: editorState.editorStyle.cursorColor,
            selectionColor: editorState.editorStyle.selectionColor,
          ),
        ],
      ),
    );
    return Container(
      padding: padding,
      decoration: withBackgroundColor ? decoration : null,
      child: af.BlockSelectionContainer(
        node: node,
        key: blockComponentKey,
        delegate: this,
        listenable: editorState.selectionNotifier,
        remoteSelection: editorState.remoteSelections,
        blockColor: editorState.editorStyle.selectionColor,
        supportTypes: const [af.BlockSelectionType.block],
        child: child,
      ),
    );
  }
}
