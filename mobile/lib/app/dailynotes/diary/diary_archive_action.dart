import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

class DiaryArchiveMenuOption extends StatelessWidget {
  const DiaryArchiveMenuOption({
    super.key,
    required this.state,
    required this.enabled,
    required this.onSelect,
  });

  final Future<bool> state;
  final bool enabled;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: state,
    builder: (context, snapshot) {
      final archived = snapshot.data;
      final text = context.l10n;
      return SimpleDialogOption(
        key: const ValueKey('diary-document-archive'),
        onPressed: enabled && archived != null
            ? () => onSelect(!archived)
            : null,
        child: switch (archived) {
          true => Text(text.dailynotes.unarchiveNote),
          false => Text(text.dailynotes.archiveNote),
          null when snapshot.hasError => Text(
            text.dailynotesNavigation.archiveLoadFailed,
          ),
          null => const SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(),
          ),
        },
      );
    },
  );
}

Future<void> changeDiaryArchive(
  BuildContext context,
  DiaryRepository repository,
  String id, {
  required bool archived,
}) async {
  final text = context.l10n.dailynotes;
  String status;
  try {
    await repository.setDiaryArchived(id, archived: archived);
    status = archived ? text.archiveSucceeded : text.unarchiveSucceeded;
  } catch (_) {
    status = archived ? text.archiveFailed : text.unarchiveFailed;
  }
  if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(status)));
  }
}

class LegacyDiaryArchiveButton extends StatefulWidget {
  const LegacyDiaryArchiveButton({
    super.key,
    required this.repository,
    required this.id,
  });

  final DiaryRepository repository;
  final String id;

  @override
  State<LegacyDiaryArchiveButton> createState() =>
      _LegacyDiaryArchiveButtonState();
}

class _LegacyDiaryArchiveButtonState extends State<LegacyDiaryArchiveButton> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = widget.repository.isDiaryArchived(widget.id);
      final archive = await showDialog<bool>(
        context: context,
        requestFocus: false,
        builder: (dialog) => SimpleDialog(
          title: Text(dialog.l10n.dailynotes.documentActions),
          children: [
            DiaryArchiveMenuOption(
              state: state,
              enabled: true,
              onSelect: (value) => Navigator.pop(dialog, value),
            ),
          ],
        ),
      );
      if (mounted && archive != null) {
        await changeDiaryArchive(
          context,
          widget.repository,
          widget.id,
          archived: archive,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.l10n.dailynotes.documentActions,
    onPressed: _busy ? null : _open,
    icon: const Icon(LucideIcons.ellipsis),
  );
}
