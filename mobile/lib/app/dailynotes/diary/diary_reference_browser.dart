import 'dart:async';

import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import '../../home/mod_continuous.dart' show ModDiary;

/// The failed diary stays on its route. Read only the local text projection,
/// without opening a second editor, following links or loading attachments.
class DiaryReferenceBrowser extends StatefulWidget {
  const DiaryReferenceBrowser({
    super.key,
    required this.repository,
    required this.draftId,
  });

  final DiaryRepository repository;
  final String draftId;

  @override
  State<DiaryReferenceBrowser> createState() => _DiaryReferenceBrowserState();
}

class _DiaryReferenceBrowserState extends State<DiaryReferenceBrowser> {
  final _search = TextEditingController();
  late final StreamSubscription<DiaryEvent> _changes;
  late final StreamSubscription<void> _archives;
  late Future<List<Diary>?> _entries;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _changes = widget.repository.diaryEvents.listen((_) => _reload());
    _archives = widget.repository.diaryArchiveChanges.listen((_) => _reload());
    _entries = _read();
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_archives.cancel());
    _search.dispose();
    super.dispose();
  }

  Future<List<Diary>?> _read() async {
    // A failed read can finish before the next frame attaches FutureBuilder.
    // Keep it distinct from a successful lookup with no eligible entries.
    try {
      return await _readAvailable();
    } catch (_) {
      return null;
    }
  }

  Future<List<Diary>> _readAvailable() async {
    final id = _selected;
    final draftId = widget.draftId;
    final repository = widget.repository;
    if (id == null) {
      final entries = await repository.getDiaryByCategory(archived: false);
      return entries.where((entry) => entry.id != draftId).toList();
    }
    // A list item may have disappeared before the tap was processed.
    final entry = await repository.getDiaryByBusinessId(id);
    if (entry == null ||
        entry.id != id ||
        entry.id == draftId ||
        !entry.show ||
        ModDiary.hideFromOrdinaryList(entry) ||
        await repository.isDiaryArchived(id)) {
      return const [];
    }
    return [entry];
  }

  void _reload() {
    if (!mounted) return;
    final next = _read();
    setState(() {
      _entries = next;
    });
  }

  void _select(String? id) {
    FocusScope.of(context).unfocus();
    _selected = id;
    _reload();
  }

  String _date(Diary entry) {
    final date = entry.time.toLocal();
    final local = MaterialLocalizations.of(context);
    return '${local.formatFullDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final reading = _selected != null;
    return PopScope(
      canPop: !reading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && reading) _select(null);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: reading ? BackButton(onPressed: () => _select(null)) : null,
          title: Text(t.diaryReferencesTitle),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(t.returnToNoteDraft),
            ),
          ],
        ),
        body: SafeArea(
          child: FutureBuilder<List<Diary>?>(
            future: _entries,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final entries = snapshot.data;
              if (entries == null) {
                return ListTile(
                  title: Text(t.diaryReferenceReadFailed),
                  trailing: TextButton(
                    onPressed: _reload,
                    child: Text(t.retry),
                  ),
                );
              }
              if (!reading) return _results(entries);
              if (entries.isEmpty) {
                return Center(child: Text(t.diaryReferenceUnavailable));
              }
              return _text(entries.single);
            },
          ),
        ),
      ),
    );
  }

  Widget _results(List<Diary> entries) {
    final t = context.l10n;
    final query = _search.text.trim().toLowerCase();
    final matches = query.isEmpty
        ? entries
        : entries
              .where(
                (entry) =>
                    entry.title.toLowerCase().contains(query) ||
                    entry.contentText.toLowerCase().contains(query),
              )
              .toList();
    return ListView.builder(
      key: const PageStorageKey('diary-reference-results'),
      padding: const EdgeInsets.all(16),
      itemCount: matches.isEmpty ? 3 : matches.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return Text(t.dailynotes.diaryReferencesHint);
        if (index == 1) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: t.dailynotes.diaryReferenceSearch,
                prefixIcon: const Icon(LucideIcons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: t.dailynotes.clearFolderSearch,
                        icon: const Icon(LucideIcons.x),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
          );
        }
        if (matches.isEmpty) {
          return Text(
            entries.isEmpty
                ? t.dailynotes.diaryReferencesEmpty
                : t.diary.searchNoResult,
          );
        }
        final entry = matches[index - 2];
        return ListTile(
          key: ValueKey(entry.id),
          contentPadding: EdgeInsets.zero,
          title: Text(
            entry.title.trim().isEmpty ? t.common.untitled : entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_date(entry)),
              Text(
                entry.contentText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          trailing: const Icon(LucideIcons.chevronRight),
          onTap: () => _select(entry.id),
        );
      },
    );
  }

  Widget _text(Diary entry) {
    final lines = entry.contentText.split('\n');
    final fonts = context.theme.typography;
    return ListView.builder(
      key: PageStorageKey('diary-reference-${entry.id}'),
      padding: const EdgeInsets.all(16),
      itemCount: lines.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_date(entry), style: fonts.labelMedium.onSurfaceVariant),
              if (entry.title.trim().isNotEmpty)
                Text(entry.title, style: fonts.headlineSmall.onSurface),
              const SizedBox(height: 16),
            ],
          );
        }
        return Text(
          entry.contentText.isEmpty
              ? context.l10n.dailynotes.noteVersionNoText
              : lines[index - 1],
          style: fonts.bodyLarge.onSurface,
        );
      },
    );
  }
}
