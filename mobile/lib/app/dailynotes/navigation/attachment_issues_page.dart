import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'local_attachment_inspection.dart';

enum _Filter { all, missing, unverified }

/// A snapshot of the last user-initiated check. Browsing has no file resolver
/// or database connection and cannot inspect or modify attachments.
class AttachmentIssuesPage extends StatefulWidget {
  const AttachmentIssuesPage({
    super.key,
    required this.result,
    required this.checkedAt,
  });

  final LocalAttachmentInspection result;
  final String checkedAt;

  @override
  State<AttachmentIssuesPage> createState() => _AttachmentIssuesPageState();
}

class _AttachmentIssuesPageState extends State<AttachmentIssuesPage> {
  var _filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final result = widget.result;
    final rows = _filter == _Filter.all
        ? result.issues
        : result.issues
              .where((issue) {
                final missing = issue.reason == AttachmentIssueReason.notFound;
                return _filter == _Filter.missing ? missing : !missing;
              })
              .toList(growable: false);
    final filters = {
      _Filter.all: text.attachmentAllIssues(count: result.issues.length),
      if (result.missing > 0)
        _Filter.missing: text.attachmentMissing(count: result.missing),
      if (result.unverified > 0)
        _Filter.unverified: text.attachmentUnverified(count: result.unverified),
    };

    return Scaffold(
      appBar: AppBar(title: Text(text.attachmentIssues)),
      body: ListView.builder(
        key: ValueKey(_filter),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        itemCount: rows.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(text.healthLastCheck(time: widget.checkedAt)),
                Text(
                  text.attachmentFileCounts(
                    present: result.present,
                    missing: result.missing,
                    unverified: result.unverified,
                  ),
                  style: context.theme.typography.titleSmall.onSurface,
                ),
                Text(text.attachmentFileScope),
                if (filters.length > 2)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final choice in filters.entries)
                        ChoiceChip(
                          label: Text(choice.value),
                          selected: _filter == choice.key,
                          onSelected: (_) =>
                              setState(() => _filter = choice.key),
                        ),
                    ],
                  ),
              ],
            );
          }

          final issue = rows[index - 1];
          final kind = switch (issue.kind) {
            .image => text.attachmentImage,
            .audio => context.l10n.common.audio,
            .video => context.l10n.common.video,
            .file => text.attachmentFile,
            null => text.attachmentUnknownKind,
          };
          final reason = switch (issue.reason) {
            .notFound => text.attachmentNotFound,
            .invalidName => text.attachmentInvalidName,
            .unsupportedKind => text.attachmentUnsupportedKind,
            .accessFailed => text.attachmentAccessFailed,
            .notFile => text.attachmentNotFile,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(),
              Text(
                '$kind · $reason',
                style: context.theme.typography.labelLarge.onSurfaceVariant,
              ),
              Text(issue.name ?? text.attachmentHiddenName),
            ],
          );
        },
      ),
    );
  }
}
