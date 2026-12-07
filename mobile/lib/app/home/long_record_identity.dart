import 'package:moodiary_models/moodiary_models.dart';

const longRecordTopicTag = '__moodiary_mod_topic_v1';
const longRecordEntryPrefix = '__moodiary_mod_entry_v1:';

bool isVisibleLongRecord(Diary diary) =>
    diary.show &&
    diary.tags.contains(longRecordTopicTag) &&
    !diary.tags.any((tag) => tag.startsWith(longRecordEntryPrefix));
