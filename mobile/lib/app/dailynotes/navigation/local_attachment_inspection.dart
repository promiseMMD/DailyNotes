import 'dart:io';

import 'package:drift/drift.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_files/moodiary_files.dart';

class LocalAttachmentInspection {
  final int present;
  final int missing;
  final int unverified;
  final List<String> missingNames;

  const LocalAttachmentInspection._({
    required this.present,
    required this.missing,
    required this.unverified,
    required this.missingNames,
  });

  static const _missingNameLimit = 10;
  static final _unsafeName = RegExp(r'[/\\\x00-\x1f\x7f]');

  static Future<LocalAttachmentInspection> run(
    MoodiaryDatabase database,
    String Function(String kind, String name) resolvePath,
  ) async {
    final media = database.diaryMedia;
    final query = database.selectOnly(media, distinct: true)
      ..addColumns([media.kind, media.fileName])
      ..orderBy([
        OrderingTerm.asc(media.kind),
        OrderingTerm.asc(media.fileName),
      ]);
    final supportedKinds = {for (final type in MediaType.values) type.value};
    var present = 0;
    var missing = 0;
    var unverified = 0;
    final missingNames = <String>[];

    for (final row in await query.get()) {
      final kind = row.read(media.kind)!;
      final name = row.read(media.fileName)!;
      if (!supportedKinds.contains(kind) ||
          name.isEmpty ||
          name == '.' ||
          name == '..' ||
          _unsafeName.hasMatch(name)) {
        unverified++;
        continue;
      }

      FileSystemEntityType type;
      try {
        type = await FileSystemEntity.type(
          resolvePath(kind, name),
          followLinks: false,
        );
      } on FileSystemException {
        unverified++;
        continue;
      }

      if (type == FileSystemEntityType.file) {
        present++;
      } else if (type == FileSystemEntityType.notFound) {
        missing++;
        if (missingNames.length < _missingNameLimit) missingNames.add(name);
      } else {
        unverified++;
      }
    }

    return LocalAttachmentInspection._(
      present: present,
      missing: missing,
      unverified: unverified,
      missingNames: List.unmodifiable(missingNames),
    );
  }
}
