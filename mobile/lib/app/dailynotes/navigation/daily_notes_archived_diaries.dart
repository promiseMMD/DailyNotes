import 'dart:async';

import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

typedef _ArchivedDiaries = (List<Diary>, Map<String, String>);

class DailyNotesArchivedDiaries extends StatefulWidget {
  const DailyNotesArchivedDiaries({super.key, required this.refreshCount});

  final int refreshCount;

  @override
  State<DailyNotesArchivedDiaries> createState() =>
      _DailyNotesArchivedDiariesState();
}

class _DailyNotesArchivedDiariesState extends State<DailyNotesArchivedDiaries> {
  late final _diaries = getIt<DiaryRepository>();
  late final _categories = getIt<CategoryRepository>();
  late final List<StreamSubscription<dynamic>> _updates;
  late Future<_ArchivedDiaries> _data;
  bool _manualRetryActive = false;

  @override
  void initState() {
    super.initState();
    _updates = [
      _diaries.diaryArchiveChanges.listen((_) => _refresh()),
      _diaries.diaryEvents.listen((_) => _refresh()),
      _categories.categoryEvents.listen((_) => _refresh()),
    ];
    _data = _load();
  }

  @override
  void didUpdateWidget(covariant DailyNotesArchivedDiaries oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshCount != widget.refreshCount) _data = _load();
  }

  @override
  void dispose() {
    for (final subscription in _updates) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final next = _load();
    setState(() {
      _data = next;
    });
  }

  Future<void> _retry() async {
    if (_manualRetryActive || !mounted) return;
    _manualRetryActive = true;
    _refresh();
    try {
      await _data;
    } catch (_) {
      // FutureBuilder shows the error and allows a new explicit retry.
    } finally {
      _manualRetryActive = false;
    }
  }

  Future<_ArchivedDiaries> _load() async {
    final diaries = await _diaries.getDiaryByCategory(archived: true);
    if (diaries.isEmpty) return (diaries, const <String, String>{});
    return (
      diaries,
      {
        for (final category in await _categories.getAllCategories())
          category.id: category.categoryName,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            text.dailynotesNavigation.archiveLocalOnly,
            style: context.theme.typography.labelSmall.onSurfaceVariant,
          ),
        ),
        Expanded(
          child: FutureBuilder<_ArchivedDiaries>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                return ListTile(
                  title: Text(text.dailynotesNavigation.archiveLoadFailed),
                  trailing: TextButton(
                    onPressed: _retry,
                    child: Text(text.dailynotes.retry),
                  ),
                );
              }
              final result = snapshot.data;
              if (result == null) {
                return const Center(child: CircularProgressIndicator());
              }
              final (diaries, categories) = result;
              if (diaries.isEmpty) {
                return Center(
                  child: Text(text.dailynotesNavigation.archiveDiaryEmpty),
                );
              }
              return ListView.builder(
                key: const PageStorageKey('archive-diaries'),
                primary: false,
                itemCount: diaries.length,
                itemBuilder: (context, index) {
                  final diary = diaries[index];
                  final details = [
                    MaterialLocalizations.of(context)
                        .formatCompactDate(diary.time.toLocal()),
                    ?categories[diary.categoryId],
                    ...diary.tags.where(
                      (tag) => !tag.startsWith('__moodiary_mod_'),
                    ),
                  ];
                  return ListTile(
                    key: ValueKey('archive-diary-${diary.id}'),
                    leading: const Icon(LucideIcons.bookText),
                    title: Text(
                      diary.title.trim().isEmpty
                          ? text.common.untitled
                          : diary.title,
                    ),
                    subtitle: Text(details.join(' · ')),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => DiaryRoute(diaryId: diary.id).push(context),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
