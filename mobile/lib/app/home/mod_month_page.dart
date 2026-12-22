import 'dart:async';

import 'package:moodiary_editor/moodiary_editor.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import '../dailynotes/data/daily_notes_store.dart';
import 'long_record_archive_action.dart';
import 'long_record_history_page.dart';
import 'long_record_identity.dart';
import 'mod_month_composer.dart';
import 'mod_month_day_preview.dart';
import 'mod_month_native.dart';
import 'mod_month_order.dart';
import 'mod_month_recovery.dart';
import 'mod_month_store.dart';
import 'mod_month_updates.dart';
import 'mod_period_reader.dart';

/// Only carry the destination. Read the actual entry from the verified month.
typedef ModAppendTarget = ({String monthKey, String dayKey, String blockId});

ModAppendTarget? modAppendTarget(String topicId, ModStoredBlock? saved) {
  final day = saved?.dayKey;
  if (saved == null ||
      saved.deleted ||
      saved.kind != 'entry' ||
      saved.topicId != topicId ||
      day == null ||
      !modValidArchiveDay(day) ||
      !day.startsWith('${saved.monthKey}-')) {
    return null;
  }
  return (monthKey: saved.monthKey, dayKey: day, blockId: saved.blockId);
}

enum _TopicAction { history, archive, unarchive }

class ModMonthPage extends StatefulWidget {
  final String topicId;
  final String? topicCode;
  final ModNativeMonthRepository repository;
  final Future<void> Function() openLegacy;
  final bool appendOnOpen;
  final ModAppendTarget? initialAppend;
  final String? dayKey;
  final DailyNotesStore? archiveStore;
  final MoodiaryEditorController? composerController;
  @visibleForTesting
  final Future<ModStoredBlock?> Function(String month, String? day)? testAppend;
  const ModMonthPage({
    super.key,
    required this.topicId,
    this.topicCode,
    required this.repository,
    required this.openLegacy,
    this.appendOnOpen = false,
    this.initialAppend,
    this.dayKey,
    this.archiveStore,
    this.composerController,
    this.testAppend,
  });
  @override
  State<ModMonthPage> createState() => _ModMonthPageState();
}

class _ModMonthPageState extends State<ModMonthPage>
    with WidgetsBindingObserver {
  late String _month;
  String? _day;
  ModNativeMonthSnapshot? _snapshot;
  StreamSubscription<String>? _changes;
  StreamSubscription<DiaryEvent>? _diaries;
  String _query = '';
  String? _error;
  bool _verified = false;
  bool _loading = false;
  bool _recycle = false;
  bool _showEntryTimes = true;
  bool _opened = false;
  bool _composing = false;
  bool _documentActionBusy = false;
  bool _trashingDay = false;
  bool _recovering = false;
  List<ModAppendDraft> _drafts = const [];
  bool _draftLoadFailed = false;
  bool _hasUnreadableDraft = false;
  int _generation = 0;
  int _limit = 50;
  String? _locatedBlockId;
  final _locatedBlockKey = GlobalKey();
  final _listController = ScrollController();

  @override
  void initState() {
    super.initState();
    _day = widget.dayKey;
    final target = widget.initialAppend;
    _month = _day != null && modValidArchiveDay(_day!)
        ? _day!.substring(0, 7)
        : target?.monthKey ?? modMonthKey(DateTime.now());
    _locatedBlockId = target?.blockId;
    WidgetsBinding.instance.addObserver(this);
    _changes = ModMonthUpdates.changes.listen((id) {
      if (id == widget.topicId) _reload();
    });
    _diaries = widget.repository.diaries.diaryEvents.listen((_) => _reload());
    _reload();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  @override
  void dispose() {
    _generation++;
    _changes?.cancel();
    _diaries?.cancel();
    _listController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _reload() async {
    final ticket = ++_generation;
    final month = _month;
    setState(() {
      _verified = false;
      _loading = true;
      _error = null;
    });
    try {
      if (_day != null && !modValidArchiveDay(_day!)) {
        throw StateError('invalid_daily_route');
      }
      final data = await widget.repository.load(widget.topicId, month);
      List<ModAppendDraft>? drafts;
      var unreadable = false;
      try {
        drafts = await loadModAppendDrafts(
          widget.repository,
          widget.topicId,
          onUnreadableDraft: () => unreadable = true,
        );
      } catch (_) {
        // A damaged or unreadable draft must never disappear silently.
      }
      if (!mounted || ticket != _generation) return;
      setState(() {
        _snapshot = data;
        if (drafts != null) _drafts = drafts;
        _draftLoadFailed = drafts == null;
        _hasUnreadableDraft = unreadable;
        _verified = true;
        _loading = false;
      });
      if (!_opened) {
        _opened = true;
        if (widget.initialAppend case final target?) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _locate(target));
        } else if (widget.appendOnOpen) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _compose();
          });
        }
      }
    } catch (_) {
      if (!mounted || ticket != _generation) return;
      // Matching cached content stays readable, all writes require revalidation.
      setState(() {
        _verified = false;
        _loading = false;
        _error = l10n.month.readOnly;
      });
    }
  }

  Future<void> _openRecovery() async {
    if (_loading || _recovering) return;
    final month = _month;
    final topicId = widget.topicId;
    final route = ModalRoute.of(context);
    setState(() => _recovering = true);
    try {
      final blocks = await widget.repository.readRecoveryMonth(topicId, month);
      if (!mounted ||
          _month != month ||
          widget.topicId != topicId ||
          !identical(ModalRoute.of(context), route) ||
          route?.isCurrent != true) {
        return;
      }
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ModMonthRecoveryPage(month: month, blocks: blocks),
          ),
        ),
      );
    } catch (_) {
      if (!mounted ||
          _month != month ||
          widget.topicId != topicId ||
          !identical(ModalRoute.of(context), route) ||
          route?.isCurrent != true) {
        return;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.l10n.month.recoveryFailed)),
      );
    } finally {
      if (mounted) setState(() => _recovering = false);
    }
  }

  Future<void> _trashDay(
    String day,
    List<ModStoredBlock> entries,
    List<Diary> legacy,
  ) async {
    if (!_verified ||
        _loading ||
        _composing ||
        _trashingDay ||
        (entries.isEmpty && legacy.isEmpty)) {
      return;
    }
    final translations = context.l10n;
    final text = translations.month;
    final revisions = {
      for (final entry in entries) entry.blockId: entry.revisionId,
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.trashDayTitle),
        content: Text(
          legacy.isEmpty
              ? text.trashDayConfirm(day: day, count: revisions.length)
              : text.trashMixedDayConfirm(
                  day: day,
                  nativeCount: revisions.length,
                  legacyCount: legacy.length,
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(translations.common.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.trashDayAction),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _day != day ||
        _recycle ||
        _composing ||
        _trashingDay) {
      return;
    }
    setState(() => _trashingDay = true);
    late final String message;
    try {
      final count = await widget.repository.trashDay(
        topicId: widget.topicId,
        dayKey: day,
        expectedRevisions: revisions,
        expectedLegacy: legacy,
      );
      message = text.trashDayDone(count: count);
    } on ModMonthStoreException catch (error, stack) {
      logger.e('Day recycle operation failed', error: error, stackTrace: stack);
      message = switch (error.code) {
        'stale_day' => text.trashDayChanged,
        'topic_not_available' => text.trashDayTopicUnavailable,
        _ => text.trashDayFailed,
      };
    } catch (error, stack) {
      logger.e('Day recycle operation failed', error: error, stackTrace: stack);
      message = text.trashDayFailed;
    }
    if (!mounted) return;
    await _reload();
    if (!mounted) return;
    setState(() => _trashingDay = false);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _canResumeDraft =>
      _verified &&
      !_loading &&
      !_trashingDay &&
      !_draftLoadFailed &&
      !_recycle &&
      _day == null &&
      !(widget.archiveStore?.isLongRecordArchived(widget.topicId) ?? false);

  Future<void> _previewDraft(ModAppendDraft draft) async {
    if (!_canResumeDraft || draft.pendingRequest) return;
    final edit = await showDialog<bool>(
      context: context,
      builder: (dialog) {
        final text = dialog.l10n;
        return AlertDialog(
          scrollable: true,
          title: Text(text.month.pendingDrafts),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text.month.pendingDraftLocal(day: draft.dayKey)),
              Text(
                text.month.revisionPreviewScope,
                style: dialog.theme.typography.bodySmall.secondary,
              ),
              const SizedBox(height: 12),
              SelectableText(
                draft.preview.isEmpty ? text.month.emptyDraft : draft.preview,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(text.common.close),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(text.dailynotes.keepEditing),
            ),
          ],
        );
      },
    );
    if (mounted && edit == true && _canResumeDraft) {
      await _compose(draft: draft);
    }
  }

  Future<void> _compose({
    ModStoredBlock? block,
    ModAppendDraft? draft,
    bool summary = false,
    String action = 'edit',
  }) async {
    if (!_verified || _loading || _composing || _trashingDay) return;
    final topic = _snapshot?.topic;
    final repository = widget.repository;
    final code = widget.topicCode;
    _composing = true;
    try {
      final saved =
          widget.testAppend != null &&
              draft == null &&
              block == null &&
              !summary &&
              action == 'edit'
          ? await widget.testAppend!(_month, _day)
          : await showModMonthComposer(
              context: context,
              repository: repository,
              topicId: widget.topicId,
              topicTitle: topic?.title,
              topicCode: code,
              historyBuilder:
                  topic != null &&
                      topic.id == widget.topicId &&
                      isVisibleLongRecord(topic) &&
                      !_recycle &&
                      action == 'edit' &&
                      block != null &&
                      !block.deleted &&
                      block.topicId == topic.id
                  ? (_) => LongRecordHistoryPage(
                      topic: topic,
                      topicCode: code,
                      repository: repository,
                      source: (blockId: block.blockId, revisionId: null),
                    )
                  : null,
              monthKey: draft?.monthKey ?? _month,
              block: block,
              summary: summary,
              action: action,
              initialDayKey: _day,
              editorController: widget.composerController,
              resumeDraft: draft,
            );
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.month.savedLocal)));
      }
      // Only a confirmed new append changes the view and selects its stable ID.
      // Edits, deletions and unknown outcomes never pretend a new append succeeded.
      final target = block == null && !summary && action == 'edit'
          ? modAppendTarget(widget.topicId, saved)
          : null;
      if (target != null) {
        setState(() {
          _month = target.monthKey;
          if (_day != null) _day = target.dayKey;
          _recycle = false;
          _locatedBlockId = target.blockId;
        });
      }
      await _reload();
      if (target != null &&
          mounted &&
          _verified &&
          _locatedBlockId == target.blockId) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _locate(target));
      }
    } finally {
      _composing = false;
    }
  }

  Future<void> _locate(ModAppendTarget saved) async {
    bool stillCurrent() =>
        mounted &&
        _locatedBlockId == saved.blockId &&
        _month == saved.monthKey &&
        _verified;
    if (!stillCurrent() || !_listController.hasClients) return;
    _listController.jumpTo(0);
    // ListView builds distant children lazily. Advance by a viewport until
    // the stable-ID target is mounted, then align it precisely.
    for (var i = 0; i < 200 && stillCurrent(); i++) {
      final target = _locatedBlockKey.currentContext;
      if (target != null) {
        if (!target.mounted) return;
        await Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 250),
          alignment: 0.15,
        );
        return;
      }
      if (!_listController.hasClients) return;
      final position = _listController.position;
      if (!position.hasContentDimensions ||
          position.pixels >= position.maxScrollExtent) {
        break;
      }
      final next = (position.pixels + position.viewportDimension * 0.8).clamp(
        0.0,
        position.maxScrollExtent,
      );
      _listController.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && stillCurrent()) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.month.locateFailed)));
    }
  }

  Future<void> _pickMonth() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _day != null && modValidArchiveDay(_day!)
          ? DateTime.parse(_day!)
          : DateTime.parse('$_month-01'),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (!mounted || date == null) return;
    setState(() {
      _month = modMonthKey(date);
      if (_day != null) _day = modDayKey(date);
      _limit = 50;
      _locatedBlockId = null;
    });
    await _reload();
  }

  void _selectMonth(String? value) {
    if (value == null || value == _month) return;
    setState(() {
      _month = value;
      _limit = 50;
      _locatedBlockId = null;
    });
    _reload();
  }

  Future<void> _openDay(String day) async {
    if (!modValidArchiveDay(day) || _composing) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ModMonthPage(
          topicId: widget.topicId,
          repository: widget.repository,
          openLegacy: widget.openLegacy,
          dayKey: day,
          composerController: widget.composerController,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _showDocumentActions(DailyNotesStore store) async {
    if (_documentActionBusy || !_verified || _loading) return;
    setState(() => _documentActionBusy = true);
    try {
      final topicId = widget.topicId;
      final action = await showDialog<_TopicAction>(
        context: context,
        requestFocus: false,
        builder: (dialog) => ListenableBuilder(
          listenable: store,
          builder: (dialog, _) {
            final archived = store.isLongRecordArchived(widget.topicId);
            final text = dialog.l10n.dailynotes;
            return SimpleDialog(
              title: Text(text.documentActions),
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(dialog, _TopicAction.history),
                  child: Text(dialog.l10n.month.revisionHistory),
                ),
                SimpleDialogOption(
                  key: const ValueKey('long-record-document-archive'),
                  onPressed: () => Navigator.pop(
                    dialog,
                    archived ? _TopicAction.unarchive : _TopicAction.archive,
                  ),
                  child: Text(archived ? text.unarchiveNote : text.archiveNote),
                ),
              ],
            );
          },
        ),
      );
      if (!mounted || action == null || widget.topicId != topicId) return;
      if (action == _TopicAction.history) {
        final topic = _snapshot?.topic;
        if (!_verified || _loading || _recycle || topic == null ||
            topic.id != topicId || !isVisibleLongRecord(topic)) {
          return;
        }
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => LongRecordHistoryPage(
              topic: topic,
              topicCode: widget.topicCode,
              repository: widget.repository,
            ),
          ),
        );
        return;
      }
      await commitLongRecordArchive(
        context,
        store,
        topicId,
        archived: action == _TopicAction.archive,
      );
    } finally {
      if (mounted) setState(() => _documentActionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final snapshot = _snapshot?.monthKey == _month ? _snapshot : null;
    final blocks = snapshot?.blocks ?? const <ModStoredBlock>[];
    final summaries = blocks.where((b) => b.kind == 'summary').toList();
    final summary = summaries.isEmpty ? null : summaries.single;
    final hasMonthSummary = _day == null && !_recycle && summary?.deleted == false;
    final entries =
        blocks
            .where(
              (b) =>
                  b.deleted == _recycle &&
                  (_recycle || b.kind == 'entry') &&
                  (_day == null || b.dayKey == _day) &&
                  (b.blockId == _locatedBlockId ||
                      modBlockText(b.tiptapJson)
                          .toLowerCase()
                          .contains(_query.toLowerCase())),
            )
            .toList()
          ..sort((a, b) {
            final day = (a.dayKey ?? '').compareTo(b.dayKey ?? '');
            if (day != 0) return day;
            return modCompareBlocks(a, b);
          });
    final locatedIndex = entries.indexWhere(
      (block) => block.blockId == _locatedBlockId,
    );
    final visibleLimit = locatedIndex >= _limit ? locatedIndex + 1 : _limit;
    final shown = entries.take(visibleLimit).toList();
    final previews = snapshot == null
        ? const <ModDayPreview>[]
        : buildModDayPreviews(
            topicId: widget.topicId,
            monthKey: _month,
            blocks: blocks,
          );
    final previewByDay = <String, ModDayPreview>{
      for (final item in previews) item.dayKey: item,
    };
    final writable = _verified && !_loading && !_trashingDay;
    final day = _day;
    final dayEntries = day == null
        ? const <ModStoredBlock>[]
        : blocks
              .where(
                (block) =>
                    block.dayKey == day &&
                    block.kind == 'entry' &&
                    !block.deleted,
              )
              .toList();
    final dayLegacy = day == null || snapshot == null
        ? const <Diary>[]
        : snapshot.legacyAppends
              .where(
                (diary) =>
                    ModNativeMonthRepository.legacyAppendDay(diary) == day,
              )
              .toList();
    final months = {...?snapshot?.months, _month}.toList()
      ..sort((a, b) => b.compareTo(a));
    final archiveStore = widget.archiveStore;
    Widget topicStatus(bool archived) {
      final code = widget.topicCode;
      if (!archived && code == null) return const SizedBox.shrink();
      return Text(
        [
          l10n.dailynotes.diaryLongRecords,
          if (archived) l10n.dailynotes.archiveSucceeded,
          if (code != null) '#$code',
        ].join(' · '),
        style: context.theme.typography.labelSmall.onSurfaceVariant,
      );
    }

    final title = _day == null
        ? snapshot?.topic.title ?? l10n.month.title
        : l10n.month.dayTitle(
            title: snapshot?.topic.title ?? l10n.month.title,
            day: _day!,
          );
    final titleSize = MediaQuery.textScalerOf(context).scale(16);
    final compactTitle = MediaQuery.sizeOf(context).width < 232 + titleSize * 10;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: compactTitle ? 4 : null,
        toolbarHeight: compactTitle ? titleSize * 3 + 8 : null,
        title: Tooltip(
          message: title,
          excludeFromSemantics: true,
          child: Text(
            title,
            style: compactTitle ? Theme.of(context).textTheme.titleMedium : null,
            maxLines: compactTitle ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [
          if (archiveStore != null &&
              widget.dayKey == null &&
              snapshot != null &&
              isVisibleLongRecord(snapshot.topic))
            IconButton(
              key: const ValueKey('long-record-document-actions'),
              tooltip: l10n.dailynotes.documentActions,
              onPressed: writable && !_documentActionBusy && !_recycle
                  ? () => _showDocumentActions(archiveStore)
                  : null,
              icon: const Icon(LucideIcons.ellipsis),
            ),
          IconButton(
            onPressed: _loading ? null : _reload,
            tooltip: l10n.month.refresh,
            icon: const Icon(LucideIcons.refreshCw),
          ),
          IconButton(
            onPressed: () => setState(() {
              _recycle = !_recycle;
              _limit = 50;
            }),
            tooltip: l10n.diary.recycleTitle,
            icon: const Icon(LucideIcons.trash2),
          ),
        ],
      ),
      floatingActionButton: _recycle
          ? null
          : FloatingActionButton.extended(
              onPressed: writable ? _compose : null,
              icon: const Icon(LucideIcons.plus),
              label: Text(l10n.month.append),
            ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (snapshot != null)
            if (archiveStore == null)
              topicStatus(false)
            else
              ListenableBuilder(
                listenable: archiveStore,
                builder: (_, _) => topicStatus(
                  archiveStore.isLongRecordArchived(widget.topicId),
                ),
              ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                if (_day != null)
                  Expanded(child: Text(_day!))
                else
                  Expanded(
                    child: DropdownButton<String>(
                      value: _month,
                      isExpanded: true,
                      items: [
                        for (final m in months)
                          DropdownMenuItem(value: m, child: Text(m)),
                      ],
                      onChanged: _selectMonth,
                    ),
                  ),
                if (_day == null && !_recycle && snapshot != null)
                  PopupMenuButton<ModReadingScale>(
                    key: const ValueKey('long-record-reading-scale'),
                    icon: const Icon(LucideIcons.layers),
                    tooltip: context.l10n.month.readingScale,
                    onSelected: (scale) async {
                      final selectedMonth = await Navigator.of(context)
                          .push<String>(
                            MaterialPageRoute(
                              builder: (_) => ModPeriodReader(
                                scale: scale,
                                topicId: widget.topicId,
                                anchorMonth: _month,
                                snapshot: snapshot,
                                repository: widget.repository,
                                showEntryTimes: _showEntryTimes,
                              ),
                            ),
                          );
                      if (mounted && selectedMonth != null) {
                        _selectMonth(selectedMonth);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        key: const ValueKey('long-record-month-reader'),
                        enabled: _verified && !_loading,
                        value: ModReadingScale.month,
                        child: Text(context.l10n.month.monthView),
                      ),
                      PopupMenuItem(
                        value: ModReadingScale.quarter,
                        child: Text(context.l10n.month.quarterView),
                      ),
                      PopupMenuItem(
                        value: ModReadingScale.year,
                        child: Text(context.l10n.month.yearView),
                      ),
                    ],
                  ),
                IconButton(
                  tooltip: _showEntryTimes
                      ? l10n.month.hideEntryTimes
                      : l10n.month.showEntryTimes,
                  isSelected: _showEntryTimes,
                  icon: const Icon(LucideIcons.timerOff),
                  selectedIcon: const Icon(LucideIcons.clock),
                  onPressed: () =>
                      setState(() => _showEntryTimes = !_showEntryTimes),
                ),
                IconButton(
                  onPressed: _pickMonth,
                  tooltip: _day == null
                      ? l10n.month.pickMonth
                      : l10n.month.pickDay,
                  icon: const Icon(LucideIcons.calendar),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text(
              l10n.month.localOnly,
              style: context.theme.typography.bodySmall.secondary,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(child: Text(_error!)),
                  TextButton(
                    onPressed: _loading ? null : _reload,
                    child: Text(l10n.common.retry),
                  ),
                ],
              ),
            ),
          if (_error != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextButton.icon(
                  key: const ValueKey('month-recovery-open'),
                  onPressed: _loading || _recovering ? null : _openRecovery,
                  icon: const Icon(LucideIcons.fileSearch),
                  label: Text(l10n.month.recoveryBrowse),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (value) => setState(() {
                _query = value;
                _limit = 50;
                _locatedBlockId = null;
              }),
              decoration: InputDecoration(
                labelText: _day == null
                    ? l10n.month.search
                    : l10n.month.searchDay,
              ),
            ),
          ),
          if (day != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(l10n.month.dayCount(count: dayEntries.length)),
                  if (!_recycle &&
                      (dayEntries.isNotEmpty || dayLegacy.isNotEmpty))
                    TextButton.icon(
                      onPressed: writable
                          ? () => _trashDay(day, dayEntries, dayLegacy)
                          : null,
                      icon: const Icon(LucideIcons.trash2),
                      label: Text(l10n.month.trashDayAction),
                    ),
                ],
              ),
            ),
          if (_day == null)
            TextButton(
              onPressed: widget.openLegacy,
              child: Text(l10n.month.legacy(count: snapshot?.legacyCount ?? 0)),
            ),
          Expanded(
            child: ListView(
              controller: _listController,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 100),
              children: [
                if (!_recycle &&
                    _day == null &&
                    (_drafts.isNotEmpty || _draftLoadFailed || _hasUnreadableDraft)) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                    child: Text(
                      l10n.month.pendingDrafts,
                      style: context.theme.typography.titleSmall.primary,
                    ),
                  ),
                  if (_draftLoadFailed || _hasUnreadableDraft)
                    ListTile(
                      title: Text(l10n.month.draftListFailed),
                      trailing: TextButton(
                        onPressed: _loading ? null : _reload,
                        child: Text(l10n.common.retry),
                      ),
                    ),
                  for (final draft in _drafts)
                    Card(
                      child: ListTile(
                        key: ValueKey(draft.key),
                        title: Text(
                          draft.preview.isEmpty
                              ? l10n.month.emptyDraft
                              : draft.preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          draft.pendingRequest
                              ? l10n.month.pendingDraftUncertain(
                                  day: draft.dayKey,
                                )
                              : l10n.month.pendingDraftLocal(day: draft.dayKey),
                        ),
                        trailing: draft.pendingRequest
                            ? const Icon(LucideIcons.chevronRight)
                            : IconButton(
                                tooltip: l10n.editor.toolbar.preview,
                                onPressed: _canResumeDraft
                                    ? () => _previewDraft(draft)
                                    : null,
                                icon: const Icon(LucideIcons.eye),
                              ),
                        onTap: _canResumeDraft
                            ? () => _compose(draft: draft)
                            : null,
                      ),
                    ),
                ],
                if (_recycle)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(l10n.diary.recycleTitle),
                  ),
                if (!_recycle && _day == null)
                  Card(
                    child: summary == null || summary.deleted
                        ? ListTile(
                            title: Text(l10n.month.summary),
                            subtitle: Text(l10n.month.summaryEmpty),
                            trailing: TextButton(
                              onPressed: writable
                                  ? () => _compose(
                                      block: summary,
                                      summary: true,
                                      action: summary?.deleted == true
                                          ? 'restore'
                                          : 'edit',
                                    )
                                  : null,
                              child: Text(
                                summary?.deleted == true
                                    ? l10n.diary.recycleRestore
                                    : l10n.diary.add,
                              ),
                            ),
                          )
                        : ExpansionTile(
                            key: ValueKey('summary-$_month'),
                            title: Text(l10n.month.summary),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: SelectableText(
                                  modBlockText(summary.tiptapJson),
                                ),
                              ),
                              _actions(summary, writable),
                            ],
                          ),
                  ),
                if (shown.isEmpty &&
                    !_loading &&
                    (_query.isNotEmpty || !hasMonthSummary))
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _recycle ? l10n.diary.recycleEmpty : l10n.month.empty,
                    ),
                  ),
                for (var i = 0; i < shown.length; i++) ...[
                  if (_day == null &&
                      (i == 0 || shown[i].dayKey != shown[i - 1].dayKey))
                    InkWell(
                      onTap: shown[i].dayKey == null
                          ? null
                          : () => _openDay(shown[i].dayKey!),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(shown[i].dayKey ?? l10n.month.summary),
                            if (!_recycle &&
                                _query.isEmpty &&
                                previewByDay.containsKey(shown[i].dayKey))
                              Text(
                                '${previewByDay[shown[i].dayKey]?.count ?? 0}'
                                ' · ${previewByDay[shown[i].dayKey]?.previewText ?? ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: context
                                    .theme
                                    .typography
                                    .bodySmall
                                    .secondary,
                              ),
                            if (shown[i].dayKey != null)
                              Text(
                                l10n.month.openDay,
                                style: context
                                    .theme
                                    .typography
                                    .bodySmall
                                    .secondary,
                              ),
                          ],
                        ),
                      ),
                    ),
                  Card(
                    key: shown[i].blockId == _locatedBlockId
                        ? _locatedBlockKey
                        : ValueKey(shown[i].blockId),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          title: Text(
                            modBlockText(shown[i].tiptapJson),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: shown[i].kind == 'summary'
                              ? Text(l10n.month.summary)
                              : _showEntryTimes
                              ? Text(
                                  TimeOfDay.fromDateTime(
                                    DateTime.fromMillisecondsSinceEpoch(
                                      shown[i].occurredAtMs,
                                    ),
                                  ).format(context),
                                )
                              : null,
                          onTap: writable
                              ? () => _compose(
                                  block: shown[i],
                                  action: shown[i].deleted ? 'restore' : 'edit',
                                )
                              : null,
                        ),
                        if (shown[i].blockId == _locatedBlockId &&
                            _query.isNotEmpty &&
                            !modBlockText(shown[i].tiptapJson)
                                .toLowerCase()
                                .contains(_query.toLowerCase()))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(l10n.month.locatedOutsideFilter),
                          ),
                        _actions(shown[i], writable),
                      ],
                    ),
                  ),
                ],
                if (entries.length > visibleLimit)
                  TextButton(
                    onPressed: () => setState(() => _limit += 50),
                    child: Text(l10n.month.loadMore),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(ModStoredBlock block, bool writable) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      TextButton(
        onPressed: writable
            ? () => _compose(
                block: block,
                action: block.deleted ? 'restore' : 'edit',
              )
            : null,
        child: Text(
          block.deleted ? l10n.diary.recycleRestore : l10n.diary.edit,
        ),
      ),
      if (!block.deleted)
        TextButton(
          onPressed: writable
              ? () => _compose(block: block, action: 'delete')
              : null,
          child: Text(l10n.common.delete),
        ),
    ],
  );
}
