import 'package:mui/mui.dart';

/// AppFlowy 0.15.1 simple-table border colors for the two supported themes.
Color documentSimpleTableBorderColor(Brightness brightness) =>
    brightness == Brightness.light
    ? const Color(0xFFE4E5E5)
    : const Color(0xFF3A3F49);

/// AppFlowy 0.15.1's default background for a header row or column.
Color documentSimpleTableHeaderColor(Brightness brightness) =>
    brightness == Brightness.light
    ? const Color(0xFFF2F2F2)
    : const Color(0x08FFFFFF);

/// Header emphasis follows the active font's bold axis without changing its
/// family, size, color, or inline decorations.
TextStyle documentSimpleTableHeaderTextStyle(MuiFontConfig font) => TextStyle(
  fontWeight: MuiWeight.bold.value,
  fontVariations: [FontVariation('wght', MuiWeight.bold.axis(font))],
);
