import 'package:appflowy_editor/appflowy_editor.dart' as af;

/// The persisted keys match AppFlowy's code block representation.
abstract final class DocumentCodeKeys {
  static const type = 'code';
  static const delta = 'delta';
  static const language = 'language';
}

af.Node documentCodeNode({af.Delta? delta, String? language}) => af.Node(
  type: DocumentCodeKeys.type,
  attributes: {
    DocumentCodeKeys.delta: (delta ?? af.Delta()).toJson(),
    DocumentCodeKeys.language: language,
  },
);
