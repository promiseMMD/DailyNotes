import 'package:pinyin_pro_flutter/pinyin_pro_flutter.dart' as py;

const int _maxFolderPinyinInputLength = 40;

final RegExp _hanRegExp = RegExp(r'\p{Script=Han}', unicode: true);
final RegExp _allowedFolderRegExp = RegExp(
  r'^(?:[A-Za-z ]|\p{Script=Han})+$',
  unicode: true,
);
final RegExp _asciiLatinOrSpaceRegExp = RegExp(r'^[A-Za-z ]+$');

/// Pure local helper for DN-120 that matches the full [folderName] pinyin
/// against an ASCII-Latin [query], ignoring ASCII case and ASCII spaces only.
bool matchesFullFolderPinyin(String folderName, String query) {
  if (folderName.isEmpty ||
      query.isEmpty ||
      folderName.length > _maxFolderPinyinInputLength ||
      query.length > _maxFolderPinyinInputLength) {
    return false;
  }

  if (!_asciiLatinOrSpaceRegExp.hasMatch(query)) {
    return false;
  }
  final normalizedQuery = query.replaceAll(' ', '').toLowerCase();
  if (normalizedQuery.isEmpty) {
    return false;
  }

  if (!_hanRegExp.hasMatch(folderName) ||
      !_allowedFolderRegExp.hasMatch(folderName)) {
    return false;
  }

  final rawPinyin = py.pinyin(
    folderName,
    options: const py.PinyinOptions(toneType: py.ToneType.none, separator: ' '),
  );
  if (rawPinyin is! String ||
      rawPinyin.isEmpty ||
      !_asciiLatinOrSpaceRegExp.hasMatch(rawPinyin)) {
    return false;
  }

  final normalizedPinyin = rawPinyin.replaceAll(' ', '').toLowerCase();
  if (normalizedPinyin.isEmpty) {
    return false;
  }

  return normalizedPinyin == normalizedQuery;
}
