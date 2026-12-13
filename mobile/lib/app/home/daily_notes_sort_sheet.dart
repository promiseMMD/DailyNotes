import 'package:moodiary_diary/moodiary_diary.dart' show DiaryDateLayout;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

/// Layout and ordering stay independent; neither edits diary content.
Future<void> showDailyNotesDiarySort(
  BuildContext context, {
  required DiaryDateLayout? currentLayout,
  required ValueChanged<DiaryDateLayout> onLayout,
}) => MSheet.show<void>(
  context,
  builder: (context) {
    final t = context.l10n;
    String layoutLabel(DiaryDateLayout layout) => switch (layout) {
      .continuous => t.dailynotes.diaryDateContinuous,
      .dateRail => t.dailynotes.diaryDateRail,
      .monthHierarchy => t.dailynotes.diaryDateMonth,
    };
    String sortLabel(DiarySort sort) => sort == DiarySort.timeDesc
        ? t.diary.sortNewestFirst
        : t.diary.sortOldestFirst;

    return MSheetScaffold<void>(
      title: t.diary.sortTitle,
      icon: LucideIcons.arrowDownUp,
      child: ValueListenableBuilder<int>(
        valueListenable: MoodiaryKVs.homeSortMode.getNotifier(),
        builder: (context, selected, _) => Column(
          mainAxisSize: .min,
          children: [
            ExpansionTile(
              title: Text(t.dailynotes.diaryDateLayout),
              subtitle: currentLayout == null
                  ? null
                  : Text(layoutLabel(currentLayout)),
              children: [
                for (final layout in DiaryDateLayout.values)
                  MSheetOptionTile<DiaryDateLayout>(
                    option: MSheetOption(
                      value: layout,
                      label: layoutLabel(layout),
                    ),
                    selected: currentLayout == layout,
                    onTap: () {
                      onLayout(layout);
                      Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
            ExpansionTile(
              title: Text(t.dailynotes.diaryOrderGroup),
              subtitle: Text(sortLabel(DiarySort.getType(selected))),
              children: [
                for (final sort in [DiarySort.timeDesc, DiarySort.timeAsc])
                  MSheetOptionTile<int>(
                    option: MSheetOption(
                      value: sort.number,
                      label: sortLabel(sort),
                      icon: sort == DiarySort.timeDesc
                          ? LucideIcons.arrowDown
                          : LucideIcons.arrowUp,
                    ),
                    selected: selected == sort.number,
                    onTap: () {
                      MoodiaryKVs.homeSortMode.set(sort.number);
                      Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  },
);
