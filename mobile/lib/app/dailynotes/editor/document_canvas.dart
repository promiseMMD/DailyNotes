import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_logging/moodiary_logging.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_theme/moodiary_theme.dart';
import 'package:mui/mui.dart';

import '../notes/rich_editor_toolbar.dart';
import 'document_block_conversion.dart';
import 'document_bookmark_rebaser.dart';
import 'document_bookmark_store.dart';
import 'document_callout_block.dart';
import 'document_callout_model.dart';
import 'document_code_block.dart';
import 'document_code_model.dart';
import 'document_editor_back_controller.dart';
import 'document_equation_block.dart';
import 'document_equation_model.dart';
import 'document_markdown_shortcuts.dart';
import 'document_metadata_save_controller.dart';
import 'document_outline_navigation.dart';
import 'document_reading_position.dart';
import 'document_simple_table.dart';
import 'document_simple_table_block.dart';
import 'document_simple_table_preview_guard.dart';
import 'document_text_leaf_guard.dart';
import 'document_toggle_block.dart';
import 'document_toggle_edit_guard.dart';
import 'document_toggle_model.dart';
import 'document_toggle_nesting.dart';
import 'document_visible_text.dart';

/// One mobile document surface for notes, diaries and long-record drafts.
/// The owning page remains responsible for its own persistence lifecycle.
class DailyNotesDocumentCanvas extends StatefulWidget {
  const DailyNotesDocumentCanvas({
    super.key,
    required this.editor,
    required this.focusNode,
    required this.scrollController,
    required this.editable,
    this.autoFocus = false,
    this.showHistoryActionsInToolbar = true,
    this.backController,
    this.header,
    this.readingPositionIdentity,
    this.readingPositionIsSaved = false,
    this.readingPositionCanStore,
    this.metadataSaveController,
    this.outlineNavigation,
    this.tableMode = DocumentTableMode.disabled,
    this.canRemoveTableText,
    this.enableToggleReorder = false,
    this.enableEquations = false,
    this.enableClipboardPreview = false,
    this.enableSelectionPaste = false,
    this.preserveAaLinkKeyboard = false,
  });

  final af.EditorState editor;
  final FocusNode focusNode;
  final af.EditorScrollController scrollController;
  final bool editable;
  final bool autoFocus;
  final bool showHistoryActionsInToolbar;
  final DocumentEditorBackController? backController;
  final Widget? header;

  /// Stable business identity. The serialized reading position is local only.
  final String? readingPositionIdentity;

  /// The current document snapshot has been acknowledged by its owning page.
  final bool readingPositionIsSaved;

  /// Live check also covers the interval before the next widget rebuild.
  final bool Function()? readingPositionCanStore;

  /// Optional explicit save acknowledgement for pages that pop immediately.
  final DocumentMetadataSaveController? metadataSaveController;
  final DocumentOutlineNavigation? outlineNavigation;

  final DocumentTableMode tableMode;
  final bool Function(Set<af.Node>)? canRemoveTableText;
  final bool enableToggleReorder;
  final bool enableEquations;

  /// Enables experimental clipboard controls only on a disposable canvas.
  final bool enableClipboardPreview;
  final bool enableSelectionPaste;
  final bool preserveAaLinkKeyboard;

  @override
  State<DailyNotesDocumentCanvas> createState() =>
      _DailyNotesDocumentCanvasState();
}

class _DailyNotesDocumentCanvasState extends State<DailyNotesDocumentCanvas> {
  Future<({List<String> families, bool hasUnavailable})>? _loadingFonts;
  DocumentReadingPosition? _readingPosition;
  DocumentBookmarkRebaser? _bookmarkRebaser;
  DocumentToggleController _folds = DocumentToggleController();
  late DocumentToggleEditGuard _toggleEditGuard;
  af.AppFlowyKeyboardService? _guardedKeyboard;
  bool _toggleNoticePending = false;
  bool _tableNoticePending = false;
  bool _leafNoticePending = false;
  late final DocumentTextLeafGuard _leafGuard = DocumentTextLeafGuard(
    onBlocked: _showLeafEditBlocked,
  );
  late final DocumentSimpleTablePreviewGuard _tablePreviewGuard =
      DocumentSimpleTablePreviewGuard(onBlocked: _showTableEditBlocked);
  StreamSubscription<dynamic>? _toggleTransactions;

  @override
  void initState() {
    super.initState();
    _restoreDocumentFonts();
    _startReadingPosition();
    _toggleEditGuard = DocumentToggleEditGuard(
      folds: _folds,
      onBlocked: _showToggleEditBlocked,
    );
    _scheduleKeyboardGuard(widget.editor);
    widget.editor.selectionNotifier.addListener(_revealSelection);
    _listenToggleTransactions(widget.editor);
    widget.outlineNavigation?.attachFolds(widget.editor, _folds);
  }

  @override
  void didUpdateWidget(covariant DailyNotesDocumentCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tableMode != widget.tableMode) {
      _detachKeyboardGuard();
    }
    if (!identical(oldWidget.editor, widget.editor)) {
      _detachKeyboardGuard();
      if (!oldWidget.editor.isDisposed) {
        oldWidget.editor.selectionNotifier.removeListener(_revealSelection);
      }
      unawaited(_toggleTransactions?.cancel());
      oldWidget.outlineNavigation?.detachFolds(oldWidget.editor, _folds);
      _folds.dispose();
      _folds = DocumentToggleController();
      _toggleEditGuard = DocumentToggleEditGuard(
        folds: _folds,
        onBlocked: _showToggleEditBlocked,
      );
      widget.editor.selectionNotifier.addListener(_revealSelection);
      _listenToggleTransactions(widget.editor);
      widget.outlineNavigation?.attachFolds(widget.editor, _folds);
      _restoreDocumentFonts();
    } else if (!identical(
      oldWidget.outlineNavigation,
      widget.outlineNavigation,
    )) {
      oldWidget.outlineNavigation?.detachFolds(oldWidget.editor, _folds);
      widget.outlineNavigation?.attachFolds(widget.editor, _folds);
    }
    // The keyboard service can be replaced while the editor itself stays the
    // same (for example when its editable presentation changes).
    _scheduleKeyboardGuard(widget.editor);
    if (!identical(oldWidget.editor, widget.editor) ||
        !identical(oldWidget.scrollController, widget.scrollController) ||
        oldWidget.readingPositionIdentity != widget.readingPositionIdentity) {
      _readingPosition?.dispose();
      _detachController(oldWidget.metadataSaveController);
      _bookmarkRebaser?.dispose();
      _startReadingPosition();
    } else {
      if (!identical(
        oldWidget.metadataSaveController,
        widget.metadataSaveController,
      )) {
        _detachController(oldWidget.metadataSaveController);
        _attachController(widget.metadataSaveController);
      }
      if (widget.readingPositionIsSaved) {
        _readingPosition?.retryPendingWrite();
      }
      if (widget.readingPositionIsSaved) _bookmarkRebaser?.documentSaved();
    }
  }

  void _showToggleEditBlocked() {
    if (!mounted || _toggleNoticePending) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _toggleNoticePending = true;
    messenger
        .showSnackBar(
          SnackBar(
            content: Text(context.l10n.dailynotes.toggleComplexSelection),
          ),
        )
        .closed
        .whenComplete(() => _toggleNoticePending = false);
  }

  void _showLeafEditBlocked() {
    if (!mounted || _leafNoticePending) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _leafNoticePending = true;
    messenger
        .showSnackBar(
          SnackBar(content: Text(context.l10n.dailynotes.editorTextLeafGuard)),
        )
        .closed
        .whenComplete(() => _leafNoticePending = false);
  }

  void _showCopyFailed(af.EditorState editor) {
    if (!mounted || !identical(widget.editor, editor)) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.l10n.dailynotes.editorCopyFailed)),
    );
  }

  void _showTableEditBlocked() {
    if (!mounted) return;
    _showTableNotice(context.l10n.dailynotes.editorTablePreviewGuard);
  }

  void _showTableActionFailed(DocumentSimpleTableEditResult result) {
    if (!mounted) return;
    final text = context.l10n.dailynotes;
    _showTableNotice(
      result == DocumentSimpleTableEditResult.commitUncertain
          ? text.editorTablePreviewResultUncertain
          : result == DocumentSimpleTableEditResult.tooLarge
          ? text.editorTablePreviewTooLarge
          : result == DocumentSimpleTableEditResult.unsupportedContent
          ? text.editorTablePreviewUnsupportedCopy
          : result == DocumentSimpleTableEditResult.clipboardFailed
          ? text.editorClipboardFailed
          : result == DocumentSimpleTableEditResult.minimumSize
          ? text.editorTablePreviewMinimum
          : text.editorTablePreviewActionUnavailable,
    );
  }

  void _showTableNotice(String message) {
    if (!mounted || _tableNoticePending) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _tableNoticePending = true;
    messenger
        .showSnackBar(SnackBar(content: Text(message)))
        .closed
        .whenComplete(() => _tableNoticePending = false);
  }

  void _scheduleKeyboardGuard(af.EditorState editor) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(widget.editor, editor) || editor.isDisposed) {
        return;
      }
      final keyboard = editor.service.keyboardService;
      if (identical(keyboard, _guardedKeyboard)) return;
      _detachKeyboardGuard();
      keyboard?.registerInterceptor(_toggleEditGuard);
      keyboard?.registerInterceptor(_leafGuard);
      if (widget.tableMode.enabled) {
        keyboard?.registerInterceptor(_tablePreviewGuard);
      }
      _guardedKeyboard = keyboard;
    });
  }

  void _detachKeyboardGuard() {
    _guardedKeyboard?.unregisterInterceptor(_toggleEditGuard);
    _guardedKeyboard?.unregisterInterceptor(_leafGuard);
    _guardedKeyboard?.unregisterInterceptor(_tablePreviewGuard);
    _guardedKeyboard = null;
  }

  void _revealSelection() {
    if (widget.editor.isDisposed) return;
    final selection = widget.editor.selection;
    if (selection == null) return;
    for (final position in [selection.start, selection.end]) {
      final node = widget.editor.document.nodeAtPath(position.path);
      if (node != null) _folds.expandAncestors(node);
    }
  }

  void _listenToggleTransactions(af.EditorState editor) {
    _toggleTransactions = editor.transactionStream.listen((event) {
      if (event.$1 == af.TransactionTime.after &&
          identical(widget.editor, editor)) {
        _folds.reconcileTrackedParents();
      }
    });
  }

  void _startReadingPosition() {
    final identity = widget.readingPositionIdentity;
    final storage = getIt.maybeGet<IKVStorage>();
    if (identity == null || storage == null || widget.header == null) {
      _readingPosition = null;
      _bookmarkRebaser = null;
      return;
    }
    final editor = widget.editor;
    bool canStore() =>
        mounted &&
        identical(widget.editor, editor) &&
        widget.readingPositionIdentity == identity &&
        (widget.readingPositionCanStore?.call() ??
            widget.readingPositionIsSaved);
    _readingPosition = DocumentReadingPosition(
      editor: editor,
      scroll: widget.scrollController,
      storage: storage,
      identity: identity,
      restoreOnOpen: !widget.autoFocus && !widget.editable,
      canRestore: () =>
          mounted &&
          identical(widget.editor, editor) &&
          widget.readingPositionIdentity == identity &&
          !widget.editable &&
          !editor.editable &&
          !widget.focusNode.hasFocus &&
          ModalRoute.of(context)?.isCurrent == true,
      canStore: canStore,
    )..start();
    _bookmarkRebaser = DocumentBookmarkRebaser(
      editor: editor,
      store: DocumentBookmarkStore(storage, identity),
      canStore: canStore,
    )..start();
    _attachController(widget.metadataSaveController);
  }

  void _attachController(DocumentMetadataSaveController? controller) {
    final bookmarks = _bookmarkRebaser;
    final readingPosition = _readingPosition;
    if (bookmarks != null && readingPosition != null) {
      controller?.attach(
        bookmarks: bookmarks,
        readingPosition: readingPosition,
      );
    }
  }

  void _detachController(DocumentMetadataSaveController? controller) {
    final bookmarks = _bookmarkRebaser;
    final readingPosition = _readingPosition;
    if (bookmarks != null && readingPosition != null) {
      controller?.detach(
        bookmarks: bookmarks,
        readingPosition: readingPosition,
      );
    }
  }

  @override
  void dispose() {
    _detachKeyboardGuard();
    unawaited(_toggleTransactions?.cancel());
    if (!widget.editor.isDisposed) {
      widget.editor.selectionNotifier.removeListener(_revealSelection);
    }
    widget.outlineNavigation?.detachFolds(widget.editor, _folds);
    _folds.dispose();
    _readingPosition?.dispose();
    _detachController(widget.metadataSaveController);
    _bookmarkRebaser?.dispose();
    super.dispose();
  }

  Future<({List<String> families, bool hasUnavailable})> _loadFonts() =>
      _loadingFonts ??= _readFonts().whenComplete(() => _loadingFonts = null);

  Future<({List<String> families, bool hasUnavailable})> _readFonts() async {
    final repository = getIt.maybeGet<FontRepository>();
    if (repository == null) {
      return (families: <String>[], hasUnavailable: false);
    }
    final fonts = await repository.getAllFonts();
    final available = <String>[];
    var hasUnavailable = false;
    for (final font in fonts) {
      final loaded = await FontManager.loadFont(
        fontName: font.fontFamily,
        fontPath: AppFiles.getRealPath('font', font.fontFileName),
      );
      if (loaded) {
        available.add(font.fontFamily);
      } else {
        hasUnavailable = true;
      }
    }
    return (families: available, hasUnavailable: hasUnavailable);
  }

  void _restoreDocumentFonts() {
    final editor = widget.editor;
    unawaited(
      _loadFonts()
          .then((catalog) {
            if (mounted &&
                identical(widget.editor, editor) &&
                !editor.isDisposed &&
                catalog.families.isNotEmpty) {
              editor.reload();
            }
          })
          .catchError((Object error, StackTrace stack) {
            logger.e(
              'Unable to load document fonts',
              error: error,
              stackTrace: stack,
            );
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final toggleNesting = DocumentToggleNesting(_folds);
    const horizontalPadding = 20.0;
    return RichEditorToolbar(
      editor: widget.editor,
      focusNode: widget.focusNode,
      editable: widget.editable,
      tableMode: widget.tableMode,
      enableToggleReorder: widget.enableToggleReorder,
      enableEquations: widget.enableEquations,
      enableClipboardPreview: widget.enableClipboardPreview,
      enableSelectionPaste: widget.enableSelectionPaste,
      preserveAaLinkKeyboard: widget.preserveAaLinkKeyboard,
      showHistoryActionsInToolbar: widget.showHistoryActionsInToolbar,
      backController: widget.backController,
      toggleNesting: toggleNesting,
      loadFonts: _loadFonts,
      scrollController: widget.scrollController,
      child: NotificationListener<ScrollStartNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            _readingPosition?.scrollStarted(
              userDrag: notification.dragDetails != null,
            );
          }
          return false;
        },
        child: af.AppFlowyEditor(
          // The upstream renderer is created in initState. Recreate it when
          // a builder or the editor instance it refers to changes.
          key: ValueKey((
            widget.editor,
            widget.tableMode,
            widget.enableEquations,
          )),
          editorState: widget.editor,
          blockComponentBuilders: {
            ...af.standardBlockComponentBuilderMap,
            DocumentToggleKeys.type: DocumentToggleBuilder(_folds),
            DocumentCalloutKeys.type: DocumentCalloutBuilder(),
            DocumentCodeKeys.type: DocumentCodeBuilder(),
            if (widget.enableEquations)
              DocumentEquation.type: DocumentEquationBuilder(widget.editor),
            if (widget.tableMode.enabled)
              ...simpleTableBuilders(
                context,
                widget.editor,
                _showTableActionFailed,
                mode: widget.tableMode,
                canRemoveText: widget.canRemoveTableText,
                focusNode: widget.focusNode,
              ),
          },
          characterShortcutEvents: [
            documentTextLeafEnter,
            for (final shortcut in [
              documentToggleEnter(_folds),
              documentToggleFromMarker,
              ...safeDocumentListNewlineShortcuts(
                safeDocumentCharacterShortcuts(
                  af.standardCharacterShortcutEvents,
                ),
              ),
            ])
              if (widget.tableMode.enabled)
                _tablePreviewGuard.protectCharacterShortcut(
                  _leafGuard.protectCharacterShortcut(shortcut),
                )
              else
                _leafGuard.protectCharacterShortcut(shortcut),
          ],
          commandShortcutEvents: [
            if (widget.tableMode.enabled)
              ..._tablePreviewGuard.shortcuts(),
            ..._leafGuard.shortcuts(),
            documentToggleHeadingBackspace,
            ..._toggleEditGuard.shortcuts(),
            ...toggleNesting.shortcuts(),
            documentVisibleCopyShortcut(
              folds: _folds,
              onFailure: _showCopyFailed,
              allowSimpleTableCell: widget.tableMode.enabled,
            ),
            ...documentVisibleStyleShortcuts(
              folds: _folds,
              onBlocked: _showToggleEditBlocked,
              allowSimpleTableCell: widget.tableMode.enabled,
            ),
            documentSafeConvertToParagraph,
            ...af.standardCommandShortcutEvents,
          ],
          focusNode: widget.focusNode,
          editorScrollController: widget.scrollController,
          editable: widget.editable,
          autoFocus: widget.autoFocus,
          // The SDK defaults to desktop styling, including 100 px margins and
          // no mobile selection handles. Use its mobile configuration explicitly.
          editorStyle: af.EditorStyle.mobile(
            padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
            cursorColor: colors.primary,
            dragHandleColor: colors.primary,
            selectionColor: colors.primary.withValues(alpha: 0.25),
            textStyleConfiguration: af.TextStyleConfiguration(
              text: context.theme.typography.bodyLarge.onSurface,
            ),
          ),
          header: widget.header == null
              ? null
              : Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                  ),
                  child: widget.header!,
                ),
        ),
      ),
    );
  }
}
