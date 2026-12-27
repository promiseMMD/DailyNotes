import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:mui/mui.dart';

import '../../home/mod_continuous.dart' show ModDiary;
import '../editor/document_canvas.dart';
import '../editor/document_editor_back_controller.dart';
import '../editor/document_envelope.dart';
import '../editor/document_history_actions.dart';
import '../editor/document_outline_navigation.dart';
import '../editor/document_reading_position.dart';
import '../editor/document_recovery_view.dart';
import '../editor/document_text_safety.dart';
import '../notes/document_bookmarks.dart';
import '../notes/rich_note_outline.dart';
import '../recovery/emergency_document_exporter.dart';
import '../recovery/emergency_note_export.dart';
import 'diary_archive_action.dart';
import 'diary_classification_page.dart';
import 'diary_reference_browser.dart';

String _cursorKey(Diary diary) => 'dailynotes.diaryCursor.v1.${diary.id}';

String _digest(Diary diary) => sha256.convert(utf8.encode(diary.content)).toString();

bool _matches(Diary diary, af.Document doc, int index, int offset) {
  if (!diary.show || diary.type != DiaryType.tiptap.value ||
      index < 0 || index >= doc.root.children.length) return false;
  final node = doc.root.children[index];
  return node.type == af.ParagraphBlockKeys.type &&
      isSafeDocumentTextRange(node, offset, offset) &&
      DailyNotesDocumentEnvelope.encode(doc) == diary.content;
}

af.Position? readDiaryCursor(Diary diary, af.Document doc) {
  try {
    final raw = getIt.maybeGet<IKVStorage>()?.get<String>(_cursorKey(diary));
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map;
    if (data['id'] != diary.id ||
        data['modified'] != diary.lastModified.microsecondsSinceEpoch ||
        data['digest'] != _digest(diary)) return null;
    final index = data['index'] as int;
    final offset = data['offset'] as int;
    if (!_matches(diary, doc, index, offset)) return null;
    return af.Position(path: [index], offset: offset);
  } catch (_) {
    return null;
  }
}

/// A diary's AppFlowy document autosaves as the actual diary, not as a draft.
class RichDiaryPage extends StatefulWidget {
  const RichDiaryPage({
    super.key,
    required this.repository,
    this.diary,
    this.categoryId,
    this.registry,
    this.testEmergencyExporter,
  });
  final DiaryRepository repository;
  final Diary? diary;
  final String? categoryId;
  final OpenDiaryRegistry? registry;
  @visibleForTesting
  final EmergencyDocumentExporter? testEmergencyExporter;

  @override
  State<RichDiaryPage> createState() => _RichDiaryPageState();
}

enum _DiarySaveStage {
  empty,
  queued,
  writing,
  saved,
  failed,
  unconfirmed;

  String label(BuildContext context) {
    final t = context.l10n.dailynotes;
    return switch (this) {
      empty => t.unsaved,
      queued => t.saveQueued,
      writing => t.saving,
      saved => t.savedLocally,
      failed => t.saveFailed,
      unconfirmed => t.diarySaveUnconfirmed,
    };
  }
}

enum _DiaryDocumentAction {
  cursor,
  outline,
  bookmarks,
  classification,
  archive,
  unarchive,
}

class _RichDiaryPageState extends State<RichDiaryPage>
    with WidgetsBindingObserver {
  final _editorBack = DocumentEditorBackController();
  final _outlineNavigation = DocumentOutlineNavigation();
  late Diary _base;
  Diary? _saved;
  Diary? _unconfirmed;
  int? _unconfirmedRevision;
  late final TextEditingController _title;
  final FocusNode _focus = FocusNode(debugLabel: 'daily-diary-document');
  af.EditorState? _editor;
  af.EditorScrollController? _scroll;
  StreamSubscription<dynamic>? _changes;
  Timer? _timer;
  Future<void>? _pending;
  int _revision = 0;
  int _savedRevision = 0;
  _DiarySaveStage? _saveProblem;
  bool get _failed => _saveProblem != null;
  late final _saveDetails = ValueNotifier(_saveSnapshot);
  bool _allowPop = false;
  bool _leaving = false;
  bool _browsingReferences = false;
  bool _registered = false;
  bool _archiving = false;
  late bool _editing;
  late final _exporter =
      widget.testEmergencyExporter ?? EmergencyDocumentExporter();
  bool get _readingPositionSaved =>
      _saved != null &&
      _revision == _savedRevision &&
      !_failed &&
      _pending == null &&
      _unconfirmed == null;

  ({int pointer, Offset origin, af.Selection? before})? _tap;
  int _gesture = 0;

  Future<void> _rememberCursor(int gesture, af.Selection? before) async {
    final editor = _editor;
    final diary = _saved;
    if (!mounted || editor == null || editor.isDisposed || diary == null ||
        widget.diary?.id != diary.id) return;
    final selection = editor.selection;
    if (selection == null || selection == before || !selection.isCollapsed ||
        selection.start.path.length != 1) return;
    bool current() => mounted && gesture == _gesture && _editing &&
        _readingPositionSaved && identical(diary, _saved) &&
        identical(editor, _editor) && !editor.isDisposed && editor.editable &&
        _focus.hasFocus && editor.selection == selection &&
        ModalRoute.of(context)?.isCurrent == true;
    if (!current()) return;
    try {
      final storage = getIt.maybeGet<IKVStorage>();
      if (storage == null) return;
      final key = _cursorKey(diary);
      final previous = storage.get<String>(key);
      final modified = diary.lastModified.microsecondsSinceEpoch;
      if (previous != null &&
          (jsonDecode(previous)['modified'] as int) > modified) return;
      final stored = await widget.repository.getDiaryByBusinessId(diary.id);
      final index = selection.start.path.first;
      final offset = selection.start.offset;
      if (!current() || stored != diary || storage.get<String>(key) != previous ||
          !_matches(diary, editor.document, index, offset)) return;
      storage.set<String>(key, jsonEncode({
        'id': diary.id, 'modified': modified, 'digest': _digest(diary),
        'index': index, 'offset': offset,
      }));
    } catch (_) {
      // Unverified positions must not replace a saved cursor.
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _saved = widget.diary;
    _base =
        widget.diary ??
        Diary.empty(type: DiaryType.tiptap)
            .copyWith(categoryId: widget.categoryId);
    _editing = widget.diary == null;
    _title = TextEditingController(text: _base.title);
    try {
      final content = _base.content;
      _editor = content.isEmpty
          ? af.EditorState.blank(withInitialText: true)
          : af.EditorState(
              document: DailyNotesDocumentEnvelope.decode(content),
            );
      _editor!.editable = _editing;
      _scroll = af.EditorScrollController(editorState: _editor!);
      _changes = _editor!.transactionStream.listen((event) {
        if (event.$1 == af.TransactionTime.after) _changed();
      });
      widget.registry?.open(_base.id);
      widget.registry?.setEditing(_base.id, editing: _editing);
      _registered = widget.registry != null;
    } catch (_) {
      // Unsupported or changed legacy content must never be overwritten.
      _editor = null;
    }
  }

  _DiarySaveStage get _saveStage {
    if (_pending != null) return .writing;
    if (_saveProblem case final problem?) return problem;
    if (_revision != _savedRevision) return .queued;
    return _saved == null ? .empty : .saved;
  }

  ({_DiarySaveStage stage, DateTime? modified}) get _saveSnapshot =>
      (stage: _saveStage, modified: _saved?.lastModified);

  void _refreshSaveStatus() {
    if (!mounted) return;
    // The separate dialog route must follow the same autosave as the toolbar.
    _saveDetails.value = _saveSnapshot;
    setState(() {});
  }

  Future<void> _showSaveDetails() => showDialog<void>(
    context: context,
    requestFocus: false,
    builder: (dialog) => ValueListenableBuilder(
      valueListenable: _saveDetails,
      builder: (context, snapshot, _) {
        final t = context.l10n.dailynotes;
        final hint = switch (snapshot.stage) {
          _DiarySaveStage.empty => t.diarySaveEmptyHint,
          _DiarySaveStage.queued => t.diarySaveQueuedHint,
          _DiarySaveStage.writing => t.diarySaveWritingHint,
          _DiarySaveStage.saved => t.diarySaveConfirmedHint,
          _DiarySaveStage.failed => t.diarySaveFailedHint,
          _DiarySaveStage.unconfirmed => t.diarySaveUnconfirmedHint,
        };
        final local = MaterialLocalizations.of(context);
        return AlertDialog(
          scrollable: true,
          title: Semantics(
            liveRegion: true,
            child: Text(snapshot.stage.label(context)),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hint),
              if (snapshot.modified?.toLocal() case final time?) ...[
                const SizedBox(height: 12),
                Text(
                  t.diarySaveModified(
                    time: [
                      local.formatShortDate(time),
                      local.formatTimeOfDay(
                        TimeOfDay.fromDateTime(time),
                        alwaysUse24HourFormat:
                            MediaQuery.alwaysUse24HourFormatOf(context),
                      ),
                    ].join(' '),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(t.diarySaveScope),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(context.l10n.common.close),
            ),
          ],
        );
      },
    ),
  );

  void _changed() {
    _revision++;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), () => unawaited(_save()));
    _refreshSaveStatus();
  }

  // The repository derives the search text. The ID, revision, rich document
  // and all other persisted fields must still match the attempted write.
  bool _matchesWrite(Diary stored, Diary attempted) =>
      stored.copyWith(contentText: attempted.contentText) == attempted;

  Future<void> _save() async {
    final editor = _editor;
    if (editor == null || _browsingReferences) return;
    if (_pending != null) {
      await _pending;
      if (_revision != _savedRevision && !_failed) await _save();
      return;
    }
    if (_revision == _savedRevision) return;
    final revision = _revision;
    final done = Completer<void>();
    _pending = done.future;
    _refreshSaveStatus();
    var succeeded = false;
    var checking = _unconfirmed != null;
    try {
      final pendingWrite = _unconfirmed;
      if (pendingWrite != null) {
        final observed = await widget.repository.getDiaryByBusinessId(
          pendingWrite.id,
        );
        if (observed != null && _matchesWrite(observed, pendingWrite)) {
          _saved = observed;
          _base = observed;
          _savedRevision = _unconfirmedRevision!;
          _unconfirmed = null;
          _unconfirmedRevision = null;
          if (_revision == _savedRevision) {
            _saveProblem = null;
            return;
          }
        } else if ((_saved == null && observed == null) ||
            (_saved != null && observed == _saved)) {
          // The attempted write did not take effect; retry against the same
          // identity and verified previous snapshot.
          _unconfirmed = null;
          _unconfirmedRevision = null;
        } else {
          throw StateError('diary_conflict');
        }
      }
      checking = false;
      final title = _title.text;
      final content = DailyNotesDocumentEnvelope.encode(editor.document);
      final text = DailyNotesDocumentEnvelope.plainText(editor.document);
      if (_saved == null && title.trim().isEmpty && text.trim().isEmpty) {
        _savedRevision = revision;
        return;
      }
      final previous = _saved;
      final next = _base.copyWith(
        title: title,
        content: content,
        contentText: text,
        lastModified: DateTime.now().toUtc(),
      );
      _unconfirmed = next;
      _unconfirmedRevision = revision;
      final written = previous == null
          ? await widget.repository.insertADiaryIfAbsent(next)
          : await widget.repository.updateADiaryIfCurrent(
              newDiary: next,
              expectedSnapshot: previous,
            );
      if (!written) throw StateError('diary_conflict');
      checking = true;
      final stored = await widget.repository.getDiaryByBusinessId(next.id);
      if (stored == null || !_matchesWrite(stored, next)) {
        throw StateError('diary_write_unconfirmed');
      }
      _saved = stored;
      _base = stored;
      _savedRevision = revision;
      _unconfirmed = null;
      _unconfirmedRevision = null;
      succeeded = true;
      if (_revision == revision) _saveProblem = null;
    } catch (_) {
      _saveProblem = checking ? .unconfirmed : .failed;
    } finally {
      _pending = null;
      done.complete();
      _refreshSaveStatus();
    }
    if (_revision != _savedRevision && succeeded) await _save();
  }

  bool get _canBrowseReferences =>
      _failed &&
      !_leaving &&
      !_allowPop &&
      !_browsingReferences &&
      _pending == null &&
      _timer?.isActive != true;

  Future<void> _browseReferences() async {
    if (!_canBrowseReferences || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _browsingReferences = true;
    try {
      FocusScope.of(context).unfocus();
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => DiaryReferenceBrowser(
            repository: widget.repository,
            draftId: _base.id,
          ),
        ),
      );
    } finally {
      _browsingReferences = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _emergencyExport() async {
    final editor = _editor;
    if (editor == null || editor.isDisposed) return;
    await _exporter.export(
      context: context,
      isCurrent: () =>
          mounted &&
          !_allowPop &&
          !editor.isDisposed &&
          identical(_editor, editor),
      capture: () => EmergencyNoteSnapshot(
        kind: EmergencyRecordKind.diary,
        title: _title.text,
        body: DailyNotesDocumentEnvelope.plainText(editor.document),
        documentJson: jsonEncode(editor.document.toJson()),
        metadata: {
          'diaryId': _base.id,
          'dateTime': _base.time.toUtc().toIso8601String(),
          if (_base.categoryId != null) 'categoryId': _base.categoryId,
        },
      ),
    );
  }

  Future<void> _leave() async {
    if (_leaving) return;
    if (_editorBack.handleBack()) return;
    setState(() => _leaving = true);
    _timer?.cancel();
    await _save();
    if (!mounted) return;
    if (_revision != _savedRevision) {
      var copying = false;
      var copyFailed = false;
      final discard = await showDialog<bool>(
        context: context,
        builder: (_) => StatefulBuilder(builder: (dialog, update) => AlertDialog(
          title: Text(context.l10n.dailynotes.unsavedExitTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.dailynotes.unsavedExitHint),
              if (copyFailed)
                Semantics(
                  liveRegion: true,
                  child: Text(context.l10n.dailynotes.editorClipboardFailed),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: _emergencyExport,
              child: Text(context.l10n.dailynotes.emergencyExport),
            ),
            TextButton(
              onPressed: () async {
                final editor = _editor;
                if (editor == null || copying) return;
                copying = true;
                try {
                  await Clipboard.setData(
                    ClipboardData(
                      text: jsonEncode({
                        'title': _title.text,
                        'document': editor.document.toJson(),
                      }),
                    ),
                  );
                } catch (_) {
                  if (dialog.mounted) update(() => copyFailed = true);
                  return;
                } finally {
                  copying = false;
                }
                if (dialog.mounted && copyFailed) update(() => copyFailed = false);
              },
              child: Text(context.l10n.dailynotes.copyRichJson),
            ),
            TextButton(
              onPressed: () async {
                await _save();
                if (dialog.mounted && _revision == _savedRevision) {
                  Navigator.pop(dialog, false);
                }
              },
              child: Text(context.l10n.dailynotes.retry),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(context.l10n.dailynotes.keepEditing),
            ),
            TextButton(
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: dialog,
                  builder: (context) => AlertDialog(
                    title: Text(context.l10n.dailynotes.discardUnsavedTitle),
                    content: Text(
                      context.l10n.dailynotes.discardUnsavedWarning,
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(context.l10n.dailynotes.cancel),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(
                          context.l10n.dailynotes.discardUnsavedConfirm,
                        ),
                      ),
                    ],
                  ),
                );
                if (confirm == true && dialog.mounted) {
                  Navigator.pop(dialog, true);
                }
              },
              child: Text(context.l10n.dailynotes.discardUnsavedAction),
            ),
          ],
        )),
      );
      if (discard != true || !mounted) {
        if (mounted) setState(() => _leaving = false);
        return;
      }
    }
    setState(() => _allowPop = true);
    Navigator.pop(context);
  }

  Future<void> _openOutline(af.EditorState editor) async {
    if (!mounted ||
        _leaving ||
        _allowPop ||
        editor.isDisposed ||
        !identical(_editor, editor) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final result = await showDocumentOutline(
      context: context,
      editor: editor,
      editorFocus: _focus,
      canReturn: _outlineNavigation.hasPrevious(editor),
      isCurrent: () =>
          mounted &&
          !_leaving &&
          !_allowPop &&
          identical(_editor, editor) &&
          ModalRoute.of(context)?.isCurrent == true,
    );
    if (result != null &&
        mounted &&
        !_leaving &&
        !_allowPop &&
        !editor.isDisposed &&
        identical(_editor, editor) &&
        ModalRoute.of(context)?.isCurrent == true) {
      await _navigateOutline(result.previous ? null : result.target);
    }
  }

  af.Position? _savedCursor(af.EditorState editor) {
    final diary = _saved;
    if (diary == null ||
        diary.id != widget.diary?.id ||
        !_editing ||
        !_readingPositionSaved ||
        _archiving ||
        _focus.hasFocus ||
        editor.isDisposed ||
        !editor.editable) {
      return null;
    }
    return readDiaryCursor(diary, editor.document);
  }

  Future<bool> _matchesStoredDiary(Diary diary) async {
    try {
      return await widget.repository.getDiaryByBusinessId(diary.id) == diary;
    } catch (_) {
      // Failure to verify optional cursor metadata must not block the menu.
      return false;
    }
  }

  Future<void> _showDocumentActions(af.EditorState editor) async {
    final diary = _saved;
    final cursor = _savedCursor(editor);
    final cursorCheck = diary != null && cursor != null
        ? _matchesStoredDiary(diary)
        : null;
    final archiveState = diary?.show == true
        ? widget.repository.isDiaryArchived(diary!.id)
        : null;
    final action = await showDialog<_DiaryDocumentAction>(
      context: context,
      requestFocus: false,
      builder: (dialog) => SimpleDialog(
        title: Text(context.l10n.dailynotes.documentActions),
        children: [
          SimpleDialogOption(
            key: const ValueKey('diary-document-outline'),
            onPressed: () =>
                Navigator.pop(dialog, _DiaryDocumentAction.outline),
            child: Text(context.l10n.dailynotes.documentOutline),
          ),
          SimpleDialogOption(
            key: const ValueKey('diary-document-bookmarks'),
            onPressed: () =>
                Navigator.pop(dialog, _DiaryDocumentAction.bookmarks),
            child: Text(context.l10n.dailynotes.documentBookmarks),
          ),
          if (diary != null &&
              diary.show &&
              !ModDiary.hideFromOrdinaryList(diary))
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(dialog, _DiaryDocumentAction.classification),
              child: Text(context.l10n.dailynotes.diaryClassification),
            ),
          if (cursorCheck != null)
            FutureBuilder<bool>(
              future: cursorCheck,
              builder: (context, snapshot) => snapshot.data == true
                  ? SimpleDialogOption(
                      key: const ValueKey('diary-return-to-cursor'),
                      onPressed: () =>
                          Navigator.pop(dialog, _DiaryDocumentAction.cursor),
                      child: Text(context.l10n.dailynotes.returnToLastEdit),
                    )
                  : const SizedBox.shrink(),
            ),
          if (archiveState != null)
            DiaryArchiveMenuOption(
              state: archiveState,
              enabled: _editing && editor.editable && !_archiving,
              onSelect: (archived) => Navigator.pop(
                dialog,
                archived
                    ? _DiaryDocumentAction.archive
                    : _DiaryDocumentAction.unarchive,
              ),
            ),
        ],
      ),
    );
    switch (action) {
      case _DiaryDocumentAction.cursor:
        if (!mounted || diary == null || cursor == null) return;
        // Another editor may have saved while the menu was open.
        final gesture = _gesture;
        final current = await _matchesStoredDiary(diary);
        if (!mounted ||
            _leaving ||
            _allowPop ||
            gesture != _gesture ||
            !identical(editor, _editor) ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        if (!current ||
            !identical(diary, _saved) ||
            _savedCursor(editor) != cursor) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.dailynotes.lastEditUnavailable)),
          );
          return;
        }
        DocumentReadingPosition.jumpToCursor(editor, _scroll!, cursor);
      case _DiaryDocumentAction.outline:
        await _openOutline(editor);
      case _DiaryDocumentAction.bookmarks:
        await _openBookmarks(editor);
      case _DiaryDocumentAction.classification:
        if (!mounted ||
            _leaving ||
            _allowPop ||
            _archiving ||
            editor.isDisposed ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        FocusScope.of(context).unfocus();
        if (!_readingPositionSaved) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_saveStage.label(context))),
          );
          return;
        }
        final current = _saved!;
        // Preserve classification viewing on archived records, without
        // exposing the ordinary browse actions if archive status is unknown.
        final browse = !_editing &&
            await archiveState?.catchError((_) => true) == false;
        if (!mounted || _leaving || _allowPop || !identical(current, _saved) ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        final updated = await Navigator.of(context).push<Diary>(
          MaterialPageRoute(
            builder: (_) => DiaryClassificationPage(
              diary: current,
              repository: widget.repository,
              browse: browse,
              editable: _editing && editor.editable,
            ),
          ),
        );
        if (!mounted || updated == null || !identical(current, _saved)) return;
        _base = updated;
        _saved = updated;
        _refreshSaveStatus();
      case _DiaryDocumentAction.archive:
      case _DiaryDocumentAction.unarchive:
        if (!mounted ||
            !_editing ||
            editor.isDisposed ||
            !editor.editable ||
            _archiving ||
            _leaving ||
            _allowPop ||
            ModalRoute.of(context)?.isCurrent != true ||
            diary == null) {
          return;
        }
        setState(() => _archiving = true);
        try {
          await changeDiaryArchive(
            context,
            widget.repository,
            diary.id,
            archived: action == _DiaryDocumentAction.archive,
          );
        } finally {
          if (mounted) setState(() => _archiving = false);
        }
      case null:
        return;
    }
  }

  Future<void> _openBookmarks(af.EditorState editor) async {
    final scroll = _scroll;
    if (scroll == null) return;
    bool alive() =>
        mounted &&
        !_leaving &&
        !_allowPop &&
        !editor.isDisposed &&
        identical(_editor, editor) &&
        identical(_scroll, scroll);
    bool current() => alive() && ModalRoute.of(context)?.isCurrent == true;
    if (!current()) return;
    await openDocumentBookmarks(
      context: context,
      editor: editor,
      scroll: scroll,
      editorFocus: _focus,
      identity: _saved == null ? null : 'diary:${_saved!.id}',
      canStore: () => _readingPositionSaved,
      isAlive: alive,
      isCurrent: current,
      navigation: _outlineNavigation,
    );
  }

  Future<void> _navigateOutline(af.Node? target) async {
    final editor = _editor;
    final scroll = _scroll;
    if (editor == null || scroll == null) return;
    bool isCurrent() =>
        mounted &&
        !_leaving &&
        !_allowPop &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(_editor, editor) &&
        identical(_scroll, scroll);
    final reached = target == null
        ? await _outlineNavigation.returnToPrevious(
            editor: editor,
            scroll: scroll,
            isCurrent: isCurrent,
          )
        : await _outlineNavigation.jump(
            target: target,
            editor: editor,
            scroll: scroll,
            isCurrent: isCurrent,
          );
    if (reached == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            target == null
                ? context.l10n.dailynotes.outlinePreviousUnavailable
                : context.l10n.dailynotes.outlineUnavailable,
          ),
        ),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _timer?.cancel();
      unawaited(_save());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _outlineNavigation.dispose();
    _saveDetails.dispose();
    _timer?.cancel();
    _changes?.cancel();
    _title.dispose();
    _scroll?.dispose();
    _editor?.dispose();
    _focus.dispose();
    if (_registered) {
      widget.registry!.setEditing(_base.id, editing: false);
      widget.registry!.close(_base.id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final editor = _editor;
    final actionsEnabled = !_leaving && !_allowPop;
    final status = _saveStage;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowLeft),
            onPressed: _leave,
            tooltip: context.l10n.common.close,
          ),
          actions: [
            if (editor != null)
              DocumentHistoryActions(
                editor: editor,
                editable: _editing,
                canEdit: () =>
                    mounted &&
                    _editing &&
                    !_leaving &&
                    !_allowPop &&
                    identical(_editor, editor),
              ),
            if (editor != null)
              IconButton(
                key: const ValueKey('diary-save-status'),
                tooltip: status.label(context),
                icon: Icon(switch (status) {
                  _DiarySaveStage.failed ||
                  _DiarySaveStage.unconfirmed => LucideIcons.circleAlert,
                  _DiarySaveStage.writing ||
                  _DiarySaveStage.queued => LucideIcons.clock,
                  _DiarySaveStage.empty => LucideIcons.circle,
                  _DiarySaveStage.saved => LucideIcons.circleCheck,
                }),
                onPressed: actionsEnabled ? _showSaveDetails : null,
              ),
            if (editor != null)
              IconButton(
                tooltip: _editing ? t.lockEditing : t.unlockEditing,
                icon: Icon(_editing ? LucideIcons.lock : LucideIcons.lockOpen),
                onPressed: !actionsEnabled ? null : () {
                  // Selecting text in the locked title can leave it focused.
                  FocusScope.of(context).unfocus();
                  if (_editing) {
                    _timer?.cancel();
                    unawaited(_save());
                  }
                  setState(() {
                    _editing = !_editing;
                    editor.editable = _editing;
                    widget.registry?.setEditing(_base.id, editing: _editing);
                  });
                },
              ),
            if (editor != null)
              SizedBox(
                width: 40,
                child: IconButton(
                  key: const ValueKey('diary-document-outline-button'),
                  tooltip: t.documentOutline,
                  icon: const Icon(LucideIcons.listTree),
                  onPressed: !actionsEnabled ? null : () => unawaited(_openOutline(editor)),
                ),
              ),
            if (editor != null)
              SizedBox(
                width: 40,
                child: IconButton(
                  key: const ValueKey('diary-document-more'),
                  tooltip: t.documentActions,
                  icon: const Icon(LucideIcons.ellipsis),
                  onPressed: !actionsEnabled ? null : () => _showDocumentActions(editor),
                ),
              ),
          ],
        ),
        body: editor == null
            ? UnsupportedDocumentRecoveryView(
                raw: _base.content,
                format: DocumentRecoveryFormat.envelope,
              )
            : SafeArea(
                child: Column(
                  children: [
                    if (_failed)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(_saveProblem!.label(context)),
                            Wrap(
                              alignment: WrapAlignment.end,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: _canBrowseReferences
                                      ? _browseReferences
                                      : null,
                                  icon: const Icon(LucideIcons.bookOpen),
                                  label: Text(t.browseDiaryReferences),
                                ),
                                TextButton(onPressed: _save, child: Text(t.retry)),
                                IconButton(
                                  key: const ValueKey('diary-emergency-export'),
                                  tooltip: t.emergencyExport,
                                  onPressed: _emergencyExport,
                                  icon: const Icon(LucideIcons.download),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: Listener(
                        onPointerDown: (e) {
                          _gesture++;
                          _tap = _editing && _readingPositionSaved
                              ? (pointer: e.pointer, origin: e.position, before: editor.selection)
                              : null;
                        },
                        onPointerCancel: (_) => _tap = null,
                        onPointerUp: (e) {
                          final tap = _tap;
                          _tap = null;
                          if (tap == null || tap.pointer != e.pointer ||
                              (tap.origin - e.position).distance > 12) return;
                          final gesture = _gesture;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            unawaited(_rememberCursor(gesture, tap.before));
                          });
                        },
                        child: DailyNotesDocumentCanvas(
                        backController: _editorBack,
                        outlineNavigation: _outlineNavigation,
                        editor: editor,
                        focusNode: _focus,
                        scrollController: _scroll!,
                        readingPositionIdentity: _saved == null
                            ? null
                            : 'diary:${_saved!.id}',
                        readingPositionIsSaved: _readingPositionSaved,
                        readingPositionCanStore: () => _readingPositionSaved,
                        editable: _editing,
                        enableSelectionPaste: actionsEnabled && _editing,
                        showHistoryActionsInToolbar: false,
                        autoFocus: widget.diary == null,
                        header: Column(
                          key: const ValueKey('diary-document-header'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              MaterialLocalizations.of(context)
                                  .formatFullDate(_base.time.toLocal()),
                              style:
                                  context.theme.typography.bodyMedium.onSurface,
                            ),
                            TextField(
                              controller: _title,
                              readOnly: !_editing,
                              // Wrap while reading, keep title input single-line.
                              maxLines: _editing ? 1 : null,
                              keyboardType: TextInputType.text,
                              // Selection and caret changes must not queue a save.
                              onChanged: _editing ? (_) => _changed() : null,
                              style: context
                                  .theme
                                  .typography
                                  .headlineSmall
                                  .onSurface,
                              decoration: InputDecoration(
                                hintText: t.noteTitle,
                                border: InputBorder.none,
                                filled: false,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
