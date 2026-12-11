import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/notes/notes_page.dart';
import 'package:mui/mui.dart';

class _PausedMoveStore extends DailyNotesStore {
  _PausedMoveStore(super.database);
  final release = Completer<void>();
  final calls = <String>[];
  @override
  Future<DailyNote> moveNoteIfUnchanged(
    String id, {
    required int expectedRevision,
    required String? expectedSourceFolderId,
    required DailyFolderPathSnapshot destination,
  }) async {
    calls.add(id);
    await release.future;
    return super.moveNoteIfUnchanged(
      id,
      expectedRevision: expectedRevision,
      expectedSourceFolderId: expectedSourceFolderId,
      destination: destination,
    );
  }
}

void main() {
  setUpAll(() async {
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  for (final width in [320.0, 360.0]) {
    for (final scenario in ['success', 'cancel', 'stale path', 'edited note']) {
      testWidgets('$width folder batch move: $scenario', (tester) async {
        final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
        final store = _PausedMoveStore(db);
        final writer = DailyNotesStore(db);
        addTearDown(() async {
          store.dispose();
          writer.dispose();
          await db.close();
        });
        await store.open();
        final source = await store.createFolder('Source');
        final left = await store.createFolder('Left');
        final right = await store.createFolder('Right');
        final wrong = await store.createFolder('Leaf', parentId: left.id);
        final target = await store.createFolder('Leaf', parentId: right.id);
        final plain = await store.saveNote(
          title: 'Plain',
          body: 'Body A',
          folderId: source.id,
          tags: ['A'],
        );
        const doc =
            '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"Body B"}]}}]}}';
        final rich = await store.saveRichNote(
          title: 'Rich',
          plainText: 'Body B',
          documentJson: doc,
          documentVersion: 1,
          folderId: source.id,
          tags: ['B'],
        );
        await writer.open();
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              theme: buildMuiTheme(brightness: Brightness.light),
              localizationsDelegates: const [
                ...GlobalMaterialLocalizations.delegates,
                GlobalMuiLocalizations.delegate,
              ],
              home: DailyNotesNotesPage(store: store),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        final t = l10n.dailynotes;
        await tap(find.widgetWithText(ActionChip, 'Source'));
        await tap(find.widgetWithText(TextButton, t.manage));
        for (final n in [plain, rich]) {
          await tap(find.widgetWithText(CheckboxListTile, n.title));
        }
        await tap(find.widgetWithText(TextButton, t.moveNote));
        expect(find.widgetWithText(ListTile, 'Source'), findsNothing);
        expect(find.widgetWithText(ListTile, 'Left / Leaf'), findsOneWidget);
        await tap(find.widgetWithText(ListTile, 'Right / Leaf'));
        final dialog = find.byType(AlertDialog);
        Finder inside(Finder f) => find.descendant(of: dialog, matching: f);
        expect(
          inside(find.text(t.moveConfirmTarget(target: 'Right / Leaf'))),
          findsOneWidget,
        );
        expect(inside(find.text('${t.selected} (2)')), findsOneWidget);
        for (final n in [plain, rich]) {
          expect(inside(find.text(n.title)), findsOneWidget);
        }
        if (scenario == 'stale path') {
          await writer.renameFolder(right.id, 'Changed path');
        }
        if (scenario == 'edited note') {
          await writer.saveNote(
            id: plain.id,
            title: plain.title,
            body: 'New body',
            folderId: source.id,
            tags: plain.tags,
          );
        }
        final pending = writer.pendingOperationCount;
        if (scenario == 'cancel') {
          await tap(inside(find.widgetWithText(TextButton, t.cancel)));
          expect(store.calls, isEmpty);
        } else {
          final position = tester.getCenter(
            inside(find.widgetWithText(TextButton, t.confirm)),
          );
          await tester.tapAt(position);
          await tester.pump();
          expect(store.calls, hasLength(1));
          await tester.tapAt(position);
          await tester.pump();
          expect(store.calls, hasLength(1));
          store.release.complete();
          await tester.pumpAndSettle();
          final moved = scenario == 'success'
              ? 2
              : scenario == 'edited note'
              ? 1
              : 0;
          expect(
            inside(
              find.text(t.batchMoveResult(moved: moved, failed: 2 - moved)),
            ),
            findsOneWidget,
          );
          expect(store.calls, unorderedEquals([plain.id, rich.id]));
          await tap(inside(find.widgetWithText(TextButton, t.confirm)));
        }
        await writer.refresh();
        expect(writer.notes, hasLength(2));
        var moved = 0;
        for (final original in [plain, rich]) {
          final didMove =
              scenario == 'success' ||
              (scenario == 'edited note' && original.id == rich.id);
          if (didMove) moved++;
          final actual = writer.notes.singleWhere((n) => n.id == original.id);
          expect(actual.folderId, isNot(wrong.id));
          expect(actual.toJson(), {
            ...original.toJson(),
            'folderId': didMove ? target.id : source.id,
            'updatedAt': actual.updatedAt.toIso8601String(),
            if (scenario == 'edited note' && original.id == plain.id)
              'body': 'New body',
          });
          expect(
            find.widgetWithText(DailyNoteCard, original.title),
            didMove ? findsNothing : findsOneWidget,
          );
        }
        expect(writer.pendingOperationCount, pending + moved);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
