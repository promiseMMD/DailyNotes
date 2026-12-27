import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

String _label(String zh, String en) =>
    LocaleSettings.currentLocale == AppLocale.zh ? zh : en;

class BackupFilesTile extends StatelessWidget {
  const BackupFilesTile({super.key});

  @override
  Widget build(BuildContext context) => SettingListTile(
    title: _label('历史应急包与备份', 'Emergency files and backups'),
    leading: const FileTypeIcon('ZIP'),
    trailing: const Icon(LucideIcons.chevronRight),
    onTap: () =>
        Navigator.of(context)
            .push<void>(MaterialPageRoute(builder: (_) => const _FilesPage())),
  );
}

// Keep only a snapshot. Android can return a temporary copy whose path and
// modification time do not identify the original export.
class _Selection {
  const _Selection(this.name, this.bytes, this.selectedAt, this.inspection);

  final String name;
  final int? bytes;
  final DateTime selectedAt;
  // Emergency exports do not use the diary backup directory format.
  final BackupStructureInspection? inspection;

  String get mode => inspection == null
      ? _label('按应急包查看', 'Emergency file view')
      : _label('按日记备份查看', 'Diary backup view');

  String get size => bytes == null
      ? _label('大小未知', 'Size unknown')
      : _label('$bytes 字节', '$bytes bytes');

  String get time {
    final value = selectedAt.toString().split('.').first;
    return _label('选择时间 $value', 'Selected $value');
  }

  String status(BuildContext context) {
    final t = context.l10n.dailynotesNavigation;
    return switch (inspection?.status) {
      null => _label(
        '仅查看文件信息，包内容未核验',
        'File metadata only. Contents unchecked.',
      ),
      .directoryChecked => t.backupDirectoryChecked,
      .requiredEntriesMissing => t.backupEntriesMissing,
      .unverified => t.backupStructureUnverified,
    };
  }
}

class _FilesPage extends StatefulWidget {
  const _FilesPage();

  @override
  State<_FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<_FilesPage> {
  final _selections = <_Selection>[];
  bool _busy = false;
  bool _failed = false;

  Future<void> _choose({required bool backup}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final file = await getIt<IFilePicker>().pickFile(
        allowedExtensions: ['zip'],
      );
      if (file == null || !mounted) return;
      final name = file.name;
      if (!name.toLowerCase().endsWith('.zip') || file.path.isEmpty) {
        setState(() => _failed = true);
        return;
      }
      final at = DateTime.now();
      int? bytes;
      try {
        bytes = await file.length();
      } catch (_) {
        // The picker may not expose a readable length.
      }
      BackupStructureInspection? result;
      if (backup && mounted) {
        try {
          result = await getIt<IBackupArchive>().inspectStructure(file.path);
        } catch (_) {
          result = (status: BackupStructureStatus.unverified, markers: null, entryCount: null);
        }
      }
      if (!mounted) return;
      setState(
        () => _selections.insert(0, _Selection(name, bytes, at, result)),
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_label('历史应急包与备份', 'Emergency files and backups')),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            _label(
              '仅列出本次手动选择的 ZIP。查看方式由你选择，不能证明文件类型。退出本页后清空列表，原文件保留。',
              'Only ZIPs you select here are listed. The selected view does not identify the file type. Leaving clears the list and keeps the files.',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : () => _choose(backup: false),
            child: Text(_label('选择应急 ZIP', 'Select emergency ZIP')),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _choose(backup: true),
            child: Text(_label('选择日记备份 ZIP', 'Select diary backup ZIP')),
          ),
          const SizedBox(height: 12),
          if (_busy)
            const LinearProgressIndicator()
          else if (_failed)
            Text(
              _label(
                '无法读取所选文件，请重新选择 ZIP。',
                'Cannot read this file. Select a ZIP again.',
              ),
            )
          else if (_selections.isEmpty)
            Text(_label('本次还没有选择文件', 'No files selected yet')),
          for (final item in _selections)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.name),
              subtitle: Text(
                '${item.mode} · ${item.size}\n${item.time}\n${item.status(context)}',
              ),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: _busy
                  ? null
                  : () => Navigator.of(context).push<void>(
                      MaterialPageRoute(builder: (_) => _FileDetails(item)),
                    ),
            ),
        ],
      ),
    ),
  );
}

class _FileDetails extends StatelessWidget {
  const _FileDetails(this.item);

  final _Selection item;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.dailynotesNavigation;
    return Scaffold(
      appBar: AppBar(title: Text(_label('文件详情', 'File details'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              item.name,
              style: context.theme.typography.titleLarge.onSurface,
            ),
            Text(item.mode),
            Text(item.size),
            Text(item.time),
            Text(_label('原文件生成时间未知', 'Original creation time unknown')),
            const Divider(height: 32),
            Text(
              item.status(context),
              style: context.theme.typography.titleMedium.onSurface,
            ),
            if (item.inspection?.entryCount case final count?)
              Text(t.backupZipEntryCount(count: count)),
            if (item.inspection != null) Text(t.backupStructureScope),
            const SizedBox(height: 12),
            Text(
              _label(
                '能否恢复、是否含独有记录均未知。即使有更新的备份，也不能据此判断旧包可以删除。',
                'Recoverability and unique records are unknown. A newer backup does not establish that this file is safe to delete.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
