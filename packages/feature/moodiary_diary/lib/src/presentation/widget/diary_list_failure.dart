import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';

/// Retry only the failed ordinary list, keeping the long-record pane usable.
class DiaryListFailure extends ConsumerWidget {
  const DiaryListFailure({super.key, required this.provider});

  final DiaryControllerProvider provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failed = ref.watch(provider);
    if (failed.isLoading) return const MLoading();
    final t = context.l10n;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          mainAxisSize: .min,
          children: [
            Text(t.dailynotesNavigation.diaries),
            Text(t.common.loadFailed),
            TextButton(
              onPressed: () {
                if (identical(ref.read(provider), failed)) {
                  ref.invalidate(provider);
                }
              },
              child: Text(t.common.retry),
            ),
          ],
        ),
      ),
    );
  }
}
