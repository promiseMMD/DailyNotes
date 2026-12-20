import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

import 'theme_style_preference.dart';

final dailyNotesStyleProvider =
    NotifierProvider<DailyNotesStyleController, DailyNotesStyle>(
      DailyNotesStyleController.new,
    );

class DailyNotesStyleController extends Notifier<DailyNotesStyle> {
  final _preference = ThemeStylePreference(getIt<IKVStorage>());

  @override
  DailyNotesStyle build() => _preference.read();

  void select(DailyNotesStyle style) {
    if (style == state) return;
    _preference.save(style);
    state = style;
  }
}

/// Keep the chosen style above the router, including routes pushed over a tab.
class DailyNotesAppTheme extends ConsumerWidget {
  const DailyNotesAppTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Theme(
    data: dailyNotesStyleTheme(
      Theme.of(context),
      ref.watch(dailyNotesStyleProvider),
    ),
    // Map the same styled theme to legacy widgets and dialog overlays.
    // ignore: deprecated_member_use
    child: MaterialUiCompatibilityBridge(child: child),
  );
}

/// Presentation only: keep the user's accent, brightness and typography.
ThemeData dailyNotesStyleTheme(ThemeData base, DailyNotesStyle style) {
  if (style == DailyNotesStyle.c) return base;
  final colors = base.colorScheme;
  final (canvas, panel, radius, elevation) = switch (style) {
    DailyNotesStyle.a => (colors.surface, colors.surface, 4.0, 0.0),
    DailyNotesStyle.b => (
      colors.surfaceContainerLowest,
      colors.surfaceContainerLow,
      12.0,
      0.0,
    ),
    DailyNotesStyle.d => (
      Color.lerp(colors.surfaceContainerLow, colors.primary, .07)!,
      Color.lerp(colors.surfaceContainerHighest, colors.primary, .10)!,
      24.0,
      2.0,
    ),
    DailyNotesStyle.c => throw StateError('Default theme handled above'),
  };
  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    colorScheme: colors.copyWith(
      surface: canvas,
      surfaceContainerLow: panel,
      surfaceContainerHigh: style == DailyNotesStyle.a ? canvas : panel,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: panel,
      elevation: elevation,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: style == DailyNotesStyle.a
            ? BorderSide(color: colors.outlineVariant)
            : BorderSide.none,
      ),
    ),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
    ),
  );
}
