// W4 LAN web console. Only simple Tiptap text can be edited.
// Month aggregates and complex rich text remain read-only for data safety.
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:mui/mui.dart';

import 'mod_lan_service.dart';

class ModLanWebPage extends StatelessWidget {
  const ModLanWebPage({super.key}) : _server = null;
  @visibleForTesting
  const ModLanWebPage.forTesting(ModLanServer server, {super.key})
    : _server = server;
  final ModLanServer? _server;
  ModLanServer get service => _server ?? ModLanServer.instance;

  Future<void> changeRunning(bool enable) async {
    try {
      if (enable) {
        await service.start();
      } else {
        await service.stop();
      }
    } catch (_) {
      // The service publishes the failure. Never render platform exceptions.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('局域网 Web 工作台（W4）')),
    body: AnimatedBuilder(
      animation: Listenable.merge([service.phase, service.pendingPair, service.connections, service.tagChanges]),
      builder: (context, _) {
        final text = context.l10n.dailynotesNavigation;
        final phase = service.phase.value;
        final running = phase == ModLanPhase.running;
        final retry = phase == ModLanPhase.stopFailed;
        final busy = phase == ModLanPhase.starting || phase == ModLanPhase.stopping;
        final status = switch (phase) {
          ModLanPhase.idle => text.lanIdle,
          ModLanPhase.starting => text.lanStarting,
          ModLanPhase.running => text.lanActive(count: service.connections.value),
          ModLanPhase.stopping => text.lanStopping,
          ModLanPhase.stopped => text.lanStopped,
          ModLanPhase.startFailed => text.lanStartFailed,
          ModLanPhase.stopFailed => text.lanStopFailed,
        };
        final tags = service.noteTagControl;
        final pending = service.pendingPair.value;
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Card(child: Padding(padding: EdgeInsets.all(14), child: Text(
            '当前为 W4 安全测试版：电脑经手机配对后可新建和编辑简单文本日记。'
            '原有含图片、复杂富文本及月度聚合日记仍然只读，避免不完整编辑器破坏内容。'))),
          const SizedBox(height: 8),
          Card(child: Column(children: [
            SwitchListTile(
              title: const Text('开启局域网 Web 服务'),
              subtitle: Semantics(liveRegion: true, child: Text(status)),
              value: running,
              onChanged: busy || retry ? null : changeRunning,
            ),
            if (running || retry)
              FilledButton.icon(
                onPressed: () => changeRunning(false),
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(retry ? text.lanRetryStop : text.lanStop),
              ),
            if (running) ...[
              ListTile(title: const Text('在电脑浏览器输入'),
                subtitle: SelectableText(service.address ?? ''),
                trailing: const Icon(Icons.monitor)),
              SwitchListTile(
                title: const Text('允许这台电脑给笔记加标签'),
                subtitle: const Text('仅本次配对，可查看未归档笔记标题和文件夹路径，不能读取正文。HTTP 未加密，仅限可信局域网。'),
                value: tags?.enabled ?? false,
                onChanged: tags?.change,
              ),
              TextButton.icon(onPressed: service.revokeAll,
                icon: const Icon(Icons.phonelink_erase),
                label: const Text('撤销全部电脑授权')),
            ],
          ])),
          if (running && pending != null) Card(child: Padding(
            padding: const EdgeInsets.all(16), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('电脑请求连接', style: context.theme.typography.titleMedium.emphasized.onSurface),
                const SizedBox(height: 8),
                Text('IP：${pending.address}'),
                Text('浏览器：${pending.userAgent}', maxLines: 2, overflow: TextOverflow.ellipsis),
                Text('验证码：${pending.code}', style: context.theme.typography.titleLarge.onSurface),
                const Text('核对电脑浏览器的验证码；确认后此浏览器才可以查看日记。'),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(onPressed: () => service.reject(pending.id), child: const Text('拒绝')),
                  FilledButton(onPressed: () => service.approve(pending.id), child: const Text('允许本次连接')),
                ]),
              ],
            ),
          )),
          Padding(padding: const EdgeInsets.all(12), child: Text(
            '隐私提示：HTTP 连接未加密，配对无法阻止局域网流量窃听或篡改。'
            '仅在完全可信的私人 Wi-Fi 使用，不要在公共 Wi-Fi 使用。'
            '手机锁屏服务依赖 Android 前台服务，系统强制停止或省电策略仍可能断开连接。',
            style: context.theme.typography.bodySmall.onSurfaceVariant)),
        ]);
      },
    ),
  );
}
