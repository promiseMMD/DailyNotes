import 'package:mui/mui.dart';

import '../dailynotes/editor/document_envelope.dart';
import '../dailynotes/editor/read_only_document.dart';
import 'mod_month_native.dart';

class ModPeriodDocument extends StatelessWidget {
  const ModPeriodDocument({super.key, required this.raw});

  final String raw;

  @override
  Widget build(BuildContext context) => ReadOnlyDocument(
    raw: raw,
    decode: DailyNotesDocumentEnvelope.decode,
    fallback: () => SelectableText(modBlockText(raw)),
    selectable: true,
  );
}
