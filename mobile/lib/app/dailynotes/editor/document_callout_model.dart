import 'package:appflowy_editor/appflowy_editor.dart' as af;

/// AppFlowy's native, text-only callout with its default pin.
abstract final class DocumentCalloutKeys {
  static const type = 'callout';
  static const icon = 'icon';
  static const iconType = 'icon_type';
  static const pin = '📌';
}

af.Node documentCalloutNode({af.Delta? delta}) => af.Node(
  type: DocumentCalloutKeys.type,
  attributes: {
    af.blockComponentDelta: (delta ?? af.Delta()).toJson(),
    DocumentCalloutKeys.icon: DocumentCalloutKeys.pin,
    DocumentCalloutKeys.iconType: 'emoji',
  },
);

/// Only unlock the variant that can be rendered and edited losslessly.
/// The document guard validates each delta operation separately.
bool isSupportedCalloutData(Object? data) =>
    data is Map &&
    data[af.blockComponentDelta] is List &&
    data[DocumentCalloutKeys.icon] == DocumentCalloutKeys.pin &&
    data[DocumentCalloutKeys.iconType] == 'emoji' &&
    data[af.blockComponentBackgroundColor] == null &&
    const {
      null,
      'left',
      'center',
      'right',
    }.contains(data[af.blockComponentAlign]) &&
    data.keys.every(
      const {
        af.blockComponentDelta,
        DocumentCalloutKeys.icon,
        DocumentCalloutKeys.iconType,
        af.blockComponentBackgroundColor,
        af.blockComponentAlign,
      }.contains,
    );
