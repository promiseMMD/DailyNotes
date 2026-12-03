import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/src/data/model/sync_provider.dart';
import 'package:moodiary_sync/src/data/nutstore_webdav_policy.dart';
import 'package:moodiary_sync/src/data/sync.dart';
import 'package:moodiary_sync/src/data/webdav_connection_probe.dart';

class WebDavConnectionPage extends StatefulWidget {
  const WebDavConnectionPage({
    super.key,
    required this.initial,
    required this.configured,
    required this.saveOptions,
    required this.clearOptions,
    this.testOptions = probeWebDavConnection,
  });

  final List<String> initial;
  final bool configured;
  final Future<void> Function(List<String>) saveOptions;
  final Future<void> Function() clearOptions;
  final Future<void> Function(List<String>) testOptions;

  @override
  State<WebDavConnectionPage> createState() => _WebDavConnectionPageState();

  static Future<bool?> show(BuildContext context) async {
    final backend = getIt<IRemoteSyncBackend>(
      instanceName: SyncProviderIds.webdav,
    );
    late final (List<String>, bool) settings;
    try {
      settings = await (backend.savedOptions(), backend.isReady()).wait;
    } catch (_) {
      if (context.mounted) {
        toast.error(message: context.l10n.sync.overviewConfigurationUnknown);
      }
      return null;
    }
    if (!context.mounted) return null;
    final (initial, configured) = settings;
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WebDavConnectionPage(
          initial: initial,
          configured: configured,
          saveOptions: backend.saveOptions,
          clearOptions: backend.clearOptions,
        ),
      ),
    );
  }
}

enum _ProbeState { untested, testing, connected, failed }

class _WebDavConnectionPageState extends State<WebDavConnectionPage> {
  late final TextEditingController _url;
  late final TextEditingController _user;
  late final TextEditingController _password;
  var _probe = _ProbeState.untested;
  bool _saving = false;
  bool _edited = false;
  String? _urlError;
  String? _userError;
  String? _passwordError;
  String? _saveError;

  bool get _busy => _saving || _probe == _ProbeState.testing;

  @override
  void initState() {
    super.initState();
    String at(int i) => widget.initial.length > i ? widget.initial[i] : '';
    _url = TextEditingController(text: at(0));
    _user = TextEditingController(text: at(1));
    _password = TextEditingController(text: at(2));
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  void _changed(String _) => setState(() {
    _edited = true;
    _probe = _ProbeState.untested;
    _urlError = _userError = _passwordError = _saveError = null;
  });

  List<String>? _validatedOptions({required bool forTest}) {
    final t = context.l10n.sync;
    final url = _url.text.trim();
    final uri = Uri.tryParse(url);
    final username = _user.text.trim();
    final password = _password.text;
    final official = NutstoreWebDavPolicy.isOfficialHost(url);
    setState(() {
      _urlError = url.isEmpty
          ? t.fieldRequired(field: t.webdavOptionServer)
          : uri == null ||
                !(uri.isScheme('http') || uri.isScheme('https')) ||
                uri.host.isEmpty ||
                uri.userInfo.isNotEmpty ||
                uri.hasQuery ||
                uri.hasFragment
          ? t.fieldInvalidUrl
          : official && !NutstoreWebDavPolicy.isSupportedEndpoint(url)
          ? t.webdavOfficialEndpoint
          : forTest && !uri.isScheme('https')
          ? t.webdavTestHttpsOnly
          : null;
      _userError = username.isEmpty
          ? t.fieldRequired(field: t.webdavOptionUsername)
          : null;
      _passwordError = official && password.isEmpty
          ? t.fieldRequired(field: t.webdavAppPassword)
          : null;
      _saveError = null;
    });
    if (_urlError != null || _userError != null || _passwordError != null) {
      return null;
    }
    return [url, username, password];
  }

  Future<void> _test() async {
    if (_busy) return;
    final options = _validatedOptions(forTest: true);
    if (options == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _probe = _ProbeState.testing);
    var success = false;
    try {
      await widget.testOptions(options);
      success = true;
    } catch (_) {
      // Display no endpoint, credentials or raw network exceptions.
    }
    if (!mounted) return;
    setState(
      () => _probe = success ? _ProbeState.connected : _ProbeState.failed,
    );
  }

  Future<void> _persist(Future<void> Function() operation) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = context.l10n.sync.webdavSaveFailed;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(true);
  }

  Future<void> _save() async {
    if (_busy) return;
    final options = _validatedOptions(forTest: false);
    if (options != null) await _persist(() => widget.saveOptions(options));
  }

  Future<void> _clear() async {
    final t = context.l10n.sync;
    final confirmed = await MAlert.confirm(
      context,
      title: t.configClearConfirmTitle,
      message: t.configClearConfirmMessage,
      confirmLabel: t.configClear,
      isDestructive: true,
    );
    if (confirmed && mounted) await _persist(widget.clearOptions);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n.sync;
    final status = switch (_probe) {
      .untested =>
        !_edited && !widget.configured
            ? t.backupSyncWebdavNoOption
            : t.webdavUntested,
      .testing => t.testing,
      .connected => t.webdavReadAccessConfirmed,
      .failed => t.webdavProbeFailed,
    };
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(t.webdavConnectionSettings)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(LucideIcons.cloud),
                title: Text(t.webdavService),
                subtitle: Text(status),
              ),
              const SizedBox(height: 12),
              MField(
                controller: _url,
                label: t.webdavOptionServer,
                hintText: NutstoreWebDavPolicy.officialUrl,
                errorText: _urlError,
                enabled: !_busy,
                keyboardType: .url,
                textInputAction: .next,
                onChanged: _changed,
              ),
              const SizedBox(height: 12),
              MField(
                controller: _user,
                label: t.webdavOptionUsername,
                errorText: _userError,
                enabled: !_busy,
                textInputAction: .next,
                onChanged: _changed,
              ),
              const SizedBox(height: 12),
              MField(
                controller: _password,
                label: t.webdavAppPassword,
                hintText: t.webdavAppPasswordHint,
                errorText: _passwordError,
                enabled: !_busy,
                obscureText: true,
                showClear: false,
                onChanged: _changed,
              ),
              if (widget.configured)
                ExpansionTile(
                  title: Text(t.webdavAdvanced),
                  children: [
                    MDangerRow(
                      label: t.configClear,
                      onPressed: _busy ? null : _clear,
                    ),
                  ],
                ),
              if (_saveError case final message?)
                Text(message, style: context.theme.typography.bodySmall.error),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : _test,
                    child: Text(t.testConnection),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: Text(t.webdavSaveConfiguration),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
