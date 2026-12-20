import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_callout_model.dart';

class DocumentCalloutBuilder extends af.BlockComponentBuilder {
  @override
  af.BlockComponentValidate get validate =>
      (node) =>
          node.children.isEmpty && isSupportedCalloutData(node.attributes);

  @override
  af.BlockComponentWidget build(af.BlockComponentContext context) => _Callout(
    key: context.node.key,
    node: context.node,
    configuration: configuration,
  );
}

class _Callout extends af.BlockComponentStatefulWidget {
  const _Callout({
    super.key,
    required super.node,
    required super.configuration,
  });

  @override
  State<_Callout> createState() => _CalloutState();
}

class _CalloutState extends State<_Callout>
    with
        af.SelectableMixin,
        af.DefaultSelectableMixin,
        af.BlockComponentConfigurable,
        af.BlockComponentBackgroundColorMixin,
        af.NestedBlockComponentStatefulWidgetMixin,
        af.BlockComponentTextDirectionMixin,
        af.BlockComponentAlignMixin {
  @override
  final forwardKey = GlobalKey(debugLabel: 'callout-rich-text');

  @override
  GlobalKey<State<StatefulWidget>> get containerKey => node.key;

  @override
  final blockComponentKey = GlobalKey(debugLabel: 'callout-component');

  @override
  af.BlockComponentConfiguration get configuration => widget.configuration;

  @override
  af.Node get node => widget.node;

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
    final style = editorState.editorStyle;
    return Padding(
      padding: padding,
      child: af.BlockSelectionContainer(
        key: blockComponentKey,
        node: node,
        delegate: this,
        listenable: editorState.selectionNotifier,
        remoteSelection: editorState.remoteSelections,
        blockColor: style.selectionColor,
        supportTypes: const [af.BlockSelectionType.block],
        child: Container(
          decoration: BoxDecoration(
            color: context.theme.colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(6),
          ),
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            textDirection: direction,
            children: [
              Text(
                DocumentCalloutKeys.pin,
                semanticsLabel: context.l10n.dailynotes.editorCallout,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: af.AppFlowyRichText(
                  key: forwardKey,
                  delegate: this,
                  node: node,
                  editorState: editorState,
                  placeholderText: placeholderText,
                  textSpanDecorator: (span) => span.updateTextStyle(
                    textStyleWithTextSpan(textSpan: span),
                  ),
                  textDirection: direction,
                  textAlign: alignment?.toTextAlign ?? textAlign,
                  cursorColor: style.cursorColor,
                  selectionColor: style.selectionColor,
                  cursorWidth: style.cursorWidth,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
