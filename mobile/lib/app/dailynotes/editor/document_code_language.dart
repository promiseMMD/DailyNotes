import 'package:moodiary_components/moodiary_components.dart'
    show codeHighlighter;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

/// The result itself is null on cancel. A null language means plain text.
typedef DocumentCodeLanguageChoice = ({String? language});

String documentCodeLanguageLabel(BuildContext context, String? key) {
  if (key == null || key.isEmpty || key == 'plaintext') {
    return context.l10n.dailynotes.editorCodePlainText;
  }
  return codeHighlighter.getLanguage(key)?.name ?? key;
}

class DocumentCodeLanguagePage extends StatefulWidget {
  const DocumentCodeLanguagePage({super.key, required this.current});

  final String? current;

  @override
  State<DocumentCodeLanguagePage> createState() =>
      _DocumentCodeLanguagePageState();
}

class _DocumentCodeLanguagePageState extends State<DocumentCodeLanguagePage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final current = widget.current;
    final languages = codeHighlighter.listLanguages();
    final currentMode = current == null
        ? null
        : codeHighlighter.getLanguage(current);
    final selectedKey = current == null || current.isEmpty
        ? 'plaintext'
        : languages.firstWhere(
            (key) => identical(codeHighlighter.getLanguage(key), currentMode),
            orElse: () => current,
          );
    // Show the current choice first, including imported names with no grammar.
    // Choosing it again must not rewrite an alias or a legacy value.
    final query = _search.text.trim().toLowerCase();
    final matchingMode = codeHighlighter.getLanguage(query);
    final choices = <String>{selectedKey, 'plaintext', ...languages}
        .where(
          (key) =>
              key.toLowerCase().contains(query) ||
              documentCodeLanguageLabel(
                context,
                key,
              ).toLowerCase().contains(query) ||
              (matchingMode != null &&
                  identical(matchingMode, codeHighlighter.getLanguage(key))),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(t.editorCodeLanguage)),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                key: const ValueKey('code-language-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: t.editorCodeSearch,
                  prefixIcon: const Icon(LucideIcons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: t.editorCodeClearSearch,
                          icon: const Icon(LucideIcons.x),
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
            ),
            Expanded(
              child: choices.isEmpty
                  ? Center(child: Text(t.editorCodeNoMatches))
                  : ListView.builder(
                      key: ValueKey(query),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: choices.length,
                      itemBuilder: (context, index) {
                        final key = choices[index];
                        final selected = selectedKey == key;
                        final language = key == 'plaintext' ? null : key;
                        return ListTile(
                          key: ValueKey('code-language-option-$key'),
                          title: Text(documentCodeLanguageLabel(context, key)),
                          selected: selected,
                          trailing: selected
                              ? const Icon(LucideIcons.check)
                              : null,
                          onTap: () {
                            if (ModalRoute.of(context)?.isCurrent != true) {
                              return;
                            }
                            Navigator.pop<DocumentCodeLanguageChoice>(context, (
                              language: selected ? current : language,
                            ));
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
