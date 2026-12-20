import 'package:moodiary_data/moodiary_data.dart';

/// One read on the existing SQLite connection. The aggregate returns counts
/// per relationship, never record IDs, cell values or raw corruption reports.
class LocalDatabaseInspection {
  const LocalDatabaseInspection._(this.structurePassed, this.brokenReferences);

  final bool structurePassed;
  final List<({String child, String parent, int count})> brokenReferences;

  int get violationCount =>
      brokenReferences.fold(0, (sum, pair) => sum + pair.count);

  bool get hasIssues => !structurePassed || brokenReferences.isNotEmpty;

  static Future<LocalDatabaseInspection> run(MoodiaryDatabase database) async {
    // integrity_check covers indexes but does not check foreign keys. Use
    // both read-only table-valued PRAGMAs in a single statement. Unsupported
    // PRAGMAs must fail the check, not look like an empty set of violations.
    final rows = await database.customSelect('''
      SELECT NULL AS child, NULL AS parent, count(*) AS n,
             sum(CASE WHEN integrity_check = 'ok' THEN 1 ELSE 0 END) AS passed
      FROM pragma_integrity_check
      UNION ALL
      SELECT "table", parent, count(*), NULL
      FROM pragma_foreign_key_check
      GROUP BY "table", parent
    ''').get();

    final structure = rows.singleWhere((row) => row.data['child'] == null);
    final reports = structure.read<int>('n');
    if (reports == 0) throw StateError('Missing SQLite integrity result');
    return LocalDatabaseInspection._(
      reports == 1 && structure.read<int>('passed') == 1,
      [
        for (final row in rows)
          if (row.data['child'] != null)
            (
              child: row.read<String>('child'),
              parent: row.read<String>('parent'),
              count: row.read<int>('n'),
            ),
      ],
    );
  }
}
