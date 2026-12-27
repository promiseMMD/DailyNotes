import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_callout_model.dart';
import 'document_code_language.dart';
import 'document_code_model.dart';
import 'document_toggle_block.dart';
import 'document_toggle_model.dart';

/// Renders a saved document using the caller’s format-specific decoder. No editor, draft or save hook.
class ReadOnlyDocument extends StatefulWidget {
  const ReadOnlyDocument({
    super.key,
    required this.raw,
    required this.decode,
    required this.fallback,
    required this.selectable,
  });

  final af.Document Function(String) decode;
  final Widget Function() fallback;
  final bool selectable;

  final String raw;

  @override
  State<ReadOnlyDocument> createState() => _ReadOnlyDocumentState();
}

class _ReadOnlyDocumentState extends State<ReadOnlyDocument> {
  final _folds = DocumentToggleController();
  af.Document? _document;

  void _load() {
    try {
      _document = widget.decode(widget.raw);
    } on FormatException {
      _document = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ReadOnlyDocument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.raw != widget.raw) {
      _document?.dispose();
      _load();
    }
  }

  @override
  void dispose() {
    _document?.dispose();
    _folds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doc = _document;
    if (doc == null) return widget.fallback();
    final blocks = _blocks(doc.root.children, 0);
    return blocks.length == 1
        ? blocks.single
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: blocks,
          );
  }

  // Keep consecutive text blocks selectable together. Only split where a
  // separate control or block decoration is needed.
  List<Widget> _blocks(Iterable<af.Node> nodes, int depth) {
    final result = <Widget>[];
    final lines = <TextSpan>[];
    var styled = false;
    void flush() {
      if (lines.isEmpty) return;
      final span = TextSpan(children: lines.toList());
      result.add(
        styled
            ? _rich(span)
            : widget.selectable
            ? SelectableText(span.toPlainText())
            : Text(span.toPlainText()),
      );
      lines.clear();
      styled = false;
    }

    final inset = 12.0 * depth.clamp(0, 5);
    int? number;
    for (final node in nodes) {
      final type = node.type;
      if (type == af.NumberedListBlockKeys.type) {
        final start = node.attributes[af.NumberedListBlockKeys.number];
        number = number == null ? (start is int ? start : 1) : number + 1;
      } else {
        number = null;
      }
      final delta = node.delta;
      if (type == af.DividerBlockKeys.type) {
        flush();
        result.add(const Divider());
      } else if (delta != null) {
        final heading =
            type == af.HeadingBlockKeys.type ||
            (type == DocumentToggleKeys.type &&
                node.attributes[DocumentToggleKeys.level] != null);
        final text = _text(delta, heading: heading);
        if (type == DocumentToggleKeys.type ||
            type == DocumentCodeKeys.type ||
            type == DocumentCalloutKeys.type ||
            type == af.QuoteBlockKeys.type) {
          flush();
          result.add(
            Padding(
              padding: EdgeInsetsDirectional.only(
                start: inset,
                top: 4,
                bottom: 4,
              ),
              child: _special(node, text),
            ),
          );
          if (type == DocumentToggleKeys.type && _folds.isCollapsed(node)) {
            continue;
          }
        } else {
          final marker = switch (type) {
            af.BulletedListBlockKeys.type => '• ',
            af.NumberedListBlockKeys.type => '$number. ',
            af.TodoListBlockKeys.type =>
              switch (node.attributes[af.TodoListBlockKeys.checked]) {
                true => '[x] ',
                false => '[ ] ',
                _ => '',
              },
            _ => '',
          };
          if (lines.isNotEmpty) lines.add(const TextSpan(text: '\n'));
          if (depth > 0 || marker.isNotEmpty) {
            lines.add(TextSpan(text: '${'  ' * depth.clamp(0, 5)}$marker'));
          }
          lines.add(text);
          styled |= heading || marker.isNotEmpty || text.children != null;
        }
      }
      if (node.children.isNotEmpty) {
        flush();
        result.addAll(_blocks(node.children, depth + 1));
      }
    }
    flush();
    return result;
  }

  Widget _rich(TextSpan span, {TextStyle? style}) => widget.selectable
      ? SelectableText.rich(span, style: style)
      : Text.rich(span, style: style);

  Widget _special(af.Node node, TextSpan text) {
    final colors = Theme.of(context).colorScheme;
    if (node.type == DocumentToggleKeys.type) {
      final hidden = _folds.isCollapsed(node);
      final t = context.l10n.dailynotes;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            tooltip: hidden ? t.toggleExpand : t.toggleCollapse,
            icon: Icon(
              hidden ? LucideIcons.chevronRight : LucideIcons.chevronDown,
            ),
            onPressed: node.children.isEmpty
                ? null
                : () => setState(() => _folds.setCollapsed(node, !hidden)),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _rich(text),
            ),
          ),
        ],
      );
    }
    final code = node.type == DocumentCodeKeys.type;
    final quote = node.type == af.QuoteBlockKeys.type;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: code
            ? colors.surfaceContainer
            : quote
            ? null
            : colors.secondaryContainer,
        border: quote
            ? BorderDirectional(
                start: BorderSide(color: colors.primary, width: 3),
              )
            : null,
      ),
      child: code
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  documentCodeLanguageLabel(
                    context,
                    node.attributes[DocumentCodeKeys.language] as String?,
                  ),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                _rich(text, style: const TextStyle(fontFamily: 'monospace')),
              ],
            )
          : quote
          ? _rich(text)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('${DocumentCalloutKeys.pin} '),
                Expanded(child: _rich(text)),
              ],
            ),
    );
  }
}

TextSpan _text(af.Delta delta, {required bool heading}) {
  final style = heading ? const TextStyle(fontWeight: FontWeight.bold) : null;
  if (delta.every((op) => op.attributes?.isNotEmpty != true)) {
    return TextSpan(text: delta.toPlainText(), style: style);
  }
  return TextSpan(
    style: style,
    children: [
      for (final op in delta.whereType<af.TextInsert>())
        TextSpan(text: op.text, style: _inlineStyle(op.attributes)),
    ],
  );
}

TextStyle _inlineStyle(Map<String, dynamic>? attributes) {
  final decorations = [
    if (attributes?[af.AppFlowyRichTextKeys.underline] == true)
      TextDecoration.underline,
    if (attributes?[af.AppFlowyRichTextKeys.strikethrough] == true)
      TextDecoration.lineThrough,
  ];
  return TextStyle(
    fontWeight: attributes?[af.AppFlowyRichTextKeys.bold] == true
        ? FontWeight.bold
        : null,
    fontStyle: attributes?[af.AppFlowyRichTextKeys.italic] == true
        ? FontStyle.italic
        : null,
    fontFamily: attributes?[af.AppFlowyRichTextKeys.code] == true
        ? 'monospace'
        : null,
    decoration: decorations.isEmpty
        ? null
        : TextDecoration.combine(decorations),
  );
}
