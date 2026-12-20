// W4 LAN web console. Only simple Tiptap text can be edited.
// Month aggregates and complex rich text remain read-only for data safety.
import 'dart:async';

import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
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
          if (running && pending != null)
            _PairPrompt(service: service, request: pending),
          const Card(child: Padding(padding: EdgeInsets.all(14), child: Text(
            '当前为 W4 安全测试版：电脑经手机配对后可新建和编辑简单文本日记。'
            '原有含图片、复杂富文本及月度聚合日记仍然只读，避免不完整编辑器破坏内容。'))),
          const SizedBox(height: 8),
          Card(key: ObjectKey(service), child: Column(children: [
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
            _AddressGuide(
              key: ObjectKey(service),
              phase: phase,
              address: running ? service.address : null,
            ),
            if (running) ...[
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

// Compare successful bindings only within this page. A connection count
// change is not evidence of a Wi-Fi change, and a failed start has no URL.
class _AddressGuide extends StatefulWidget {
  const _AddressGuide({
    required super.key,
    required this.phase,
    required this.address,
  });

  final ModLanPhase phase;
  final String? address;

  @override
  State<_AddressGuide> createState() => _AddressGuideState();
}

class _AddressGuideState extends State<_AddressGuide> {
  String? _previousBinding;

  @override
  void didUpdateWidget(_AddressGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != null && widget.address != oldWidget.address) {
      _previousBinding = oldWidget.address;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n.dailynotesNavigation;
    final address = widget.address;
    if (address == null) {
      final message = switch (widget.phase) {
        ModLanPhase.idle ||
        ModLanPhase.stopped ||
        ModLanPhase.startFailed => text.lanAddressMissing,
        ModLanPhase.running => text.lanAddressUnbound,
        _ => null,
      };
      return message == null
          ? const SizedBox.shrink()
          : ListTile(title: Semantics(liveRegion: true, child: Text(message)));
    }
    return ListTile(
      title: Text(text.lanAddressTitle),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_previousBinding != null && _previousBinding != address)
            Semantics(liveRegion: true, child: Text(text.lanAddressChanged)),
          SelectableText(address, key: ValueKey(address)),
          Text(text.lanAddressManual),
          const SizedBox(height: 8),
          Text(text.lanAddressRestart),
        ],
      ),
    );
  }
}

/// Show a pending request at the existing entry point, without exposing its
/// verification code or making the shortcut itself an approval action.
class ModLanShortcut extends StatelessWidget {
  const ModLanShortcut({super.key, this.page = const ModLanWebPage()});

  final ModLanWebPage page;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.computer),
    title: const Text('局域网 Web 工作台'),
    subtitle: ValueListenableBuilder(
      valueListenable: page.service.pendingPair,
      builder: (context, request, _) => request == null
          ? const Text('仅在可信 Wi-Fi 使用 · 配对后可编辑简单文本日记')
          : _PairPrompt(service: page.service, request: request, summary: true),
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    ),
  );
}

class _PairPrompt extends StatefulWidget {
  _PairPrompt({required this.service, required this.request, this.summary = false})
    : super(key: ObjectKey(request));

  final ModLanServer service;
  final ModLanPairingRequest request;
  final bool summary;

  @override
  State<_PairPrompt> createState() => _PairPromptState();
}

class _PairPromptState extends State<_PairPrompt> with WidgetsBindingObserver {
  Timer? _timer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final remaining = widget.request.expiresAt.difference(DateTime.now());
    _expired = remaining <= Duration.zero;
    if (!_expired) _timer = Timer(remaining, _expire);
  }

  void _expire() {
    if (mounted && !_expired) setState(() => _expired = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !DateTime.now().isBefore(widget.request.expiresAt)) {
      _expire();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _decide(bool allow) {
    if (!mounted || _expired) return;
    final service = widget.service;
    final request = widget.request;
    if (!identical(service.pendingPair.value, request) ||
        service.phase.value != ModLanPhase.running) {
      return;
    }
    if (!DateTime.now().isBefore(request.expiresAt)) {
      _expire();
      return;
    }
    if (allow) {
      service.approve(request.id);
    } else {
      service.reject(request.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.l10n.dailynotesNavigation;
    if (widget.summary) {
      return Semantics(
        liveRegion: true,
        child: Text(_expired ? labels.lanRequestExpired : labels.lanReviewRequest),
      );
    }
    if (_expired) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.timer_off_outlined),
          title: Semantics(liveRegion: true, child: Text(labels.lanRequestExpired)),
        ),
      );
    }
    final request = widget.request;
    final time = request.receivedAt;
    final stamp = '${TimeFormat.isoDate(time)} ${TimeFormat.timeHms(time)}';
    final typography = context.theme.typography;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(labels.lanRequestTitle, style: typography.titleMedium.emphasized.onSurface),
            ),
            const SizedBox(height: 8),
            Text('IP ${request.address}'),
            Text(labels.lanRequestedAt(time: stamp)),
            Text(labels.lanBrowser(browser: request.userAgent), maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(labels.lanCode(code: request.code), style: typography.titleLarge.onSurface),
            Text(labels.lanCheckRequest),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(onPressed: () => _decide(false), child: Text(labels.lanReject)),
                FilledButton(onPressed: () => _decide(true), child: Text(labels.lanAllowOnce)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
