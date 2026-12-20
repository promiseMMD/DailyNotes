import 'package:appflowy_editor/appflowy_editor.dart' as af;

import 'document_text_safety.dart';

/// The native AppFlowy block carries the source, never a rendered image or
/// a synthetic text delta. Parsing and rendering are separate from storage.
abstract final class DocumentEquation {
  static const type = 'math_equation';
  static const formula = 'formula';

  static af.Node node(String source) =>
      af.Node(type: type, attributes: {formula: source});

  static bool supports(Object? data) =>
      data is Map &&
      data.length == 1 &&
      data[formula] is String &&
      isWellFormedDocumentText(data[formula] as String);

  static String? noteText(af.Node node) => node.type == type
      ? node.attributes[formula] as String
      : node.delta?.toPlainText();
}
