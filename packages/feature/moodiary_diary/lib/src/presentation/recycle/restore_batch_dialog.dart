import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

typedef RestoreBatchIssue<T> = ({
  T id,
  String label,
  String reason,
  bool retryable,
});

/// Only the caller holds the original snapshots and can perform a restore.
/// A second result is read-only, even when some items still failed.
Future<({Set<T> retry, bool open})?> showRestoreBatchResult<T extends Object>(
  BuildContext context, {
  required int restored,
  required List<RestoreBatchIssue<T>> failures,
  required bool allowRetry,
  List<String> scope = const [],
  String? openLabel,
}) {
  final t = context.l10n;
  final text = t.dailynotesNavigation;
  final selected = <T>{};
  final candidates = failures.where((item) => item.retryable).toList();
  final canRetry = allowRetry && candidates.isNotEmpty;
  var confirming = false;
  var submitted = false;
  return showDialog<({Set<T> retry, bool open})>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        void finish({bool open = false, bool retry = false}) {
          if (submitted) return;
          submitted = true;
          Navigator.pop(dialog, (
            retry: retry ? Set<T>.of(selected) : <T>{},
            open: open,
          ));
        }

        return AlertDialog(
          scrollable: true,
          title: Text(
            confirming
                ? t.dailynotes.batchMoveRetrySelected
                : text.recycleRestoreResult,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in scope) Text(line),
              if (confirming) ...[
                for (final item in candidates)
                  if (selected.contains(item.id)) Text(item.label),
              ] else ...[
                Text(
                  text.recycleRestoreCounts(
                    restored: restored,
                    failed: failures.length,
                  ),
                ),
                for (final item in failures)
                  if (!item.retryable)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.label),
                      subtitle: Text(item.reason),
                    ),
                if (candidates.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    key: const Key('restore-failure-details'),
                    title: Text(t.dailynotes.batchMoveFailureDetails),
                    children: [
                      for (final item in candidates)
                        if (canRetry)
                          CheckboxListTile(
                            key: ValueKey(item.id),
                            contentPadding: EdgeInsets.zero,
                            title: Text(item.label),
                            subtitle: Text(item.reason),
                            value: selected.contains(item.id),
                            onChanged: (checked) => update(() {
                              if (checked == true) {
                                selected.add(item.id);
                              } else {
                                selected.remove(item.id);
                              }
                            }),
                          )
                        else
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(item.label),
                            subtitle: Text(item.reason),
                          ),
                    ],
                  ),
              ],
            ],
          ),
          actions: confirming
              ? [
                  TextButton(
                    onPressed: () => update(() => confirming = false),
                    child: Text(t.common.cancel),
                  ),
                  FilledButton(
                    onPressed: () => finish(retry: true),
                    child: Text(
                      text.recycleRestoreSelected(count: selected.length),
                    ),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: () => finish(),
                    child: Text(text.recycleDone),
                  ),
                  if (openLabel != null)
                    TextButton(
                      onPressed: () => finish(open: true),
                      child: Text(openLabel),
                    ),
                  if (canRetry)
                    TextButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => update(() => confirming = true),
                      child: Text(t.dailynotes.batchMoveRetrySelected),
                    ),
                ],
        );
      },
    ),
  );
}
