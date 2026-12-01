import 'package:appflowy_editor/appflowy_editor.dart' as af;

/// Reject malformed UTF-16 rather than splitting or writing invalid text.
bool isWellFormedDocumentText(String text) {
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (++index >= text.length) return false;
      final low = text.codeUnitAt(index);
      if (low < 0xDC00 || low > 0xDFFF) return false;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

bool _isCodeUnitBoundary(String text, int offset) {
  if (offset <= 0 || offset >= text.length) return true;
  final before = text.codeUnitAt(offset - 1);
  final after = text.codeUnitAt(offset);
  return !(before >= 0xD800 &&
      before <= 0xDBFF &&
      after >= 0xDC00 &&
      after <= 0xDFFF);
}

/// Validates the raw delta before decoding: the SDK silently discards unknown
/// operations and fields when it writes a decoded node back to the document.
bool isSafeDocumentTextRange(af.Node node, int start, int end) {
  try {
    final raw = node.attributes[af.blockComponentDelta];
    if (raw is! List) return false;
    for (final operation in raw) {
      if (operation is! Map ||
          operation['insert'] is! String ||
          operation.keys.any((key) => key != 'insert' && key != 'attributes')) {
        return false;
      }
      final attributes = operation['attributes'];
      if (attributes != null && attributes is! Map<String, dynamic>) {
        return false;
      }
    }
    final delta = node.delta;
    if (delta == null ||
        start < 0 ||
        end < start ||
        end > delta.length ||
        !delta.every((operation) => operation is af.TextInsert)) {
      return false;
    }
    final text = delta.toPlainText();
    return isWellFormedDocumentText(text) &&
        _isCodeUnitBoundary(text, start) &&
        _isCodeUnitBoundary(text, end);
  } catch (_) {
    return false;
  }
}
