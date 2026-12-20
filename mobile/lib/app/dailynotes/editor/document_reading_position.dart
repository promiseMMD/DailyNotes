import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' as af;
import 'package:crypto/crypto.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:mui/mui.dart';

class _ViewportAnchor {
  const _ViewportAnchor(this.node, this.alignment);

  // Null means the business header, which is the first scroll item.
  final af.Node? node;
  final double alignment;
}

class _EditingAnchor {
  const _EditingAnchor(this.anchor, this.expectedRaw);

  final _ViewportAnchor anchor;
  final String? expectedRaw;
}

/// Stores a reading position independently of the document and its selection.
/// A serialized position is usable only with exactly the same document bytes;
/// AppFlowy's runtime node IDs do not survive serialization. A live anchor can
/// follow edits in the same session after the owning page confirms the save.
class DocumentReadingPosition with WidgetsBindingObserver {
  DocumentReadingPosition({
    required this.editor,
    required this.scroll,
    required this.storage,
    required String identity,
    required this.canRestore,
    required this.canStore,
    required this.restoreOnOpen,
  }) : _key =
           'dailynotes.reading.v1.${base64Url.encode(utf8.encode(identity))}';

  final af.EditorState editor;
  final af.EditorScrollController scroll;
  final IKVStorage storage;
  final bool Function() canRestore;
  final bool Function() canStore;
  final bool restoreOnOpen;
  final String _key;

  StreamSubscription<dynamic>? _transactions;
  Timer? _timer;
  _ViewportAnchor? _anchor;
  String? _digest;
  bool _active = false;
  bool _dirty = false;
  bool _disposed = false;
  bool _editPending = false;
  bool _waitForUserScroll = false;
  bool _waitForScroll = false;
  bool _acceptPendingViewport = false;
  _EditingAnchor? _editingAnchor;

  String _documentDigest() => _digest ??= sha256
      .convert(utf8.encode(jsonEncode(editor.document.toJson())))
      .toString();

  void start() {
    if (scroll.shrinkWrap || _disposed) return;
    WidgetsBinding.instance.addObserver(this);
    scroll.itemPositionsListener.itemPositions.addListener(_positionChanged);
    _transactions = editor.transactionStream.listen((event) {
      if (_disposed || editor.isDisposed) return;
      if (event.$1 == af.TransactionTime.before) {
        if (!_editPending) {
          _editPending = true;
          _acceptPendingViewport = false;
          final anchor = _anchor;
          if (anchor != null) {
            try {
              _editingAnchor = _EditingAnchor(
                anchor,
                storage.get<String>(_key),
              );
            } catch (_) {
              _editingAnchor = null;
            }
          }
        }
      } else if (event.$1 == af.TransactionTime.after) {
        _digest = null;
        if (_anchor != null || _editingAnchor != null) _scheduleWrite();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || editor.isDisposed) return;
      if (restoreOnOpen && canRestore()) _restore();
      // Ignore the initial layout and our own restore. Subsequent scrolls
      // capture the actual viewport rather than overwriting it with the top.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && !editor.isDisposed) _active = true;
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _restore() {
    try {
      final raw = storage.get<String>(_key);
      if (raw == null || !scroll.itemScrollController.isAttached) return;
      final value = jsonDecode(raw);
      if (value is Map && value['v'] == 2 && value['invalidated'] == true) {
        // Reopening must not let a later layout overwrite the invalidation.
        _waitForUserScroll = true;
        _waitForScroll = true;
        return;
      }
      if (value is! Map ||
          value['v'] != 1 ||
          value['digest'] is! String ||
          value['index'] is! int ||
          value['alignment'] is! num) {
        return;
      }
      final index = value['index'] as int;
      final alignment = (value['alignment'] as num).toDouble();
      if (index < 0 ||
          index > editor.document.root.children.length ||
          !alignment.isFinite ||
          alignment < 0 ||
          alignment >= 1 ||
          value['digest'] != _documentDigest() ||
          !canRestore()) {
        return;
      }
      scroll.itemScrollController.jumpTo(index: index, alignment: alignment);
      _anchor = _ViewportAnchor(
        index == 0 ? null : editor.document.root.children[index - 1],
        alignment,
      );
    } catch (_) {
      // Corrupt metadata, inaccessible storage or a changed document must not
      // prevent opening the original document.
    }
  }

  // An explicit edit jump must not become a new reading anchor.
  static const cursorJump = 'dailynotes.cursorJump';
  Object? _dragAfterJump;

  /// Reveal a verified top-level caret without starting input or saving the
  /// programmatic scroll as the reader's position.
  static void jumpToCursor(
    af.EditorState editor,
    af.EditorScrollController scroll,
    af.Position point,
  ) {
    if (!scroll.itemScrollController.isAttached) return;
    // Item zero is the business header. Selection updates synchronously.
    final index = point.path.single + 1;
    unawaited(
      editor.updateSelectionWithReason(
        af.Selection.collapsed(point),
        extraInfo: {
          af.selectionExtraInfoDoNotAttachTextService: true,
          af.selectionExtraInfoDisableFloatingToolbar: true,
          cursorJump: Object(),
        },
      ),
    );
    if (!scroll.itemPositionsListener.itemPositions.value.any(
      (item) =>
          item.index == index &&
          item.itemLeadingEdge >= 0 &&
          item.itemTrailingEdge <= 1,
    )) {
      scroll.itemScrollController.jumpTo(index: index, alignment: 0.2);
    }
  }

  void _positionChanged() {
    if (!_active ||
        _disposed ||
        editor.isDisposed ||
        _waitForUserScroll ||
        _waitForScroll ||
        (_editPending && !_acceptPendingViewport)) {
      return;
    }
    final jump = editor.selectionExtraInfo?[cursorJump];
    if (jump != null && !identical(jump, _dragAfterJump)) return;
    final positions =
        scroll.itemPositionsListener.itemPositions.value
            .where(
              (item) =>
                  item.itemLeadingEdge >= 0 &&
                  item.itemLeadingEdge < 1 &&
                  item.itemTrailingEdge > 0 &&
                  item.index >= 0 &&
                  item.index <= editor.document.root.children.length,
            )
            .toList()
          ..sort((a, b) => a.itemLeadingEdge.compareTo(b.itemLeadingEdge));
    if (positions.isEmpty) return;
    final first = positions.first;
    _anchor = _ViewportAnchor(
      first.index == 0 ? null : editor.document.root.children[first.index - 1],
      first.itemLeadingEdge,
    );
    _scheduleWrite();
  }

  void _scheduleWrite() {
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), _flush);
  }

  void _flush() {
    if (_disposed || editor.isDisposed || !canStore()) return;
    final editing = _editingAnchor;
    if (!_dirty && editing == null) {
      _editPending = false;
      _acceptPendingViewport = false;
      return;
    }
    final anchor = _anchor;
    try {
      if (editing != null) {
        // Do not overwrite a position written by another active view.
        if (storage.get<String>(_key) != editing.expectedRaw) {
          _anchor = null;
          _waitForUserScroll = true;
          _waitForScroll = true;
          _dirty = false;
          _editPending = false;
          _acceptPendingViewport = false;
          _editingAnchor = null;
          return;
        }
        if (_indexOf(editing.anchor) == null) {
          // An identical replacement must not inherit the old anchor, even
          // if the document's serialized bytes happen to be the same.
          if (editing.expectedRaw != null) {
            final invalidated = jsonEncode({'v': 2, 'invalidated': true});
            storage.set<String>(_key, invalidated);
            if (storage.get<String>(_key) != invalidated) {
              throw StateError('reading_position_write_unconfirmed');
            }
          }
          _anchor = null;
          // Layout after deletion can report the replacement as visible even
          // without a user scroll. Do not turn that into a new reading anchor.
          _waitForUserScroll = true;
          _waitForScroll = true;
          _dirty = false;
          _editPending = false;
          _acceptPendingViewport = false;
          _editingAnchor = null;
          return;
        }
      }
      if (anchor == null) return;
      final index = _indexOf(anchor);
      if (index == null) return;
      final encoded = jsonEncode({
        'v': 1,
        'digest': _documentDigest(),
        'index': index,
        'alignment': anchor.alignment,
      });
      storage.set<String>(_key, encoded);
      if (storage.get<String>(_key) != encoded) {
        throw StateError('reading_position_write_unconfirmed');
      }
      if (editing != null) _waitForScroll = true;
      _dirty = false;
      _editPending = false;
      _acceptPendingViewport = false;
      _editingAnchor = null;
    } catch (_) {
      // Keep the last stored position on a write failure and allow a retry.
    }
  }

  int? _indexOf(_ViewportAnchor anchor) {
    final node = anchor.node;
    if (node == null) return 0;
    try {
      final path = node.path;
      if (path.length != 1 ||
          !identical(editor.document.nodeAtPath(path), node)) {
        return null;
      }
      return path.first + 1;
    } catch (_) {
      return null;
    }
  }

  /// Retry after the owning page confirms that the current document was saved.
  void retryPendingWrite() => _flush();

  /// Ignore layout-only position changes during edits. A scroll can select a
  /// new viewport; after invalidation, require an explicit drag first.
  void scrollStarted({required bool userDrag}) {
    if (_waitForUserScroll && !userDrag) return;
    if (userDrag) {
      _dragAfterJump = editor.selectionExtraInfo?[cursorJump];
      _waitForUserScroll = false;
    }
    _waitForScroll = false;
    if (_editPending) _acceptPendingViewport = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flush();
  }

  void dispose() {
    if (_disposed) return;
    _timer?.cancel();
    _flush();
    _disposed = true;
    if (!scroll.shrinkWrap) {
      scroll.itemPositionsListener.itemPositions.removeListener(
        _positionChanged,
      );
      WidgetsBinding.instance.removeObserver(this);
    }
    unawaited(_transactions?.cancel());
  }
}
