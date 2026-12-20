import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_diary/moodiary_diary.dart' show ViewModeSheet;
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/settings/setting_routes.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import 'daily_notes_archive_page.dart';
import 'daily_notes_calendar_page.dart';
import 'daily_notes_category_page.dart';
import 'daily_notes_health_page.dart';
import 'daily_notes_profile_page.dart';
import 'daily_notes_recent_page.dart';
import 'recent_visits.dart';
import 'theme_style_preference.dart';

class DailyNotesDrawer extends StatelessWidget {
  final DailyNotesStore store;

  final DailyNotesStyle style;
  final ValueChanged<DailyNotesStyle>? onStyleChanged;

  const DailyNotesDrawer({
    super.key,
    required this.store,
    this.style = DailyNotesStyle.c,
    this.onStyleChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final changeStyle = onStyleChanged;
    final styleTitle = chinese ? '界面风格' : 'Interface style';

    String styleName(DailyNotesStyle choice) => switch (choice) {
      DailyNotesStyle.a => chinese ? 'A · 极简文档风' : 'A · Minimal document',
      DailyNotesStyle.b => chinese ? 'B · 轻量现代风' : 'B · Light modern',
      DailyNotesStyle.c => chinese ? 'C · 卡片工作台风' : 'C · Card workspace',
      DailyNotesStyle.d => chinese ? 'D · 柔和浮层风' : 'D · Soft layers',
    };

    void open(Widget page) {
      final navigator = Navigator.of(context);
      navigator.pop();
      navigator.push(MaterialPageRoute<void>(builder: (_) => page));
    }

    void route(MoodiaryRouteBase destination) {
      Navigator.of(context).pop();
      destination.push(context);
    }

    Widget item(String label, IconData icon, VoidCallback action) => ListTile(
      dense: true,
      leading: Icon(icon, size: 21),
      title: Text(label),
      onTap: action,
    );

    // Keep the existing scroll surface usable when fixed text would consume
    // the drawer. Allow room for enlarged labels as well as system insets.
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).vertical;
    final compact = height < MediaQuery.textScalerOf(context).scale(14) * 30;
    final brand = Text(
      'DailyNotes',
      style: context.theme.typography.titleLarge.emphasized.onSurface,
    );
    final preview = Text(
      text.preview,
      style: context.theme.typography.labelMedium.onSurfaceVariant,
    );
    final notice = Padding(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 6, compact ? 12 : 20, 10),
      child: Text(
        text.localOnlyWarning,
        style: context.theme.typography.labelSmall.onSurfaceVariant,
      ),
    );

    return Drawer(
      width: MediaQuery.sizeOf(context).width * .75,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [brand, const SizedBox(height: 4), preview],
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  if (compact) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [brand, preview],
                      ),
                    ),
                    notice,
                  ],
                  item(
                    text.profile,
                    LucideIcons.circleUser,
                    () => open(DailyNotesProfilePage(store: store)),
                  ),
                  item(
                    text.sync,
                    LucideIcons.refreshCw,
                    () => route(const BackupSyncRoute()),
                  ),
                  item(text.customize, LucideIcons.palette, () {
                    Navigator.of(context).pop();
                    var choosingStyle = false;
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (sheetContext) => SafeArea(
                        child: StatefulBuilder(
                          builder: (sheetContext, update) => ListView(
                            shrinkWrap: true,
                            children: choosingStyle && changeStyle != null
                                ? [
                                    ListTile(title: Text(styleTitle)),
                                    for (final choice in DailyNotesStyle.values)
                                      ListTile(
                                        key: ValueKey(
                                          'daily-notes-style-${choice.code}',
                                        ),
                                        title: Text(styleName(choice)),
                                        selected: choice == style,
                                        trailing: choice == style
                                            ? const Icon(LucideIcons.check)
                                            : null,
                                        onTap: () {
                                          changeStyle(choice);
                                          Navigator.of(sheetContext).pop();
                                        },
                                      ),
                                  ]
                                : [
                                    ListTile(
                                      leading: const Icon(LucideIcons.palette),
                                      title: Text(
                                        sheetContext.l10n.app.accentTitle,
                                      ),
                                      onTap: () {
                                        final router = GoRouter.of(
                                          sheetContext,
                                        );
                                        Navigator.of(sheetContext).pop();
                                        router.pushRoute(const AccentRoute());
                                      },
                                    ),
                                    if (changeStyle != null)
                                      ListTile(
                                        key: const ValueKey(
                                          'daily-notes-style-menu',
                                        ),
                                        leading: const Icon(LucideIcons.layers),
                                        title: Text(styleTitle),
                                        subtitle: Text(styleName(style)),
                                        onTap: () {
                                          update(() => choosingStyle = true);
                                        },
                                      ),
                                    ListTile(
                                      leading: const Icon(
                                        LucideIcons.layoutList,
                                      ),
                                      title: Text(text.diaryViewMode),
                                      onTap: () {
                                        // The drawer is already closed here.
                                        final navigator = Navigator.of(
                                          sheetContext,
                                        );
                                        navigator.pop();
                                        ViewModeSheet.show(navigator.context);
                                      },
                                    ),
                                  ],
                          ),
                        ),
                      ),
                    );
                  }),
                  item(
                    text.categories,
                    LucideIcons.folders,
                    () => open(DailyNotesCategoryPage(store: store)),
                  ),
                  item(
                    text.archive,
                    LucideIcons.archive,
                    () => open(DailyNotesArchivePage(store: store)),
                  ),
                  item(
                    text.calendar,
                    LucideIcons.calendarDays,
                    () => open(DailyNotesCalendarPage(store: store)),
                  ),
                  item(
                    text.health,
                    LucideIcons.heartPulse,
                    () => open(DailyNotesHealthPage(store: store)),
                  ),
                  item(
                    text.recent,
                    LucideIcons.history,
                    () => open(
                      DailyNotesRecentPage(
                        store: store,
                        diaries: getIt<DiaryRepository>(),
                        history: RecentVisits(getIt<IKVStorage>()),
                      ),
                    ),
                  ),
                  item(
                    text.privacy,
                    LucideIcons.shield,
                    () => route(const PrivacySecurityRoute()),
                  ),
                  item(
                    text.importExport,
                    LucideIcons.fileOutput,
                    () => route(const ExportRoute()),
                  ),
                ],
              ),
            ),
            if (!compact) notice,
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: item(
                text.settings,
                LucideIcons.settings,
                () => route(const SettingRoute()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
