import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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
  setUpAll(() => LocaleSettings.setLocale(AppLocale.zh));
  setUp(() {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
  });
  tearDown(() => getIt.reset());

  Future<void> openDrawer(
    WidgetTester tester, {
    Size size = const Size(400, 800),
  }) async {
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
    await tester.binding.setSurfaceSize(size);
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

  testWidgets('narrow drawer to Markdown import and back without file access', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openDrawer(tester, size: const Size(320, 720));
    final t = l10n.export;
    Future<void> reveal(String label) async {
      final text = find.text(label);
      await tester.ensureVisible(text);
      await tester.pumpAndSettle();
      expect(text.hitTestable(), findsOneWidget);
    }

    final destination = l10n.dailynotesNavigation.importExport;
    await reveal(destination);
    await tester.tap(find.text(destination).hitTestable());
    await tester.pumpAndSettle();
    await reveal(t.importMarkdown);
    await tester.tap(find.text(t.importMarkdown).hitTestable());
    await tester.pumpAndSettle();
    final heading = find.text(t.importTitle).hitTestable();
    final clipped =
        tester.renderObject<RenderParagraph>(heading).didExceedMaxLines;
    final bounds = tester.getRect(heading);
    final bar = tester.getRect(find.byType(AppBar));
    expect(find.widgetWithText(AppBar, t.sectionImport), findsOneWidget);
    expect(bounds.top, greaterThanOrEqualTo(bar.bottom));
    expect(bounds.bottom, lessThanOrEqualTo(
      tester.getTopLeft(find.byType(SettingListTile).first).dy,
    ));
    final pick = find.widgetWithText(SettingListTile, t.importPickFile);
    expect(pick.hitTestable(), findsOneWidget);
    expect(tester.widget<SettingListTile>(pick).onTap, isNotNull);
    expect(find.text(t.importNoFile).hitTestable(), findsOneWidget);
    final action = find.byWidgetPredicate((w) => w is FilledButton);
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    final pickLabels = find.text(t.importPickFile).evaluate().length;
    expect(
      find.descendant(of: action, matching: find.text(t.sectionImport)),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await reveal(t.restoreFromBackup);
    await tester.scrollUntilVisible(find.text(t.backupExport), 180);
    await tester.pumpAndSettle();
    expect(find.text(t.backupExport).hitTestable(), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(t.pageTitle), findsNothing);
    expect(clipped, isFalse);
    expect(pickLabels, 1);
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
