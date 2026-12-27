abstract class IBackupArchive {
  Future<String> export();

  Future<BackupImportResult> import(String zipPath);

  /// Inspect the ZIP directory without extracting or restoring its contents.
  Future<BackupStructureInspection> inspectStructure(String zipPath);
}

enum BackupStructureStatus {
  directoryChecked,
  requiredEntriesMissing,
  unverified,
}

typedef BackupStructureInspection = ({
  BackupStructureStatus status,
  int? entryCount,
  // Only fixed routing markers, never the user's directory listing.
  ({bool manifest, bool historyManifest, bool graph})? markers,
});

class BackupImportResult {
  final int diaryCount;

  final int categoryCount;

  final int mediaCount;

  final int failed;

  final bool cancelled;

  final int skipped;

  const BackupImportResult({
    required this.diaryCount,
    required this.categoryCount,
    required this.mediaCount,
    required this.failed,
    this.cancelled = false,
    this.skipped = 0,
  });
}
