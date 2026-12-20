import 'package:pinyin_pro_flutter/pinyin_pro_flutter.dart' as py;

import '../data/folder_alias.dart';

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

/// 显式别名精确匹配：返回由内置/自定义别名命中的、当前仍存在的文件夹 ID。
///
/// - 查询与别名键均 trim + 大小写不敏感后**完全相等**才算命中，不做模糊匹配。
/// - 查询 trim 后为空或 UTF-16 长度 > 40 时返回空列表。
/// - 两份别名地图独立查找，同词不同 ID 都会保留。
/// - 结果顺序遵循 [folderIds] 的原始顺序；不存在的 ID 被过滤；结果去重。
/// - 不修改任何输入，不产生副作用（不导航、不新增词条、不同步）。
/// - 这是附加结果，不替代原有的严格全拼匹配；由调用者负责合并。
List<String> matchExplicitFolderAliasIds({
  required String query,
  required Iterable<String> folderIds,
  required Map<String, List<String>> builtInAliases,
  required Map<String, List<String>> userAliases,
}) {
  final trimmedQuery = query.trim();
  if (trimmedQuery.isEmpty || trimmedQuery.length > folderAliasMaxLength) {
    return <String>[];
  }
  if (builtInAliases.isEmpty && userAliases.isEmpty) {
    return <String>[];
  }

  final normalizedQuery = trimmedQuery.toLowerCase();
  final matchedIds = <String>{};

  void collect(Map<String, List<String>> aliases) {
    aliases.forEach((alias, ids) {
      final normalizedAlias = alias.trim();
      if (normalizedAlias.isEmpty) return;
      if (normalizedAlias.toLowerCase() == normalizedQuery) {
        matchedIds.addAll(ids);
      }
    });
  }

  collect(builtInAliases);
  collect(userAliases);

  if (matchedIds.isEmpty) {
    return <String>[];
  }

  final result = <String>[];
  final seen = <String>{};
  for (final id in folderIds) {
    if (matchedIds.contains(id) && seen.add(id)) {
      result.add(id);
    }
  }
  return result;
}
