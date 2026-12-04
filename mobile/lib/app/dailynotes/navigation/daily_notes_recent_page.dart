import 'dart:async';

import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_router/moodiary_router.dart';
import 'package:mui/mui.dart';

import '../../home/mod_continuous.dart' show ModDiary;
import '../data/daily_notes_store.dart';
import '../notes/rich_note_editor_page.dart';
import '../todos/todo_editor_page.dart';
import 'recent_visits.dart';

class DailyNotesRecentPage extends StatefulWidget {
  const DailyNotesRecentPage({
    super.key,
    required this.store,
    required this.diaries,
    required this.history,
  });

  final DailyNotesStore store;
  final DiaryRepository diaries;
  final RecentVisits history;

  @override
  State<DailyNotesRecentPage> createState() => _DailyNotesRecentPageState();
}

class _DailyNotesRecentPageState extends State<DailyNotesRecentPage> {
  late final StreamSubscription<DiaryEvent> _diaryChanges;
  late Future<Map<String, Diary>> _diaries;

  @override
  void initState() {
    super.initState();
    _diaries = _loadDiaries();
    widget.history.changes.addListener(_refresh);
    _diaryChanges = widget.diaries.diaryEvents.listen((_) => _refresh());
  }

  void _refresh() {
    if (!mounted) return;
    final next = _loadDiaries();
    setState(() {
      _diaries = next;
    });
  }

  @override
  void dispose() {
    widget.history.changes.removeListener(_refresh);
    unawaited(_diaryChanges.cancel());
    super.dispose();
  }

  Future<Map<String, Diary>> _loadDiaries() async {
    final entries = await Future.wait(
      widget.history
          .read()
          .where((visit) => visit.kind == RecentRecordKind.diary)
          .map((visit) => widget.diaries.getDiaryByBusinessId(visit.id)),
    );
    return {
      for (final diary in entries.whereType<Diary>())
        if (diary.show && !ModDiary.hideFromOrdinaryList(diary))
          diary.id: diary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(t.dailynotesNavigation.recent)),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => FutureBuilder(
          future: _diaries,
          builder: (context, snapshot) => _list(context, snapshot),
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context,
    AsyncSnapshot<Map<String, Diary>> snapshot,
  ) {
    final t = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final visits = widget.history.read().toList()
      ..sort((a, b) => b.at.compareTo(a.at));
    final diaries = snapshot.connectionState == ConnectionState.done
        ? snapshot.data ?? const <String, Diary>{}
        : const <String, Diary>{};
    final notes = {for (final note in widget.store.notes) note.id: note};
    final tasks = {for (final task in widget.store.tasks) task.id: task};
    final rows = <Widget>[];
    DateTime? previousDay;

    for (final visit in visits) {
      final diary = diaries[visit.id];
      final note = notes[visit.id];
      final task = tasks[visit.id];
      final (
        String title,
        String label,
        IconData icon,
        VoidCallback? open,
      ) = switch (visit.kind) {
        RecentRecordKind.diary when diary != null => (
          diary.title,
          t.dailynotesNavigation.diaries,
          LucideIcons.bookOpen,
          () => DiaryRoute(diaryId: diary.id).push(context),
        ),
        RecentRecordKind.note when note != null => (
          note.title,
          t.dailynotesNavigation.notes,
          LucideIcons.notebookPen,
          () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  RichNoteEditorPage(store: widget.store, note: note),
            ),
          ),
        ),
        RecentRecordKind.task when task != null => (
          task.title,
          t.dailynotes.todosTitle,
          LucideIcons.listTodo,
          () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  DailyNotesTodoEditorPage(store: widget.store, task: task),
            ),
          ),
        ),
        _ => ('', '', LucideIcons.history, null),
      };

      final at = visit.at.toLocal();
      final day = DateTime(at.year, at.month, at.day);
      if (open == null) continue;
      if (day != previousDay) {
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              dates.formatFullDate(day),
              style: context.theme.typography.titleSmall.emphasized.onSurface,
            ),
          ),
        );
        previousDay = day;
      }
      rows.add(
        ListTile(
          leading: Icon(icon),
          title: Text(title.trim().isEmpty ? t.common.untitled : title),
          subtitle: Text(label),
          trailing: const Icon(LucideIcons.chevronRight),
          onTap: open,
        ),
      );
    }
    if (snapshot.hasError) {
      rows.insert(
        0,
        ListTile(
          title: Text(t.dailynotesNavigation.recentDiaryReadFailed),
          trailing: TextButton(
            onPressed: _refresh,
            child: Text(t.dailynotes.retry),
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Center(
        child: snapshot.connectionState != ConnectionState.done
            ? const CircularProgressIndicator()
            : Text(t.dailynotesNavigation.recentEmpty),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.only(
        bottom: 16 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: rows.length,
      itemBuilder: (_, index) => rows[index],
    );
  }
}
