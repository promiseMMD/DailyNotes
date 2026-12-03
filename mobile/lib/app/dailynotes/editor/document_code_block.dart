import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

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
    final language = node.attributes[DocumentCodeKeys.language];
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
            children: [
              Expanded(
                child: Text(
                  language is String && language.isNotEmpty
                      ? language
                      : context.l10n.dailynotes.editorCodeBlock,
                  style: context.theme.typography.labelMedium.onSurface,
                ),
              ),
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
            textSpanDecorator: (span) => span.updateTextStyle(textStyle),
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
