import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../dailynotes/data/daily_notes_store.dart';

Future<void> commitLongRecordArchive(
  BuildContext context,
  DailyNotesStore store,
  String topicId, {
  required bool archived,
}) async {
  final text = context.l10n.dailynotes;
  String message;
  try {
    await store.setLongRecordArchived(topicId, archived: archived);
    message = archived ? text.archiveSucceeded : text.unarchiveSucceeded;
  } catch (_) {
    message = archived ? text.archiveFailed : text.unarchiveFailed;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}
