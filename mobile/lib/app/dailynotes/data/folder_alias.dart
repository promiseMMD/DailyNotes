/// The exact-match search limit is measured in UTF-16 code units.
const folderAliasMaxLength = 40;

typedef FolderAlias = ({
  String id,
  String folderId,
  String name,
  int revision,
});

class FolderAliasConflict implements Exception {
  const FolderAliasConflict();
}

class DuplicateFolderAlias implements Exception {
  const DuplicateFolderAlias();
}
