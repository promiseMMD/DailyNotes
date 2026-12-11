import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_assistant/moodiary_assistant.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:mui/mui.dart';

void main() {
  testWidgets('320dp demo binds duplicate titles to live local result IDs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    final store = DailyNotesStore(db);
    addTearDown(() async {
      store.dispose();
      await db.close();
    });
    final slots = <String, int>{};
    await tester.runAsync(() async {
      await store.open();
      final first = await store.saveNote(title: '同名', body: '甲的合成摘录');
      final second = await store.saveNote(title: '同名', body: '乙的合成摘录');
      final hidden = await store.saveNote(title: '同名', body: '归档摘录');
      await store.setNoteArchived(hidden.id, archived: true);
      slots.addAll({first.id: 2, second.id: 1, hidden.id: 3});
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: store,
            builder: (_, _) => AssistantAnswerBody.demo(
              answerId: 'synthetic-answer',
              text: '本地来源 [1] 和 [2]。不可用 [3]，无来源 [4]。',
              sources: {
                for (final note in store.unarchivedNotes)
                  if (slots.containsKey(note.id))
                    slots[note.id]!: (
                      id: note.id,
                      title: note.title,
                      excerpt: note.body,
                    ),
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('演示'), findsOneWidget);
    expect(find.byType(TextButton), findsNWidgets(2));
    expect(find.text('[4]'), findsOneWidget);
    await tester.tap(find.text('[1]'));
    await tester.pumpAndSettle();
    expect(find.text('乙的合成摘录'), findsOneWidget);
    expect(find.text('甲的合成摘录'), findsNothing);
    await tester.tap(find.text('[2]'));
    await tester.pumpAndSettle();
    expect(find.text('甲的合成摘录'), findsOneWidget);
    expect(find.text('乙的合成摘录'), findsNothing);
    await tester.runAsync(
      () => store.setNoteArchived(slots.keys.first, archived: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('甲的合成摘录'), findsNothing);
    expect(find.text('归档摘录'), findsNothing);
    expect(find.byType(TextButton), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old answer text keeps its markdown and inert reference number', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildMuiTheme(brightness: Brightness.light),
        home: const Scaffold(body: AssistantAnswerBody(text: '旧日记引用 [1]')),
      ),
    );
    await tester.pumpAndSettle();
    final rendered = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((widget) => widget.text.toPlainText())
        .join();
    expect(rendered, contains('旧日记引用'));
    // GptMarkdown renders the legacy bracketed number as an inline widget.
    expect(find.text('1', findRichText: true), findsWidgets);
    expect(find.byType(TextButton), findsNothing);
    expect(find.text('演示'), findsNothing);
  });
}
