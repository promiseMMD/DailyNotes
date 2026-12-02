import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'document_envelope.dart';
import 'document_simple_table.dart';
import 'document_simple_table_preview.dart';

/// The persisted note format stores native JSON directly; diaries and long
/// records use a versioned envelope. Neither path authorizes an editable load.
enum DocumentRecoveryFormat { native, envelope, unknown }

/// Extract a bounded subset for display only. Unknown siblings, formatting,
/// attachments, malformed structures and oversized tables are never
/// interpreted as a complete or editable document.
List<DocumentSimpleTablePreviewData> readRecoverableSimpleTables(
  String? raw, {
  required DocumentRecoveryFormat format,
}) {
  if (raw == null ||
      raw.isEmpty ||
      raw.length > DailyNotesDocumentEnvelope.maxBytes ||
      format == DocumentRecoveryFormat.unknown ||
      !_boundedJsonDepth(raw) ||
      utf8.encode(raw).length > DailyNotesDocumentEnvelope.maxBytes) {
    return const [];
  }
  try {
    final decoded = jsonDecode(raw);
    Object? native = decoded;
    if (format == DocumentRecoveryFormat.envelope) {
      if (decoded is! Map || decoded['type'] != 'doc') return const [];
      final attributes = decoded['attrs'];
      if (attributes is! Map ||
          attributes['v'] is! int ||
          attributes['v'] != 2) {
        return const [];
      }
      final payload = attributes[DailyNotesDocumentEnvelope.nativeKey];
      if (payload is! Map ||
          payload['version'] is! int ||
          payload['version'] != 1) {
        return const [];
      }
      native = payload['document'];
    }
    if (native is! Map || native.length != 1 || native['document'] is! Map) {
      return const [];
    }
    final root = native['document'] as Map;
    final children = root['children'];
    if (root['type'] != 'page' ||
        children is! List ||
        children.length > DailyNotesDocumentEnvelope.maxNodes) {
      return const [];
    }
    final tables = <DocumentSimpleTablePreviewData>[];
    for (final node in children) {
      if (node is! Map || node['type'] != DocumentSimpleTableKeys.type) {
        continue;
      }
      final rows = node['children'];
      if (rows is! List || rows.isEmpty || rows.length > 400) continue;
      final firstRow = rows.first;
      final cells = firstRow is Map ? firstRow['children'] : null;
      if (cells is! List ||
          cells.isEmpty ||
          cells.length > 400 ||
          rows.length > 400 ~/ cells.length) {
        continue;
      }
      final table = readPlainSimpleTablePreview(node);
      if (table == null) continue;
      tables.add(table);
      // This recovery view is deliberately bounded on a phone. The original
      // JSON remains available even when more tables are not shown.
      if (tables.length == 3) break;
    }
    return List.unmodifiable(tables);
  } catch (_) {
    return const [];
  }
}

/// Avoid handing pathologically deep JSON to the decoder before validating it.
/// The JSON decoder still performs the actual syntax and matching checks.
bool _boundedJsonDepth(String raw) {
  var inString = false;
  var escaped = false;
  var depth = 0;
  for (var index = 0; index < raw.length; index++) {
    final unit = raw.codeUnitAt(index);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (unit == 0x5c) {
        escaped = true;
      } else if (unit == 0x22) {
        inString = false;
      }
    } else if (unit == 0x22) {
      inString = true;
    } else if (unit == 0x7b || unit == 0x5b) {
      if (++depth > DailyNotesDocumentEnvelope.maxDepth) return false;
    } else if (unit == 0x7d || unit == 0x5d) {
      if (--depth < 0) return false;
    }
  }
  return !inString && depth == 0;
}

/// Safe fallback for a document the current editor cannot open. The preview
/// never creates an EditorState, updates a record or replaces its source.
class UnsupportedDocumentRecoveryView extends StatefulWidget {
  const UnsupportedDocumentRecoveryView({
    super.key,
    required this.raw,
    required this.format,
  });

  final String? raw;
  final DocumentRecoveryFormat format;

  @override
  State<UnsupportedDocumentRecoveryView> createState() =>
      _UnsupportedDocumentRecoveryViewState();
}

class _UnsupportedDocumentRecoveryViewState
    extends State<UnsupportedDocumentRecoveryView> {
  late List<DocumentSimpleTablePreviewData> _tables;

  @override
  void initState() {
    super.initState();
    _readTables();
  }

  @override
  void didUpdateWidget(covariant UnsupportedDocumentRecoveryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.raw != widget.raw || oldWidget.format != widget.format) {
      _readTables();
    }
  }

  void _readTables() {
    _tables = readRecoverableSimpleTables(widget.raw, format: widget.format);
  }

  Future<void> _copyOriginal() async {
    final raw = widget.raw;
    if (raw == null) return;
    final text = context.l10n.dailynotes;
    try {
      await Clipboard.setData(ClipboardData(text: raw));
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text.copied)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text.editorCopyFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotes;
    return Center(
      child: SingleChildScrollView(
        key: const ValueKey('unsupported-document-recovery'),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text.richDocumentUnsupported),
            if (widget.raw != null)
              TextButton(
                key: const ValueKey('recovery-copy-original'),
                onPressed: _copyOriginal,
                child: Text(text.copyOriginalJson),
              ),
            if (_tables.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(text.recoveryTablePreviewNotice),
              for (final table in _tables) ...[
                const SizedBox(height: 16),
                DocumentSimpleTablePreview(table: table),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
