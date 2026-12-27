import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../navigation/recent_visits.dart';

/// Planned dates are metadata only; this editor never enables notifications.
class DailyNotesTodoEditorPage extends StatefulWidget {
  final DailyNotesStore store;
  final DailyTask? task;
  final DateTime? initialDueDate;
  final String? initialListName;

  const DailyNotesTodoEditorPage({
    super.key,
    required this.store,
    this.task,
    this.initialDueDate,
    this.initialListName,
  }) : assert(task == null || initialListName == null);

  @override
  State<DailyNotesTodoEditorPage> createState() => _TodoEditorState();
}

class _TodoEditorState extends State<DailyNotesTodoEditorPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  final _titleFocus = FocusNode();
  final _scroll = ScrollController();
  bool _titleMissing = false;
  late final ({String title, String body, DateTime? dueAt}) _initial;
  DateTime? _dueAt;
  TaskReminder? _reminder;
  String? _listName;
  bool _createWeekly = false;
  bool get _weekly => _createWeekly || widget.task?.isWeekly == true;
  bool get _zh => LocaleSettings.currentLocale == AppLocale.zh;
  bool _busy = false;
  bool _allowPop = false;
  String? _error;

  bool get _changed =>
      _createWeekly ||
      _title.text != _initial.title ||
      _body.text != _initial.body ||
      !DateUtils.isSameDay(_dueAt, _initial.dueAt) ||
      _reminder != widget.task?.reminder ||
      _listName != (widget.task?.listName ?? widget.initialListName);

  @override
  void initState() {
    super.initState();
    if (widget.task case final existing?) {
      recordRecentVisit(RecentRecordKind.task, existing.id);
    }
    _initial = (
      title: widget.task?.title ?? '',
      body: widget.task?.body ?? '',
      dueAt: widget.task?.dueAt ?? widget.initialDueDate,
    );
    _title = TextEditingController(text: _initial.title);
    _body = TextEditingController(text: _initial.body);
    _dueAt = _initial.dueAt;
    _reminder = widget.task?.reminder;
    _listName = widget.task?.listName ?? widget.initialListName;
  }

  void _onTextChanged(String _) => setState(() {});

  void _onTitleChanged(String value) => setState(() {
    if (value.trim().isNotEmpty) _titleMissing = false;
  });

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _titleFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _chooseReminder() async {
    final previous = _reminder;
    final day = await showDatePicker(
      context: context,
      initialDate: previous?.day ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (!mounted || day == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: previous == null
          ? TimeOfDay.now()
          : TimeOfDay(hour: previous.hour, minute: previous.minute),
    );
    if (!mounted || time == null) return;
    setState(() => _reminder = (day: day, hour: time.hour, minute: time.minute));
  }

  Widget _reminderTile() {
    final zh = LocaleSettings.currentLocale == AppLocale.zh;
    final r = _reminder;
    final local = MaterialLocalizations.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(zh ? '提醒设置' : 'Reminder settings'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (r != null)
            Text('${local.formatFullDate(r.day)} '
                '${TimeOfDay(hour: r.hour, minute: r.minute).format(context)}'),
          Text(zh ? '仅保存设置，不发送通知' : 'Settings only. No notifications.'),
        ],
      ),
      onTap: _busy ? null : _chooseReminder,
      trailing: Switch(
        key: const ValueKey('todo-reminder'),
        value: r != null,
        onChanged: _busy ? null : (enabled) {
          if (enabled) {
            _chooseReminder();
          } else {
            setState(() => _reminder = null);
          }
        },
      ),
    );
  }

  Future<void> _chooseDate() async {
    final initial = _dueAt ?? widget.store.taskNow;
    final date = await showDialog<DateTime>(
      context: context,
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        final compact = size.width > size.height && size.width < 600;
        final theme = DatePickerTheme.of(context);
        final style = theme.toggleButtonTextStyle ??
            DatePickerTheme.defaults(context).toggleButtonTextStyle!;
        final font = style.fontSize ?? 14;
        final scaled = MediaQuery.textScalerOf(context).scale(font);
        // Only bound the month label between the date header and the arrows.
        final limit = (size.width - 352).clamp(88.0, 224.0) / 7;
        return DatePickerTheme(
          data: compact && scaled > limit
              ? theme.copyWith(
                  toggleButtonTextStyle: style.copyWith(
                    fontSize: font * limit / scaled,
                  ),
                )
              : theme,
          child: DatePickerDialog(
            initialDate: initial,
            firstDate: DateTime(2000),
            lastDate: DateTime(2100, 12, 31),
            calendarDelegate: compact
                ? const _CompactMonthLabels()
                : const GregorianCalendarDelegate(),
            insetPadding: compact
                ? const EdgeInsets.all(4)
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          ),
        );
      },
    );
    if (date == null || !mounted || DateUtils.isSameDay(date, _dueAt)) return;
    // The picker edits only the day. Returning to the original day must
    // preserve any existing time used to order tasks within that day.
    final original = widget.task?.dueAt;
    setState(() {
      _dueAt = DateUtils.isSameDay(date, original) ? original : date;
    });
  }

  Set<String> _existingLists() => {
    for (final task in widget.store.tasks)
      if (task.listName.trim().isNotEmpty) task.listName,
  };

  Future<void> _chooseList() async {
    final t = context.l10n;
    final current = _listName ?? t.dailynotes.defaultTaskList;
    final choices = {
      if (widget.task == null) t.dailynotes.defaultTaskList,
      if (widget.task case final task?) task.listName,
      ..._existingLists(),
    };
    // Show the draft choice first only while it remains an eligible option.
    final displayed = [if (choices.remove(current)) current, ...choices];
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: MediaQuery.sizeOf(sheetContext).height < 400 ? .92 : .65,
          child: ListView(
            children: [
              ListTile(title: Text(t.dailynotesNavigation.manageTaskLists)),
              for (final name in displayed)
                ListTile(
                  key: ValueKey(('todo-list-choice', name)),
                  title: Text(
                    name.trim().isEmpty ? t.dailynotes.uncategorized : name,
                  ),
                  selected: name == current,
                  trailing: name == current
                      ? const Icon(LucideIcons.check)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(name),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null || selected == current) return;
    if (selected != widget.task?.listName &&
        !(widget.task == null && selected == t.dailynotes.defaultTaskList) &&
        !_existingLists().contains(selected)) {
      setState(() => _error = t.dailynotes.saveFailed);
      return;
    }
    setState(() {
      // Returning to the explicitly opened list must restore the clean form.
      final implicitDefault = widget.task == null &&
          selected == t.dailynotes.defaultTaskList &&
          selected != widget.initialListName;
      _listName = implicitDefault ? null : selected;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_title.text.trim().isEmpty) {
      setState(() => _titleMissing = true);
      if (_scroll.hasClients) {
        await _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
      if (mounted && _titleMissing) _titleFocus.requestFocus();
      return;
    }
    if (_createWeekly && (_dueAt == null || _body.text.isNotEmpty || _reminder != null)) {
      setState(() => _error = _zh
          ? '每周重复需要首期日期，暂不支持备注和提醒。'
          : 'Weekly tasks need a first date and cannot include notes or reminders yet.');
      return;
    }
    final selected = _listName;
    if (selected != null &&
        selected != widget.task?.listName &&
        !_existingLists().contains(selected)) {
      setState(() => _error = context.l10n.dailynotes.saveFailed);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.saveTask(
        id: widget.task?.id,
        createWeekly: _createWeekly,
        createOrdinary: widget.task == null && !_createWeekly,
        title: _title.text.trim(),
        body: _body.text,
        dueAt: _dueAt,
        reminder: _reminder == widget.task?.reminder ? null : _reminder,
        clearReminder: widget.task?.reminder != null && _reminder == null,
        listName: selected ?? context.l10n.dailynotes.defaultTaskList,
        preserveExistingCompletion: widget.task != null,
        expectedEditable: widget.task,
      );
      if (!mounted) return;
      setState(() => _allowPop = true);
      // The acknowledgement appears only after the store transaction commits.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dailynotes.savedLocally)),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } on DailyTaskEditConflict {
      if (mounted) {
        setState(() {
          _error = LocaleSettings.currentLocale == AppLocale.zh
              ? '待办已在别处修改，本次编辑未保存。请复制草稿后重新打开。'
              : 'Task changed elsewhere. Edits not saved. Copy your draft before reopening.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.l10n.dailynotes.saveFailed);
      }
    } finally {
      // Keep the save locked through the scheduled pop after a commit.
      if (mounted && !_allowPop) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final task = widget.task;
    if (task == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        insetPadding: MediaQuery.sizeOf(dialogContext).height < 360
            ? const EdgeInsets.all(12)
            : null,
        title: Text(context.l10n.dailynotes.deleteTodo),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(task.title, style: Theme.of(dialogContext).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(context.l10n.dailynotes.deleteTodoHint),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.dailynotes.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.l10n.dailynotes.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.deleteTask(task.id);
      if (!mounted) return;
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.l10n.dailynotes.deleteTodoFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestBack() async {
    if (_busy) return;
    if (!_changed) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        insetPadding: MediaQuery.sizeOf(dialogContext).height < 360
            ? const EdgeInsets.all(12)
            : null,
        title: Text(context.l10n.dailynotes.unsavedChanges),
        content: Text(context.l10n.dailynotes.unsavedChangesHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.dailynotes.keepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.l10n.dailynotes.discardChanges),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Widget? _listMembership(BuildContext context) {
    final t = context.l10n;
    final name = _listName ?? t.dailynotes.defaultTaskList;
    final canChoose =
        _existingLists().any((candidate) => candidate != name) ||
        (widget.task == null && name != t.dailynotes.defaultTaskList) ||
        (widget.task != null && widget.task!.listName != name);
    if (!canChoose &&
        ((widget.task == null && widget.initialListName == null) ||
            name.trim().isEmpty)) {
      return null;
    }
    return ListTile(
      key: const ValueKey('todo-list-membership'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(LucideIcons.listChecks),
      title: Text(t.dailynotesNavigation.manageTaskLists),
      subtitle: Text(name.trim().isEmpty ? t.dailynotes.uncategorized : name),
      trailing: canChoose ? const Icon(LucideIcons.chevronRight) : null,
      onTap: canChoose && !_busy ? _chooseList : null,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _allowPop || (!_busy && !_changed),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _requestBack();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: _requestBack),
        title: Text(
          widget.task == null
              ? context.l10n.dailynotes.newTodo
              : context.l10n.dailynotes.editTodo,
        ),
        actions: [
          if (widget.task != null)
            IconButton(
              tooltip: context.l10n.dailynotes.delete,
              onPressed: _busy ? null : _delete,
              icon: const Icon(LucideIcons.trash2),
            ),
          TextButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(context.l10n.dailynotes.save),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text(
                  _error!,
                  style: context.theme.typography.bodyMedium.error,
                ),
              ),
            ),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(20),
              children: [
                TextField(
                  controller: _title,
                  focusNode: _titleFocus,
                  onChanged: _onTitleChanged,
                  autofocus: widget.task == null,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.sentences,
                  minLines: 1,
                  maxLines: 4,
                  style: context.theme.typography.titleLarge.onSurface,
                  decoration: InputDecoration(
                    hintText: context.l10n.dailynotes.todoTitle,
                    errorText: _titleMissing
                        ? context.l10n.dailynotes.titleRequired
                        : null,
                    border: InputBorder.none,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _body,
                  readOnly: _weekly,
                  onChanged: _onTextChanged,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.sentences,
                  minLines: 3,
                  maxLines: null,
                  decoration: InputDecoration(
                    hintText: context.l10n.dailynotes.todoDetails,
                    border: InputBorder.none,
                  ),
                ),
                const SizedBox(height: 12),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.calendarDays),
                  title: Text(context.l10n.dailynotes.dueDate),
                  subtitle: Text(
                    _dueAt == null
                        ? context.l10n.dailynotes.noDate
                        : MaterialLocalizations.of(context)
                              .formatFullDate(_dueAt!),
                  ),
                  onTap: _busy || widget.task?.isWeekly == true ? null : _chooseDate,
                  trailing: _weekly ? null : _dueAt == null
                      ? const Icon(LucideIcons.chevronRight)
                      : IconButton(
                          tooltip: context.l10n.dailynotes.clearDate,
                          onPressed: _busy
                              ? null
                              : () => setState(() => _dueAt = null),
                          icon: const Icon(LucideIcons.x),
                        ),
                ),
                ?_listMembership(context),
                if (!_weekly) _reminderTile(),
                if (widget.task == null || _weekly)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_zh ? '每周重复' : 'Repeat weekly'),
                    subtitle: Text(_zh
                        ? '按首期日期的星期重复。暂不支持备注、提醒、提前完成或撤销完成。'
                        : 'Repeats on the first date’s weekday. No notes, reminders, early completion or undo yet.'),
                    trailing: widget.task != null ? null : Switch(
                      key: const ValueKey('todo-weekly'),
                      value: _createWeekly,
                      onChanged: _busy ? null : (enabled) {
                        if (enabled && (_body.text.isNotEmpty || _reminder != null)) {
                          setState(() => _error = _zh
                              ? '已保留备注和提醒，不能开启每周重复。'
                              : 'Weekly repeat unavailable. Notes and reminders kept.');
                          return;
                        }
                        setState(() {
                          _error = null;
                          _createWeekly = enabled;
                        });
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _CompactMonthLabels extends GregorianCalendarDelegate {
  const _CompactMonthLabels();

  @override
  String formatMonthYear(DateTime date, MaterialLocalizations localizations) {
    final year = localizations.formatYear(date);
    final month = localizations.formatDecimal(date.month).padLeft(2, '0');
    return '$year-$month';
  }
}
