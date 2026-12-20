import '../data/daily_notes_store.dart';

/// Only a complete, acyclic path may be displayed or used for navigation.
List<KnowledgeTopic> knowledgeTopicBranch(
  Map<String, KnowledgeTopic> topics,
  String? id,
) {
  final chain = <KnowledgeTopic>[];
  final seen = <String>{};
  while (id != null) {
    final topic = topics[id];
    if (topic == null || !seen.add(id)) return const [];
    chain.add(topic);
    id = topic.parentId;
  }
  return chain.reversed.toList();
}

/// Keep the full ID for actions. Only ambiguous display paths need a code.
/// Use the complete ID if the short suffix itself would be ambiguous.
Map<String, String> topicDisplayCodes(Map<String, String> paths) {
  final seen = <String>{};
  final duplicates = <String>{};
  for (final name in paths.values) {
    if (!seen.add(name)) duplicates.add(name);
  }
  if (duplicates.isEmpty) return const {};
  final codes = <String, String>{};
  final used = <String>{};
  final collisions = <String>{};
  for (final entry in paths.entries) {
    if (!duplicates.contains(entry.value)) continue;
    final id = entry.key;
    final code = id.length > 6 ? id.substring(id.length - 6) : id;
    codes[id] = code;
    if (!used.add(code)) collisions.add(code);
  }
  return {
    for (final entry in codes.entries)
      entry.key: collisions.contains(entry.value) ? entry.key : entry.value,
  };
}

Map<String, String> knowledgeTopicPaths(Map<String, KnowledgeTopic> topics) {
  final paths = <String, String>{};
  for (final id in topics.keys) {
    final branch = knowledgeTopicBranch(topics, id);
    if (branch.isNotEmpty) {
      paths[id] = branch.map((topic) => topic.title).join(' / ');
    }
  }
  return paths;
}
