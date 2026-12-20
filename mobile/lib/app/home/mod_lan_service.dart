// Moodiary 3.0 LAN workspace W1 — read-only authenticated transport milestone.
// No writes are exposed until Tiptap-compatible edit operations and the
// month/block revision model are available; this is intentional P0 protection.
// HTTP on trusted WLAN is NOT encrypted; pairing cannot prevent interception.
import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_files/moodiary_files.dart';
import 'package:moodiary_models/moodiary_models.dart';

import '../dailynotes/data/daily_notes_store.dart';
import 'mod_continuous.dart' show ModDiary;
import 'mod_monthly_index.dart';
import 'mod_lan_events.dart';
import 'mod_lan_write.dart';
import 'mod_month_store.dart';
import 'mod_lan_month_http.dart';
import 'mod_month_updates.dart';
import 'mod_lan_image_staging.dart';
import 'mod_lan_image_decoder.dart';
import 'mod_lan_image_policy.dart';
import 'mod_lan_image_attach.dart';
import 'mod_lan_rich.dart';

String modLanRandomHex([int bytes = 24]) {
  final random = Random.secure();
  return List<int>.generate(bytes, (_) => random.nextInt(256))
      .map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class ModLanPairingRequest {
  final String id;
  final String code;
  final String address;
  final String userAgent;
  final DateTime receivedAt;
  final DateTime expiresAt;
  const ModLanPairingRequest({required this.id, required this.code,
    required this.address, required this.userAgent, required this.receivedAt,
    required this.expiresAt});
}

class _PairState {
  final ModLanPairingRequest request;
  bool approved = false;
  bool rejected = false;
  _LanSession? granted;
  _PairState(this.request);
}

class _LanSession {
  final String id;
  final String csrf;
  final DateTime created;
  DateTime active;
  Object? tagGrant;
  _LanSession(this.id, this.csrf, DateTime now)
    : created = now, active = now;

  bool expired(DateTime now) =>
      now.difference(created) > const Duration(hours: 12) ||
      now.difference(active) > const Duration(minutes: 45);
}

class ModLanPolicy {
  static bool isWlanInterfaceName(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('wlan') || lower.startsWith('wifi');
  }

  static bool isPrivateIPv4(String text) {
    final parts = text.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((v) => v == null || v < 0 || v > 255)) {
      return false;
    }
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 || (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  static bool validSameOrigin({required String host, required String? origin,
    required String authority, required bool mutation}) {
    if (host != authority) return false;
    if (!mutation) return origin == null || origin == 'http://$authority';
    return origin == 'http://$authority';
  }
}

enum ModLanPhase { idle, starting, running, stopping, stopped, startFailed, stopFailed }

/// Runs on the same Flutter engine as DiaryRepository. A native foreground
/// service retains the process during ordinary lock-screen use; this is NOT
/// a claim of survival after a system force-stop or engine termination.
class ModLanServer {
  ModLanServer._() : _port = 11220;

  @visibleForTesting
  ModLanServer.loopback(HttpServer server) : _port = server.port {
    if (!server.address.isLoopback) throw ArgumentError('loopback only');
    _server = server;
    _localIp = server.address.address;
    running.value = true;
    _phase.value = ModLanPhase.running;
    unawaited(_accept(server));
  }

  DailyNotesStore? _notes;
  final tagChanges = ValueNotifier<int>(0);

  void attachNoteStore(DailyNotesStore store) {
    for (final session in _sessions.values) {
      _disableTags(session);
    }
    _notes = store;
    tagChanges.value++;
  }

  void detachNoteStore(DailyNotesStore? store) {
    if (store == null || !identical(_notes, store)) return;
    _notes = null;
    for (final session in _sessions.values) {
      _disableTags(session);
    }
  }

  void _disableTags(_LanSession session) {
    if (session.tagGrant == null) return;
    session.tagGrant = null;
    for (final entry in _webSockets.entries.toList()) {
      if (entry.value != session.id) continue;
      try {
        entry.key.add(jsonEncode({'type': 'note-tags-invalidated'}));
      } catch (_) {
        unawaited(entry.key.close());
      }
    }
  }

  bool _current(_LanSession session) =>
      isRunning && running.value && !_stopping &&
      identical(_sessions[session.id], session) &&
      !session.expired(DateTime.now()) && _notes?.isOpen == true;

  // Capture the displayed session so an old switch cannot grant its successor.
  ({bool enabled, ValueChanged<bool> change})? get noteTagControl {
    final session = _sessions.values.singleOrNull;
    if (session == null || !_current(session)) return null;
    return (
      enabled: session.tagGrant != null,
      change: (bool enabled) {
        if (!_current(session)) return;
        if (enabled) {
          session.tagGrant = Object();
        } else {
          _disableTags(session);
        }
        tagChanges.value++;
      },
    );
  }

  static final instance = ModLanServer._();
  static const _serviceChannel = MethodChannel('moodiary.mod/lan_foreground');
  final int _port;

  final ValueNotifier<bool> running = ValueNotifier(false);
  // This state outlives the route. Revocation begins before close completes.
  final _phase = ValueNotifier(ModLanPhase.idle);
  ValueListenable<ModLanPhase> get phase => _phase;
  final ValueNotifier<ModLanPairingRequest?> pendingPair = ValueNotifier(null);
  final ValueNotifier<int> connections = ValueNotifier(0);
  HttpServer? _server;
  String? _localIp;
  final Map<String, _PairState> _pairs = {};
  final Map<String, _LanSession> _sessions = {};
  ModLanImageStaging? _imageStaging;

  // Only app-private cache is used, never phone public Downloads/Photos.
  static String get _imageStagingCache =>
      AppFiles.getCachePath('moodiary-v3-lan-stage');
  final Map<String, List<DateTime>> _attempts = {};
  bool get _stopping => _phase.value == ModLanPhase.stopping;
  Future<void> Function()? _pendingStop;
  ModLanEventHub _hub = ModLanEventHub();
  StreamSubscription<DiaryEvent>? _diaryEventsSubscription;
  final Map<WebSocket, String> _webSockets = {};
  ModLanWriteService get _writer => ModLanWriteService(getIt<DiaryRepository>());
  ModLanRichWriter get _richWriter => ModLanRichWriter(getIt<DiaryRepository>());

  // Called only after a successful SQLite commit. Notification failure cannot
  // turn an already saved block into an apparent failed write.
  void notifyMonthCommitted(String topicId) {
    ModMonthUpdates.publish(topicId);
    if (_server != null && !_stopping) {
      try { _hub.publish(kind: 'updated', id: topicId, source: 'local'); }
      catch (_) { /* A disconnect does not roll back a committed record. */ }
    }
  }

  void _publishDiaryEvent(DiaryEvent event) {
    switch (event) {
      case DiaryCreated(:final diary, :final fromSync):
        _hub.publish(kind: 'created', id: diary.id,
            source: fromSync ? 'cloud' : 'local');
      case DiaryUpdated(:final diary, :final fromSync):
        _hub.publish(kind: 'updated', id: diary.id,
            source: fromSync ? 'cloud' : 'local');
      case DiaryDeleted(:final id, :final fromSync):
        _hub.publish(kind: 'deleted', id: id,
            source: fromSync ? 'cloud' : 'local');
    }
  }

  void _closeWebSockets() {
    for (final socket in _webSockets.keys.toList()) {
      unawaited(socket.close(WebSocketStatus.policyViolation, 'session revoked'));
    }
    _webSockets.clear();
  }

  String? get address => _localIp == null ? null : 'http://$_localIp:$_port';
  bool get isRunning => _server != null;

  static Future<InternetAddress> _wifiAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4, includeLoopback: false);
    for (final nic in interfaces) {
      if (!ModLanPolicy.isWlanInterfaceName(nic.name)) continue;
      for (final addr in nic.addresses) {
        if (ModLanPolicy.isPrivateIPv4(addr.address)) return addr;
      }
    }
    throw StateError('未检测到可信的 Wi-Fi IPv4 接口；不会监听所有网络接口');
  }

  Future<String> start() async {
    if (_phase.value == ModLanPhase.starting || _stopping || _pendingStop != null) {
      throw StateError('LAN service transition pending');
    }
    if (_server != null) return address!;
    _phase.value = ModLanPhase.starting;
    try {
      return await _start();
    } catch (_) {
      if (_phase.value != ModLanPhase.stopFailed) {
        _phase.value = ModLanPhase.startFailed;
      }
      rethrow;
    }
  }

  Future<String> _start() async {
    final ip = await _wifiAddress();
    // The user pressed Start in the visible app; background starts are blocked.
    await _serviceChannel.invokeMethod<void>('start');
    try {
      final root = Directory(_imageStagingCache);
      // A previous force-stop may leave temporary bytes on disk; no staged
      // IDs are persisted across server restarts. Clean this dedicated
      // workspace before accepting new connections.
      if (await root.exists()) await root.delete(recursive: true);
      await root.create(recursive: true);
      _imageStaging = ModLanImageStaging(
        privateCacheRoot: root,
        verifyDecodedImage: modLanVerifyDecodedImage,
      );
      final server = await HttpServer.bind(ip, _port, shared: false);
      _server = server;
      _localIp = ip.address;
      _hub = ModLanEventHub();
      _diaryEventsSubscription = getIt<DiaryRepository>()
          .diaryEvents.listen(_publishDiaryEvent);
      running.value = true;
      _phase.value = ModLanPhase.running;
      unawaited(_accept(server));
      return address!;
    } catch (_) {
      // If binding succeeded but setup failed, also close the bound listener.
      await _finishStop();
      rethrow;
    }
  }

  Future<void> stop() async {
    if (_stopping || (_server == null && _pendingStop == null)) return;
    await _finishStop();
  }

  Future<void> _finishStop() async {
    _phase.value = ModLanPhase.stopping;
    try {
      _pendingStop ??= _beginStop();
      await _pendingStop!();
      _pendingStop = null;
      _phase.value = ModLanPhase.stopped;
    } catch (_) {
      _phase.value = ModLanPhase.stopFailed;
      rethrow;
    }
  }

  // Revoke once, retaining only unfinished cleanup for an explicit retry.
  Future<void> Function() _beginStop() {
    running.value = false;
    var server = _server;
    final loopback = server?.address.isLoopback == true;
    _server = null;
    _localIp = null;
    _pairs.clear();
    _closeWebSockets();
    _sessions.clear();
    var imageStaging = _imageStaging;
    _imageStaging = null;
    _attempts.clear();
    connections.value = 0;
    pendingPair.value = null;
    return () async {
      await _diaryEventsSubscription?.cancel();
      _diaryEventsSubscription = null;
      await server?.close(force: true);
      server = null;
      try {
        await imageStaging?.close();
      } on ModLanImagePolicyException {
        // A request is still finishing; its stream owns temporary cleanup.
        // Do not delete a directory while a stream may still write into it.
      }
      imageStaging = null;
      await _hub.close();
      if (!loopback) await _serviceChannel.invokeMethod<void>('stop');
    };
  }

  void approve(String id) {
    final pair = _pairs[id];
    if (pair == null || DateTime.now().isAfter(pair.request.expiresAt)) return;
    _closeWebSockets();
    final oldSessionIds = _sessions.keys.toList(growable: false);
    for (final oldId in oldSessionIds) {
      unawaited(_imageStaging?.revokeSession(oldId).catchError((Object _) {}) ??
          Future<void>.value());
    }
    _sessions.clear(); // Only one authorized browser at a time.
    final now = DateTime.now();
    final sess = _LanSession(modLanRandomHex(), modLanRandomHex(), now);
    pair.granted = sess;
    pair.approved = true;
    _sessions[sess.id] = sess;
    tagChanges.value++;
    connections.value = _sessions.length;
    pendingPair.value = null;
  }

  void reject(String id) {
    final pair = _pairs[id];
    if (pair == null) return;
    pair.rejected = true;
    pendingPair.value = null;
  }

  void revokeAll() {
    _closeWebSockets();
    for (final oldId in _sessions.keys.toList()) {
      unawaited(_imageStaging?.revokeSession(oldId).catchError((Object _) {}) ??
          Future<void>.value());
    }
    _sessions.clear();
    connections.value = 0;
  }

  Future<void> _accept(HttpServer server) async {
    try {
      await for (final request in server) {
        unawaited(_handle(request).catchError((Object _) async {
          try {
            request.response.statusCode = HttpStatus.internalServerError;
            await request.response.close();
          } catch (_) {}
        }));
      }
    } catch (_) {
      // Both an interrupted stream and an unexpected end require shutdown.
    } finally {
      if (!_stopping && identical(server, _server)) {
        try { await stop(); } catch (_) { /* Reported through phase. */ }
      }
    }
  }

  bool _originAllowed(HttpRequest r) => ModLanPolicy.validSameOrigin(
    host: r.headers.value(HttpHeaders.hostHeader) ?? '',
    origin: r.headers.value('origin'),
    authority: '${_localIp ?? ''}:$_port',
    mutation: r.method != 'GET' && r.method != 'HEAD');

  _LanSession? _session(HttpRequest r) {
    final cookie = r.cookies.where((c) => c.name == 'moodiary_lan').firstOrNull;
    if (cookie == null) return null;
    final s = _sessions[cookie.value];
    if (s == null) return null;
    if (s.expired(DateTime.now())) {
      _sessions.remove(cookie.value);
      connections.value = _sessions.length;
      return null;
    }
    s.active = DateTime.now();
    return s;
  }

  void _headers(HttpResponse res) {
    res.headers.set(HttpHeaders.cacheControlHeader, 'no-store, max-age=0');
    res.headers.set('X-Content-Type-Options', 'nosniff');
    res.headers.set('Referrer-Policy', 'no-referrer');
    res.headers.set('X-Frame-Options', 'DENY');
    res.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    res.headers.set('Content-Security-Policy',
      "default-src 'none'; script-src 'self'; style-src 'self'; "
      "connect-src 'self' ws://${_localIp ?? '127.0.0.1'}:$_port; "
      "img-src 'self'; base-uri 'none'; "
      "form-action 'none'; frame-ancestors 'none'");
  }

  Future<void> _json(HttpRequest req, int status, Object data, {String? cookie}) async {
    final res = req.response;
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    if (cookie != null) res.headers.set('Set-Cookie', cookie);
    res.write(jsonEncode(data));
    await res.close();
  }

  Future<void> _asset(HttpRequest req, String text, String type) async {
    req.response.headers.contentType = ContentType.parse(type);
    req.response.write(text);
    await req.response.close();
  }

  Future<Map<String, dynamic>> _readJson(HttpRequest r) async {
    if (r.headers.contentType?.mimeType != 'application/json') {
      throw const ModLanWriteException(415, 'json_content_type_required');
    }
    final builder = BytesBuilder(copy: false);
    var count = 0;
    await for (final chunk in r) {
      count += chunk.length;
      if (count > 262144) {
        throw const ModLanWriteException(413, 'request_too_large');
      }
      builder.add(chunk);
    }
    try {
      final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      throw const ModLanWriteException(400, 'bad_json');
    }
    throw const ModLanWriteException(400, 'bad_json');
  }

  Map<String, Object> _diaryDto(Diary d) => {
    'id': d.id,
    'title': d.title,
    'text': d.contentText,
    'revision': ModLanWriteSafety.revision(d),
    'editable': ModLanWriteSafety.canEdit(d) && !ModDiary.isTopic(d) && !ModDiary.isChild(d),
    'lastModified': d.lastModified.toIso8601String(),
  };

  Map<String, Object?> _richDto(Diary d) {
    final safe = ModLanRichDocument.canEdit(d);
    return {
      'id': d.id, 'title': d.title, 'text': d.contentText,
      'revision': ModLanWriteSafety.revision(d),
      'editable': safe,
      'document': safe ? ModLanRichDocument.editableDocument(d) : null,
      'lastModified': d.lastModified.toIso8601String(),
    };
  }

  Future<void> _noteTags(HttpRequest r, _LanSession session) async {
    final store = _notes;
    final grant = session.tagGrant;
    void checkAccess() {
      if (grant == null || !identical(grant, session.tagGrant) ||
          !identical(store, _notes) || !_current(session)) {
        throw const ModLanWriteException(403, 'note_tags_disabled');
      }
    }

    try {
      checkAccess();
      if (store == null) throw const ModLanWriteException(403, 'note_tags_disabled');
      if (r.method == 'GET') {
        return _json(r, 200, [
          for (final note in store.unarchivedNotes)
            {
              'id': note.id,
              'title': note.title,
              'folderPath': note.folderId == null
                  ? null : store.folderPathSnapshot(note.folderId)?.path,
              'revision': note.storageRevision,
            },
        ]);
      }
      if (r.method != 'POST') throw const ModLanWriteException(405, 'method');
      if (r.headers.value('x-moodiary-csrf') != session.csrf) {
        throw const ModLanWriteException(403, 'csrf_required');
      }
      final data = await _readJson(r);
      checkAccess();
      final id = data['id'];
      final tag = data['tag'];
      final revision = data['revision'];
      if (data.length != 3 || id is! String || tag is! String || revision is! int) {
        throw const ModLanWriteException(400, 'invalid_tag_request');
      }
      final changed = await store.appendNoteTag(id, tag,
          expectedRevision: revision, checkAccess: checkAccess);
      return _json(r, 200, {'changed': changed});
    } on ModLanWriteException catch (e) {
      return _json(r, e.status, {'error': e.code});
    } on DailyNoteRevisionConflict {
      return _json(r, 409, {'error': 'note_unavailable_or_changed'});
    } on ArgumentError {
      return _json(r, 400, {'error': 'invalid_tag'});
    } catch (_) {
      return _json(r, 500, {'error': 'note_tags_failed'});
    }
  }

  Future<void> _handle(HttpRequest r) async {
    _headers(r.response);
    if (!_originAllowed(r)) {
      await _json(r, HttpStatus.forbidden, {'error': 'unsafe_origin'});
      return;
    }
    final path = r.uri.path;
    if (r.method == 'GET' && path == '/') {
      await _asset(r, _page, 'text/html; charset=utf-8');
      return;
    }
    if (r.method == 'GET' && path == '/app.js') {
      await _asset(r, _script, 'application/javascript; charset=utf-8');
      return;
    }
    if (r.method == 'GET' && path == '/style.css') {
      await _asset(r, _css, 'text/css; charset=utf-8');
      return;
    }
    if (r.method == 'POST' && path == '/api/pair/request') {
      if (!_rateAllowed(r.connectionInfo?.remoteAddress.address ?? 'unknown')) {
        await _json(r, 429, {'error': 'too_many_requests'});
        return;
      }
      final now = DateTime.now();
      if (pendingPair.value != null && now.isBefore(pendingPair.value!.expiresAt)) {
        await _json(r, 429, {'error': 'pairing_pending'});
        return;
      }
      final code = (Random.secure().nextInt(900000) + 100000).toString();
      final id = modLanRandomHex(16);
      final request = ModLanPairingRequest(
        id: id, code: code,
        receivedAt: now,
        address: r.connectionInfo?.remoteAddress.address ?? 'unknown',
        userAgent: (r.headers.value('user-agent') ?? '未知浏览器').substring(
          0, min((r.headers.value('user-agent') ?? '未知浏览器').length, 100)),
        expiresAt: now.add(const Duration(seconds: 60)));
      _pairs.removeWhere((_, value) => now.isAfter(value.request.expiresAt));
      _pairs[id] = _PairState(request);
      pendingPair.value = request;
      await _json(r, HttpStatus.accepted, {'id': id, 'code': code});
      return;
    }
    if (r.method == 'GET' && path == '/api/pair/status') {
      final id = r.uri.queryParameters['id'];
      final state = _pairs[id];
      // Pairing grants must only be claimed by the requesting client.
      // HTTP does not defend against on-path impersonation; this prevents
      // unrelated LAN guests from redeeming a leaked pending request ID.
      if (state != null &&
          (state.request.address != r.connectionInfo?.remoteAddress.address ||
           state.request.userAgent != (r.headers.value('user-agent') ?? '未知浏览器')
               .substring(0, min((r.headers.value('user-agent') ?? '未知浏览器').length, 100)))) {
        await _json(r, HttpStatus.forbidden, {'error': 'pair_request_mismatch'});
        return;
      }
      if (state == null || DateTime.now().isAfter(state.request.expiresAt)) {
        await _json(r, 410, {'state': 'expired'});
        return;
      }
      if (state.rejected) {
        _pairs.remove(id);
        await _json(r, 403, {'state': 'rejected'});
        return;
      }
      if (!state.approved || state.granted == null) {
        await _json(r, 200, {'state': 'waiting'});
        return;
      }
      final session = state.granted!;
      _pairs.remove(id);
      await _json(r, 200, {'state': 'approved'},
        cookie: 'moodiary_lan=${session.id}; Path=/; HttpOnly; SameSite=Strict; Max-Age=43200');
      return;
    }
    final session = _session(r);
    if (r.method == 'GET' && path == '/api/session') {
      await _json(r, 200, session == null ? {'authorized': false} :
          {'authorized': true, 'csrf': session.csrf, 'mode': 'w6_rich_json_api_with_safe_text_editor'});
      return;
    }
    if (session == null) {
      await _json(r, HttpStatus.unauthorized, {'error': 'pairing_required'});
      return;
    }
    if (path == '/api/note-tags') {
      return _noteTags(r, session);
    }
    // Static Tiptap app files are *only* served after phone pairing.
    // Restrict names; never construct an arbitrary filesystem path from a URL.
    if (r.method == 'GET' && path == '/lan-editor') {
      r.response.headers.set(HttpHeaders.locationHeader, '/lan-editor/');
      r.response.statusCode = HttpStatus.found;
      await r.response.close();
      return;
    }
    if (r.method == 'GET' && path == '/lan-editor/') {
      await _asset(r, await rootBundle.loadString('assets/lan/index.html'),
          'text/html; charset=utf-8');
      return;
    }
    if (r.method == 'GET' && (path == '/lan-editor/lan.js' ||
        path == '/lan-editor/lan.css' ||
        RegExp(r'^/lan-editor/lan-chunk-[a-zA-Z0-9_-]+\.js$').hasMatch(path))) {
      final name = path.split('/').last;
      await _asset(r, await rootBundle.loadString('assets/lan/$name'),
          name.endsWith('.css') ? 'text/css; charset=utf-8'
              : 'application/javascript; charset=utf-8');
      return;
    }
    if (path == ModLanMonthHttp.topicsPath ||
        path.startsWith(ModLanMonthHttp.prefix)) {
      final months = ModLanMonthHttp(
        store: ModMonthStore(getIt<MoodiaryDatabase>()),
        repository: getIt<DiaryRepository>(),
        onCommitted: notifyMonthCommitted,
      );
      await months.tryHandle(r,
        authority: '${_localIp ?? ''}:$_port',
        csrfToken: session.csrf,
        isSessionActive: () => _sessions[session.id] == session &&
            !session.expired(DateTime.now()) && isRunning,
      );
      return;
    }
    if (r.method == 'GET' && path == '/api/events') {
      await _serveEvents(r, session);
      return;
    }
    if (r.method == 'POST' && path.startsWith('/api/media/attach/') &&
        r.uri.pathSegments.length == 4) {
      // Same-origin and phone session approval were already verified.
      if (r.headers.value('x-moodiary-csrf') != session.csrf) {
        await _json(r, HttpStatus.forbidden, {'error': 'csrf_required'});
        return;
      }
      final staging = _imageStaging;
      if (staging == null) {
        await _json(r, HttpStatus.serviceUnavailable,
            {'error': 'upload_service_stopped'});
        return;
      }
      try {
        final input = await _readJson(r);
        final stageId = input['stagingId'];
        final revision = input['revision'];
        if (stageId is! String || revision is! String) {
          throw const ModLanImagePolicyException(
            422, 'invalid_image_attach_request',
          );
        }
        // This check is necessary after request-body parsing; the phone may
        // have revoked the session while the network request was in flight.
        if (_sessions[session.id] != session || staging != _imageStaging) {
          throw const ModLanImagePolicyException(403, 'session_revoked');
        }
        final writer = ModLanImageAttach(
          repository: getIt<DiaryRepository>(),
          staging: staging,
          isSessionActive: () =>
              _sessions[session.id] == session && _imageStaging == staging,
        );
        final updated = await writer.appendStagedImage(
          diaryId: r.uri.pathSegments[3],
          stageId: stageId,
          ownerSession: session.id,
          revision: revision,
        );
        // Only now can the browser report 'saved to phone'.
        await _json(r, HttpStatus.ok, {
          'state': 'saved_on_phone',
          'diaryId': updated.id,
          'revision': ModLanWriteSafety.revision(updated),
          'imageName': updated.imageName.last,
        });
      } on ModLanWriteException catch (e) {
        await _json(r, e.status, {'error': e.code});
      } on ModLanImagePolicyException catch (e) {
        await _json(r, e.status, {'error': e.code});
      } catch (_) {
        await _json(r, HttpStatus.internalServerError,
            {'error': 'image_attach_failed'});
      }
      return;
    }
    if (r.method == 'POST' && path == '/api/media/staged') {
      // Auth and same-origin were required above. Uploads additionally
      // require the SAME anti-CSRF proof as diary writes.
      if (r.headers.value('x-moodiary-csrf') != session.csrf) {
        await _json(r, HttpStatus.forbidden, {'error': 'csrf_required'});
        return;
      }
      final staging = _imageStaging;
      if (staging == null) {
        await _json(r, HttpStatus.serviceUnavailable,
            {'error': 'upload_service_stopped'});
        return;
      }
      try {
        final length = r.headers.contentLength;
        final uploaded = await staging.accept(
          ownerSession: session.id,
          contentType: r.headers.value(HttpHeaders.contentTypeHeader) ?? '',
          contentLength: length > 0 ? length : null,
          body: r.timeout(const Duration(seconds: 30)),
        );
        if (_sessions[session.id] != session || _imageStaging != staging) {
          await staging.revokeSession(session.id);
          await _json(r, HttpStatus.forbidden, {'error': 'session_revoked'});
          return;
        }
        // This acknowledges TEMPORARY STAGING ONLY, never a diary commit.
        await _json(r, HttpStatus.created, {
          'state': 'staged_not_attached',
          'stagingId': uploaded.id,
          'sha256': uploaded.sha256Hex,
          'size': uploaded.size,
          'mime': uploaded.mime,
          'expiresAt': uploaded.expiresAt.toIso8601String(),
        });
      } on ModLanImagePolicyException catch (error) {
        await _json(r, error.status, {'error': error.code});
      } on TimeoutException {
        await _json(r, HttpStatus.requestTimeout, {'error': 'image_timeout'});
      } catch (_) {
        await _json(r, HttpStatus.badRequest,
            {'error': 'image_upload_failed_no_ack'});
      }
      return;
    }
    if (r.method == 'GET' && path.startsWith('/api/rich/diaries/') &&
        r.uri.pathSegments.length == 4) {
      try {
        final diary = await _richWriter.load(r.uri.pathSegments[3]);
        if (ModDiary.isTopic(diary) || ModDiary.isChild(diary)) {
          throw const ModLanWriteException(409, 'long_record_write_not_ready');
        }
        await _json(r, HttpStatus.ok, _richDto(diary));
      } on ModLanWriteException catch (e) {
        await _json(r, e.status, {'error': e.code});
      }
      return;
    }
    if (r.method == 'POST' || r.method == 'PUT' || r.method == 'DELETE' || r.method == 'PATCH') {
      if (r.headers.value('x-moodiary-csrf') != session.csrf) {
        await _json(r, HttpStatus.forbidden, {'error': 'csrf_required'});
        return;
      }
      try {
        if (r.method == 'POST' && path == '/api/rich/diaries') {
          final diary = await _richWriter.create(await _readJson(r));
          await _json(r, HttpStatus.ok, _richDto(diary));
        } else if (r.method == 'PUT' && path.startsWith('/api/rich/diaries/') &&
            r.uri.pathSegments.length == 4) {
          final diary = await _richWriter.load(r.uri.pathSegments[3]);
          if (ModDiary.isTopic(diary) || ModDiary.isChild(diary)) {
            throw const ModLanWriteException(409, 'long_record_write_not_ready');
          }
          final updated = await _richWriter.update(diary.id, await _readJson(r));
          await _json(r, HttpStatus.ok, _richDto(updated));
        } else if (r.method == 'POST' && path == '/api/diaries') {
          final doc = await _writer.create(await _readJson(r));
          await _json(r, HttpStatus.ok, _diaryDto(doc));
        } else if (r.method == 'PUT' && path.startsWith('/api/diaries/') &&
            r.uri.pathSegments.length == 3) {
          final id = r.uri.pathSegments[2];
          final existing = await _writer.load(id);
          if (ModDiary.isTopic(existing) || ModDiary.isChild(existing)) {
            throw const ModLanWriteException(409, 'long_record_write_not_ready');
          }
          final updated = await _writer.update(id, await _readJson(r));
          await _json(r, HttpStatus.ok, _diaryDto(updated));
        } else {
          await _json(r, HttpStatus.methodNotAllowed, {'error': 'operation_not_ready'});
        }
      } on ModLanWriteException catch (e) {
        await _json(r, e.status, {'error': e.code});
      } on FormatException {
        await _json(r, HttpStatus.badRequest, {'error': 'invalid_payload'});
      } catch (_) {
        await _json(r, HttpStatus.internalServerError, {'error': 'write_failed_no_ack'});
      }
      return;
    }
    if (r.method == 'GET' && path.startsWith('/api/diaries/') &&
        r.uri.pathSegments.length == 3) {
      try {
        final diary = await _writer.load(r.uri.pathSegments[2]);
        if (ModDiary.isTopic(diary) || ModDiary.isChild(diary)) {
          throw const ModLanWriteException(409, 'long_record_write_not_ready');
        }
        await _json(r, HttpStatus.ok, _diaryDto(diary));
      } on ModLanWriteException catch (e) {
        await _json(r, e.status, {'error': e.code});
      }
      return;
    }
    if (r.method == 'GET' && path == '/api/diaries') {
      final all = await getIt<DiaryRepository>().getAllDiaries();
      final diaries = all.where((d) => d.show && !ModDiary.isTopic(d) &&
          !ModDiary.isChild(d)).toList()
        ..sort((a, b) => b.time.compareTo(a.time));
      await _json(r, 200, {'items': [for (final d in diaries.take(200)) {
        'id': d.id, 'title': d.title, 'preview': d.contentText,
        'date': d.time.toIso8601String(), 'lastModified': d.lastModified.toIso8601String(),
      }]});
      return;
    }
    if (r.method == 'GET' && path == '/api/months') {
      final all = await getIt<DiaryRepository>().getAllDiaries();
      final topics = all.where((d) => d.show && ModDiary.isTopic(d)).toList();
      final children = all.where((d) => d.show && ModDiary.isChild(d)).toList();
      await _json(r, 200, {'topics': [for (final topic in topics) {
        'id': topic.id, 'title': topic.title,
        'months': [for (final m in ModMonthlyIndex.fromChildDiaries(
            children.where((d) => ModDiary.topicIdOf(d) == topic.id))) {
          'month': m.key, 'days': m.recordedDays, 'count': m.recordCount,
          'preview': [for (final d in m.latestPreview) {
            'time': d.time.toIso8601String(), 'text': d.contentText,
          }],
        }],
      }]});
      return;
    }
    await _json(r, HttpStatus.notFound, {'error': 'not_found'});
  }

  Future<void> _serveEvents(HttpRequest r, _LanSession session) async {
    // A browser WebSocket sends an Origin header, unlike a normal GET.
    // Refuse cross-origin upgrades even when a session Cookie is present.
    if (r.headers.value('origin') != address ||
        !WebSocketTransformer.isUpgradeRequest(r)) {
      await _json(r, HttpStatus.forbidden, {'error': 'unsafe_websocket'});
      return;
    }
    final socket = await WebSocketTransformer.upgrade(r);
    _webSockets[socket] = session.id;
    final hub = _hub;
    final subscription = hub.changes.listen((change) {
      if (_sessions[session.id] != session || socket.readyState != WebSocket.open) {
        unawaited(socket.close(WebSocketStatus.policyViolation, 'authorization expired'));
        return;
      }
      socket.add(jsonEncode(change.toJson()));
    });
    try {
      socket.add(jsonEncode({
        'type': 'welcome', 'epoch': hub.epoch, 'sequence': hub.sequence,
      }));
      final since = int.tryParse(r.uri.queryParameters['since'] ?? '');
      final epoch = r.uri.queryParameters['epoch'];
      if (since == null || epoch != hub.epoch) {
        socket.add(jsonEncode({'type': 'reset', 'epoch': hub.epoch,
          'sequence': hub.sequence, 'reason': 'new_or_unknown_cursor'}));
      } else {
        final replay = hub.replayAfter(since);
        if (replay == null) {
          socket.add(jsonEncode({'type': 'reset', 'epoch': hub.epoch,
            'sequence': hub.sequence, 'reason': 'replay_window_expired'}));
        } else {
          for (final event in replay) {
            socket.add(jsonEncode(event.toJson()));
          }
        }
      }
      // Heartbeat refreshes the idle session; it is not a security token.
      final incoming = socket.listen((message) {
        if (message == 'ping') {
          if (_sessions[session.id] != session || session.expired(DateTime.now())) {
            unawaited(socket.close(WebSocketStatus.policyViolation, 'session expired'));
          } else {
            session.active = DateTime.now();
            socket.add(jsonEncode({'type': 'pong'}));
          }
        }
      });
      await incoming.asFuture<void>();
    } finally {
      await subscription.cancel();
      _webSockets.remove(socket);
      await socket.close();
    }
  }

  bool _rateAllowed(String ip) {
    final now = DateTime.now();
    final recent = _attempts.putIfAbsent(ip, () => []);
    recent.removeWhere((time) => now.difference(time) >= const Duration(minutes: 1));
    if (recent.length >= 3) return false;
    recent.add(now);
    return true;
  }
}

const _page = '''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>DailyNotes Web — W4 安全文本编辑</title><link rel="stylesheet" href="/style.css"></head>
<body><main><header><h1>DailyNotes Web</h1><small>W4 · 实时双向简单文本编辑测试版</small></header>
<section id="pair"><h2>连接手机</h2><p>请在手机 DailyNotes 里确认本次配对。</p>
<button id="pairButton">请求连接</button><p id="pairState"></p></section>
<section id="workspace" hidden><p id="conn" role="status">准备建立实时连接…</p><p><a href="/lan-editor/">打开日记与长期记录工作台</a></p><p id="lastSync" class="notice">正在读取手机列表…</p>
<div id="diaryLayouts" role="group" aria-label="工作台布局">
<button type="button" data-layout="columns" aria-pressed="true">三栏</button>
<button type="button" data-layout="compact" aria-pressed="false">双栏</button>
<button type="button" data-layout="focus" aria-pressed="false">专注</button>
</div>
<div id="diaryDesk" data-layout="columns"><nav>
<button data-view="diaries">普通日记</button><button data-view="months">长期记录（只读）</button>
<button id="toggleAppendTime" hidden>隐藏追加时间</button></nav>
<section id="editZone"><h2 id="editHeading">新建普通日记</h2>
<button type="button" id="locateDiary">定位当前日记</button>
<label>标题<input id="editTitle" aria-describedby="lengthWarning" autocomplete="off"></label>
<label>正文（本阶段仅支持无格式文本）<textarea id="editText" rows="9" aria-describedby="lengthWarning"></textarea></label>
<div id="lengthWarning" role="alert"></div>
<div id="liveReadState" class="notice" role="status"></div>
<div><button id="newEntry">新建</button><button id="saveEntry">保存到手机</button>
<button type="button" id="retryPreview" hidden>重试读取当前日记</button>
<button type="button" id="viewPhone" aria-expanded="false" aria-controls="phonePreview" hidden>查看手机内容（只读）</button>
<button type="button" id="reloadConflict" hidden>重新读取手机版本</button>
<span id="editStatus" class="notice" role="status">新建或选择普通日记编辑</span></div>
<section id="phonePreview" aria-labelledby="phoneHeading" hidden>
<h3 id="phoneHeading">手机内容（只读）</h3>
<div id="phoneState" role="status"></div>
<button type="button" id="retryPhone" hidden>重试</button>
<div id="phoneSnapshot" tabindex="0"></div>
</section></section>
<div id="records"></div></div><p class="notice">W4：简单无格式文本可安全新建和编辑；含图片、格式或其它节点的旧日记保持只读。完整 Tiptap 与图片上传尚未开放。</p></section>
<p class="notice">仅在可信私人局域网使用。HTTP 无传输加密，不能防止同网段流量窃听或篡改。</p></main>
<script src="/app.js" defer></script></body></html>''';

const _css = '''*{box-sizing:border-box}body{margin:0;background:#f6f7f8;color:#1b2734;font:16px system-ui,-apple-system,sans-serif}main{max-width:1000px;margin:4vh auto;padding:24px}header{display:flex;gap:24px;align-items:center;justify-content:space-between}h1{margin:0}section{background:white;border:1px solid #e2e7eb;border-radius:16px;padding:22px;margin:18px 0}button{border:1px solid #ccd5db;background:white;border-radius:10px;padding:12px 18px;font:inherit;cursor:pointer;margin:4px}button:hover{background:#edf5ff}.notice,small{color:#63727d;font-size:13px}.entry{padding:16px;border-bottom:1px solid #eee}.entry strong{display:block;margin-bottom:5px}.entry p{white-space:pre-wrap;word-break:break-word;color:#3c4b58}.entry time{color:#7a8893;font-size:12px}nav{margin:10px 0}#pairState{white-space:pre-wrap}label{display:block;margin:10px 0}input,textarea{display:block;width:100%;padding:10px;margin-top:5px;border:1px solid #ccd5db;border-radius:8px;font:inherit}#editZone[hidden]{display:none}button:disabled{opacity:.5;cursor:not-allowed}
.entry [role=group]{border-inline-start:2px solid #ccd5db;padding-inline-start:12px}
#phoneSnapshot{white-space:pre-wrap;overflow-wrap:anywhere;max-height:40vh;overflow:auto}
.entry time:not([hidden]) + .preview-day{display:none}
#workspace:not(:has(#records button[aria-current=true]:not([inert]))) #locateDiary{display:none}
button.entry{display:block;width:100%;margin:0;border-width:0 0 1px;border-radius:0;text-align:start;color:inherit;overflow-wrap:anywhere}
button.entry span{display:block;white-space:pre-wrap;margin:1em 0;color:#3c4b58}
#diaryLayouts{display:flex;gap:4px;flex-wrap:wrap;margin-bottom:14px}
#diaryLayouts button{padding:8px 14px;margin:0}
#diaryLayouts [aria-pressed=true]{background:#204c74;color:white;border-color:#204c74}
#workspace:has(#editZone[hidden]) #diaryLayouts,
#diaryDesk[data-layout=focus]:has(#editZone:not([hidden])) > :is(nav,#records){display:none}
#records button.entry[aria-current=true]{background:#edf5ff;box-shadow:inset 3px 0 #204c74}
#diaryDesk > *{min-width:0}
@media(min-width:960px){
 main:has(#workspace:not([hidden]) #editZone:not([hidden])){max-width:1440px}
 #diaryDesk:has(#editZone:not([hidden])){display:grid;align-items:start;gap:14px;
  grid-template:"nav list editor" auto / 160px minmax(220px,27%) minmax(0,1fr)}
 #diaryDesk[data-layout=compact]:has(#editZone:not([hidden])){
  grid-template:"nav editor" auto "list editor" 1fr / minmax(260px,30%) minmax(0,1fr)}
 #diaryDesk[data-layout=focus]:has(#editZone:not([hidden])){grid-template:"editor" auto / minmax(0,1fr)}
 #diaryDesk:has(#editZone:not([hidden])) nav{grid-area:nav;margin:0}
 #diaryDesk:has(#editZone:not([hidden])) #records{grid-area:list}
 #editZone{grid-area:editor;margin:0;overflow-wrap:anywhere}
 #editHeading{margin-top:0}
}''';

const _script = r'''(() => {
const q = id => document.getElementById(id);
const records = q('records');
// Retain detached list rows only for failed reads in this authorized page session.
const previousLists=new Map();
let currentView='diaries', generation=0, authorized=false;
let listUnverified=false;
let socket=null, reconnectTimer=null, heartbeat=null, retryDelay=1000;
let epoch=null, cursor=0, refreshTimer=null;
let csrf='', openedId=null, openedRevision=null, pendingCreateId=null, loaded=false, dirty=false, writeBusy=false;
let revisionConflict=false, composition=null;
// One in-memory comparison point for the bound diary, never an undo stack.
let confirmed=null;
// Single-line inputs strip line breaks and textareas normalize CRLF/CR.
// Round-trip the phone value while its visible representation is unchanged.
function draftValues(){
 const value=field=>composition?.field===field?composition.value:field.value;
 const title=value(editTitle),text=value(editText);
 if(!confirmed || confirmed.id!==openedId || confirmed.revision!==openedRevision)return {title,text};
 return {
  title:title===confirmed.title.replace(/[\r\n]/g,'')?confirmed.title:title,
  text:text===confirmed.text.replace(/\r\n?/g,'\n')?confirmed.text:text
 };
}
function matchesConfirmed(){
 if(!confirmed || confirmed.awaitingAck)return false;
 const {title,text}=draftValues();
 return confirmed.id===openedId && confirmed.revision===openedRevision &&
  confirmed.title===title && confirmed.text===text;
}
function matchesSavedContent(result,input){
 // Compact ACKs carry only the ID and revision. Check any returned snapshot
 // against the submitted values, never against edits made while awaiting it.
 if(result.title!==undefined && result.title!==input.title)return false;
 if(result.text===undefined || result.text===input.text)return true;
 // TiptapContent.wrapPlainText uses Dart LineSplitter; plainText joins
 // paragraphs with LF and strips MediaMarkup's reserved characters.
 return result.text===input.text.replace(/\r\n?/g,'\n').replace(/\n$/,'').replace(/[\uFDD0-\uFDEF]/g,'');
}
const newEntryNotice='请输入内容，然后保存到手机';
const composingNotice='正在组字，确认后再保存';
const conflictNotice='编辑冲突：自动保存已暂停。当前显示的是本页未提交草稿，请先复制需要保留的内容。不会覆盖手机内容。';
let editorReadOnly=false, draftSerial=0, bindingSerial=0, openSerial=0, autoSaveTimer=null;
const editorZone=q('editZone'),editStatus=q('editStatus');
const reloadConflict=q('reloadConflict');
const viewPhone=q('viewPhone'),phonePreview=q('phonePreview'),phoneSnapshot=q('phoneSnapshot');
let phoneRead=null;
function closePhonePreview(){
 if(phonePreview.hidden)return;
 phoneRead?.abort();
 phoneRead=null;
 phonePreview.hidden=true;
 viewPhone.setAttribute('aria-expanded','false');
 viewPhone.textContent='查看手机内容（只读）';
 clear(phoneSnapshot);
}
// Inspect the phone without binding its revision or accepting a draft discard.
async function inspectPhone(){
 if(!authorized || currentView!=='diaries' || viewPhone.hidden || viewPhone.disabled || phoneRead)return;
 const id=openedId, controller=new AbortController();
 phoneRead=controller;
 viewPhone.setAttribute('aria-expanded','true');
 viewPhone.textContent='收起手机内容';
 phonePreview.hidden=false;
 if(document.activeElement===q('retryPhone'))viewPhone.focus();
 q('retryPhone').hidden=true;
 q('phoneState').textContent='正在读取手机内容…';
 const deadline=setTimeout(()=>controller.abort(),30000);
 try{
  const d=await api('/api/diaries/'+encodeURIComponent(id),{signal:controller.signal});
  if(phoneRead!==controller)return;
  if(!validDiary(d,id))throw Error('invalid_diary');
  if(!d.editable){lockReadOnlyDraft('此日记在简易编辑器中已变为只读');return}
  q('phoneState').textContent='本次从手机读取的内容，上方草稿未替换。';
  paragraph(d.title||'（无标题）',phoneSnapshot,'h4');
  paragraph(d.text||'（正文为空）',phoneSnapshot);
 }catch(e){
  if(phoneRead!==controller)return;
  if(missingDiary(e)){stopUnavailableEntry('手机端原日记不可用');return}
  if(e.status===401 || e.status===403){resetListSession();return}
  q('phoneState').textContent='手机内容读取失败，未替换草稿。';
  q('retryPhone').hidden=false;
 }finally{
  clearTimeout(deadline);
  if(phoneRead===controller)phoneRead=null;
 }
}
viewPhone.addEventListener('click',()=>phonePreview.hidden?inspectPhone():closePhonePreview());
q('retryPhone').addEventListener('click',inspectPhone);
let editTitle=q('editTitle'),editText=q('editText');
function updateEditor(text){
 // The current diary can leave the latest 200. A pending create has no bound ID.
 reloadConflict.hidden=!revisionConflict || !openedId || editorReadOnly;
 viewPhone.hidden=reloadConflict.hidden || writeBusy;
 if(viewPhone.hidden)closePhonePreview();
 if(editStatus.textContent!==text)editStatus.textContent=text;
}
const uuidPattern='xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx';
function diaryJson(draft,id){
 return JSON.stringify(openedId?{...draft,revision:openedRevision}:{...draft,id});
}
// Match ModLanWriteSafety: Dart String.length for titles, UTF-8 bytes for text.
const utf8=new TextEncoder();
function checkLength(focusInvalid=false){
 const draft=draftValues();
 const title=draft.title.length;
 const bytes=utf8.encode(draft.text).length;
 const titleOver=title>200, textOver=bytes>200000;
 const issues=[];
 if(titleOver)issues.push('标题 '+title+'/200 个 UTF-16 代码单元');
 if(textOver)issues.push('正文 '+bytes+'/200000 字节（UTF-8）');
 if(!issues.length){
  // _readJson counts the entire escaped request. Size a new UUID without
  // marking an unsent draft as a create awaiting acknowledgement.
  const size=utf8.encode(diaryJson(draft,pendingCreateId||uuidPattern)).length;
  if(size>262144)issues.push('保存请求 '+size+'/262144 字节（含换行、引号等转义）');
 }
 q('lengthWarning').textContent=issues.length?
  issues.join('，')+'，超出手机保存上限。草稿已保留在本页，请缩短后保存。':'';
 if(focusInvalid && issues.length){
  if(!titleOver || (textOver && document.activeElement===editText))editText.focus();
  else editTitle.focus();
 }
 return !issues.length;
}
const retryPreview=q('retryPreview');
// A list refresh and a successful revision check are not save receipts.
function liveRead(message='',retry=false){
 q('liveReadState').textContent=message;
 retryPreview.hidden=!retry;
}
reloadConflict.addEventListener('click',()=>{
 if(authorized && currentView==='diaries' && openedId && revisionConflict && !editorReadOnly){
  requestEntry(openedId,reloadConflict);
 }
});
retryPreview.addEventListener('click',()=>{
 if(!authorized || currentView!=='diaries' || retryPreview.hidden || (entryRead && !entryRead.failed))return;
 if(editorReadOnly)refreshReadOnlyDiary(socket);
 else if(!writeBusy && pendingUpdate?.serial!==bindingSerial)checkLiveUpdate(socket);
});
function setReadOnly(lock,unavailable=false,keepDraft=false){
 liveRead();
 retryPreview.disabled=false;
 composition=null;
 q('lengthWarning').textContent='';
 editorReadOnly=lock;
 editTitle.disabled=lock&&!keepDraft;
 editTitle.readOnly=lock&&keepDraft;
 editText.readOnly=lock;
 editText.disabled=unavailable;
 q('saveEntry').disabled=lock||writeBusy;
}
function lockReadOnlyDraft(reason){
 clearTimeout(autoSaveTimer);
 // Keep both unsaved fields selectable until the user discards the draft.
 setReadOnly(true,false,true);
 updateEditor(reason+'，已停止保存。请先复制本页未提交的草稿，再重新打开。');
}
function stopUnavailableEntry(reason){
 // Lock the bound diary without cancelling an explicit switch to another ID.
 if(!entryRead || entryRead.id===openedId)invalidateOpen();
 clearTimeout(autoSaveTimer);
 // Let keyboard users select their unsaved draft without permitting edits or saves.
 setReadOnly(true,!dirty,dirty);
 updateEditor(reason+'，已停止保存；当前内容仅保留在此页面');
}
function missingDiary(e){return e.status===404 && e.code==='diary_not_found'}
function validDiary(d,id){
 return typeof id==='string' && id.trim() && d?.id===id &&
  typeof d.revision==='string' && /^[0-9a-f]{64}$/.test(d.revision) &&
  typeof d.title==='string' && typeof d.text==='string' && typeof d.editable==='boolean';
}
// Keep the live fields, draft and pending request bound across layout changes.
const diaryDesk=q('diaryDesk'), layoutButtons=q('diaryLayouts').querySelectorAll('button');
function setDiaryLayout(layout){
 diaryDesk.dataset.layout=layout;
 for(const button of layoutButtons)button.setAttribute('aria-pressed',String(button.dataset.layout===layout));
}
for(const button of layoutButtons){
 button.addEventListener('mousedown',event=>{
  if(document.activeElement===editTitle || document.activeElement===editText)event.preventDefault();
 });
 button.addEventListener('click',()=>setDiaryLayout(button.dataset.layout));
}
q('locateDiary').addEventListener('click',()=>{
 const row=records.querySelector('button[aria-current=true]:not([inert])');
 if(!row || row.dataset.diaryId!==openedId)return;
 if(diaryDesk.dataset.layout==='focus')setDiaryLayout('compact');
 row.focus({preventScroll:true});
 row.scrollIntoView({block:'start'});
});
let entryRead=null;
function markEntryRead(){
 reloadConflict.disabled=!!entryRead && entryRead.id===openedId && !entryRead.failed;
 viewPhone.disabled=!!entryRead && !entryRead.failed;
 if(!editorReadOnly)retryPreview.disabled=writeBusy || viewPhone.disabled;
 if(viewPhone.disabled)closePhonePreview();
 const previous=records.querySelector('[data-read-state]');
 if(previous){
  previous.parentElement.removeAttribute('aria-busy');
  previous.remove();
 }
 if(!entryRead)return;
 for(const row of records.querySelectorAll('button[data-diary-id]')){
  if(row.dataset.diaryId!==entryRead.id)continue;
  if(!entryRead.failed)row.setAttribute('aria-busy','true');
  const hint=paragraph(entryRead.failed?' · 打开失败，点击重试':' · 正在读取手机日记…',row,'em');
  hint.dataset.readState='';
  hint.setAttribute('role','status');
  break;
 }
}
function clearEntryRead({keepFailedSwitch=false}={}){
 if(!entryRead)return;
 // Editing the current diary cancels pending reads, but a failed switch
 // still identifies the row to retry, even after a post-save list reorder.
 if(keepFailedSwitch && entryRead.failed && entryRead.id!==openedId)return;
 entryRead=null;
 markEntryRead();
}
function clearRecoveredRead(id){
 if(entryRead?.failed && entryRead.id===id)clearEntryRead();
}
function invalidateOpen(options){
 ++openSerial;
 clearEntryRead(options);
}
function markOpenDiary(){
 const previous=records.querySelector('button[aria-current]');
 if(previous){
  previous.removeAttribute('aria-current');
  previous.querySelector('small').remove();
 }
 if(!openedId)return;
 for(const row of records.querySelectorAll('button[data-diary-id]')){
  if(row.dataset.diaryId!==openedId)continue;
  row.setAttribute('aria-current','true');
  paragraph(' · 当前打开',row,'small');
  break;
 }
}
// Reassigning an identical value can leave the previous diary's native undo
// history attached. Only replace controls when starting a different document.
function freshField(previous,value){
 const focused=document.activeElement===previous;
 const field=previous.cloneNode(false);
 field.value=value;
 listenToField(field);
 previous.replaceWith(field);
 if(focused)field.focus({preventScroll:true});
 return field;
}
function refreshPreviewFields(d){
  const {scrollTop,selectionStart:start,selectionEnd:end,selectionDirection}=editText;
  const previous=editText.value;
  editTitle.value=d.title;
  if(previous!==d.text){
   editText.value=d.text;
   // Textarea offsets are safe only while the prefix through the selection is unchanged.
   if(start<end && editText.value.startsWith(previous.slice(0,end))){
    editText.setSelectionRange(start,end,selectionDirection);
   }
  }
  editText.scrollTop=scrollTop;
}
function bindDiary(d){
  clearRecoveredRead(d.id);
  const switching=openedId!==d.id;
  const samePreview=!switching && editorReadOnly && !dirty && !editText.disabled && !d.editable;
  ++bindingSerial;
  openedId=d.id;openedRevision=d.revision;loaded=true;dirty=false;revisionConflict=false;
  confirmed=d.editable?{id:d.id,revision:d.revision,title:d.title,text:d.text}:null;
  markOpenDiary();
  q('editHeading').textContent='编辑普通日记';
  setReadOnly(!d.editable);
  if(switching){
   editTitle=freshField(editTitle,d.title);
   editText=freshField(editText,d.text);
  }else if(samePreview){
   refreshPreviewFields(d);
  }else{
   editTitle.value=d.title;editText.value=d.text;
  }
  updateEditor(d.editable?'已载入 · 可安全编辑文字':'此日记包含富文本/图片等复杂内容，W4 为保护原始格式禁止编辑');
}
function pauseForConflict(){
 liveRead();
 revisionConflict=true;
 clearTimeout(autoSaveTimer);
 updateEditor(conflictNotice);
}
let pendingUpdate=null, updateDuringSave=null, unverifiedBinding=null;
let previewRequest=0;
async function refreshReadOnlyDiary(ws){
 if(!openedId || editText.disabled || dirty)return;
 const id=openedId, load=openSerial, serial=bindingSerial, request=++previewRequest;
 unverifiedBinding=serial;
 const current=()=>socket===ws && request===previewRequest && load===openSerial &&
  serial===bindingSerial && id===openedId && editorReadOnly && !editText.disabled;
 retryPreview.disabled=true;
 updateEditor('正在核对手机端正文 · 只读');
 try{
  const d=await api('/api/diaries/'+encodeURIComponent(id));
  if(!current())return;
  if(!validDiary(d,id))throw Error('invalid_diary');
  unverifiedBinding=null;
  // A background read must not unlock the reader or restart the user's scroll.
  refreshPreviewFields(d);
  clearRecoveredRead(id);
  openedRevision=d.revision;
  retryPreview.hidden=true;
  updateEditor('已从手机刷新正文 · 只读');
 }catch(e){
  if(!current())return;
  if(missingDiary(e))stopUnavailableEntry('手机端原日记不可用');
  else{
   retryPreview.hidden=false;
   updateEditor('正文刷新失败，当前显示旧内容 · 只读，可重试');
  }
 }finally{
  if(request===previewRequest)retryPreview.disabled=false;
 }
}
async function checkBoundDiary(ws,check,notified){
 // A list snapshot is capped at 200. Only the original ID can confirm absence.
 const id=openedId, serial=bindingSerial, load=openSerial;
 if(!id || editorReadOnly)return;
 unverifiedBinding=serial;
 const retrying=!retryPreview.hidden;
 const current=()=>pendingUpdate===check && socket===ws && authorized && !editorReadOnly &&
  serial===bindingSerial && id===openedId;
 function unconfirmed(message){
  liveRead(message,true);
  if(!dirty && !writeBusy && load===openSerial && (!entryRead || entryRead.failed)){
   updateEditor('正文刷新失败，当前显示旧内容，请重试读取');
  }
 }
 liveRead(notified?'收到手机更新通知，正在核对正文…':'正在核对手机正文…');
 const controller=new AbortController();
 const deadline=setTimeout(()=>controller.abort(),30000);
 try{
  const d=await api('/api/diaries/'+encodeURIComponent(id),{signal:controller.signal});
  if(!current())return;
  if(!validDiary(d,id)){
   unconfirmed('无法核对返回的日记，手机修订未知，可重试读取。');
   return;
  }
  unverifiedBinding=null;
  if(dirty && !d.editable){
   lockReadOnlyDraft('此日记在简易编辑器中已变为只读');
   return;
  }
  if(d.revision===openedRevision){
   liveRead('已读取手机正文，与本页编辑起点的修订一致。');
   if(retrying && !dirty && !writeBusy && load===openSerial){
    clearRecoveredRead(id);
    updateEditor('已核对手机正文 · 可安全编辑文字');
   }
   return;
  }
  if(dirty){
   pauseForConflict();
   liveRead('已读取手机正文，修订不同，未替换本页草稿。');
  }else if(!writeBusy && load===openSerial){
   bindDiary(d);
   if(d.editable)liveRead('已读取并显示手机更新的正文。');
  }else liveRead('已读取手机正文，尚未更新本页，可重试读取。',true);
 }catch(e){
  if(!current())return;
  if(missingDiary(e))stopUnavailableEntry('手机端原日记不可用');
  else unconfirmed('手机正文读取失败，修订未确认，可重试读取。');
 }finally{clearTimeout(deadline)}
}
async function checkLiveUpdate(ws,notified=false){
 const check={serial:bindingSerial};
 pendingUpdate=check;
 try{await checkBoundDiary(ws,check,notified)}
 finally{if(pendingUpdate===check)pendingUpdate=null}
}
function makeUuid(){
 const random=()=>Math.floor(Math.random()*16);
 // This is an idempotency identifier, never an authentication token.
 return uuidPattern.replace(/[xy]/g,c=>{const r=random();return(c==='x'?r:((r&3)|8)).toString(16)});
}
function reportOpenFailure(reason){
 updateEditor('打开失败：'+reason+(revisionConflict?'。'+conflictNotice:''));
}
function requestEntry(id,source){
 if(entryRead?.id===id && !entryRead.failed)return;
 if(writeBusy){updateEditor('正在保存，请先完成保存后再切换');return}
 if(dirty && !confirm(revisionConflict && id===openedId
   ?'读取成功后将放弃本页未提交草稿，改用手机版本。确定继续吗？'
   :'有未保存的编辑，确定放弃吗？'))return;
 clearTimeout(autoSaveTimer);
 openEntry(id,dirty,source);
}
async function openEntry(id,discardConfirmed=false,source=null){
 if(writeBusy){updateEditor('正在保存，请先完成保存后再切换日记');return}
 const load=++openSerial, draftAtOpen=draftSerial;
 entryRead=source?{id,source,discardConfirmed,failed:false}:null;
 markEntryRead();
 let failed=false;
 // A stalled read would keep the selected row and the conflict reload button
 // busy indefinitely. Use the LAN client's deadline, without automatic retries.
 const controller=new AbortController();
 const deadline=setTimeout(()=>controller.abort(),30000);
 try{
  const d=await api('/api/diaries/'+encodeURIComponent(id),{signal:controller.signal});
  // A switch cannot discard input made after the user requested it.
  if(load!==openSerial || draftAtOpen!==draftSerial)return;
  if(!validDiary(d,id)){
    failed=true;
    reportOpenFailure('手机返回的日记与请求不符或内容不完整');
    return;
  }
  if(dirty && !discardConfirmed){
    updateEditor('另一端可能已更改此日记，当前草稿仍保留，请比较后保存');
    return;
  }
  bindDiary(d);
  // A live refresh can replace the focused button while its detail is loading.
  // In side-by-side layouts the first row can be in view while the
  // beginning or end of the editor is still off screen.
  const focused=document.activeElement, box=editText.getBoundingClientRect();
  if(source && records.contains(focused) && focused.dataset.diaryId===id &&
     (box.top<0 || box.bottom>innerHeight)){
    const heading=q('editHeading');
    heading.tabIndex=-1;
    heading.focus({preventScroll:true});
    heading.scrollIntoView({block:'start'});
  }
 }catch(e){
  if(load!==openSerial)return;
  if(id===openedId && missingDiary(e))stopUnavailableEntry('手机端原日记不可用');
  else if(draftAtOpen===draftSerial){
   if(missingDiary(e))reportOpenFailure('所选日记在手机端不可用，当前内容不变');
   else if(controller.signal.aborted){
    failed=true;
    reportOpenFailure(dirty?'读取手机日记超时，草稿仍保留，请重试':'读取手机日记超时，当前内容不变，请重试');
   }
   else{
    failed=true;
    reportOpenFailure(e instanceof SyntaxError?'未能读取所选日记，当前内容不变':e.message);
   }
  }
 }finally{
  clearTimeout(deadline);
  if(load===openSerial && entryRead){
   if(failed){entryRead={id,failed:true};markEntryRead()}
   else clearEntryRead();
  }
 }
}
function newEntry(focusTitle=false){
 if(writeBusy){updateEditor('正在保存，请先完成保存后再新建');return}
 if(dirty&&!confirm('有未保存的修改，确定放弃吗？'))return;
 invalidateOpen();clearTimeout(autoSaveTimer);
 ++bindingSerial; // A pending phone check belongs to the previous diary.
 confirmed=null;
 openedId=null;openedRevision=null;pendingCreateId=null;loaded=true;dirty=false;revisionConflict=false;
 markOpenDiary();
 q('editHeading').textContent='新建普通日记';
 setReadOnly(false);
 editTitle=freshField(editTitle,'');
 editText=freshField(editText,'');
 updateEditor(newEntryNotice);
 if(focusTitle)editTitle.focus();
}
async function saveEntry(manual=false){
 if(!authorized || composition || writeBusy || !loaded || editorReadOnly)return;
 clearTimeout(autoSaveTimer);
 if(!checkLength(manual))return;
 // Only create rejects blank diaries. Dart trim also treats U+0085 as whitespace.
 const blank=/^[\s\u0085]*$/;
 if(!openedId && blank.test(editTitle.value) && blank.test(editText.value)){
  updateEditor('请填写标题或正文，新日记尚未提交。');
  return;
 }
 invalidateOpen({keepFailedSwitch:true});
 retryPreview.disabled=true;
 // A lost ACK could mean the phone already advanced. Do not infer a clean
 // draft from the previous version until another validated ACK or read.
 if(confirmed)confirmed.awaitingAck=true;
 writeBusy=true;q('saveEntry').disabled=true;
 const existing=!!openedId;const id=openedId||(pendingCreateId||(pendingCreateId=makeUuid()));
 const saveSession=csrf;
 const input=draftValues();
 updateEditor('正在保存到手机…');
 // Match LanClient's 30s deadline. Aborting the wait cannot undo a phone commit.
 const controller=new AbortController();
 const deadline=setTimeout(()=>controller.abort(),30000);
 try{
  const result=await api('/api/diaries'+(existing?'/'+encodeURIComponent(id):''),{
   signal:controller.signal,
   method:existing?'PUT':'POST',headers:{'content-type':'application/json','x-moodiary-csrf':saveSession},
   body:diaryJson(input,id),
  });
  if(editorReadOnly)return; // A committed deletion supersedes this pending save.
  if(!result || typeof result.id!=='string' || result.id!==id ||
     typeof result.revision!=='string' || !/^[0-9a-f]{64}$/.test(result.revision)){
    clearTimeout(autoSaveTimer);
    dirty=true;
    updateEditor('仅本浏览器未提交草稿 · 手机回执无效，保存结果未确认，请勿刷新或关闭页面');
    return;
  }
  // The writer rereads after committing. Never adopt a later phone
  // revision as the base for an unrelated local draft.
  if(result.editable===false || !matchesSavedContent(result,input)){
   dirty=true;
   if(result.editable===false)lockReadOnlyDraft('此日记在简易编辑器中已变为只读');
   else pauseForConflict();
   scheduleRefresh();
   return;
  }
  ++bindingSerial;
  liveRead();
  openedId=result.id;openedRevision=result.revision;pendingCreateId=null;
  if(!existing)q('editHeading').textContent='编辑普通日记';
  markOpenDiary();
  confirmed={id,revision:openedRevision,title:input.title,text:input.text};
  const newerInput=!matchesConfirmed();
  dirty=newerInput || !!composition;loaded=true;revisionConflict=false;
  const saved='已保存至手机 · WebDAV 同步需在手机上手动发起';
  if(composition && !newerInput){
   // The ACK covers the text before composition, including on cancellation.
   composition.dirty=false;
   composition.status=saved;
   updateEditor(composingNotice);
  }else updateEditor(newerInput?'已保存此前内容；保存期间的新输入仍待保存':saved);
  if(newerInput)queueAutoSave();
  scheduleRefresh();
 }catch(e){
  if(editorReadOnly)return;
  dirty=true; // Unacknowledged edits remain unsaved.
  if(controller.signal.aborted || e instanceof TypeError || e instanceof SyntaxError ||
     e.name==='TimeoutError' || e.name==='AbortError'){
    // The phone may have committed. Drop the queued timer, not the newer input.
    clearTimeout(autoSaveTimer);
    updateEditor('仅本浏览器未提交草稿 · 手机保存结果未确认，请勿刷新或关闭页面');
    return;
  }
  if(e.status===401 && e.code==='pairing_required'){
    updateEditor('未提交草稿仍在本页，请核对内容后手动保存');
    if(authorized && saveSession===csrf){
      resetListSession();
      q('pairState').textContent='请重新连接手机，未提交草稿仍在本页，请勿刷新或关闭页面';
    }
    return;
  }
  if(existing && missingDiary(e)){
    stopUnavailableEntry('手机端原日记不可用');
    return;
  }
  if(existing && e.status===409 && e.code==='complex_diary_read_only'){
    lockReadOnlyDraft('保存失败：此日记在简易编辑器中已变为只读');
    return;
  }
  if(e.status===422 && (e.code==='invalid_title' || e.code==='invalid_body')){
    const field=e.code==='invalid_title'?'标题':'正文';
    updateEditor('保存失败，手机未接受上次提交的'+field+'。草稿仍在本页，请检查后重试。');
    return;
  }
  // A create retry can conflict with a phone copy whose ACK was lost.
  if(e.message==='stale_revision' || (!existing && e.status===409 && e.code==='id_collision')){
    pauseForConflict();
  }else updateEditor('保存失败，当前内容仍在网页中：'+e.message);
 }finally{
  clearTimeout(deadline);
  writeBusy=false;q('saveEntry').disabled=editorReadOnly;
  retryPreview.disabled=false;
  viewPhone.hidden=reloadConflict.hidden;
  // A queued event may be our own write or a later phone edit, even with no new draft.
  const ws=updateDuringSave;updateDuringSave=null;
  if(ws && ws===socket && !editorReadOnly)checkLiveUpdate(ws);
 }
}
function queueAutoSave(){
 clearTimeout(autoSaveTimer);
 if(!editorReadOnly&&loaded&&dirty&&!revisionConflict){
  autoSaveTimer=setTimeout(()=>{if(!composition&&!writeBusy&&pendingUpdate?.serial!==bindingSerial&&dirty)saveEntry();else if(dirty)queueAutoSave()},2000);
 }
}
function markChanged(){
 dirty=true;++draftSerial;clearEntryRead({keepFailedSwitch:true});
 const valid=checkLength();
 if(revisionConflict){updateEditor(conflictNotice);return}
 // A create without an ACK may already exist on the phone, even after undo.
 const initial=!openedId && !pendingCreateId && editTitle.value==='' && editText.value==='';
 if(initial || matchesConfirmed()){
  clearTimeout(autoSaveTimer);
  dirty=false;
  updateEditor(initial?newEntryNotice:'与上次手机确认的内容一致，无待保存修改');
  return;
 }
 updateEditor('未保存的修改');
 if(valid)queueAutoSave();else clearTimeout(autoSaveTimer);
}
function listenToField(field){
 field.addEventListener('compositionstart',()=>{
  if(editorReadOnly)return;
  composition={field,value:field.value,dirty,status:editStatus.textContent};
  // Block late reads now, but advance the committed draft serial only on confirmation.
  invalidateOpen({keepFailedSwitch:true});
  dirty=true;
  if(!revisionConflict)updateEditor(composingNotice);
 });
 field.addEventListener('input',()=>{
  if(!composition)markChanged();
 });
 field.addEventListener('compositionend',()=>{
  if(composition?.field!==field)return;
  const before=composition;
  composition=null;
  if(field.value!==before.value){markChanged();return}
  if(!revisionConflict){
   dirty=before.dirty;
   if(editStatus.textContent===composingNotice)updateEditor(before.status);
  }
 });
}
q('newEntry').addEventListener('click',()=>newEntry(true));
q('saveEntry').addEventListener('click',()=>saveEntry(true));
window.addEventListener('keydown',e=>{if((e.ctrlKey||e.metaKey)&&e.key==='s'){
 e.preventDefault();
 if(authorized && currentView==='diaries' && !q('saveEntry').disabled)saveEntry(true);
}});

function clear(node){while(node.firstChild)node.removeChild(node.firstChild)}
function paragraph(text,parent,tag='p'){const el=document.createElement(tag);el.textContent=String(text??'');parent.append(el);return el}
async function api(url,opts){const r=await fetch(url,{cache:'no-store',credentials:'same-origin',...opts});
 if((url==='/api/diaries'||url==='/api/months')&&!opts&&(r.status===401||r.status===403)){
  throw Object.assign(Error('请重新连接手机'),{accessDenied:true});
 }
 const j=await r.json();if(!r.ok)throw Object.assign(Error(j.error||String(r.status)),{status:r.status,code:j.error});return j}
function scheduleRefresh(){clearTimeout(refreshTimer);refreshTimer=setTimeout(()=>show(currentView,true),150)}
function resetListSession(){
 ++generation;invalidateOpen();authorized=false;
 toggleAppendTime.hidden=true;previousLists.clear();clear(records);closeConnection();
 q('workspace').hidden=true;q('pair').hidden=false;
 q('pairState').textContent='请重新连接手机';
}
function closeConnection(){
  pendingUpdate=null;
  if(!editorReadOnly)liveRead();
  closePhonePreview();
  clearTimeout(autoSaveTimer);
  if(socket){const s=socket;socket=null;s.onclose=null;s.close()}
  clearInterval(heartbeat);clearTimeout(reconnectTimer);
}
let pageCycle=0, resumeWorkspace=false;
// Bound the two HTTP steps outside the phone's approval poll. Neither
// timeout should force a reload that would discard the in-memory draft.
const pairingWaitMs=60000;
async function pairingStep(url,opts){
 const controller=new AbortController();
 const deadline=setTimeout(()=>controller.abort(),pairingWaitMs);
 try{return await api(url,{...opts,signal:controller.signal})}
 catch(e){
  if(controller.signal.aborted)throw Error('连接超时，请保留本页并重新请求连接。');
  throw e;
 }finally{clearTimeout(deadline)}
}
async function status(afterApproval=false,restoring=false){
 const cycle=pageCycle;
 try {
  const s=afterApproval?await pairingStep('/api/session'):await api('/api/session');
  if(cycle!==pageCycle)return;
  if(restoring && (s.authorized!==true || !csrf || s.csrf!==csrf)){
   resetListSession();
   return;
  }
  authorized=!!s.authorized;csrf=s.csrf||'';
  if(afterApproval)q('pairState').textContent=authorized?'':'未建立有效会话，请重新请求连接。';
  q('pair').hidden=authorized;q('workspace').hidden=!authorized;
  if(authorized){
   if(restoring)q('pairState').textContent='';
   q('conn').textContent='准备建立实时连接…';
   q('lastSync').textContent='正在读取手机列表…';
   const initialList=show(currentView);
   connectEvents();
   await initialList;
  }
  else {++generation;previousLists.clear();clear(records);closeConnection()}
 }catch(e){if(cycle===pageCycle)q('pairState').textContent='连接失败：'+e.message}
}
async function pair(){
 q('pairButton').disabled=true;
 const poll=new AbortController();
 let deadline;
 try {
  const p=await pairingStep('/api/pair/request',{method:'POST'});
  q('pairState').textContent='请在手机核对并允许：'+p.code;
  // Bound the wait by the phone's 60-second pairing window, including stalled reads.
  deadline=setTimeout(()=>poll.abort(),pairingWaitMs);
  for(let i=0;i<30;i++){
   await new Promise(r=>setTimeout(r,2000));
   const check=await fetch('/api/pair/status?id='+encodeURIComponent(p.id),{cache:'no-store',signal:poll.signal});
   const body=await check.json();
   if(body.state==='approved'){
    clearTimeout(deadline);
    q('pairState').textContent='手机已允许，正在确认连接…';
    await status(true);
    return;
   }
   if(body.state==='rejected'||body.state==='expired')throw Error(body.state);
  }
  throw Error('timeout');
 }catch(e){
  q('pairState').textContent=poll.signal.aborted?'等待手机确认超时，请重新请求连接。':'配对未完成：'+e.message;
 }finally{clearTimeout(deadline);q('pairButton').disabled=false}
}
function connectEvents(resumeGeneration=null){
 if(!authorized||socket)return;
 // The cursor counts notifications, not completed reads. HTTP can fail
 // before or after the socket closes, including on history cache return.
 if(unverifiedBinding===bindingSerial && openedId && (!editorReadOnly || (!editText.disabled && !dirty))){
  epoch=null;cursor=0;
 }
 const args=new URLSearchParams({epoch:epoch||'',since:String(cursor)});
 const ws=new WebSocket('ws://'+location.host+'/api/events?'+args.toString());
 socket=ws;
 q('conn').textContent='连接实时同步通道…';
 ws.onopen=()=>{
  if(ws!==socket)return;
  retryDelay=1000;
  q('conn').textContent='已连接实时同步通道';
  heartbeat=setInterval(()=>{if(ws.readyState===WebSocket.OPEN)ws.send('ping')},15000);
 };
 ws.onmessage=event=>{
  if(ws!==socket)return;
  let payload;
  try{payload=JSON.parse(event.data)}catch{return}
  if(payload.type==='welcome'){
   if(epoch!==payload.epoch){epoch=payload.epoch;cursor=Number(payload.sequence)||0;scheduleRefresh()}
   // A current cursor gets no replay, even if the active list read failed
   // or is still pending. Never replace a newer user-initiated refresh.
   else if(resumeGeneration===generation && listUnverified && payload.sequence===cursor){
    show(currentView,true);
   }
  }else if(payload.type==='reset'){
   closePhonePreview();
   if(writeBusy && openedId && !editorReadOnly){
     // A reset can include our own PUT. Compare against the acknowledged revision.
     updateDuringSave=ws;
   }else if(entryRead && !entryRead.failed){
     // The reset also invalidates a different diary being opened. Check the
     // bound diary first so its background read cannot supersede the switch.
     if(entryRead.id!==openedId){
       if(editorReadOnly)refreshReadOnlyDiary(ws);else checkLiveUpdate(ws);
     }
     openEntry(entryRead.id,entryRead.discardConfirmed,entryRead.source);
   }else if(editorReadOnly)refreshReadOnlyDiary(ws);else checkLiveUpdate(ws);
   epoch=payload.epoch;cursor=Math.max(cursor,Number(payload.sequence)||0);scheduleRefresh();
  }else if(payload.type==='invalidate'){
   if(payload.id===openedId)closePhonePreview();
   if(payload.epoch!==epoch){epoch=payload.epoch;cursor=0;scheduleRefresh()}
   cursor=Math.max(cursor,Number(payload.sequence)||0);
   scheduleRefresh();
   // Supersede the pending detail request even when reopening the bound diary.
   if(entryRead && !entryRead.failed && entryRead.id===payload.id){
     if(payload.kind==='updated'){
       openEntry(payload.id,entryRead.discardConfirmed,entryRead.source);
       return;
     }
     if(openedId!==payload.id && payload.kind==='deleted'){
       invalidateOpen();
       reportOpenFailure('所选日记已在手机端删除，当前内容不变');
       return;
     }
   }
   // The phone can publish changes to the client-supplied ID before POST returns.
   const activeId=openedId || (writeBusy?pendingCreateId:null);
   if(activeId && activeId===payload.id && payload.kind==='deleted'){
     stopUnavailableEntry('此日记已在手机端删除');
   }else if(activeId && activeId===payload.id && payload.kind==='updated' && writeBusy){
     updateDuringSave=ws;
   }else if(openedId===payload.id && !writeBusy){
     if(editorReadOnly){
       refreshReadOnlyDiary(ws);
     }else if(payload.kind==='updated' || (entryRead && !entryRead.failed && entryRead.id!==openedId)){
       checkLiveUpdate(ws,payload.kind==='updated');
     }else if(dirty){
       updateEditor('手机端有新的修改，当前电脑草稿保留；保存时将进行版本检查');
     }else{
       openEntry(openedId);
     }
   }
  }
 };
 ws.onclose=async event=>{
  clearInterval(heartbeat);
  if(socket!==ws)return;
  closePhonePreview();
  if(!editorReadOnly && pendingUpdate?.serial===bindingSerial){
   pendingUpdate=null;
   liveRead('手机正文读取中断，修订未确认，可重试读取。',true);
  }
  socket=null;
  if(event.code===1008 && event.reason==='session revoked'){resetListSession();return}
  const cycle=pageCycle;
  q('conn').textContent='实时连接中断，正在尝试重新连接…';
  try{
   const session=await api('/api/session');
   if(cycle!==pageCycle)return;
   if(!session.authorized){resetListSession();return}
  }catch(e){}
  if(cycle!==pageCycle)return;
  reconnectTimer=setTimeout(()=>connectEvents(generation),retryDelay);
  retryDelay=Math.min(retryDelay*2,10000);
 };
 ws.onerror=()=>{ws.close()};
}
const toggleAppendTime=q('toggleAppendTime');
let showAppendTime=true;
toggleAppendTime.addEventListener('click',()=>{
 showAppendTime=!showAppendTime;
 for(const time of records.querySelectorAll('time'))time.hidden=!showAppendTime;
 toggleAppendTime.textContent=showAppendTime?'隐藏追加时间':'显示追加时间';
});
function phoneDay(time){
 // Dart emits local times without a suffix. UTC alone cannot prove the phone day.
 if(!/^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{3}(?:\d{3})?)?$/.test(time))return null;
 const day=time.slice(0,10);
 const date=new Date(day+'T00:00:00Z');
 return Number.isFinite(date.getTime()) && date.toISOString().startsWith(day)?day:null;
}
function previewIndexState(livePreview){
 const open=new Set();
 let focus;
 for(const control of records.querySelectorAll('[data-index-key]')){
  // A manual reload starts fresh day indexes. A live update must not interrupt a choice.
  if(!livePreview && control.closest('article'))continue;
  if(control.matches('details[open] > summary'))open.add(control.dataset.indexKey);
  if(control===document.activeElement)focus=control.dataset.indexKey;
 }
 return {open,focus,targets:[]};
}
function identifyIndexControl(control,state,key){
 control.dataset.indexKey=key;
 if(control.matches('summary') && state.open.has(key))control.parentElement.open=true;
 if(key===state.focus)state.targets.push(control);
}
function addQuarterIndex(top,months,goTo,topicId,state){
 function identify(control,period){
  if(typeof topicId==='string' && topicId.trim()){
   identifyIndexControl(control,state,JSON.stringify([topicId,period]));
  }
 }
 const years=new Map(),quarters=new Map();
 function group(parent,label,period){
  const details=document.createElement('details');
  identify(paragraph(label,details,'summary'),period);
  parent.append(details);
  return details;
 }
 months.forEach(({month},index)=>{
  if(!/^\d{4}-(0[1-9]|1[0-2])$/.test(month))return;
  const year=month.slice(0,4),quarter=Math.ceil(Number(month.slice(5))/3);
  const key=year+'-Q'+quarter;
  if(!years.has(year))years.set(year,group(top,year+' 年 · 季度索引',year));
  if(!quarters.has(key))quarters.set(key,group(years.get(year),'第 '+quarter+' 季度',key));
  const preview=paragraph(month+' 预览',quarters.get(key),'button');
  identify(preview,month);
  preview.dataset.previewMonth=month;
  preview.addEventListener('click',()=>goTo(index,'quarter'));
 });
}
function enableMonthJump(picker){
 picker.querySelector('option:disabled')?.remove();
 picker.closest('section').querySelector('[data-month-jump]').disabled=false;
}
function pendingMonths(){
 const pending=new Map();
 for(const picker of records.querySelectorAll('select[data-topic]')){
  const focus=picker===document.activeElement?'picker':
   picker.closest('section').querySelector('[data-month-jump]')===document.activeElement?'jump':null;
  if(focus || picker.hasAttribute('data-pending')){
   pending.set(picker.dataset.topic,{month:picker.value,focus});
  }
 }
 return pending;
}
// Only reverse the jump while focus is still on its landing point.
function isPreviewReturn(e){
 return e.key==='Tab' && e.shiftKey && !e.ctrlKey && !e.altKey && !e.metaKey;
}
records.addEventListener('keydown',e=>{
 if(!isPreviewReturn(e))return;
 const target=e.target;
 if(!target.hasAttribute('data-jumped'))return;
 const row=target.closest('article'),section=row.closest('section');
 let origin;
 if(target.dataset.jumped==='day'){
  origin=[...row.querySelectorAll('[data-preview-day]')].find(b=>b.dataset.previewDay===target.dataset.day);
 }else if(target.dataset.jumped==='quarter'){
  origin=[...section.querySelectorAll('[data-preview-month]')].find(b=>b.dataset.previewMonth===row.dataset.month);
 }else origin=section.querySelector('[data-month-jump]');
 if(!origin || origin.disabled)return;
 for(let p=origin.parentElement;p!==section;p=p.parentElement){
  if(p.matches('details'))p.open=true;
 }
 origin.focus();
 if(document.activeElement===origin)e.preventDefault();
});
function jumpToPreview(target,source='month',scroll=true){
 records.querySelector('[data-jumped]')?.removeAttribute('data-jumped');
 target.dataset.jumped=source;
 const section=target.closest('section');
 const picker=section.querySelector('select');
 if(picker){
  picker.value=target.closest('article').dataset.month;
  delete picker.dataset.pending;
  enableMonthJump(picker);
 }
 target.tabIndex=-1;
 target.focus({preventScroll:true});
 if(scroll)target.scrollIntoView({block:'start'});
}
function validPreviewDays(m){
 const days=new Set();
 for(const entry of m.preview){
  const day=phoneDay(entry.time);
  if(!day)continue;
  if(day.slice(0,7)!==m.month)return false;
  days.add(day);
 }
 return days.size<=m.days;
}
function validTopic(t){
 return typeof t?.title==='string' && Array.isArray(t.months) && t.months.every(m=>
  typeof m?.month==='string' && m.month.trim() &&
  Number.isInteger(m.days) && m.days>=0 && Number.isInteger(m.count) && m.count>=0 &&
  // The preview is a subset. Only confirmed local dates bound the day count.
  m.days<=m.count && Array.isArray(m.preview) && m.preview.length<=m.count &&
  (m.count===0 || (m.days>0 && m.preview.length>0)) &&
  m.preview.every(p=>typeof p?.time==='string' && typeof p.text==='string') &&
  validPreviewDays(m));
}
// Preview entries have no block ID. Only follow a unique, unchanged paragraph
// (including its phone timestamp) in the same topic and month across one redraw.
function previewMatcher(line){
 if(!line || !records.contains(line) || !line.querySelector('time').textContent.trim())return null;
 // Date labels can move between the paragraph and a heading when the
 // three-entry preview changes. Match only the phone-supplied fields.
 const time=line.querySelector('time').textContent;
 const text=line.lastChild.nodeValue;
 if(text===null)return null;
 const {topic,month}=line.closest('article').dataset;
 function match(){
  const rows=[...records.querySelectorAll('article[data-topic]')].filter(row=>
   row.dataset.topic===topic && row.dataset.month===month);
  if(rows.length!==1)return null;
  const lines=[...rows[0].querySelectorAll('p')].filter(p=>
   p.querySelector('time').textContent===time && p.lastChild.nodeValue===text);
  return lines.length===1?lines[0]:null;
 }
 return match()===line?match:null;
}
function previewReadingPosition(){
 const line=document.elementFromPoint(innerWidth/2,innerHeight/2)?.closest('article[data-topic] p');
 const match=previewMatcher(line);
 if(!match)return null;
 const top=line.getBoundingClientRect().top;
 return ()=>{
  const current=match();
  if(current)window.scrollBy(0,current.getBoundingClientRect().top-top);
 };
}
function previewSelection(){
 const selection=window.getSelection();
 if(!selection || selection.isCollapsed || selection.rangeCount!==1)return null;
 const range=selection.getRangeAt(0);
 const {startContainer:start,endContainer:end,startOffset,endOffset}=range;
 const first=start.parentElement?.closest('article[data-topic] p');
 const last=end.parentElement?.closest('article[data-topic] p');
 // Only body text endpoints in one month. Never reselect across a changed entry.
 if(!first || !last || first.closest('article')!==last.closest('article') ||
    first.lastChild!==start || last.lastChild!==end ||
    start.nodeType!==Node.TEXT_NODE || end.nodeType!==Node.TEXT_NODE)return null;
 const findStart=previewMatcher(first);
 const findEnd=first===last?findStart:previewMatcher(last);
 if(!findStart || !findEnd)return null;
 const selected=first===last?null:range.cloneContents();
 const backwards=selection.anchorNode===end && selection.anchorOffset===endOffset;
 return ()=>{
  const a=findStart(), b=findEnd();
  if(!a || !b)return;
  if(selected){
   // Include intervening entries even when a date group wraps only part of the range.
   const current=new Range();
   current.setStart(a.lastChild,startOffset);
   current.setEnd(b.lastChild,endOffset);
   if(!current.cloneContents().isEqualNode(selected))return;
  }
  if(backwards)selection.setBaseAndExtent(b.lastChild,endOffset,a.lastChild,startOffset);
  else selection.setBaseAndExtent(a.lastChild,startOffset,b.lastChild,endOffset);
 };
}
function focusDiaryRefresh(){
 document.querySelector('[data-view=diaries]').focus({preventScroll:true});
 q('lastSync').scrollIntoView({block:'center'});
}
async function show(which,automatic=false){
 if(!authorized)return;
 if(which!==currentView){
  closePhonePreview();
  toggleAppendTime.hidden=true;
  // Only a pending user selection needs cancellation. Live refreshes of the
  // bound diary already check the socket, record ID and binding before applying.
  if(entryRead && !entryRead.failed)invalidateOpen();
  else clearEntryRead();
  if(records.querySelector(currentView==='months'?'section':'button.entry')){
   previousLists.set(currentView,Array.from(records.children));
  }
  clear(records);
  q('lastSync').textContent=which==='months'?'正在读取长期记录列表…':'正在读取普通日记列表…';
 }
 currentView=which;editorZone.hidden=(which!=='diaries');
 const token=++generation;
 listUnverified=true;
 try{
  const data=await api(which==='months'?'/api/months':'/api/diaries');
  if(token!==generation)return;
  if(which==='diaries' && (!Array.isArray(data?.items) || !data.items.every(d=>
    typeof d?.id==='string' && d.id.trim() && typeof d.title==='string' &&
    typeof d.preview==='string' && typeof d.date==='string'))){
   throw Error('日记列表不完整');
  }
  if(which==='diaries' && new Set(data.items.map(d=>d.id)).size!==data.items.length){
   throw Error('日记列表中存在重复的记录标识');
  }
  if(which==='months' && (!Array.isArray(data?.topics) || !data.topics.every(validTopic))){
   throw Error('长期记录列表不完整');
  }
  if(which==='months'){
   // Legacy previews without a usable ID are never navigation anchors.
   const ids=new Set();
   for(const {id,months} of data.topics){
    if(new Set(months.map(m=>m.month)).size!==months.length){
     throw Error('同一长期记录主题中存在重复月份');
    }
    if(typeof id!=='string' || !id.trim())continue;
    if(ids.has(id))throw Error('长期记录列表中存在重复的主题标识');
    ids.add(id);
   }
  }
  listUnverified=false;
  previousLists.delete(which);
  const livePreview=automatic && which==='months';
  const reading=livePreview?previewReadingPosition():null;
  const focusedTopic=livePreview && records.contains(document.activeElement)
   ?document.activeElement.dataset.topicHeading:null;
  const reselect=livePreview?previewSelection():null;
  const previous=records.querySelector('[data-jumped]');
  const jumpSource=previous?.dataset.jumped;
  const bounds=previous?.getBoundingClientRect();
  const restore=previous && ((!reading && document.activeElement.matches('[data-view=months]')) ||
   (document.activeElement===previous && bounds.bottom>0 && bounds.top<innerHeight));
  const anchor=restore?previous.closest('article').dataset:null;
  const focusedId=records.contains(document.activeElement)?document.activeElement.dataset.diaryId:null;
  const navigationId=document.activeElement===q('locateDiary')?openedId:focusedId;
  const indexState=which==='months'?previewIndexState(livePreview):null;
  const selections=which==='months'?pendingMonths():null;
  previous?.removeAttribute('data-jumped');
  clear(records);
  if(which==='diaries'){
   for(const d of data.items){
    const row=document.createElement('button');
    row.type='button';
    row.className='entry';
    row.dataset.diaryId=d.id;
    paragraph(d.title||'无标题',row,'strong');
    paragraph(d.preview||'',row,'span');
    paragraph(d.date||'',row,'time');
    row.addEventListener('click',()=>requestEntry(d.id,row));
    records.append(row);
    if(d.id===focusedId)row.focus();
   }
   markOpenDiary();
   markEntryRead();
   // GET /api/diaries uses take(200) without a total or continuation flag.
   if(data.items.length===200){
    paragraph('此列表最多显示最近 200 篇普通日记。如需核对更早的记录，请在手机上查看。',records,'small');
   }
   if(navigationId && !data.items.some(d=>d.id===navigationId)){
    q('lastSync').textContent='普通日记列表已刷新，原定位的日记不在当前列表中。可点「普通日记」刷新。';
    focusDiaryRefresh();
    return;
   }
  }else{
   const matches=[];
   const index=document.createElement('details');
   if(data.topics.length>1){
    const summary=paragraph('按长期记录跳转',index,'summary');
    identifyIndexControl(summary,indexState,'topics');
    records.append(index);
   }
   for(const [position,t] of data.topics.entries()){
    const top=document.createElement('section');
    const heading=paragraph(t.title,top,'h2');
    if(data.topics.length>1){
     heading.tabIndex=-1;
     const jump=paragraph((position+1)+'. '+(t.title||'无标题'),index,'button');
     if(typeof t.id==='string' && t.id.trim()){
      heading.dataset.topicHeading=t.id;
      identifyIndexControl(jump,indexState,JSON.stringify([t.id]));
     }
     // Return to the exact button that led here, even for identical titles.
     heading.addEventListener('keydown',e=>{
      if(!isPreviewReturn(e))return;
      index.open=true;
      jump.focus();
      if(document.activeElement===jump)e.preventDefault();
     });
     jump.addEventListener('click',()=>{
      records.querySelector('[data-jumped]')?.removeAttribute('data-jumped');
      heading.focus({preventScroll:true});
      heading.scrollIntoView({block:'start'});
     });
    }
    const rows=[];
    const selection=selections.get(t.id);
    // Keep the landing point's return control if a refresh leaves only its month.
    const keepOrigin=anchor?.topic && anchor.topic===t.id && t.months.length===1 &&
     anchor.month===t.months[0].month && (jumpSource==='month' || jumpSource==='quarter');
    if(t.months.length>1 || keepOrigin || (selection && t.months.length===1)){
     const picker=document.createElement('select');
     picker.setAttribute('aria-label',t.title+' · 选择月份');
     for(const m of t.months)picker.add(new Option(m.month));
     top.append(picker);
     const jump=paragraph('跳转',top,'button');
     jump.dataset.monthJump='';
     if(typeof t.id==='string' && t.id.trim())picker.dataset.topic=t.id;
     picker.addEventListener('change',()=>{
      records.querySelector('[data-jumped]')?.removeAttribute('data-jumped');
      picker.dataset.pending='';
      enableMonthJump(picker);
     });
     if(selection){
      picker.dataset.pending='';
      picker.value=selection.month;
      if(picker.selectedIndex<0){
       const missing=new Option('原月份不可用，请重新选择','',false,true);
       missing.disabled=true;
       picker.add(missing);
       jump.disabled=true;
      }
      if(selection.focus)indexState.targets.push(selection.focus==='jump'&&!jump.disabled?jump:picker);
     }
     function goTo(index,source){
      const row=rows[index];
      if(!row)return;
      jumpToPreview(row,source);
     }
     jump.addEventListener('click',()=>goTo(picker.selectedIndex));
     if(t.months.length>1 || (keepOrigin && jumpSource==='quarter'))addQuarterIndex(top,t.months,goTo,t.id,indexState);
    }
    for(const m of t.months){
     const row=document.createElement('article');
     row.className='entry';
     paragraph(m.month+' · '+m.days+'天 · '+m.count+'条 · 预览 '+m.preview.length+' 条',row,'strong');
     row.dataset.month=m.month;
     const days=m.preview.map(p=>phoneDay(p.time));
     const groupDays=days.every(Boolean);
     const dayTargets=new Map();
     let parent=row;
     for(const [i,p] of m.preview.entries()){
      const day=days[i];
      if(!day || day!==days[i-1])parent=row;
      // Bound a confirmed run so a neighboring UTC entry never inherits its date.
      if(day && day!==days[i-1] && (groupDays || day===days[i+1])){
       if(!groupDays){
        parent=document.createElement('div');
        parent.setAttribute('role','group');
        parent.setAttribute('aria-label',day);
        row.append(parent);
       }
       const heading=paragraph(day,parent,groupDays?'h3':'strong');
       heading.dataset.day=day;
       if(!dayTargets.has(day))dayTargets.set(day,heading);
      }
      const line=paragraph('',parent);
      const time=paragraph(p.time+' ',line,'time');
      time.hidden=!showAppendTime;
      // In mixed previews a shared heading could misdate an adjacent UTC entry.
      if(!groupDays && parent===row && day){
       paragraph(day+' ',line,'span').className='preview-day';
       line.dataset.day=day;
       line.tabIndex=-1;
       if(!dayTargets.has(day))dayTargets.set(day,line);
      }
      line.append(p.text);
     }
     if(typeof t.id==='string' && t.id.trim()){
      row.dataset.topic=t.id;
      if(anchor?.topic===t.id && anchor.month===m.month){
       const day=previous.dataset.day;
       matches.push(day?dayTargets.get(day):row);
      }
     }
     if(dayTargets.size>1){
      const index=document.createElement('details');
      const summary=paragraph('按预览日期跳转',index,'summary');
      if(row.dataset.topic)identifyIndexControl(summary,indexState,JSON.stringify([t.id,m.month,'days']));
      for(const [day,target] of dayTargets){
       const button=paragraph(day,index,'button');
       button.dataset.previewDay=day;
       if(row.dataset.topic)identifyIndexControl(button,indexState,JSON.stringify([t.id,m.month,day]));
       button.addEventListener('click',()=>jumpToPreview(target,'day'));
      }
      row.querySelector('strong').after(index);
     }
     row.tabIndex=-1;
     rows.push(row);
     top.append(row);
    }
    records.append(top);
    // Restore keyboard return by validated topic ID without scrolling away from the paragraph.
    if(focusedTopic && heading.dataset.topicHeading===focusedTopic)heading.focus({preventScroll:true});
   }
   toggleAppendTime.hidden=!records.querySelector('time');
   if(indexState.targets.length===1)indexState.targets[0].focus();
   const keepReading=reading && !indexState.targets.length && (!restore || bounds.top<0);
   if(keepReading)reading();
   if(restore){
    if(matches.length===1 && matches[0])jumpToPreview(matches[0],jumpSource,!keepReading);
    else{
     q('lastSync').textContent='已刷新，原位置不在当前预览中，请重新选择。';
     document.querySelector('[data-view=months]').focus();
     return;
    }
   }
   reselect?.();
  }
  q('lastSync').textContent=(which==='diaries'?'普通日记':'长期记录')+'列表已刷新 '+new Date().toLocaleTimeString();
 }catch(e){
  if(token!==generation)return;
  if(e.accessDenied){resetListSession();return}
  const monthly=which==='months';
  const label=monthly?'长期记录':'普通日记';
  q('lastSync').textContent=label+'列表刷新失败';
  if(previousLists.has(which)){
   records.replaceChildren(...previousLists.get(which));
   previousLists.delete(which);
   if(monthly)toggleAppendTime.hidden=!records.querySelector('time');
   else markOpenDiary();
  }
  if(records.querySelector(monthly?'section':'.entry')){
   records.querySelector('.notice')?.remove();
   const notice=paragraph('刷新失败，以下为上次读取的'+label+'，可能已过期。请点「'+label+'」刷新。',records);
   notice.className='notice';
   if(!monthly)notice.setAttribute('role','alert');
   records.prepend(notice);
   if(!monthly){
    // The stale rows become inert and their locator disappears. Leave other focus alone.
    const focused=document.activeElement;
    const losingFocus=focused===q('locateDiary') || (records.contains(focused) && focused.matches('button.entry'));
    for(const row of records.querySelectorAll('.entry'))row.inert=true;
    if(losingFocus)focusDiaryRefresh();
   }
   return;
  }
  clear(records);paragraph('读取失败：'+e.message,records);
 }
}
q('pairButton').addEventListener('click',pair);newEntry();
for(const b of document.querySelectorAll('button[data-view]'))b.addEventListener('click',()=>show(b.dataset.view));
window.addEventListener('beforeunload',e=>{
 if(!dirty)return;
 e.preventDefault();
 e.returnValue='';
});
window.addEventListener('pagehide',event=>{
 ++pageCycle;
 clearTimeout(refreshTimer);
 if(!event.persisted || (!authorized && !resumeWorkspace)){closeConnection();return}
 resumeWorkspace=true;
 resetListSession();
 q('pairButton').disabled=true;
 q('pairState').textContent='正在核对手机连接…';
});
window.addEventListener('pageshow',async event=>{
 if(!event.persisted || !resumeWorkspace)return;
 const cycle=pageCycle;
 await status(false,true);
 if(cycle!==pageCycle)return;
 resumeWorkspace=false;
 q('pairButton').disabled=false;
});
status();
})();''';
