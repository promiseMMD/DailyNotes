import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../editor/document_canvas.dart';
import '../editor/document_history_actions.dart';
import '../editor/document_simple_table.dart';
import '../editor/document_simple_table_preview.dart';

/// Isolated preview: never reads or writes the user's saved notes.
class AppFlowyPreviewPage extends StatefulWidget {
  const AppFlowyPreviewPage({super.key});

  @override
  State<AppFlowyPreviewPage> createState() => _AppFlowyPreviewPageState();
}

class _AppFlowyPreviewPageState extends State<AppFlowyPreviewPage> {
  final EditorState _editor = EditorState.blank(withInitialText: true);
  final FocusNode _focus = FocusNode(debugLabel: 'preview-document');
  late final EditorScrollController _scroll = EditorScrollController(
    editorState: _editor,
  );

  void _showTablePreview() {
    final node = createDocumentSimpleTable();
    for (var row = 0; row < node.children.length; row++) {
      for (
        var column = 0;
        column < node.children[row].children.length;
        column++
      ) {
        node.children[row].children[column].children.single.updateAttributes({
          blockComponentDelta:
              (Delta()..insert('${String.fromCharCode(65 + column)}${row + 1}'))
                  .toJson(),
        });
      }
    }
    final table = readPlainSimpleTablePreview(node.toJson());
    if (table == null) return;
    final text = context.l10n.dailynotes;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        scrollable: true,
        title: Text(text.simpleTablePreview),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text.simpleTablePreviewNotice),
            const SizedBox(height: 16),
            DocumentSimpleTablePreview(table: table),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.confirm),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    _editor.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotes;
    return Scaffold(
      appBar: AppBar(
        title: Text(text.editorPreview),
        actions: [
          IconButton(
            key: const ValueKey('simple-table-preview-button'),
            tooltip: text.simpleTablePreview,
            onPressed: _showTablePreview,
            icon: const Icon(LucideIcons.table),
          ),
          DocumentHistoryActions(editor: _editor, editable: true),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(text.editorPreviewNotice),
            ),
            Expanded(
              child: DailyNotesDocumentCanvas(
                editor: _editor,
                focusNode: _focus,
                scrollController: _scroll,
                editable: true,
                tableMode: DocumentTableMode.preview,
                enableClipboardPreview: true,
                showHistoryActionsInToolbar: false,
                autoFocus: true,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
