import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_export/moodiary_export.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/navigation/daily_notes_drawer.dart';
import 'package:moodiary_mobile/app/settings/presentation/privacy_security_page.dart';
import 'package:moodiary_mobile/app/settings/setting_routes.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUp(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDown(() => getIt.reset());

  Future<void> openDrawer(WidgetTester tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            appBar: AppBar(),
            drawer: DailyNotesDrawer(store: store),
          ),
        ),
        ...settingRoutes(),
        ...exportRoutes(),
      ],
    );
    addTearDown(() async {
      router.dispose();
      store.dispose();
      await db.close();
    });
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          routerConfig: router,
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
        ),
      ),
    );
    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
  }

  testWidgets('drawer opens privacy page and the switch saves the setting', (
    tester,
  ) async {
    MoodiaryKVs.backendPrivacy.set(false);
    await openDrawer(tester);
    await tester.tap(find.text(l10n.dailynotesNavigation.privacy));
    await tester.pumpAndSettle();

    expect(find.byType(PrivacySecurityPage), findsOneWidget);
    expect(find.text(l10n.app.privacyAccessControl), findsOneWidget);
    expect(find.text(l10n.lock.title), findsOneWidget);
    expect(find.text(l10n.app.privacyScreen), findsOneWidget);
    final screenPrivacy = find.text(l10n.app.backgroundPrivacy);
    await tester.tap(screenPrivacy);
    await tester.pumpAndSettle();
    expect(MoodiaryKVs.backendPrivacy.get(), isTrue);
  });

  testWidgets('drawer separates import and export backup actions', (
    tester,
  ) async {
    await openDrawer(tester);
    await tester.tap(find.text(l10n.dailynotesNavigation.importExport));
    await tester.pumpAndSettle();

    final groups = tester
        .widgetList<MSliverSettingGroup>(find.byType(MSliverSettingGroup))
        .toList();
    expect(groups.map((group) => group.title), [
      l10n.export.sectionImport,
      l10n.export.sectionExport,
    ]);
    final restore = find.text(l10n.export.restoreFromBackup);
    final backup = find.text(l10n.export.backupExport);
    await tester.scrollUntilVisible(backup, 200);
    expect(
      find.ancestor(of: restore, matching: find.byWidget(groups.first)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: backup, matching: find.byWidget(groups.last)),
      findsOneWidget,
    );
  });
}
