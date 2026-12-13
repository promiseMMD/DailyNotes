import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_mobile/app/dailynotes/data/daily_notes_store.dart';
import 'package:moodiary_mobile/app/home/mod_lan_service.dart';

void main() {
  test('paired note tags require a live phone grant through commit', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final service = ModLanServer.loopback(server);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    final db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    var interrupt = false;
    final store = DailyNotesStore(db, beforeOutboxWrite: () async {
      if (interrupt) {
        service.noteTagControl!.change(false);
        service.noteTagControl!.change(true);
      }
    });
    addTearDown(() async {
      client.close(force: true);
      if (service.isRunning) await service.stop();
      store.dispose();
      await db.close();
    });
    await store.open();
    service.attachNoteStore(store);
    final folder = await store.createFolder('Work');
    final note = await store.saveNote(
      title: 'Title', body: 'Private', tags: ['Old'], folderId: folder.id,
    );
    final archived = await store.saveNote(title: 'Hidden', body: 'A');
    final deleted = await store.saveNote(title: 'Trash', body: 'B');
    await store.setNoteArchived(archived.id, archived: true);
    await store.deleteNote(deleted.id);
    final pending = store.pendingOperationCount;
    final base = service.address!;
    Cookie? cookie;
    String? csrf;
    Future<({int status, dynamic data})> call(String method, String path,
        {Map<String, Object>? body, bool token = true, String? origin}) async {
      final req = await client.openUrl(method, Uri.parse('$base$path'));
      req.headers.set('origin', origin ?? base);
      if (cookie != null) req.cookies.add(cookie!);
      if (token && csrf != null) req.headers.set('x-moodiary-csrf', csrf!);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      if (res.cookies.isNotEmpty) cookie = res.cookies.single;
      expect(res.headers.value('cache-control'), contains('no-store'));
      final data = jsonDecode(await utf8.decoder.bind(res).join());
      return (status: res.statusCode, data: data);
    }

    Future<void> pair() async {
      final id = (await call('POST', '/api/pair/request')).data['id'] as String;
      service.approve(id);
      await call('GET', '/api/pair/status?id=$id');
      csrf = (await call('GET', '/api/session')).data['csrf'] as String;
    }

    const path = '/api/note-tags';
    final revision = note.storageRevision!;
    final body = <String, Object>{'id': note.id, 'revision': revision, 'tag': 'New'};
    Future<void> denied(int status) async {
      expect((await call('GET', path)).status, status);
      expect((await call('POST', path, body: body)).status, status);
    }

    await denied(401);
    await pair();
    await denied(403);
    final toggle = service.noteTagControl!;
    toggle.change(true);
    expect((await call('GET', path)).data, [
      {'id': note.id, 'title': 'Title', 'folderPath': 'Work', 'revision': revision},
    ]);
    expect((await call('POST', path, body: body, token: false)).status, 403);
    expect((await call('POST', path, body: body, origin: 'null')).status, 403);
    expect((await call('POST', path, body: {...body, 'body': 'x'})).status, 400);
    expect((await call('POST', path, body: {...body, 'tag': 'a,b'})).status, 400);
    for (final id in [archived.id, deleted.id, 'missing']) {
      expect((await call('POST', path, body: {...body, 'id': id})).status, 409);
    }
    interrupt = true;
    expect((await call('POST', path, body: body)).status, 403);
    interrupt = false;
    expect((await call('POST', path, body: body)).data, {'changed': true});
    expect((await call('POST', path, body: body)).status, 409);
    final events = await WebSocket.connect(
      "${base.replaceFirst('http:', 'ws:')}/api/events",
      headers: {'Origin': base, 'Cookie': '${cookie!.name}=${cookie!.value}'},
      customClient: client,
    );
    final welcome = Completer<void>();
    final signal = events.map((raw) => jsonDecode(raw as String))
        .firstWhere((event) {
          if (event['type'] == 'welcome') welcome.complete();
          return event['type'] == 'note-tags-invalidated';
        });
    await welcome.future.timeout(const Duration(seconds: 3));
    toggle.change(false);
    expect(await signal.timeout(const Duration(seconds: 3)),
        {'type': 'note-tags-invalidated'});
    await events.close();
    await denied(403);
    toggle.change(true);
    await pair();
    toggle.change(true);
    await denied(403);
    service.noteTagControl!.change(true);
    service.revokeAll();
    await denied(401);
    await pair();
    service.noteTagControl!.change(true);
    await service.stop();
    expect(service.noteTagControl, isNull);

    final fresh = DailyNotesStore(db);
    addTearDown(fresh.dispose);
    await fresh.open();
    final saved = fresh.unarchivedNotes.single;
    expect(saved.id, note.id);
    expect(saved.body, 'Private');
    expect(saved.tags, ['Old', 'New']);
    expect(saved.storageRevision, revision + 1);
    expect(fresh.pendingOperationCount, pending + 1);
  });
}
