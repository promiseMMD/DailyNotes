import 'dart:io';

import 'package:drift/drift.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_files/moodiary_files.dart';

enum AttachmentIssueReason {
  notFound,
  invalidName,
  unsupportedKind,
  accessFailed,
  notFile,
}

/// Only display metadata from the manual check. Never retain a resolved path,
/// a filesystem error, or an untrusted raw reference for the detail route.
typedef AttachmentIssue = ({
  MediaType? kind,
  String? name,
  AttachmentIssueReason reason,
});

class LocalAttachmentInspection {
  final int present;
  final int missing;
  final List<AttachmentIssue> issues;
  int get unverified => issues.length - missing;

  List<String> get missingNames => issues
      .where((issue) => issue.reason == AttachmentIssueReason.notFound)
      .map((issue) => issue.name)
      .nonNulls
      .take(_missingNameLimit)
      .toList(growable: false);

  const LocalAttachmentInspection._({
    required this.present,
    required this.missing,
    required this.issues,
  });

  static const _missingNameLimit = 10;
  static final _unsafeName = RegExp(r'[/\\\x00-\x1f\x7f]');
  static final _hiddenControls = RegExp(
    r'[\u0080-\u009f\u2028-\u202e\u2066-\u2069]',
  );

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
    final supportedKinds = {
      for (final type in MediaType.values) type.value: type,
    };
    var present = 0;
    var missing = 0;
    final issues = <AttachmentIssue>[];

    for (final row in await query.get()) {
      final kind = row.read(media.kind)!;
      final name = row.read(media.fileName)!;
      final mediaType = supportedKinds[kind];
      if (mediaType == null) {
        issues.add((
          kind: null,
          name: null,
          reason: AttachmentIssueReason.unsupportedKind,
        ));
        continue;
      }
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          _unsafeName.hasMatch(name)) {
        issues.add((
          kind: mediaType,
          name: null,
          reason: AttachmentIssueReason.invalidName,
        ));
        continue;
      }

      final label = _hiddenControls.hasMatch(name) ? null : name;
      FileSystemEntityType type;
      try {
        type = await FileSystemEntity.type(
          resolvePath(kind, name),
          followLinks: false,
        );
      } on FileSystemException {
        issues.add((
          kind: mediaType,
          name: label,
          reason: AttachmentIssueReason.accessFailed,
        ));
        continue;
      }

      if (type == FileSystemEntityType.file) {
        present++;
      } else if (type == FileSystemEntityType.notFound) {
        missing++;
        issues.add((
          kind: mediaType,
          name: label,
          reason: AttachmentIssueReason.notFound,
        ));
      } else {
        issues.add((
          kind: mediaType,
          name: label,
          reason: AttachmentIssueReason.notFile,
        ));
      }
    }

    return LocalAttachmentInspection._(
      present: present,
      missing: missing,
      issues: List.unmodifiable(issues),
    );
  }
}
