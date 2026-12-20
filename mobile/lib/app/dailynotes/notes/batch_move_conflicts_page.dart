import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';

/// The failed selection stays fixed even if a note is renamed or moved again.
typedef BatchMoveConflict = ({
  String noteId,
  String title,
  String? excerpt,
  String reason,
});

class BatchMoveConflictsPage extends StatelessWidget {
  const BatchMoveConflictsPage({
    super.key,
    required this.store,
    required this.items,
    required this.source,
    required this.destination,
  });

  final DailyNotesStore store;
  final List<BatchMoveConflict> items;
  final String source;
  final String destination;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    return Scaffold(
      appBar: AppBar(title: Text(t.batchMoveConflicts)),
      body: SafeArea(
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final item = items[index];
            return ListTile(
              key: ValueKey(item.noteId),
              title: Text(item.title),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.excerpt case final excerpt?) Text(excerpt),
                  Text(item.reason),
                ],
              ),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: () {
                if (ModalRoute.of(context)?.isCurrent != true) return;
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => _ConflictDetails(
                      store: store,
                      item: item,
                      source: source,
                      destination: destination,
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ConflictDetails extends StatefulWidget {
  const _ConflictDetails({
    required this.store,
    required this.item,
    required this.source,
    required this.destination,
  });

  final DailyNotesStore store;
  final BatchMoveConflict item;
  final String source;
  final String destination;

  @override
  State<_ConflictDetails> createState() => _ConflictDetailsState();
}

class _ConflictDetailsState extends State<_ConflictDetails> {
  bool _reading = false;
  ({String title, String path})? _location;
  String? _error;

  Future<void> _checkLocation() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _location = null;
      _error = null;
    });
    final store = widget.store;
    try {
      await store.refresh();
      if (!mounted) return;
      final t = context.l10n.dailynotes;
      final note = store.unarchivedNotes
          .where((n) => n.id == widget.item.noteId)
          .firstOrNull;
      if (note == null) {
        _error = t.linkNoteUnavailable;
        return;
      }
      final folder = store.folderPathSnapshot(note.folderId);
      if (folder == null) {
        _error = t.batchMoveLocationUnknown;
        return;
      }
      _location = (
        title: note.title.trim().isEmpty ? t.untitledNote : note.title,
        path: folder.folderId == null ? t.uncategorized : folder.path,
      );
    } catch (_) {
      if (mounted) _error = context.l10n.common.loadFailed;
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final item = widget.item;
    final theme = Theme.of(context);
    Widget label(String text) => Text(text, style: theme.textTheme.labelLarge);
    return Scaffold(
      appBar: AppBar(title: Text(t.batchMoveDetails)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(item.title, style: theme.textTheme.titleLarge),
            if (item.excerpt case final excerpt?) Text(excerpt),
            const SizedBox(height: 16),
            Text(item.reason, style: TextStyle(color: theme.colorScheme.error)),
            Text(t.batchMoveConflictReview),
            const Divider(height: 32),
            label(t.batchMoveSource),
            Text(widget.source),
            const SizedBox(height: 12),
            label(t.batchMoveTarget),
            Text(widget.destination),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: _reading ? null : _checkLocation,
              child: Text(t.batchMoveCheckLocation),
            ),
            const SizedBox(height: 12),
            if (_reading) const LinearProgressIndicator(),
            if (_error case final error?)
              Semantics(liveRegion: true, child: Text(error)),
            if (_location case final location?)
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label(t.batchMoveCurrentLocation),
                    Text(location.title),
                    Text(location.path),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
