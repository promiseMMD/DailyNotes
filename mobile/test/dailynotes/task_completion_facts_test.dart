import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_lint/testing.dart' show repoRoot;
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/dailynotes/todos/todos_page.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

void main() {
  setUpAll(() async {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    await setupPluralResolvers();
    await LocaleSettings.setLocale(AppLocale.zh);
  });
  tearDownAll(() => getIt.reset());

  for (final day in [4, 5]) {
    test('DN-056 atomic weekly rollover on January $day', () async {
      final dir = Directory.systemTemp.createTempSync('dn-weekly-');
      final file = File('${dir.path}/weekly.sqlite');
      final now = DateTime(2027, 1, day, 12);
      var db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      var store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await db.close();
        dir.deleteSync(recursive: true);
      });
      await store.open();
      final source = DailyTask(
        id: 'first', title: 'Weekly', listName: 'Work',
        createdAt: DateTime.utc(2026), updatedAt: DateTime.utc(2026),
        dueAt: day == 4 ? DateTime(2027, 1, 4) : DateTime(2026, 12, 14),
        recurrence: TaskRecurrence.fixedCalendar, weeklySeriesId: 'series',
      );
      await db.customStatement('INSERT INTO dn_records VALUES (?, ?, ?, ?)', [
        source.id, 'task', 1, jsonEncode(source.toJson()),
      ]);
      await store.refresh();
      Future<bool> finish({int revision = 1, String op = 'complete'}) =>
          store.completeFixedWeekly(source.id, seriesId: 'series',
              expectedRevision: revision, operationId: op);
      await expectLater(finish(revision: 2), throwsStateError);
      await db.customStatement(
        "CREATE TEMP TRIGGER reject_next BEFORE INSERT ON dn_records "
        "WHEN NEW.id != 'first' BEGIN SELECT RAISE(ABORT, 'reject'); END",
      );
      await expectLater(finish(), throwsA(predicate((e) => e.toString().contains('reject'))));
      await db.customStatement('DROP TRIGGER reject_next');
      await store.refresh();
      expect(store.tasks.single.completed, isFalse);
      expect(await store.taskCompletions(), isEmpty);
      expect(store.pendingOperationCount, 0);
      expect(await Future.wait([finish(), finish()]), [true, false]);
      store.dispose();
      await db.close();
      db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      store = DailyNotesStore(db, clock: () => now);
      await store.open();
      expect(await finish(), isFalse);
      expect(await finish(op: 'different'), isFalse);
      expect(store.tasks, hasLength(2));
      final next = store.tasks.singleWhere((t) => !t.completed);
      expect(next.id, isNot(source.id));
      expect(next.weeklySeriesId, 'series');
      expect(next.dueAt, DateTime(2027, 1, 11));
      expect(next.body, isEmpty);
      expect(next.listName, source.listName);
      final fact = (await store.taskCompletions()).single;
      expect(fact.operationId, 'complete');
      expect(fact.snapshot.id, source.id);
      expect(fact.snapshot.weeklySeriesId, 'series');
      expect(fact.snapshot.completedAt, now.toUtc());
      expect(fact.snapshot.dueAt, source.dueAt);
      expect(store.pendingOperationCount, 2);
    });
  }

  test('DN-315 ordinary provenance is local, transactional and revision bound', () async {
    final dir = Directory.systemTemp.createTempSync('dn-ordinary-');
    final file = File('${dir.path}/tasks.sqlite');
    final now = DateTime.utc(2027, 2, 11, 9);
    var db = MoodiaryDatabase.forTesting(NativeDatabase(file));
    var fail = false;
    DailyNotesStore openStore() => DailyNotesStore(
      db,
      clock: () => now,
      beforeOutboxWrite: () async {
        if (fail) throw StateError('synthetic outbox');
      },
    );
    var store = openStore();
    addTearDown(() async {
      store.dispose();
      await db.close();
      dir.deleteSync(recursive: true);
    });
    Future<void> reopen() async {
      store.dispose();
      await db.close();
      db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      store = openStore();
      await store.open();
    }

    await store.open();
    final task = await store.saveTask(title: 'Same', createOrdinary: true);
    await reopen();
    fail = true;
    await expectLater(store.setTaskCompleted(task.id, true), throwsStateError);
    await store.refresh();
    expect(store.tasks.single.completed, isFalse);
    expect(await store.taskCompletions(), isEmpty);
    expect(store.pendingOperationCount, 1);
    fail = false;
    await store.setTaskCompleted(task.id, true);
    final completed = store.tasks.single;
    // Completion appends completedAt to the stored map. The model's
    // re-serialization places it earlier, so compare the original wire order.
    final payload = jsonEncode({
      ...task.toJson(),
      'completed': true,
      'completedAt': now.toIso8601String(),
    });
    expect(jsonDecode(payload), completed.toJson());
    final writes = await db
        .customSelect('SELECT payload FROM dn_outbox ORDER BY sequence')
        .get();
    expect(writes.map((r) => r.read<String>('payload')), [
      jsonEncode(task.toJson()),
      payload,
    ]);
    expect(completed.toJson(), isNot(contains('recurrence')));
    // An edit and a new completion at the very same instant have distinct facts.
    await store.saveTask(
      id: task.id,
      title: task.title,
      recurrence: TaskRecurrence.afterCompletion,
      preserveExistingCompletion: true,
    );
    await store.setTaskCompleted(task.id, false);
    await store.setTaskCompleted(task.id, true);
    await reopen();
    final facts = await store.taskCompletions(task.id);
    expect(facts.map((f) => f.sourceRevision), [2, 5]);
    expect(facts.map((f) => f.isOrdinary), [true, false]);
    expect(facts.last.snapshot.recurrence, TaskRecurrence.afterCompletion);
    final first = await db
        .customSelect(
          'SELECT snapshot FROM dn_task_completions WHERE source_revision = 2',
        )
        .getSingle();
    expect(first.read<String>('snapshot'), payload);

    // A revision not accounted for by the local store breaks the evidence chain.
    final gap = await store.saveTask(title: 'Same', createOrdinary: true);
    await db.customStatement(
      'UPDATE dn_records SET revision = revision + 1 WHERE id = ?',
      [gap.id],
    );
    await store.setTaskCompleted(gap.id, true);
    expect((await store.taskCompletions(gap.id)).single.isOrdinary, isFalse);
  });

  test('DN-056 declared types survive reopen and freeze at completion', () async {
    final dir = Directory.systemTemp.createTempSync('dn-types-');
    final file = File('${dir.path}/tasks.sqlite');
    var db = MoodiaryDatabase.forTesting(NativeDatabase(file));
    var store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
      dir.deleteSync(recursive: true);
    });
    await store.open();
    final plain = await store.saveTask(title: 'Same');
    expect(plain.toJson(), isNot(contains('recurrence')));
    final unknown = {...plain.toJson(), 'id': 'unknown', 'recurrence': 'future'};
    await db.customStatement('INSERT INTO dn_records VALUES (?, ?, ?, ?)', [
      'unknown', 'task', 1, jsonEncode(unknown),
    ]);
    await store.refresh();
    await store.saveTask(id: 'unknown', title: 'Edited');
    await store.setTaskCompleted('unknown', true);
    final ids = <TaskRecurrence, String>{};
    for (final type in TaskRecurrence.values) {
      final task = await store.saveTask(title: 'Same', recurrence: type);
      ids[type] = task.id;
      await store.saveTask(id: task.id, title: 'Before');
      await store.setTaskCompleted(task.id, true);
    }
    store.dispose();
    await db.close();
    db = MoodiaryDatabase.forTesting(NativeDatabase(file));
    store = DailyNotesStore(db);
    await store.open();
    DailyTask current(String id) => store.tasks.singleWhere((t) => t.id == id);
    expect(current(plain.id).recurrence, isNull);
    expect(current('unknown').recurrence, isNull);
    final unknownFact = (await store.taskCompletions('unknown')).single;
    expect(unknownFact.snapshot.recurrence, isNull);
    expect(unknownFact.isOrdinary, isFalse);
    await store.setTaskCompleted(plain.id, true);
    expect((await store.taskCompletions(plain.id)).single.isOrdinary, isFalse);
    for (final entry in ids.entries) {
      final id = entry.value;
      expect(current(id).recurrence, entry.key);
      final other = TaskRecurrence.values.singleWhere((v) => v != entry.key);
      await store.saveTask(id: id, title: 'After', recurrence: other,
          preserveExistingCompletion: true);
      expect(current(id).recurrence, other);
      final frozen = (await store.taskCompletions(id)).single.snapshot;
      expect(frozen.id, id);
      expect(frozen.title, 'Before');
      expect(frozen.recurrence, entry.key);
    }
  });

  test(
    'cross-task read preserves separate revisions and frozen snapshots',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final instant = DateTime.utc(2026, 1, 1);
      final store = DailyNotesStore(db, clock: () => instant);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final a = await store.saveTask(title: 'Same', body: 'A');
      final b = await store.saveTask(title: 'Same', body: 'B');
      await store.toggleTask(a.id);
      await store.toggleTask(a.id);
      await store.saveTask(
        id: a.id,
        title: 'Second',
        body: 'A2',
        completed: true,
      );
      await store.toggleTask(b.id);
      await store.saveTask(
        id: b.id,
        title: 'Current template',
        completed: true,
      );
      await db.customStatement('PRAGMA query_only = ON');
      final facts = await store.taskCompletions();
      expect(facts, hasLength(3));
      expect(
        {
          for (final f in facts)
            (f.snapshot.id, f.sourceRevision): (
              f.snapshot.title,
              f.snapshot.body,
            ),
        },
        {
          (a.id, 2): ('Same', 'A'),
          (a.id, 4): ('Second', 'A2'),
          (b.id, 2): ('Same', 'B'),
        },
      );
      expect(
        facts.every(
          (f) =>
              f.snapshot.completedAt == instant &&
              f.snapshot.completedAt!.isUtc,
        ),
        isTrue,
      );
      expect((await store.taskCompletions(b.id)).single.snapshot.title, 'Same');
    },
  );

  test(
    'a legacy completed task stays solely in the current-state source on read',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final legacy = DailyTask(
        id: 'legacy',
        title: 'Legacy',
        completed: true,
        createdAt: DateTime.utc(2024),
        updatedAt: DateTime.utc(2025),
      );
      await db.customStatement('INSERT INTO dn_records VALUES (?, ?, ?, ?)', [
        legacy.id,
        'task',
        7,
        jsonEncode(legacy.toJson()),
      ]);
      await store.refresh();
      final pending = store.pendingOperationCount;
      await db.customStatement('PRAGMA query_only = ON');
      expect(await store.taskCompletions(), isEmpty);
      expect(await store.taskCompletions(legacy.id), isEmpty);
      expect(
        store.tasks.where((t) => t.completed).single.toJson(),
        legacy.toJson(),
      );
      expect(store.pendingOperationCount, pending);
    },
  );

  final fixtures = jsonDecode(
    File('$repoRoot/mobile/test/dailynotes/fixtures/r049_task_completion.json')
        .readAsStringSync(),
  ) as Map<String, dynamic>;
  for (final fixture
      in (fixtures['cases'] as List).cast<Map<String, dynamic>>()) {
    test('R049: ${fixture['id']}', () async {
      final input = fixture['input'] as Map<String, dynamic>;
      final expected = fixture['expected'] as Map<String, dynamic>;
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var now = DateTime.utc(2026);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final legacy = input['legacyDailyTaskJson'] as Map<String, dynamic>?;
      final template =
          (input['template'] ?? input['initialTemplate'])
              as Map<String, dynamic>?;
      final seed =
          legacy ??
          DailyTask(
            id: template!['sourceId'] as String,
            title: template['title'] as String,
            createdAt: now,
            updatedAt: now,
          ).toJson();
      final id = seed['id'] as String;
      await db.customStatement('INSERT INTO dn_records VALUES (?, ?, ?, ?)', [
        id,
        'task',
        1,
        jsonEncode(seed),
      ]);
      await store.refresh();
      if (legacy != null) {
        expect(id, expected['preservedLegacyId']);
        expect(store.tasks.single.toJson().containsKey('scheduleRule'), false);
        expect(await store.taskCompletions(id), isEmpty);
        return;
      }
      final operations =
          (input['operations'] as List? ?? [input['completionOperation']])
              .cast<Map<String, dynamic>>();
      String? lastOperation;
      for (final op in operations) {
        final token = op['operationId'] as String;
        if (lastOperation != null && token != lastOperation) {
          await store.toggleTask(id);
        }
        now = DateTime.parse(op['completedAtUtc'] as String);
        await store.completeTaskOnce(id, operationId: token);
        lastOperation = token;
      }
      final mutation = input['templateMutation'] as Map<String, dynamic>?;
      if (mutation != null) {
        now = DateTime.parse(mutation['updatedAtUtc'] as String);
        await store.saveTask(
          id: id,
          title: mutation['title'] as String,
          completed: true,
        );
        expect(store.tasks.single.title, expected['currentTemplate']['title']);
      }
      final facts = await store.taskCompletions(id);
      expect(facts, hasLength(expected['historyFactCount'] as int));
      for (var i = 0; i < facts.length; i++) {
        final fact = facts[i], want = expected['historyFacts'][i];
        expect(fact.operationId, want['operationId']);
        expect(fact.snapshot.id, want['sourceId']);
        expect(fact.snapshot.title, want['titleSnapshot']);
        expect(
          fact.snapshot.completedAt,
          DateTime.parse(want['completedAtUtc'] as String),
        );
        expect(fact.snapshot.completedAt!.isUtc, isTrue);
        // The fixture's scheduling labels have no corresponding DailyTask field.
        expect(fact.snapshot.toJson().containsKey('scheduleRule'), false);
      }
      if (fixture['id'] == 'replay_same_operation') {
        await store.toggleTask(id);
        final pending = store.pendingOperationCount;
        await store.completeTaskOnce(id, operationId: lastOperation!);
        expect(store.tasks.single.completed, isFalse);
        expect(store.pendingOperationCount, pending);
        expect(await store.taskCompletions(id), hasLength(1));
      }
    });
  }
  test(
    'opening a legacy completed row leaves its bytes and revision intact',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final store = DailyNotesStore(db);
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await db.customStatement(
        'CREATE TABLE dn_records (id TEXT PRIMARY KEY, kind TEXT NOT NULL, revision INTEGER NOT NULL, payload TEXT NOT NULL)',
      );
      final old = DailyTask(
        id: 'legacy',
        title: 'Existing',
        completed: true,
        createdAt: DateTime.utc(2020),
        updatedAt: DateTime.utc(2021),
      );
      final payload = jsonEncode(old.toJson());
      await db.customStatement('INSERT INTO dn_records VALUES (?, ?, ?, ?)', [
        old.id,
        'task',
        7,
        payload,
      ]);
      await store.open();
      expect(store.tasks.single.toJson(), old.toJson());
      expect(await store.taskCompletions(old.id), isEmpty);
      final row = await db
          .customSelect('SELECT revision,payload FROM dn_records')
          .getSingle();
      expect(row.data, {'revision': 7, 'payload': payload});
      expect(store.pendingOperationCount, 0);
      final createdDone = await store.saveTask(
        title: 'Starts completed',
        completed: true,
      );
      expect(await store.taskCompletions(createdDone.id), isEmpty);
    },
  );

  test(
    'two transitions persist independently across a new SQLite connection',
    () async {
      final dir = Directory.systemTemp.createTempSync('dn-completion-');
      final file = File('${dir.path}/facts.sqlite');
      var db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      var now = DateTime.utc(2025, 12, 31, 23, 50);
      var store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        store.dispose();
        await db.close();
        dir.deleteSync(recursive: true);
      });
      await store.open();
      final one = await store.saveTask(
        title: 'First',
        body: 'Original',
        listName: 'A',
        dueAt: now,
      );
      await store.toggleTask(one.id);
      final first = store.tasks.single.toJson();
      await store.saveTask(id: one.id, title: 'Renamed', completed: true);
      expect(await store.taskCompletions(one.id), hasLength(1));
      await store.toggleTask(one.id);
      expect(store.tasks.single.completedAt, isNull);
      now = DateTime.utc(2026, 1, 2);
      final second = await store.saveTask(
        id: one.id,
        title: 'Second',
        body: 'Revised',
        listName: 'B',
        completed: true,
      );
      await store.saveTask(id: one.id, title: 'Later', completed: true);
      final initial = await store.taskCompletions(one.id);
      expect(initial.map((f) => f.sourceRevision), [2, 5]);
      store.dispose();
      await db.close();
      db = MoodiaryDatabase.forTesting(NativeDatabase(file));
      store = DailyNotesStore(db);
      await store.open();
      final facts = await store.taskCompletions(one.id);
      expect(facts.map((f) => f.sourceRevision), [2, 5]);
      expect(facts.map((f) => f.snapshot.toJson()), [first, second.toJson()]);
      expect(store.tasks.single.title, 'Later');
    },
  );

  test(
    'concurrent completed saves at an identical time record one transition',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime.utc(2026);
      final a = DailyNotesStore(db, clock: () => now),
          b = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        a.dispose();
        b.dispose();
        await db.close();
      });
      await a.open();
      await b.open();
      final task = await a.saveTask(title: 'A');
      await Future.wait(
        [a, b].map((s) => s.saveTask(id: task.id, title: 'A', completed: true)),
      );
      expect(await a.taskCompletions(task.id), hasLength(1));
      await a.toggleTask(task.id);
      await b.toggleTask(task.id);
      final facts = await b.taskCompletions(task.id);
      expect(facts.map((f) => f.snapshot.completedAt), [now, now]);
      expect(facts.map((f) => f.sourceRevision).toSet(), hasLength(2));
    },
  );

  test(
    'completion and task roll back together when history or outbox fails',
    () async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      var fail = false;
      final store = DailyNotesStore(
        db,
        beforeOutboxWrite: () async {
          if (fail) throw StateError('synthetic outbox');
        },
      );
      addTearDown(() async {
        store.dispose();
        await db.close();
      });
      await store.open();
      final task = await store.saveTask(title: 'Rollback');
      Future<void> unchanged() async {
        await store.refresh();
        expect(store.tasks.single.toJson(), task.toJson());
        expect(await store.taskCompletions(task.id), isEmpty);
        expect(store.pendingOperationCount, 1);
      }

      fail = true;
      await expectLater(store.toggleTask(task.id), throwsStateError);
      await unchanged();
      fail = false;
      await db.customStatement(
        "CREATE TRIGGER synthetic_failure BEFORE INSERT ON dn_task_completions BEGIN SELECT RAISE(ABORT,'synthetic history'); END",
      );
      await expectLater(store.toggleTask(task.id), throwsA(isA<Exception>()));
      await unchanged();
    },
  );

  testWidgets(
    'DN-314 weekly completion keeps its original identity on the day and in history',
    (tester) async {
      final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
      final now = DateTime(2027, 1, 5, 12);
      final store = DailyNotesStore(db, clock: () => now);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        await db.close();
      });
      await store.open();
      final first = await store.saveTask(
        title: '项目回顾',
        listName: '研究组',
        createWeekly: true,
        dueAt: DateTime(2027, 1, 4),
      );
      final t = l10n.dailynotes;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            home: DailyNotesTodosPage(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      // Complete Monday's overdue occurrence on Tuesday and rename the live row.
      await tap(find.byKey(const ValueKey('todo-overdue-shortcut')));
      await tap(find.byType(Checkbox));
      final fact = (await store.taskCompletions()).single;
      expect(fact.snapshot.id, first.id);
      expect(fact.snapshot.completedAt!.toLocal(), now);
      final fold = find.text('${t.completed} · 1');
      Finder inFold(String label) => find.descendant(
        of: find.byType(ExpansionTile),
        matching: find.text(label),
      );
      await tap(fold);
      await tap(inFold(first.title));
      await tester.enterText(find.byType(TextField).first, '后来改名');
      await tap(find.widgetWithText(TextButton, t.save));
      expect(
        store.tasks.singleWhere((task) => task.id == first.id).title,
        '后来改名',
      );
      final next = store.tasks.singleWhere((task) => !task.completed);
      expect(next.id, isNot(first.id));
      expect(next.weeklySeriesId, first.weeklySeriesId);
      expect(next.dueAt, DateTime(2027, 1, 11));

      Future<int> writes() async =>
          (await db.customSelect('SELECT total_changes() AS n').getSingle())
              .read<int>('n');
      Future<void> readOccurrence(Finder row) async {
        await tap(row);
        final dialog = find.byType(AlertDialog);
        final context = tester.element(dialog);
        final dates = MaterialLocalizations.of(context);
        final time = TimeOfDay.fromDateTime(now).format(context);
        for (final text in [
          first.title,
          first.listName,
          '${t.dueDate} · ${dates.formatFullDate(first.dueAt!)}',
          '${t.completed} · ${dates.formatFullDate(now)} $time',
        ]) {
          expect(
            find.descendant(of: dialog, matching: find.text(text)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(of: dialog, matching: find.byType(Checkbox)),
          findsNothing,
        );
        expect(
          find.descendant(of: dialog, matching: find.byType(TextField)),
          findsNothing,
        );
        await tap(find.text(l10n.common.close));
      }

      final before = await writes();
      await tap(find.widgetWithText(Tab, t.todayTodos));
      await tap(fold);
      expect(inFold(first.title), findsOneWidget);
      expect(inFold('后来改名'), findsNothing);
      await readOccurrence(inFold(first.title));
      await tap(find.byTooltip(t.todoHistory));
      expect(find.text(first.title), findsOneWidget);
      expect(find.text('后来改名'), findsNothing);
      await readOccurrence(find.text(first.title));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inFold(first.title), findsOneWidget);
      expect(await writes(), before);

      // Removing the live task does not erase the recorded occurrence.
      await store.deleteTask(first.id);
      await store.refresh();
      await tester.pumpAndSettle();
      expect(store.tasks.single.id, next.id);
      expect(fold, findsOneWidget);
      expect(inFold(first.title), findsOneWidget);
      final afterRemoval = await writes();
      await readOccurrence(inFold(first.title));
      expect(await writes(), afterRemoval);
      expect(
        (await store.taskCompletions()).single.operationId,
        fact.operationId,
      );
    },
  );

  testWidgets('DN-056 weekly creation, today retry and overdue successor', (tester) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var now = DateTime(2027, 1, 4, 12);
    var reject = false;
    final store = DailyNotesStore(db, clock: () => now, beforeOutboxWrite: () async {
      if (reject) throw StateError('synthetic rejection');
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      await db.close();
    });
    await store.open();
    final key = GlobalKey<DailyNotesTodosPageState>();
    await tester.pumpWidget(TranslationProvider(
      child: MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          GlobalMuiLocalizations.delegate,
        ],
        home: DailyNotesTodosPage(key: key, store: store),
      ),
    ));
    await tester.pumpAndSettle();
    final route = key.currentState!.createTodo();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Weekly');
    final weekly = find.byKey(const ValueKey('todo-weekly'));
    await tester.ensureVisible(weekly);
    expect(tester.widget<Switch>(weekly).value, isFalse);
    await tester.tap(weekly);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, l10n.dailynotes.save));
    await tester.pumpAndSettle();
    await route;
    final first = store.tasks.single;
    expect(first.isWeekly, isTrue);
    expect(first.dueAt, DateTime(2027, 1, 4));
    // Let the creation acknowledgement finish before testing the failure notice.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final box = find.byType(Checkbox).hitTestable();
    reject = true;
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(find.text(l10n.dailynotes.saveFailed), findsOneWidget);
    expect(store.tasks.single.completed, isFalse);
    expect(await store.taskCompletions(), isEmpty);
    reject = false;
    await tester.tap(box);
    await tester.tap(box);
    await tester.pumpAndSettle();
    DailyTask active() => store.tasks.singleWhere((t) => !t.completed);
    final second = active();
    expect(second.dueAt, DateTime(2027, 1, 11));
    expect(second.weeklySeriesId, first.weeklySeriesId);
    await expectLater(store.toggleTask(first.id), throwsStateError);
    await expectLater(store.setTaskCompleted(first.id, false), throwsStateError);
    await expectLater(store.completeTaskOnce(second.id, operationId: 'bypass'), throwsStateError);
    await expectLater(store.saveTask(id: second.id, title: 'Moved',
        dueAt: DateTime(2027, 1, 12)), throwsStateError);
    await tester.tap(find.widgetWithText(Tab, l10n.dailynotes.groupedTodos));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(box).onChanged, isNull);
    now = DateTime(2027, 1, 26, 12);
    await store.refresh();
    await tester.pumpAndSettle();
    expect(find.textContaining('已错过 3 次'), findsOneWidget);
    await tester.tap(box);
    await tester.pumpAndSettle();
    final reader = DailyNotesStore(db, clock: () => now);
    addTearDown(reader.dispose);
    await reader.open();
    final next = reader.tasks.singleWhere((t) => !t.completed);
    expect(next.weeklySeriesId, first.weeklySeriesId);
    expect(next.dueAt, DateTime(2027, 2, 1));
    expect(next.body, isEmpty);
    expect(reader.tasks, hasLength(3));
    expect((await reader.taskCompletions()).map((f) => f.snapshot.id),
        unorderedEquals([first.id, second.id]));
    expect(reader.pendingOperationCount, 5);
  });

  testWidgets('checking a task on the today page records its completion', (
    tester,
  ) async {
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    await store.open();
    final now = DateTime.now();
    final other = await store.saveTask(
      title: 'Read',
      dueAt: DateTime(now.year, now.month, now.day),
    );
    final task = await store.saveTask(
      title: 'Review',
      dueAt: DateTime(now.year, now.month, now.day, 12),
    );
    final pending = store.pendingOperationCount;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: buildMuiTheme(brightness: Brightness.light),
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            GlobalMuiLocalizations.delegate,
          ],
          home: DailyNotesTodosPage(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(task.title), findsOneWidget);
    final boxes = find.byType(Checkbox).hitTestable();
    expect(boxes, findsNWidgets(2));
    expect(tester.getSemantics(boxes.first).label, 'Read, 标记完成');
    expect(tester.getSemantics(boxes.last).label, 'Review, 标记完成');
    expect(store.pendingOperationCount, pending);
    await tester.tap(boxes.last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('已完成 · 1'));
    await tester.pumpAndSettle();
    final fact = (await store.taskCompletions(task.id)).single;
    expect(boxes, findsNWidgets(2));
    expect(tester.getSemantics(boxes.first).label, 'Read, 标记完成');
    expect(tester.getSemantics(boxes.last).label, 'Review, 标记未完成');
    expect(store.pendingOperationCount, pending + 1);
    expect(await store.taskCompletions(other.id), isEmpty);
    final saved = store.tasks.singleWhere((item) => item.id == task.id);
    expect(fact.snapshot.toJson(), saved.toJson());
    expect(fact.snapshot.completedAt, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
