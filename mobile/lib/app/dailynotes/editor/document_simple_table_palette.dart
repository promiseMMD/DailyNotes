import 'package:mui/mui.dart';

/// AppFlowy 0.15.1 simple-table border colors for the two supported themes.
Color documentSimpleTableBorderColor(Brightness brightness) =>
    brightness == Brightness.light
    ? const Color(0xFFE4E5E5)
    : const Color(0xFF3A3F49);
