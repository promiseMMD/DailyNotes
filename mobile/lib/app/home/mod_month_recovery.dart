import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import '../dailynotes/editor/document_recovery_view.dart';
import 'mod_month_order.dart';
import 'mod_month_store.dart';

/// Read-only access to raw heads after the normal month validation fails.
/// The list intentionally never interprets body JSON as a verified snapshot.
class ModMonthRecoveryPage extends StatelessWidget {
  const ModMonthRecoveryPage({
    super.key,
    required this.month,
    required this.blocks,
  });

  final String month;
  final List<ModStoredBlock> blocks;

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.month;
    return Scaffold(
      appBar: AppBar(title: Text('${text.recoveryTitle} · $month')),
      body: ListView.builder(
        itemCount: blocks.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                blocks.isEmpty ? text.recoveryEmpty : text.recoveryNotice,
              ),
            );
          }
          final block = blocks[index - 1];
          final details = <String>[
            if (block.kind == 'summary') text.summary,
            if (block.dayKey != null &&
                modValidArchiveDay(block.dayKey!) &&
                block.dayKey!.startsWith('$month-'))
              block.dayKey!,
            if (block.deleted) context.l10n.diary.recycleTitle,
          ];
          final title = '${text.recoveryEntry} $index';
          return ListTile(
            key: ValueKey('month-recovery-item-$index'),
            title: Text(title),
            subtitle: details.isEmpty ? null : Text(details.join(' · ')),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(title)),
                  body: UnsupportedDocumentRecoveryView(
                    raw: block.tiptapJson,
                    format: DocumentRecoveryFormat.envelope,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
