import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

String noteCardTitle(DailyNote note, String untitled) =>
    note.title.trim().isEmpty ? untitled : note.title;

// A phrase visible on a card can span several paragraphs in the document.
final _cardWhitespace = RegExp(r'\s+');
String _cardExcerpt(String body) => body.replaceAll(_cardWhitespace, ' ');

bool Function(DailyNote) noteCardMatcher(String query, String untitled) {
  final tagQuery = query.startsWith('#') ? query.substring(1).trim() : query;
  final checkExcerpt = query.contains(' ');
  return (note) =>
      query.isEmpty ||
      noteCardTitle(note, untitled).toLowerCase().contains(query) ||
      note.body.toLowerCase().contains(query) ||
      (checkExcerpt && _cardExcerpt(note.body).toLowerCase().contains(query)) ||
      (tagQuery.isNotEmpty &&
          note.tags.any((tag) => tag.toLowerCase().contains(tagQuery)));
}

class DailyNoteCard extends StatelessWidget {
  const DailyNoteCard({
    super.key,
    required this.note,
    required this.onTap,
    this.trailing,
    this.folderPath,
    this.recent = false,
  });
  final DailyNote note;
  final VoidCallback onTap;
  final Widget? trailing;
  final String? folderPath;
  final bool recent;

  @override
  Widget build(BuildContext context) {
    final date = note.updatedAt.toLocal();
    final time =
        '${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';
    final title = Text(
      noteCardTitle(note, context.l10n.dailynotes.untitledNote),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.theme.typography.titleSmall.onSurface,
    );
    final timestamp = Text(
      time,
      style: context.theme.typography.labelSmall.onSurfaceVariant,
    );
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (recent)
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    title,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [Flexible(child: timestamp), ?trailing],
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 8),
                    timestamp,
                    ?trailing,
                  ],
                ),
              if (folderPath case final path?)
                Text(
                  path,
                  style: context.theme.typography.labelSmall.onSurfaceVariant,
                ),
              if (note.body.trim().isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  _cardExcerpt(note.body),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.bodyMedium.onSurfaceVariant,
                ),
              ],
              if (note.tags.isNotEmpty) ...[
                const SizedBox(height: 7),
                if (note.tags.length <= 2)
                  Text(
                    [for (final tag in note.tags.take(2)) '#$tag'].join('  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.theme.typography.labelSmall.primary,
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          [for (final tag in note.tags.take(2)) '#$tag']
                              .join('  '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.theme.typography.labelSmall.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '+${note.tags.length - 2}',
                        maxLines: 1,
                        softWrap: false,
                        style: context.theme.typography.labelSmall.primary,
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
