import 'package:gap/gap.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_lock/moodiary_lock.dart';
import 'package:moodiary_storage/moodiary_storage.dart';

class PrivacySecurityPage extends StatelessWidget {
  const PrivacySecurityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.dailynotesNavigation.privacy)),
      body: Padding(
        padding: const .symmetric(horizontal: 8),
        child: CustomScrollView(
          slivers: [
            MSliverSettingGroup(
              title: context.l10n.app.privacyAccessControl,
              children: const [AppLockTile()],
            ),
            MSliverSettingGroup(
              title: context.l10n.app.privacyScreen,
              children: const [BackgroundPrivacyTile()],
            ),
            SliverGap(context.safeBottom),
          ],
        ),
      ),
    );
  }
}

class BackgroundPrivacyTile extends StatelessWidget {
  const BackgroundPrivacyTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: MoodiaryKVs.backendPrivacy.getNotifier(),
      builder: (context, enabled, _) => SettingSwitchListTile(
        title: context.l10n.app.backgroundPrivacy,
        subtitle: context.l10n.app.backgroundPrivacySubtitle,
        secondary: Icon(
          LucideIcons.eyeOff,
          color: context.theme.colors.onSurfaceVariant,
        ),
        value: enabled,
        onChanged: (value) => MoodiaryKVs.backendPrivacy.set(value),
      ),
    );
  }
}
