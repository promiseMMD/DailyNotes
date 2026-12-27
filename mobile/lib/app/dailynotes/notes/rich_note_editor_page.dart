import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart' show PointerUpEvent;
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../data/daily_notes_store.dart';
import '../data/rich_document_guard.dart';
import '../editor/document_canvas.dart';
import '../editor/document_text_safety.dart';
import '../editor/document_editor_back_controller.dart';
import '../editor/document_equation_model.dart';
import '../editor/document_history_actions.dart';
import '../editor/document_outline_navigation.dart';
import '../editor/document_reading_position.dart';
import '../editor/document_recovery_view.dart';
import '../editor/document_simple_table.dart';
import '../navigation/recent_visits.dart';
import '../recovery/emergency_document_exporter.dart';
import '../recovery/emergency_note_export.dart';
import 'document_bookmarks.dart';
import 'knowledge_topic_path.dart';
import 'note_local_history_page.dart';
import 'note_location_page.dart';
import 'note_reference_browser.dart';
import 'rich_note_outline.dart';

String _cursorKey(String id) => 'dailynotes.noteCursor.v1.$id';

String _cursorDigest(String json) => sha256.convert(utf8.encode(json)).toString();

bool _validCursor(Document doc, int index, int offset) {
  if (index < 0 || index >= doc.root.children.length) return false;
  final node = doc.root.children[index];
  return node.type == ParagraphBlockKeys.type &&
      isSafeDocumentTextRange(node, offset, offset);
}

// Read-only. Opening or unlocking a note never applies this position.
Position? readNoteCursor(DailyNote note, Document doc) {
  try {
    final json = note.documentJson;
    if (json == null || note.documentVersion != 1 || note.storageRevision == null ||
        jsonEncode(doc.toJson()) != json) return null;
    final raw = getIt.maybeGet<IKVStorage>()?.get<String>(_cursorKey(note.id));
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map;
    if (data['id'] != note.id || data['revision'] != note.storageRevision ||
        data['digest'] != _cursorDigest(json)) return null;
    final index = data['index'] as int;
    final offset = data['offset'] as int;
    if (!_validCursor(doc, index, offset)) return null;
    return Position(path: [index], offset: offset);
  } catch (_) {
    return null;
  }
}

/// AppFlowy document is the source of truth; text is only a list preview.
class RichNoteEditorPage extends StatefulWidget {
  const RichNoteEditorPage({
    super.key,
    required this.store,
    this.note,
    this.initialFolder,
    this.onOpenLinkedTopic,
    this.browseLocations = false,
    this.archivedTopicsBuilder,
    this.archivedFolderBuilder,
    this.testEditor,
    this.testEmergencyExporter,
  });
  final DailyNotesStore store;
  final DailyNote? note;
  final DailyFolderPathSnapshot? initialFolder;
  final void Function(String noteId, String topicId)? onOpenLinkedTopic;
  final bool browseLocations;
  final WidgetBuilder? archivedTopicsBuilder;
  final WidgetBuilder? archivedFolderBuilder;
  String? get folderId => initialFolder?.folderId;
  @visibleForTesting
  final EditorState? testEditor;
  @visibleForTesting
  final EmergencyDocumentExporter? testEmergencyExporter;

  @override
  State<RichNoteEditorPage> createState() => _RichNoteEditorPageState();
}

enum _NoteSaveStage {
  unsaved,
  queued,
  writing,
  saved,
  unverified,
  failed,
  changed,
  moved,
  deleted;

  bool get hasDraftAtRisk => switch (this) {
    failed || changed || moved || deleted => true,
    _ => false,
  };

  String label(BuildContext context) {
    final t = context.l10n.dailynotes;
    return switch (this) {
      unsaved => t.unsaved,
      queued => t.saveQueued,
      writing => t.saving,
      saved => t.savedLocally,
      unverified => t.noteVersionUnavailable,
      failed => t.saveFailed,
      changed => t.noteRevisionConflict,
      moved => t.noteMoveSaveConflict,
      deleted => t.noteDeletedWithDraft,
    };
  }
}

enum _NoteDocumentAction {
  cursor,
  outline,
  bookmarks,
  history,
  folder,
  tags,
  linkTopics,
  archivedTopics,
  browseFolder,
  browseTags,
  browseTopics,
  archivedFolder,
  archive,
  unarchive,
  delete,
}

class _RichNoteEditorPageState extends State<RichNoteEditorPage>
    with WidgetsBindingObserver {
  final _editorBack = DocumentEditorBackController();
  final _outlineNavigation = DocumentOutlineNavigation();
  late final TextEditingController _title;
  final FocusNode _editorFocus = FocusNode(debugLabel: 'daily-note-editor');
  EditorState? _editor;
  EditorScrollController? _scrollController;
  StreamSubscription<dynamic>? _changes;
  Timer? _timer;
  Future<void>? _pending;
  DailyNote? _savedNote;
  String? get _id => _savedNote?.id;
  int? get _storageRevision => _savedNote?.storageRevision;
  late final _saveDetails = ValueNotifier(_saveSnapshot);
  DailyFolderPathSnapshot? _pendingDestination;
  late String? _folderId;
  late List<String> _tags;
  int _revision = 0, _savedRevision = 0;
  int _lastNonMoveRevision = 0;
  bool _failed = false, _allowPop = false, _leaving = false;
  bool _revisionConflict = false, _folderConflict = false;
  bool _deletedWithDraft = false;
  bool _browsingReferences = false;
  late bool _editing;
  late final _exporter =
      widget.testEmergencyExporter ?? EmergencyDocumentExporter();
  bool _deleting = false;
  bool _archiving = false;
  ({String id, bool archived, bool success})? _archiveResult;
  Timer? _archiveNoticeTimer;
  bool get _readingPositionSaved =>
      _id != null &&
      _revision == _savedRevision &&
      !_failed &&
      _pending == null;

  @override
  void initState() {
    super.initState();
    if (widget.note case final existing?) {
      recordRecentVisit(RecentRecordKind.note, existing.id);
    }
    WidgetsBinding.instance.addObserver(this);
    _savedNote = widget.note;
    _folderId = widget.note == null ? widget.folderId : widget.note!.folderId;
    if (widget.note == null) _pendingDestination = widget.initialFolder;
    _tags = List.of(widget.note?.tags ?? const []);
    _editing = widget.note == null;
    _title = TextEditingController(text: widget.note?.title ?? '');
    try {
      if (widget.note != null &&
          ((widget.note!.documentJson == null &&
                  widget.note!.documentVersion != null) ||
              (widget.note!.documentJson != null &&
                  widget.note!.documentVersion != 1))) {
        throw StateError('unsupported');
      }
      final json = widget.note?.documentJson;
      _editor = json == null
          ? widget.testEditor ??
                (widget.note == null
                    ? EditorState.blank(withInitialText: true)
                    : EditorState(
                        document: Document(
                          root: pageNode(
                            children: widget.note!.body
                                .split('\n')
                                .map((line) => paragraphNode(text: line))
                                .toList(),
                          ),
                        ),
                      ))
          : EditorState(
              document: Document.fromJson(
                validateRichNoteDocument(json, widget.note!.body),
              ),
            );
      _editor!.editable = _editing;
      _scrollController = EditorScrollController(editorState: _editor!);
      _changes = _editor!.transactionStream.listen((event) {
        if (event.$1 == TransactionTime.after) _changed();
      });
    } catch (_) {
      // Never write back a document we cannot decode safely.
      _editor = null;
    }
  }

  ({int pointer, Offset origin, Selection? before})? _cursorTap;

  void _finishCursorTap(PointerUpEvent event) {
    final tap = _cursorTap;
    _cursorTap = null;
    if (tap == null || tap.pointer != event.pointer ||
        (event.position - tap.origin).distance > 12) return;
    final editor = _editor;
    if (editor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(editor, _editor) || editor.isDisposed ||
          !_editing || !_editorFocus.hasFocus || !_readingPositionSaved ||
          ModalRoute.of(context)?.isCurrent != true) return;
      final selection = editor.selection;
      if (selection == null || !selection.isCollapsed || selection == tap.before ||
          selection.start.path.length != 1) return;
      final index = selection.start.path.first;
      final offset = selection.start.offset;
      try {
        final note = widget.store.notes.firstWhere((n) => n.id == _id);
        final json = note.documentJson;
        if (note.storageRevision == null || note.storageRevision != _storageRevision ||
            note.documentVersion != 1 || json == null ||
            !_validCursor(editor.document, index, offset) ||
            jsonEncode(editor.document.toJson()) != json) return;
        final storage = getIt.maybeGet<IKVStorage>();
        if (storage == null) return;
        final key = _cursorKey(note.id);
        final previous = storage.get<String>(key);
        if (previous != null &&
            (jsonDecode(previous)['revision'] as int) > note.storageRevision!) return;
        storage.set<String>(key, jsonEncode({
          'id': note.id, 'revision': note.storageRevision,
          'digest': _cursorDigest(json), 'index': index, 'offset': offset,
        }));
      } catch (_) {
        // Optional local metadata must not affect document saving.
      }
    });
  }

  _NoteSaveStage get _saveStage {
    if (_pending != null) return .writing;
    if (_failed) {
      if (_deletedWithDraft) return .deleted;
      if (_revisionConflict) return .changed;
      if (_folderConflict) return .moved;
      return .failed;
    }
    if (_revision != _savedRevision) return .queued;
    if (_savedNote == null) return .unsaved;
    return _storageRevision == null ? .unverified : .saved;
  }

  // A local base belongs to this editor. Never label the in-memory edit
  // counter, a newer row in another editor or an outbox item as its receipt.
  ({_NoteSaveStage stage, int edit, int? base, DateTime? modified})
  get _saveSnapshot => (
    stage: _saveStage,
    edit: _revision,
    base: _deletedWithDraft ? null : _storageRevision,
    modified: _savedNote?.updatedAt,
  );

  void _refreshSaveStatus() {
    if (!mounted) return;
    _saveDetails.value = _saveSnapshot;
    setState(() {});
  }

  void _changed({bool folderOnly = false}) {
    _revision++;
    if (!folderOnly) _lastNonMoveRevision = _revision;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), _save);
    _refreshSaveStatus();
  }

  String _text({Set<Node> excluding = const {}}) =>
      NodeIterator(
            document: _editor!.document,
            startNode: _editor!.document.root,
          )
          .toList()
          .where((node) => !excluding.contains(node))
          .map(DocumentEquation.noteText)
          .whereType<String>()
          .join('\n');

  Future<void> _save() async {
    // A lifecycle change while consulting references must not retry a failed draft.
    if (_editor == null || _browsingReferences) return;
    if (_pending != null) {
      await _pending;
      if (_revision != _savedRevision && !_failed) await _save();
      return;
    }
    if (_revision == _savedRevision) return;
    final revision = _revision;
    final title = _title.text;
    final folderId = _folderId;
    final destination = _pendingDestination;
    final tags = List<String>.of(_tags);
    final done = Completer<void>();
    _pending = done.future;
    _refreshSaveStatus();
    var succeeded = false;
    try {
      final saved = _savedNote;
      if (saved != null && saved.storageRevision == null) {
        throw const DailyNoteRevisionConflict();
      }
      // A standalone move must not convert a legacy note or re-encode its
      // document. Edits queued alongside a move still need a single full save.
      if (saved != null &&
          destination != null &&
          _lastNonMoveRevision <= _savedRevision &&
          !widget.store.isNoteArchived(saved.id)) {
        _savedNote = await widget.store.moveNoteIfUnchanged(
          saved.id,
          expectedRevision: saved.storageRevision!,
          expectedSourceFolderId: saved.folderId,
          destination: destination,
        );
      } else {
        final doc = jsonEncode(_editor!.document.toJson());
        final body = _text();
        validateRichNoteDocument(doc, body);
        if (saved == null && title.trim().isEmpty && body.trim().isEmpty) {
          _savedRevision = revision;
          return;
        }
        _savedNote = await widget.store.saveRichNote(
          id: saved?.id,
          title: title,
          plainText: body,
          documentJson: doc,
          documentVersion: 1,
          folderId: folderId,
          tags: tags,
          expectedRevision: saved?.storageRevision,
          expectedFolderPath: destination,
        );
      }
      if (identical(_pendingDestination, destination)) {
        _pendingDestination = null;
      }
      _savedRevision = revision;
      succeeded = true;
      if (_revision == revision) {
        _failed = false;
        _revisionConflict = false;
        _folderConflict = false;
      }
    } catch (error) {
      _failed = true;
      _revisionConflict = error is DailyNoteRevisionConflict;
      _folderConflict = error is DailyFolderPathConflict;
    } finally {
      _pending = null;
      done.complete();
      _refreshSaveStatus();
    }
    if ((_revision != _savedRevision) && succeeded) await _save();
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
          builder: (_) =>
              NoteReferenceBrowser(store: widget.store, draftId: _id),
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
        title: _title.text,
        body: _text(),
        documentJson: jsonEncode(editor.document.toJson()),
        metadata: {
          if (_id != null) 'noteId': _id,
          if (_folderId != null) 'folderId': _folderId,
          'tags': List<String>.of(_tags),
        },
      ),
    );
  }

  Future<void> _copyDraft(EditorState editor) => Clipboard.setData(
    ClipboardData(
      text: jsonEncode({
        'format': 'dailynotes-appflowy-document',
        'version': 1,
        'title': _title.text,
        'document': editor.document.toJson(),
      }),
    ),
  );

  Future<void> _showSaveDetails() {
    var copying = false;
    ({int edit, bool success})? copyResult;
    return showDialog<void>(
      context: context,
      requestFocus: false,
      builder: (dialog) => ValueListenableBuilder(
        valueListenable: _saveDetails,
        builder: (context, snapshot, _) => StatefulBuilder(
          builder: (context, update) {
            final t = context.l10n.dailynotes;
            final stage = snapshot.stage;
            final local = MaterialLocalizations.of(context);
            bool current() =>
                mounted &&
                !_leaving &&
                !_allowPop &&
                ModalRoute.of(dialog)?.isCurrent == true &&
                snapshot == _saveSnapshot;
            return AlertDialog(
              scrollable: true,
              title: Semantics(
                liveRegion: true,
                child: Text(stage.label(context)),
              ),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (stage == .queued) Text(t.diarySaveQueuedHint),
                  if (stage == .writing) Text(t.diarySaveWritingHint),
                  if (stage == .failed) Text(t.unsavedExitHint),
                  if (snapshot.base case final revision?) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${t.noteVersionBase} · ${t.noteVersionName(revision: revision)}',
                    ),
                    if (snapshot.modified?.toLocal() case final time?)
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
                  const SizedBox(height: 8),
                  Text(t.noteSyncUnavailable),
                  if (stage.hasDraftAtRisk && copyResult?.edit == snapshot.edit)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        copyResult!.success
                            ? t.copied
                            : t.editorClipboardFailed,
                      ),
                    ),
                ],
              ),
              actions: [
                if (stage.hasDraftAtRisk)
                  TextButton(
                    onPressed: copying
                        ? null
                        : () async {
                            final editor = _editor;
                            if (!current() || copying || editor == null) return;
                            update(() {
                              copying = true;
                              copyResult = null;
                            });
                            var success = false;
                            try {
                              await _copyDraft(editor);
                              success = true;
                            } catch (_) {
                              // Copy errors must leave the draft available.
                            }
                            if (!context.mounted) return;
                            update(() {
                              copying = false;
                              copyResult = (
                                edit: snapshot.edit,
                                success: success,
                              );
                            });
                          },
                    child: Text(t.copyRichJson),
                  ),
                if (stage == .failed)
                  TextButton(
                    onPressed: copying
                        ? null
                        : () {
                            if (!current() || copying) return;
                            // Consume any queued edit in this one explicit retry.
                            _timer?.cancel();
                            unawaited(_save());
                          },
                    child: Text(t.retry),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(stage.hasDraftAtRisk ? t.keepEditing : t.confirm),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _leave({String? openTopicId}) async {
    if (_leaving) return;
    if (openTopicId == null && _editorBack.handleBack()) return;
    // Opening a result must not retry a failed draft or offer to discard it.
    if (openTopicId != null && _failed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.dailynotes.unsavedExitHint)),
      );
      return;
    }
    setState(() => _leaving = true);
    _timer?.cancel();
    await _save();
    if (!mounted) return;
    if (openTopicId != null &&
        (!_readingPositionSaved || ModalRoute.of(context)?.isCurrent != true)) {
      setState(() => _leaving = false);
      return;
    }
    if (_revision != _savedRevision) {
      var copyFailed = false;
      var copying = false;
      final discard = await showDialog<bool>(
        context: context,
        builder: (_) => StatefulBuilder(
          builder: (dialog, updateDialog) => AlertDialog(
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
                  await _copyDraft(editor);
                } catch (_) {
                  if (dialog.mounted) updateDialog(() => copyFailed = true);
                  return;
                } finally {
                  copying = false;
                }
                if (mounted && dialog.mounted) {
                  if (copyFailed) updateDialog(() => copyFailed = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(context.l10n.dailynotes.copied)),
                  );
                }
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
                final confirmed = await showDialog<bool>(
                  context: dialog,
                  builder: (confirmation) => AlertDialog(
                    title: Text(context.l10n.dailynotes.discardUnsavedTitle),
                    content: Text(
                      context.l10n.dailynotes.discardUnsavedWarning,
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(confirmation, false),
                        child: Text(context.l10n.dailynotes.cancel),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(confirmation, true),
                        child: Text(
                          context.l10n.dailynotes.discardUnsavedConfirm,
                        ),
                      ),
                    ],
                  ),
                );
                if (confirmed == true && dialog.mounted) {
                  Navigator.pop(dialog, true);
                }
              },
              child: Text(context.l10n.dailynotes.discardUnsavedAction),
            ),
          ],
          ),
        ),
      );
      if (discard != true || !mounted) {
        if (mounted) setState(() => _leaving = false);
        return;
      }
    }
    setState(() => _allowPop = true);
    Navigator.pop(context);
    if (openTopicId != null) widget.onOpenLinkedTopic?.call(_id!, openTopicId);
  }

  Future<void> _openOutline(EditorState editor) async {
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
      editorFocus: _editorFocus,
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

  Position? _savedCursor(EditorState editor) {
    if (!_editing || !_readingPositionSaved || _deleting || _archiving ||
        _editorFocus.hasFocus || editor.isDisposed || !editor.editable ||
        widget.note == null || widget.note!.id != _id) return null;
    final note = widget.store.notes.where((n) => n.id == _id).firstOrNull;
    if (note == null || note.storageRevision != _storageRevision) return null;
    return readNoteCursor(note, editor.document);
  }

  void _returnToCursor(EditorState editor) {
    final point = _savedCursor(editor);
    final scroll = _scrollController;
    if (point == null || scroll == null) return;
    DocumentReadingPosition.jumpToCursor(editor, scroll, point);
  }

  bool get _canBrowseLocations =>
      widget.browseLocations &&
      !_editing &&
      _readingPositionSaved &&
      widget.store.unarchivedNotes.any((note) => note.id == _id);

  Future<void> _showDocumentActions(EditorState editor) async {
    final action = await showDialog<_NoteDocumentAction>(
      context: context,
      requestFocus: false,
      builder: (dialog) => ListenableBuilder(
        listenable: widget.store,
        builder: (dialog, _) {
          final browse = _canBrowseLocations;
          return SimpleDialog(
            title: Text(context.l10n.dailynotes.documentActions),
            children: [
              if (_savedCursor(editor) != null)
                SimpleDialogOption(
                  key: const ValueKey('note-return-to-cursor'),
                  onPressed: () => Navigator.pop(dialog, _NoteDocumentAction.cursor),
                  child: Text(context.l10n.dailynotes.returnToLastEdit),
                ),
              SimpleDialogOption(
                key: const ValueKey('note-document-outline'),
                onPressed: () =>
                    Navigator.pop(dialog, _NoteDocumentAction.outline),
                child: Text(context.l10n.dailynotes.documentOutline),
              ),
              SimpleDialogOption(
                key: const ValueKey('note-document-bookmarks'),
                onPressed: () =>
                    Navigator.pop(dialog, _NoteDocumentAction.bookmarks),
                child: Text(context.l10n.dailynotes.documentBookmarks),
              ),
              if (_storageRevision != null && !_deletedWithDraft)
                SimpleDialogOption(
                  key: const ValueKey('note-document-history'),
                  onPressed: () =>
                      Navigator.pop(dialog, _NoteDocumentAction.history),
                  child: Text(context.l10n.dailynotes.noteLocalHistory),
                ),
              if (browse)
                SimpleDialogOption(
                  key: const ValueKey('note-current-folder'),
                  onPressed: () =>
                      Navigator.pop(dialog, _NoteDocumentAction.browseFolder),
                  child: Text(context.l10n.dailynotes.currentFolder),
                )
              else if (!_editing &&
                  widget.archivedFolderBuilder != null &&
                  _id != null &&
                  widget.store.isNoteArchived(_id!))
                SimpleDialogOption(
                  key: const ValueKey('note-archived-folder'),
                  onPressed: () =>
                      Navigator.pop(dialog, _NoteDocumentAction.archivedFolder),
                  child: Text(context.l10n.dailynotes.currentFolder),
                )
              else
                SimpleDialogOption(
                  key: const ValueKey('note-document-folder'),
                  onPressed: _editing
                      ? () => Navigator.pop(dialog, _NoteDocumentAction.folder)
                      : null,
                  child: Text(context.l10n.dailynotes.chooseFolder),
                ),
              SimpleDialogOption(
                key: const ValueKey('note-document-tags'),
                onPressed: browse
                    ? () => Navigator.pop(dialog, _NoteDocumentAction.browseTags)
                    : _editing
                    ? () => Navigator.pop(dialog, _NoteDocumentAction.tags)
                    : null,
                child: Text(context.l10n.dailynotes.noteTags),
              ),
              if (browse)
                SimpleDialogOption(
                  key: const ValueKey('note-current-topics'),
                  onPressed: () =>
                      Navigator.pop(dialog, _NoteDocumentAction.browseTopics),
                  child: Text(context.l10n.dailynotes.topicPath),
                )
              else if (!_editing &&
                  widget.archivedTopicsBuilder != null &&
                  _id != null &&
                  widget.store.isNoteArchived(_id!))
                SimpleDialogOption(
                  key: const ValueKey('note-archived-topics'),
                  onPressed: () =>
                      Navigator.pop(dialog, _NoteDocumentAction.archivedTopics),
                  child: Text(context.l10n.dailynotesNavigation.topics),
                )
              else if (_id != null && !widget.store.isNoteArchived(_id!))
                SimpleDialogOption(
                  key: const ValueKey('note-document-link-topics'),
                  onPressed: _editing && editor.editable
                      ? () => Navigator.pop(dialog, _NoteDocumentAction.linkTopics)
                      : null,
                  child: Text(context.l10n.dailynotes.linkTopics),
                ),
              if (_id != null)
                SimpleDialogOption(
                  key: const ValueKey('note-document-archive'),
                  onPressed: _editing && editor.editable && !_archiving
                      ? () => Navigator.pop(
                          dialog,
                          widget.store.isNoteArchived(_id!)
                              ? _NoteDocumentAction.unarchive
                              : _NoteDocumentAction.archive,
                        )
                      : null,
                  child: Text(
                    widget.store.isNoteArchived(_id!)
                        ? context.l10n.dailynotes.unarchiveNote
                        : context.l10n.dailynotes.archiveNote,
                  ),
                ),
              if (_id != null)
                SimpleDialogOption(
                  key: const ValueKey('note-document-delete'),
                  onPressed: _editing && editor.editable
                      ? () => Navigator.pop(dialog, _NoteDocumentAction.delete)
                      : null,
                  child: Text(context.l10n.dailynotes.delete),
                ),
            ],
          );
        },
      ),
    );
    if (!mounted ||
        action == null ||
        !identical(_editor, editor) ||
        editor.isDisposed ||
        _leaving ||
        _allowPop ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    switch (action) {
      case _NoteDocumentAction.cursor:
        _returnToCursor(editor);
      case _NoteDocumentAction.outline:
        await _openOutline(editor);
      case _NoteDocumentAction.bookmarks:
        await _openBookmarks(editor);
      case _NoteDocumentAction.history:
        final note = _savedNote;
        if (note == null || note.storageRevision == null || _deletedWithDraft) {
          return;
        }
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                NoteLocalHistoryPage(store: widget.store, note: note),
          ),
        );
      case _NoteDocumentAction.folder:
        if (_editing && editor.editable) await _chooseFolder();
      case _NoteDocumentAction.tags:
        if (_editing && editor.editable) await _editTags();
      case _NoteDocumentAction.linkTopics:
        await _linkTopics(editor);
      case _NoteDocumentAction.browseFolder:
      case _NoteDocumentAction.browseTags:
      case _NoteDocumentAction.browseTopics:
        if (!_canBrowseLocations) return;
        final sourceId = _id!;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => NoteLocationPage(
              store: widget.store,
              noteId: sourceId,
              location: switch (action) {
                _NoteDocumentAction.browseTags => NoteLocation.tags,
                _NoteDocumentAction.browseTopics => NoteLocation.topics,
                _ => NoteLocation.folder,
              },
              buildNote: (note) =>
                  RichNoteEditorPage(store: widget.store, note: note),
            ),
          ),
        );
      case _NoteDocumentAction.archivedFolder:
      case _NoteDocumentAction.archivedTopics:
        final builder = action == _NoteDocumentAction.archivedFolder
            ? widget.archivedFolderBuilder
            : widget.archivedTopicsBuilder;
        if (!_editing && builder != null && _id != null &&
            widget.store.isNoteArchived(_id!)) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(builder: builder),
          );
        }
      case _NoteDocumentAction.archive:
        await _setArchived(editor, archived: true);
      case _NoteDocumentAction.unarchive:
        await _setArchived(editor, archived: false);
      case _NoteDocumentAction.delete:
        if (_editing && editor.editable) await _delete();
    }
  }

  // Leave room for both the branch and the identifying hint at large sizes.
  EdgeInsets? _topicDialogInsets(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final em = MediaQuery.textScalerOf(context).scale(16);
    if (width >= 400 || width >= 16 * em) return null;
    return const EdgeInsets.symmetric(horizontal: 12, vertical: 24);
  }

  Future<void> _linkTopics(EditorState editor) async {
    final noteId = _id;
    if (noteId == null || !_editing || !editor.editable) return;
    final store = widget.store;
    final t = context.l10n.dailynotes;
    final topics = store.topics;
    final byId = {for (final topic in topics) topic.id: topic};
    final existing = store.topicsForNote(noteId).map((topic) => topic.id).toSet();
    final paths = knowledgeTopicPaths(byId);
    final codes = topicDisplayCodes(paths);
    final choices = paths.keys.toList()
      ..sort((a, b) {
        final order = paths[a]!.compareTo(paths[b]!);
        return order != 0 ? order : a.compareTo(b);
      });

    // A full path can still coincide (including sibling names). Give the
    // same clue on selection and receipt, without showing archived notes.
    final firstChild = <String, KnowledgeTopic>{};
    for (final topic in topics) {
      if (topic.parentId case final parent? when codes.containsKey(parent)) {
        firstChild.putIfAbsent(parent, () => topic);
      }
    }
    final clues = <String, String>{};
    for (final id in codes.keys) {
      final child = firstChild[id];
      final note = child == null
          ? store.unarchivedNotesForTopic(id).firstOrNull
          : null;
      clues[id] = [
        '#${codes[id]}',
        if (child != null) '${t.subtopics} · ${child.title}',
        if (note != null)
          '${t.linkedNotes} · ${note.title.isEmpty ? t.untitledNote : note.title}',
      ].join('  ');
    }

    final selected = <String>{};
    final confirmed = await showDialog<Set<String>>(
      context: context,
      requestFocus: false,
      builder: (context) => StatefulBuilder(
        builder: (dialog, change) => AlertDialog(
          key: const ValueKey('note-link-topics-dialog'),
          insetPadding: _topicDialogInsets(dialog),
          scrollable: true,
          title: Text(t.linkTopics),
          content: SizedBox(
            width: double.maxFinite,
            child: choices.isEmpty ? Text(t.noTopics) : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final id in choices)
                  CheckboxListTile(
                    key: ValueKey('note-link-topic-$id'),
                    contentPadding: _topicDialogInsets(dialog) == null
                        ? null
                        : EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(paths[id]!),
                    subtitle: clues.containsKey(id) || existing.contains(id)
                        ? Text([
                            ?clues[id],
                            if (existing.contains(id)) t.linked,
                          ].join('\n'))
                        : null,
                    value: existing.contains(id) || selected.contains(id),
                    onChanged: existing.contains(id)
                        ? null
                        : (value) => change(() {
                            if (value == true) {
                              selected.add(id);
                            } else {
                              selected.remove(id);
                            }
                          }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t.cancel)),
            TextButton(
              onPressed: selected.isEmpty ? null : () => Navigator.pop(dialog, Set<String>.of(selected)),
              child: Text(t.confirm),
            ),
          ],
        ),
      ),
    );
    if (!mounted ||
        confirmed == null ||
        !_editing ||
        _leaving ||
        !identical(_editor, editor) ||
        editor.isDisposed ||
        !editor.editable ||
        _id != noteId ||
        store.isNoteArchived(noteId)) {
      return;
    }
    bool stillMatches(Map<String, KnowledgeTopic> current, String id) {
      final branch = knowledgeTopicBranch(current, id);
      return branch.isNotEmpty &&
          branch.every((item) =>
              byId[item.id]?.parentId == item.parentId &&
              byId[item.id]?.title == item.title);
    }

    final current = {for (final topic in store.topics) topic.id: topic};
    if (!confirmed.every((id) => stillMatches(current, id))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t.topicPathUnavailable)),
      );
      return;
    }
    try {
      await store.linkNoteToTopics(noteId, confirmed, requireUnarchived: true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t.saveFailed)),
        );
      }
      return;
    }
    if (!mounted ||
        _leaving ||
        _allowPop ||
        _id != noteId ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    // Report the selection that committed, not every existing link on the note.
    final target = await showDialog<String>(
      context: context,
      requestFocus: false,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('note-link-topics-result'),
        insetPadding: _topicDialogInsets(dialog),
        scrollable: true,
        title: Text('${t.linked} (${confirmed.length})'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final active = {for (final topic in store.topics) topic.id: topic};
              final linked = store.topicsForNote(noteId).map((topic) => topic.id).toSet();
              Widget row(String id) {
                final available = !store.isNoteArchived(noteId) &&
                    linked.contains(id) &&
                    stillMatches(active, id);
                final canOpen = available && widget.onOpenLinkedTopic != null;
                final hint = available ? clues[id] : t.topicPathUnavailable;
                return ListTile(
                  key: ValueKey('note-linked-topic-$id'),
                  contentPadding: _topicDialogInsets(context) == null
                      ? null
                      : EdgeInsets.zero,
                  dense: true,
                  title: Text(paths[id]!),
                  subtitle: hint == null ? null : Text(hint),
                  trailing: canOpen ? const Icon(LucideIcons.chevronRight) : null,
                  onTap: canOpen ? () => Navigator.pop(dialog, id) : null,
                );
              }

              return ExpansionTile(
                title: Text(t.topicName),
                children: [for (final id in choices.where(confirmed.contains)) row(id)],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(dialog.l10n.common.close),
          ),
        ],
      ),
    );
    if (target != null &&
        mounted &&
        _id == noteId &&
        !_allowPop &&
        ModalRoute.of(context)?.isCurrent == true) {
      await _leave(openTopicId: target);
    }
  }

  Future<void> _openBookmarks(EditorState editor) async {
    final scroll = _scrollController;
    if (scroll == null) return;
    bool alive() =>
        mounted &&
        !_leaving &&
        !_allowPop &&
        !editor.isDisposed &&
        identical(_editor, editor) &&
        identical(_scrollController, scroll);
    bool current() => alive() && ModalRoute.of(context)?.isCurrent == true;
    if (!current()) return;
    await openDocumentBookmarks(
      context: context,
      editor: editor,
      scroll: scroll,
      editorFocus: _editorFocus,
      identity: _id == null ? null : 'note:$_id',
      canStore: () => _readingPositionSaved,
      isAlive: alive,
      isCurrent: current,
      navigation: _outlineNavigation,
    );
  }

  Future<void> _setArchived(
    EditorState editor, {
    required bool archived,
  }) async {
    final id = _id;
    if (_archiving ||
        _deleting ||
        id == null ||
        !_editing ||
        editor.isDisposed ||
        !editor.editable ||
        _leaving ||
        _allowPop ||
        !identical(_editor, editor) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    // Keep only this document's latest receipt. A queued snackbar can keep
    // reporting a failure after a quick retry has already committed.
    _archiveNoticeTimer?.cancel();
    setState(() {
      _archiving = true;
      _archiveResult = null;
    });
    final store = widget.store;
    bool success;
    try {
      await store.setNoteArchived(id, archived: archived);
      success = true;
    } catch (_) {
      success = false;
    }
    if (!mounted) return;
    setState(() {
      _archiving = false;
      if (_id == id && identical(widget.store, store) && !_allowPop) {
        _archiveResult = (id: id, archived: archived, success: success);
        if (success) {
          _archiveNoticeTimer = Timer(
            const Duration(seconds: 4),
            _dismissArchiveResult,
          );
        }
      }
    });
  }

  void _dismissArchiveResult() {
    _archiveNoticeTimer?.cancel();
    setState(() => _archiveResult = null);
  }

  Widget _archiveNotice(EditorState editor) {
    final result = _archiveResult!;
    final store = widget.store;
    final t = context.l10n.dailynotes;
    final message = result.success
        ? (result.archived ? t.archiveSucceeded : t.unarchiveSucceeded)
        : (result.archived ? t.archiveFailed : t.unarchiveFailed);
    bool current() {
      final atTarget = store.isNoteArchived(result.id) == result.archived;
      return _id == result.id && atTarget == result.success;
    }

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (!current()) return const SizedBox.shrink();
        return Material(
          color: context.theme.colors.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 16),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(liveRegion: true, child: Text(message)),
                ),
                if (!result.success && _editing && !_leaving && !_allowPop)
                  TextButton(
                    key: const ValueKey('note-retry-archive'),
                    onPressed: () {
                      // A retry repeats the original intent, never a toggle.
                      if (!mounted ||
                          _archiveResult != result ||
                          !identical(widget.store, store) ||
                          !current()) {
                        return;
                      }
                      unawaited(
                        _setArchived(editor, archived: result.archived),
                      );
                    },
                    child: Text(t.retry),
                  ),
                CloseButton(onPressed: _dismissArchiveResult),
              ],
            ),
          ),
        );
      },
    );
  }

  void _folderDestinationChanged({bool readFailed = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          readFailed
              ? context.l10n.dailynotes.moveTargetCheckFailed
              : context.l10n.dailynotes.moveTargetChanged,
        ),
      ),
    );
  }

  Future<void> _chooseFolder() async {
    final editor = _editor;
    final initialFolder = _folderId;
    if (editor == null || editor.isDisposed || !_editing || !editor.editable) {
      return;
    }
    try {
      // Build the picker from committed state as another window may have
      // changed the tree since the last selection or failed save.
      await widget.store.refresh();
    } catch (_) {
      _folderDestinationChanged(readFailed: true);
      return;
    }
    if (!mounted ||
        !_editing ||
        editor.isDisposed ||
        !editor.editable ||
        !identical(_editor, editor) ||
        _folderId != initialFolder ||
        _leaving ||
        _allowPop ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final folders = widget.store.folders;
    final choices = [
      for (final folder in folders)
        (folder: folder, path: widget.store.folderPathSnapshot(folder.id)),
    ];
    final uncategorized = widget.store.folderPathSnapshot(null)!;
    final destination = await showDialog<DailyFolderPathSnapshot>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(c.l10n.dailynotes.chooseFolder),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, uncategorized),
            child: Text(c.l10n.dailynotes.uncategorized),
          ),
          for (final choice in choices)
            SimpleDialogOption(
              key: ValueKey('note-folder-${choice.folder.id}'),
              onPressed: choice.path == null
                  ? null
                  : () => Navigator.pop(c, choice.path),
              child: Text(
                choice.path?.locationLabel(c.l10n.dailynotes.uncategorized) ??
                    choice.folder.name,
              ),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    final targetId = destination.folderId;
    if (!destination.matches(widget.store.folderPathSnapshot(targetId))) {
      _folderDestinationChanged();
      return;
    }
    if (targetId == _folderId &&
        (_pendingDestination == null ||
            _pendingDestination!.matches(destination))) {
      return;
    }
    final t = context.l10n.dailynotes;
    final location = destination.locationLabel(t.uncategorized);
    final creating = _id == null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(creating ? t.chooseFolder : t.moveNote),
        content: Text(
          creating ? location : t.moveConfirmTarget(target: location),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(context.l10n.dailynotes.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(context.l10n.dailynotes.confirm),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !_editing ||
        editor.isDisposed ||
        !editor.editable ||
        !identical(_editor, editor) ||
        _leaving ||
        _allowPop ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    try {
      // Another store instance may have changed the tree while the dialog was
      // open. Check the committed state before accepting the selected path.
      await widget.store.refresh();
    } catch (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        _folderDestinationChanged(readFailed: true);
      }
      return;
    }
    if (!mounted ||
        !_editing ||
        editor.isDisposed ||
        !editor.editable ||
        !identical(_editor, editor) ||
        _leaving ||
        _allowPop ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (_folderId != initialFolder ||
        !destination.matches(widget.store.folderPathSnapshot(targetId))) {
      _folderDestinationChanged();
      return;
    }
    _folderId = targetId;
    _pendingDestination = destination;
    _changed(folderOnly: true);
  }

  Future<void> _editTags() async {
    final initial = _tags.join(', ');
    final text = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.l10n.dailynotes.noteTags),
        scrollable: true,
        content: TextField(
          controller: text,
          autofocus: true,
          // Wrap visually, but keep the original single-line submission rules.
          minLines: 1,
          maxLines: 4,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
          decoration: InputDecoration(
            hintText: context.l10n.dailynotes.tagsHint,
          ),
          onSubmitted: (value) => Navigator.pop(c, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(context.l10n.dailynotes.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, text.text),
            child: Text(context.l10n.dailynotes.confirm),
          ),
        ],
      ),
    );
    // A dialog route may still be animating after its result completes.
    if (result == null || !mounted || !_editing) return;
    if (result == initial) return;
    final tags = result
        .split(RegExp('[,，]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();
    if (listEquals(tags, _tags)) return;
    _tags = tags;
    _changed();
  }

  Future<void> _delete() async {
    final editor = _editor;
    final id = _id;
    bool canDelete() =>
        mounted &&
        !_leaving &&
        !_allowPop &&
        _editing &&
        editor != null &&
        !editor.isDisposed &&
        editor.editable &&
        identical(_editor, editor) &&
        id != null &&
        _id == id &&
        ModalRoute.of(context)?.isCurrent == true;
    if (_deleting || !canDelete()) return;
    _deleting = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(context.l10n.dailynotes.deleteNote),
          content: Text(context.l10n.dailynotes.deleteNoteHint),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(context.l10n.dailynotes.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(context.l10n.dailynotes.delete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !canDelete()) return;
      _timer?.cancel();
      await _save();
      if (!mounted || !canDelete()) return;
      if (_revision != _savedRevision) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.saveFailed)),
        );
        return;
      }
      try {
        final storageRevision = _storageRevision;
        if (storageRevision == null) throw const DailyNoteRevisionConflict();
        await widget.store.deleteNote(id!, expectedRevision: storageRevision);
        if (!mounted) return;
        if (_revision != _savedRevision) {
          _failed = true;
          _deletedWithDraft = true;
          _refreshSaveStatus();
          return;
        }
        setState(() => _allowPop = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context);
        });
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                error is DailyNoteRevisionConflict
                    ? context.l10n.dailynotes.noteDeleteConflict
                    : context.l10n.dailynotes.saveFailed,
              ),
            ),
          );
        }
      }
    } finally {
      _deleting = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _timer?.cancel();
      unawaited(_save());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _outlineNavigation.dispose();
    _timer?.cancel();
    _archiveNoticeTimer?.cancel();
    _changes?.cancel();
    _saveDetails.dispose();
    _title.dispose();
    _scrollController?.dispose();
    _editor?.dispose();
    _editorFocus.dispose();
    super.dispose();
  }

  Future<void> _navigateOutline(Node? target) async {
    final editor = _editor;
    final scroll = _scrollController;
    if (editor == null || scroll == null) return;
    bool isCurrent() =>
        mounted &&
        !_leaving &&
        !_allowPop &&
        ModalRoute.of(context)?.isCurrent == true &&
        identical(_editor, editor) &&
        identical(_scrollController, scroll);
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
    if (reached == false) _outlineUnavailable(previous: target == null);
  }

  void _outlineUnavailable({bool previous = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          previous
              ? context.l10n.dailynotes.outlinePreviousUnavailable
              : context.l10n.dailynotes.outlineUnavailable,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotes;
    final editor = _editor;
    final actionsEnabled = !_leaving && !_allowPop;
    final status = _saveStage.label(context);
    // A missing destination is never the same as an explicit choice of
    // Uncategorized. Keep showing the draft's chosen path until it is saved.
    final location =
        _pendingDestination ?? widget.store.folderPathSnapshot(_folderId);
    final folderLabel =
        location?.locationLabel(t.uncategorized) ?? t.batchMoveLocationUnknown;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: MediaQuery.sizeOf(context).width >= 400
              ? Text(t.notesTitle)
              : null,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowLeft),
            onPressed: _leave,
          ),
          actions: [
            if (editor != null)
              IconButton(
                key: const ValueKey('note-save-status'),
                tooltip: status,
                icon: Icon(switch (_saveStage) {
                  .queued || .writing => LucideIcons.clock,
                  .unsaved => LucideIcons.circle,
                  .saved => LucideIcons.circleCheck,
                  _ => LucideIcons.circleAlert,
                }),
                onPressed: actionsEnabled ? _showSaveDetails : null,
              ),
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
                tooltip: _editing ? t.lockEditing : t.unlockEditing,
                icon: Icon(_editing ? LucideIcons.lock : LucideIcons.lockOpen),
                onPressed: !actionsEnabled ? null : () {
                  // A read-only title selection can hold focus. Switching it to
                  // editable while focused would immediately open the keyboard.
                  FocusScope.of(context).unfocus();
                  if (_editing) {
                    _timer?.cancel();
                    unawaited(_save());
                  }
                  setState(() {
                    _editing = !_editing;
                    editor.editable = _editing;
                  });
                },
              ),
            if (editor != null)
              SizedBox(
                width: 40,
                child: IconButton(
                  key: const ValueKey('note-document-outline-button'),
                  tooltip: t.documentOutline,
                  icon: const Icon(LucideIcons.listTree),
                  onPressed: !actionsEnabled ? null : () => unawaited(_openOutline(editor)),
                ),
              ),
            if (editor != null)
              SizedBox(
                width: 40,
                child: IconButton(
                  key: const ValueKey('note-document-more'),
                  tooltip: t.documentActions,
                  icon: const Icon(LucideIcons.ellipsis),
                  onPressed: !actionsEnabled ? null : () => _showDocumentActions(editor),
                ),
              ),
          ],
        ),
        body: editor == null
            ? UnsupportedDocumentRecoveryView(
                raw: widget.note?.documentJson,
                format: widget.note?.documentVersion == 1
                    ? DocumentRecoveryFormat.native
                    : DocumentRecoveryFormat.unknown,
              )
            : SafeArea(
                child: Column(
                  children: [
                    if (_failed)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text(status)),
                                if (_folderConflict && _id == null)
                                  TextButton(
                                    onPressed:
                                        _editing &&
                                            actionsEnabled &&
                                            _pending == null
                                        ? _chooseFolder
                                        : null,
                                    child: Text(t.chooseFolder),
                                  )
                                else
                                  TextButton(
                                    onPressed: _save,
                                    child: Text(t.retry),
                                  ),
                                IconButton(
                                  key: const ValueKey('note-emergency-export'),
                                  tooltip: t.emergencyExport,
                                  onPressed: _emergencyExport,
                                  icon: const Icon(LucideIcons.download),
                                ),
                              ],
                            ),
                            TextButton.icon(
                              onPressed: _canBrowseReferences
                                  ? _browseReferences
                                  : null,
                              icon: const Icon(LucideIcons.bookOpenText, size: 18),
                              label: Text(t.browseNoteReferences),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: Listener(
                        onPointerDown: (e) => _cursorTap = _editing
                            ? (pointer: e.pointer, origin: e.position, before: editor.selection)
                            : null,
                        onPointerCancel: (_) => _cursorTap = null,
                        onPointerUp: _finishCursorTap,
                        child: DailyNotesDocumentCanvas(
                        tableMode: DocumentTableMode.note,
                        canRemoveTableText: (paragraphs) =>
                            _title.text.trim().isNotEmpty ||
                            _text(excluding: paragraphs).trim().isNotEmpty,
                        enableToggleReorder: true,
                        enableEquations: true,
                        backController: _editorBack,
                        outlineNavigation: _outlineNavigation,
                        editor: editor,
                        focusNode: _editorFocus,
                        scrollController: _scrollController!,
                        readingPositionIdentity: _id == null
                            ? null
                            : 'note:$_id',
                        readingPositionIsSaved: _readingPositionSaved,
                        readingPositionCanStore: () => _readingPositionSaved,
                        editable: _editing,
                        preserveAaLinkKeyboard: true,
                        enableSelectionPaste: _editing && actionsEnabled,
                        showHistoryActionsInToolbar: false,
                        autoFocus: widget.note == null,
                        header: Column(
                          key: const ValueKey('note-document-header'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(folderLabel),
                            if (_tags.isNotEmpty)
                              Text(_tags.map((tag) => '#$tag').join('  ')),
                            TextField(
                              controller: _title,
                              readOnly: !_editing,
                              // Wrap for reading without changing single-line title input.
                              maxLines: _editing ? 1 : null,
                              keyboardType: TextInputType.text,
                              // Selecting text also notifies the controller in read mode.
                              onChanged: (_) => _changed(),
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
                    if (_archiveResult != null) _archiveNotice(editor),
                  ],
                ),
              ),
      ),
    );
  }
}
