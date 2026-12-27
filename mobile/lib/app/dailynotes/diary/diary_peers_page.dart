import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../notes/knowledge_topic_path.dart' show topicDisplayCodes;

/// A null tag selects the primary category, including uncategorized.
/// A tag spans categories but never includes archive or long-record entries.
class DiaryPeersPage extends ConsumerStatefulWidget {
  const DiaryPeersPage({
    super.key,
    required this.repository,
    required this.sourceId,
    required this.categoryId,
    required this.tag,
  });

  final DiaryRepository repository;
  final String sourceId;
  final String? categoryId;
  final String? tag;

  @override
  ConsumerState<DiaryPeersPage> createState() => _DiaryPeersPageState();
}

class _DiaryPeersPageState extends ConsumerState<DiaryPeersPage> {
  late final StreamSubscription<DiaryEvent> _changes;
  late final StreamSubscription<void> _archives;
  late Future<List<Diary>?> _entries;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    final repo = widget.repository;
    _changes = repo.diaryEvents.listen((_) => _reload());
    _archives = repo.diaryArchiveChanges.listen((_) => _reload());
    _entries = _read();
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_archives.cancel());
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    final next = _read();
    setState(() {
      _entries = next;
    });
  }

  bool _matches(Diary d) => widget.tag == null
      ? d.categoryId == widget.categoryId
      : d.tags.contains(widget.tag);

  Future<List<Diary>?> _read() async {
    final tag = widget.tag;
    try {
      final entries = tag == null
          ? await widget.repository.getDiaryByCategory(
              archived: false,
              categoryId: widget.categoryId,
              uncategorized: widget.categoryId == null,
            )
          : await widget.repository.getActiveOrdinaryDiariesByTag(tag);
      return entries.where(_matches).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> _open(Diary shown) async {
    if (_opening || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _opening = true;
    final read = _entries;
    try {
      final repo = widget.repository;
      final source = await repo.getActiveOrdinaryDiary(widget.sourceId);
      final target = await repo.getActiveOrdinaryDiary(shown.id);
      if (!mounted ||
          !identical(read, _entries) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (source == null ||
          !_matches(source) ||
          target != shown ||
          (widget.tag == null &&
              widget.categoryId != null &&
              ref.read(categoryByIdProvider(widget.categoryId)) == null)) {
        _reload();
        return;
      }
      await DiaryRoute(diaryId: shown.id).push<void>(context);
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.storeOpenFailed)),
        );
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final category = widget.tag == null && widget.categoryId != null
        ? ref.watch(categoryByIdProvider(widget.categoryId))?.categoryName
        : t.uncategorized;
    final heading = widget.tag == null ? category : '#${widget.tag}';
    return Scaffold(
      appBar: AppBar(
        title: Text(heading ?? context.l10n.diary.unknownCategory),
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
                title: Text(t.storeOpenFailed),
                trailing: TextButton(onPressed: _reload, child: Text(t.retry)),
              );
            }
            if (heading == null ||
                !entries.any((d) => d.id == widget.sourceId)) {
              return Center(child: Text(t.diaryReferenceUnavailable));
            }
            final others = entries
                .where((d) => d.id != widget.sourceId)
                .toList();
            if (others.isEmpty) {
              return Center(child: Text(t.diaryReferencesEmpty));
            }
            final titles = {
              for (final d in others)
                d.id: d.title.trim().isEmpty
                    ? context.l10n.common.untitled
                    : d.title.trim(),
            };
            final codes = topicDisplayCodes(titles);
            final dates = MaterialLocalizations.of(context);
            return ListView.builder(
              key: const PageStorageKey('diary-peers'),
              itemCount: others.length,
              itemBuilder: (context, index) {
                final d = others[index];
                final date = d.time.toLocal();
                return ListTile(
                  key: ValueKey(('diary-peer', d.id)),
                  title: Text(titles[d.id]!),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          dates.formatFullDate(date),
                          TimeOfDay.fromDateTime(date).format(context),
                          if (codes[d.id] case final code?) '#$code',
                        ].join(' · '),
                      ),
                      if (d.contentText.trim().isNotEmpty)
                        Text(
                          d.contentText.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => _open(d),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
