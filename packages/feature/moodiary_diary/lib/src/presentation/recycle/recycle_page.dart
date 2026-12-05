import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_utils/moodiary_utils.dart';

class RecyclePage extends ConsumerStatefulWidget {
  /// A scoped, restore-only view. Only records matching this filter can be
  /// browsed or selected in this view.
  final bool Function(Diary)? restoreFilter;

  const RecyclePage({super.key, this.restoreFilter});

  @override
  ConsumerState<RecyclePage> createState() => _RecyclePageState();
}

class _RecyclePageState extends ConsumerState<RecyclePage> {
  late final _repository = getIt<DiaryRepository>();
  final _selected = <String, Diary>{};
  var _managing = false;
  var _restoring = false;

  Future<String?> _restoreSnapshot(
    Diary diary,
    Translations translations,
  ) async {
    final text = translations.dailynotesNavigation;
    try {
      final updated = await _repository.updateADiaryIfCurrent(
        newDiary: touched(diary.copyWith(show: true)),
        expectedSnapshot: diary,
        index: .skip,
      );
      return updated ? null : text.recycleRevisionConflict;
    } catch (error, stack) {
      logger.e('Diary restore failed', error: error, stackTrace: stack);
      return text.restoreFailed;
    }
  }

  Future<void> _restoreSelected(List<Diary> visible) async {
    final selection = [for (final diary in visible) ?_selected[diary.id]];
    if (_restoring || selection.isEmpty) return;
    final translations = context.l10n;
    final text = translations.dailynotesNavigation;
    final untitled = translations.common.untitled;
    setState(() => _restoring = true);

    final failures = <(String, String)>[];
    for (final diary in selection) {
      final reason = await _restoreSnapshot(diary, translations);
      if (reason != null) {
        failures.add((diary.title.isEmpty ? untitled : diary.title, reason));
      }
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _restoring = false;
    });
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.recycleRestoreResult),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text.recycleRestoreCounts(
                  restored: selection.length - failures.length,
                  failed: failures.length,
                ),
              ),
              for (final (title, reason) in failures)
                Padding(
                  padding: const .only(top: 8),
                  child: Text('$title\n$reason'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.recycleDone),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(recycleBinDiariesProvider);
    final text = context.l10n.dailynotesNavigation;
    final filter = widget.restoreFilter;
    final diaries = async.value ?? const <Diary>[];
    final visible = filter == null ? diaries : diaries.where(filter).toList();
    final selectedCount = visible
        .where((diary) => _selected.containsKey(diary.id))
        .length;
    final allSelected = visible.isNotEmpty && selectedCount == visible.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          filter == null ? context.l10n.diary.recycleTitle : text.diaryRecycle,
        ),
        actions: [
          if (filter != null && (visible.isNotEmpty || _managing))
            TextButton(
              onPressed: _restoring
                  ? null
                  : () => setState(() {
                      _selected.clear();
                      _managing = !_managing;
                    }),
              child: Text(_managing ? text.recycleDone : text.recycleManage),
            )
          else if (filter == null && visible.isNotEmpty)
            IconButton(
              tooltip: context.l10n.diary.recycleClear,
              icon: const Icon(LucideIcons.eraser),
              onPressed: () => _onClear(context, ref, visible.length),
            ),
        ],
      ),
      body: async.buildLoading(
        data: (_) => Column(
          children: [
            if (_managing)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _restoring || visible.isEmpty
                        ? null
                        : () => setState(() {
                            if (allSelected) {
                              _selected.clear();
                            } else {
                              for (final diary in visible) {
                                _selected.putIfAbsent(diary.id, () => diary);
                              }
                            }
                          }),
                    child: Text(
                      allSelected
                          ? text.recycleDeselectAll
                          : text.recycleSelectAll,
                    ),
                  ),
                  FilledButton(
                    onPressed: _restoring || selectedCount == 0
                        ? null
                        : () => _restoreSelected(visible),
                    child: Text(
                      _restoring
                          ? text.recycleRestoring
                          : text.recycleRestoreSelected(count: selectedCount),
                    ),
                  ),
                ],
              ),
            Expanded(
              child: visible.isEmpty
                  ? _Empty()
                  : ListView.separated(
                      padding: const .all(12),
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final diary = visible[index];
                        if (_managing) {
                          return CheckboxListTile(
                            key: ValueKey(diary.id),
                            dense: true,
                            title: Text(
                              diary.title.isEmpty
                                  ? context.l10n.common.untitled
                                  : diary.title,
                            ),
                            subtitle: Text(TimeFormat.listDateTime(diary.time)),
                            value: _selected.containsKey(diary.id),
                            onChanged: _restoring
                                ? null
                                : (value) => setState(() {
                                    if (value == true) {
                                      _selected[diary.id] = diary;
                                    } else {
                                      _selected.remove(diary.id);
                                    }
                                  }),
                          );
                        }
                        return _RecycleTile(
                          diary: diary,
                          onRestore: () => _onRestore(context, ref, diary),
                          onDelete: filter == null
                              ? () => _onPermanentDelete(context, ref, diary)
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onRestore(
    BuildContext context,
    WidgetRef ref,
    Diary diary,
  ) async {
    if (widget.restoreFilter != null) {
      final failure = await _restoreSnapshot(diary, context.l10n);
      if (failure == null) {
        toast.success(message: l10n.diary.recycleRestored);
      } else {
        toast.error(message: failure);
      }
      return;
    }
    final ok = await ref
        .read(recycleBinDiariesProvider.notifier)
        .restore(diary);
    if (ok) {
      toast.success(message: l10n.diary.recycleRestored);
    } else {
      toast.error(message: l10n.diary.recycleRestoreFailed);
    }
  }

  Future<void> _onPermanentDelete(
    BuildContext context,
    WidgetRef ref,
    Diary diary,
  ) async {
    final confirmed = await MAlert.confirm(
      context,
      title: l10n.diary.recyclePurgeTitle,
      message: l10n.diary.recyclePurgeMessage,
      confirmLabel: l10n.diary.recyclePurgeConfirm,
      isDestructive: true,
    );
    if (!confirmed) return;
    final ok = await ref
        .read(recycleBinDiariesProvider.notifier)
        .permanentDelete(diary.id);
    if (ok) {
      toast.success(message: l10n.diary.recyclePurged);
    } else {
      toast.error(message: l10n.diary.recyclePurgeFailed);
    }
  }

  Future<void> _onClear(BuildContext context, WidgetRef ref, int total) async {
    final confirmed = await MAlert.confirm(
      context,
      title: l10n.diary.recycleClearTitle,
      message: l10n.diary.recycleClearMessage(count: total),
      confirmLabel: l10n.diary.recycleClearConfirm,
      isDestructive: true,
    );
    if (!confirmed) return;
    final count = await ref.read(recycleBinDiariesProvider.notifier).clear();
    toast.success(message: l10n.diary.recycleCleared(count: count));
  }
}

class _Empty extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: .min,
        children: [
          Icon(
            LucideIcons.trash2,
            size: 48,
            color: context.theme.colors.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.diary.recycleEmpty,
            style: context.theme.typography.titleMedium.onSurface,
          ),
        ],
      ),
    );
  }
}

class _RecycleTile extends StatelessWidget {
  final Diary diary;
  final VoidCallback onRestore;
  final VoidCallback? onDelete;

  const _RecycleTile({
    required this.diary,
    required this.onRestore,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final typo = context.theme.typography;
    return Card(
      margin: .zero,
      child: Padding(
        padding: const .all(12),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Text(
              diary.title.isEmpty ? context.l10n.common.untitled : diary.title,
              style: typo.titleMedium.onSurface,
              maxLines: 1,
              overflow: .ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              TimeFormat.listDateTime(diary.time),
              style: typo.labelSmall.onSurfaceVariant,
            ),
            if (diary.contentText.isNotEmpty) ...[
              const SizedBox(height: 8),
              MediaMarkedText(
                diary.contentText.trim(),
                style: typo.bodyMedium.onSurface,
                maxLines: 2,
                overflow: .ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: .end,
              children: [
                TextButton.icon(
                  onPressed: onRestore,
                  icon: const Icon(LucideIcons.undo2),
                  label: Text(context.l10n.diary.recycleRestore),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 4),
                  TextButton.icon(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(foregroundColor: colors.error),
                    icon: const Icon(LucideIcons.trash2),
                    label: Text(context.l10n.diary.recyclePurgeConfirm),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
