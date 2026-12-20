import 'dart:convert';

/// Existing local document bounds shared by the envelope and structured notes.
/// These limits do not apply to the separate, smaller LAN request budget.
abstract final class DocumentLimits {
  static const maxBytes = 2 * 1024 * 1024;
  static const maxNodes = 4000;
  static const maxDepth = 64;

  /// Check the complete native document before inserting or saving a structured block.
  /// Count actual blocks separately from the JSON complexity budget.
  static void checkStructuredNote(Map document, {String? serialized}) {
    check(document);
    if (utf8.encode(serialized ?? jsonEncode(document)).length > maxBytes) {
      throw const FormatException('document_too_large');
    }
    var count = 0;
    void countNodes(Object? node) {
      if (node is! Map || ++count > maxNodes) {
        throw const FormatException('document_too_complex');
      }
      final children = node['children'];
      if (children is List) children.forEach(countNodes);
    }

    countNodes(document['document']);
  }

  static void check(Object? value, [int depth = 0, List<int>? counter]) {
    final count = counter ?? [0];
    if (depth > maxDepth || ++count[0] > maxNodes * 12) {
      throw const FormatException('document_too_complex');
    }
    if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key is! String) throw const FormatException('invalid_key');
        check(entry.value, depth + 1, count);
      }
    } else if (value is List) {
      for (final item in value) {
        check(item, depth + 1, count);
      }
    } else if (value != null &&
        value is! String &&
        value is! num &&
        value is! bool) {
      throw const FormatException('invalid_value');
    }
  }
}
