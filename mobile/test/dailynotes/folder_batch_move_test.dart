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
  final failOnce = <String>{};
  @override
  Future<DailyNote> moveNoteIfUnchanged(
    String id, {
    required int expectedRevision,
    required String? expectedSourceFolderId,
    required DailyFolderPathSnapshot destination,
  }) async {
    calls.add(id);
    await release.future;
    if (failOnce.remove(id)) throw StateError('synthetic temporary failure');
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
  testWidgets('batch move distinguishes same-title notes before confirming', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final source = await store.createFolder('Source');
    final destination = await store.createFolder('Destination');
    final stay = await store.saveNote(
      title: 'Shift record',
      body: 'Unchanged body',
      folderId: source.id,
    );
    final move = await store.saveNote(
      title: 'Shift record',
      body: 'Selected body',
      folderId: source.id,
    );
    final pending = store.pendingOperationCount;
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
      await tester.pumpAndSettle();
      await tester.tap(target.hitTestable());
      await tester.pumpAndSettle();
    }

    final t = l10n.dailynotes;
    await tap(find.widgetWithText(ActionChip, 'Source'));
    await tap(find.widgetWithText(TextButton, t.manage));
    final left = find.widgetWithText(CheckboxListTile, stay.body);
    final chosen = find.widgetWithText(CheckboxListTile, move.body);
    expect(left, findsOneWidget);
    expect(chosen, findsOneWidget);
    await tap(chosen);
    expect(tester.widget<CheckboxListTile>(left).value, isFalse);
    await tap(find.widgetWithText(TextButton, t.moveNote));
    await tap(find.widgetWithText(ListTile, 'Destination'));
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text(move.body)), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text(stay.body)), findsNothing);
    expect(store.pendingOperationCount, pending);
    await tap(find.widgetWithText(TextButton, t.confirm));
    final byId = {for (final note in store.notes) note.id: note};
    expect(byId[move.id]!.folderId, destination.id);
    expect(byId[stay.id]!.folderId, source.id);
    expect(byId[move.id]!.body, move.body);
    expect(byId[stay.id]!.body, stay.body);
    expect(store.pendingOperationCount, pending + 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [320.0, 360.0]) {
    for (final scenario in [
      'success',
      'cancel',
      'stale path',
      'edited note',
      'retry one',
      'retry same-title notes',
      'retry after external edit',
    ]) {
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
        final sameTitle = scenario == 'retry same-title notes';
        final plain = await store.saveNote(
          title: 'Plain',
          body: 'Body A',
          folderId: source.id,
          tags: ['A'],
        );
        const doc =
            '{"document":{"type":"page","children":[{"type":"paragraph","data":{"delta":[{"insert":"Body B"}]}}]}}';
        final rich = await store.saveRichNote(
          title: sameTitle ? plain.title : 'Rich',
          plainText: 'Body B',
          documentJson: doc,
          documentVersion: 1,
          folderId: source.id,
          tags: ['B'],
        );
        final retryStale = scenario == 'retry after external edit';
        final retryCase = scenario == 'retry one' || sameTitle || retryStale;
        final third = retryCase
            ? await store.saveNote(
                title: 'Third',
                body: 'Body C',
                folderId: source.id,
              )
            : null;
        final originals = [plain, rich, ?third];
        String label(DailyNote note) =>
            sameTitle && note.title == plain.title ? note.body : note.title;
        if (retryCase) store.failOnce.addAll([plain.id, rich.id]);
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
        for (final n in originals) {
          await tap(find.widgetWithText(CheckboxListTile, label(n)));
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
        expect(
          inside(find.text('${t.selected} (${originals.length})')),
          findsOneWidget,
        );
        for (final n in originals) {
          expect(inside(find.text(label(n))), findsOneWidget);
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
              : scenario == 'edited note' || retryCase
              ? 1
              : 0;
          expect(
            inside(
              find.text(
                t.batchMoveResult(
                  moved: moved,
                  failed: originals.length - moved,
                ),
              ),
            ),
            findsOneWidget,
          );
          final detail = inside(find.text(t.batchMoveFailureDetails));
          if (scenario == 'success') {
            expect(detail, findsNothing);
          } else {
            final expectedReason = scenario == 'stale path'
                ? t.batchMoveDestinationChanged
                : retryCase
                ? t.batchMoveWriteFailed
                : t.batchMoveNoteChanged;
            expect(inside(find.text(label(plain))), findsNothing);
            expect(inside(find.text(expectedReason)), findsNothing);
            await tap(detail);
            expect(inside(find.text(label(plain))), findsOneWidget);
            expect(
              inside(find.text(label(rich))),
              scenario == 'stale path' || retryCase
                  ? findsOneWidget
                  : findsNothing,
            );
            expect(
              inside(find.text(expectedReason)),
              findsNWidgets(originals.length - moved),
            );
            if (retryCase) {
              final retry = inside(
                find.widgetWithText(TextButton, t.batchMoveRetrySelected),
              );
              expect(tester.widget<TextButton>(retry).onPressed, isNull);
              Finder retryChoice(DailyNote note) {
                final choice = inside(
                  find.widgetWithText(CheckboxListTile, label(note)),
                );
                expect(
                  tester.widget<CheckboxListTile>(choice).key,
                  ValueKey('batch-move-retry-${note.id}'),
                );
                return choice;
              }

              final retryPlain = retryChoice(plain);
              final retryRich = retryChoice(rich);
              expect(tester.widget<CheckboxListTile>(retryRich).value, isFalse);
              await tap(retryPlain);
              expect(tester.widget<CheckboxListTile>(retryRich).value, isFalse);
              if (retryStale) {
                await writer.saveNote(
                  id: plain.id,
                  title: plain.title,
                  body: 'Edited after initial failure',
                  folderId: source.id,
                  tags: plain.tags,
                );
              }
              await tap(retry);
              expect(retry, findsNothing);
              expect(
                inside(
                  find.text(
                    t.batchMoveResult(
                      moved: retryStale ? 1 : 2,
                      failed: retryStale ? 2 : 1,
                    ),
                  ),
                ),
                findsOneWidget,
              );
              await tap(detail);
              expect(
                inside(find.text(label(plain))),
                retryStale ? findsOneWidget : findsNothing,
              );
              if (retryStale) {
                expect(
                  inside(find.text(t.batchMoveNoteChanged)),
                  findsOneWidget,
                );
                expect(
                  inside(find.text(t.batchMoveConflictReview)),
                  findsOneWidget,
                );
                expect(
                  inside(find.text(t.batchMoveWriteFailed)),
                  findsOneWidget,
                );
              }
              expect(inside(find.text(label(rich))), findsOneWidget);
            } else {
              expect(inside(find.text(t.batchMoveRetrySelected)), findsNothing);
              await tap(detail);
              expect(inside(find.text(plain.title)), findsNothing);
            }
          }
          expect(
            store.calls,
            unorderedEquals([
              for (final n in originals) n.id,
              if (retryCase) plain.id,
            ]),
          );
          await tap(inside(find.widgetWithText(TextButton, t.confirm)));
        }
        await writer.refresh();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(writer.notes, hasLength(originals.length));
        var moved = 0;
        for (final original in originals) {
          final didMove =
              scenario == 'success' ||
              (scenario == 'edited note' && original.id == rich.id) ||
              (retryCase &&
                  original.id != rich.id &&
                  (!retryStale || original.id != plain.id));
          if (didMove) moved++;
          final actual = writer.notes.singleWhere((n) => n.id == original.id);
          expect(actual.folderId, isNot(wrong.id));
          expect(actual.toJson(), {
            ...original.toJson(),
            'folderId': didMove ? target.id : source.id,
            'updatedAt': actual.updatedAt.toIso8601String(),
            if (scenario == 'edited note' && original.id == plain.id)
              'body': 'New body',
            if (retryStale && original.id == plain.id)
              'body': 'Edited after initial failure',
          });
          expect(
            find.widgetWithText(DailyNoteCard, label(original)),
            didMove ? findsNothing : findsOneWidget,
          );
        }
        expect(
          writer.pendingOperationCount,
          pending + moved + (retryStale ? 1 : 0),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      });
    }
  }
}
