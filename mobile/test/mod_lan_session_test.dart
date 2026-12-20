// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/mod_lan_page.dart';
import 'package:moodiary_mobile/app/home/mod_lan_service.dart';
import 'package:moodiary_utils/moodiary_utils.dart';
import 'package:mui/mui.dart';

// A synthetic stream only. No bind, interface lookup or native service.
class _Listener extends Stream<HttpRequest> implements HttpServer {
  final requests = StreamController<HttpRequest>();
  final attempts = <Completer<void>>[];

  @override
  InternetAddress get address => InternetAddress.loopbackIPv4;
  @override
  int get port => 11220;

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => requests.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<void> close({bool force = false}) async {
    expectSync(force, isTrue);
    final attempt = Completer<void>();
    attempts.add(attempt);
    await attempt.future;
    await requests.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PairHeaders extends Fake implements HttpHeaders {
  @override
  String? value(String name) => switch (name) {
    'host' => '127.0.0.1:11220',
    'origin' => 'http://127.0.0.1:11220',
    'user-agent' => 'Synthetic browser',
    _ => null,
  };

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  set contentType(ContentType? value) {}
}

class _PairResponse extends Fake implements HttpResponse {
  @override
  final headers = _PairHeaders();
  @override
  int statusCode = 0;
  @override
  void write(Object? object) {}
  @override
  Future<void> close() async {}
}

class _PairClient extends Fake implements HttpConnectionInfo {
  @override
  InternetAddress get remoteAddress => InternetAddress.loopbackIPv4;
}

class _PairRequest extends Fake implements HttpRequest {
  @override
  String get method => 'POST';
  @override
  Uri get uri => Uri.parse('/api/pair/request');
  @override
  final connectionInfo = _PairClient();
  @override
  final headers = _PairHeaders();
  @override
  final response = _PairResponse();
}

// Synthetic binding outcomes only. No sockets, network interfaces or plugins.
class _BindingService extends Fake implements ModLanServer {
  @override
  final ValueNotifier<ModLanPhase> phase = ValueNotifier(ModLanPhase.running);
  @override
  final connections = ValueNotifier(0);
  @override
  final tagChanges = ValueNotifier(0);
  @override
  final pendingPair = ValueNotifier<ModLanPairingRequest?>(null);
  @override
  ({bool enabled, ValueChanged<bool> change})? get noteTagControl => null;
  @override
  String? address = 'http://192.168.1.12:11220';
  String? nextAddress;
  int starts = 0;
  int stops = 0;

  @override
  Future<void> stop() async {
    stops++;
    phase.value = ModLanPhase.stopping;
    address = null;
    phase.value = ModLanPhase.stopped;
  }

  @override
  Future<String> start() async {
    starts++;
    phase.value = ModLanPhase.starting;
    address = nextAddress;
    if (address == null) {
      phase.value = ModLanPhase.startFailed;
      throw StateError('synthetic bind failure');
    }
    phase.value = ModLanPhase.running;
    return address!;
  }
}

void main() {
  testWidgets(
    'DN-189: manual rebind shows only the confirmed address and guides reconnection',
    (tester) async {
      final service = _BindingService();
      final original = service.address!;
      const replacement = 'http://192.168.2.15:11220';
      tester.view.physicalSize = const Size(340, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: .light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
            home: Scaffold(
              body: ModLanShortcut(page: ModLanWebPage.forTesting(service)),
            ),
          ),
        ),
      );
      final labels = l10n.dailynotesNavigation;
      await tester.tap(find.text('局域网 Web 工作台'));
      await tester.pumpAndSettle();
      Future<void> toggle() async {
        await tester.tap(find.byType(SwitchListTile).first);
        await tester.pumpAndSettle();
      }

      expect(find.text(original), findsOneWidget);
      expect(find.text(labels.lanAddressChanged), findsNothing);
      await toggle();
      expect(find.text(original), findsNothing);
      expect(service.starts, 0);
      await toggle();
      expect(find.text(labels.lanStartFailed), findsOneWidget);
      expect(find.text(labels.lanAddressMissing), findsOneWidget);
      expect(find.text(original), findsNothing);
      expect(service.starts, 1);
      service.nextAddress = replacement;
      await toggle();
      expect(find.text(replacement), findsOneWidget);
      expect(find.text(original), findsNothing);
      expect(find.text(labels.lanAddressChanged), findsOneWidget);
      expect(find.text(labels.lanAddressManual), findsOneWidget);
      expect(find.text(labels.lanAddressRestart), findsOneWidget);
      service.connections.value++;
      await tester.pump();
      expect(find.text(labels.lanAddressChanged), findsOneWidget);
      await toggle();
      expect(find.text(labels.lanAddressMissing), findsOneWidget);
      expect(find.text(replacement), findsNothing);
      await toggle();
      expect(find.text(replacement), findsOneWidget);
      expect(find.text(labels.lanAddressChanged), findsNothing);
      service.address = null;
      service.connections.value = 0;
      await tester.pumpAndSettle();
      expect(find.text(labels.lanAddressUnbound), findsOneWidget);
      expect(find.text(replacement), findsNothing);
      expect(find.text(labels.lanAddressManual), findsNothing);
      expect(service.starts, 3);
      expect(service.stops, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'DN-191: review the phone request time and approve only the current request',
    (tester) async {
      final listener = _Listener();
      final service = ModLanServer.loopback(listener);
      tester.view.physicalSize = const Size(340, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: .light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
            home: Scaffold(
              body: ListView(
                children: [
                  ModLanShortcut(page: ModLanWebPage.forTesting(service)),
                ],
              ),
            ),
          ),
        ),
      );
      final labels = l10n.dailynotesNavigation;
      Future<ModLanPairingRequest> request() async {
        final input = _PairRequest();
        listener.requests.add(input);
        await tester.pumpAndSettle();
        expect(input.response.statusCode, 202);
        return service.pendingPair.value!;
      }

      final first = await request();
      expect(find.text(labels.lanReviewRequest), findsOneWidget);
      expect(find.textContaining(first.code), findsNothing);
      await tester.tap(find.text(labels.lanReviewRequest));
      await tester.pumpAndSettle();
      expect(service.connections.value, 0);
      expect(find.text('IP 127.0.0.1'), findsOneWidget);
      final time = first.receivedAt;
      expect(first.expiresAt.difference(time), const Duration(seconds: 60));
      expect(
        find.text(
          labels.lanRequestedAt(
            time: '${TimeFormat.isoDate(time)} ${TimeFormat.timeHms(time)}',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text(labels.lanCode(code: first.code)), findsOneWidget);
      final allow = find.widgetWithText(FilledButton, labels.lanAllowOnce);
      final oldAction = tester.widget<FilledButton>(allow).onPressed!;
      await tester.tap(find.text(labels.lanReject));
      await tester.pumpAndSettle();
      expect(service.pendingPair.value, isNull);
      expect(service.connections.value, 0);
      final second = await request();
      expect(second.id, isNot(first.id));
      oldAction();
      expect(service.pendingPair.value, same(second));
      expect(service.connections.value, 0);
      await tester.tap(allow);
      await tester.pumpAndSettle();
      expect(service.pendingPair.value, isNull);
      expect(find.text(labels.lanActive(count: 1)), findsOneWidget);
      service.revokeAll();
      final expired = await request();
      final expiredAction = tester.widget<FilledButton>(allow).onPressed!;
      await tester.pump(const Duration(seconds: 61));
      await tester.pumpAndSettle();
      expect(find.text(labels.lanRequestExpired), findsOneWidget);
      expect(find.textContaining(expired.code), findsNothing);
      expect(allow, findsNothing);
      expect(find.text(labels.lanReject), findsNothing);
      expiredAction();
      expect(service.connections.value, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(labels.lanRequestExpired), findsOneWidget);
      final stopped = service.stop();
      await tester.pump();
      listener.attempts.single.complete();
      await tester.pumpAndSettle();
      await stopped;
      expect(find.text(labels.lanRequestExpired), findsNothing);
    },
  );

  testWidgets(
    'DN-188: closing the LAN listener survives leaving and reopening the page',
    (tester) async {
      final listener = _Listener();
      final service = ModLanServer.loopback(listener);
      tester.view.physicalSize = const Size(340, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: .light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ModLanWebPage.forTesting(service),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final labels = l10n.dailynotesNavigation;
      Future<void> open() async {
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      }

      Future<void> reopen() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
        await open();
      }

      await open();
      expect(find.text(labels.lanActive(count: 0)), findsOneWidget);
      service.connections.value = 1;
      await tester.pump();
      expect(find.text(labels.lanActive(count: 1)), findsOneWidget);
      await tester.tap(find.text(labels.lanStop));
      await tester.pumpAndSettle();
      expect(listener.attempts, hasLength(1));
      expect(find.text(labels.lanStopping), findsOneWidget);
      expect(service.connections.value, 0);
      await reopen();
      expect(find.text(labels.lanStopping), findsOneWidget);
      expect(find.text(labels.lanStopped), findsNothing);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull,
      );
      listener.attempts.single.complete();
      await tester.pumpAndSettle();
      expect(find.text(labels.lanStopped), findsOneWidget);
      await reopen();
      expect(find.text(labels.lanStopped), findsOneWidget);
      expect(find.text(labels.lanStop), findsNothing);
      expect(listener.attempts, hasLength(1));
      expect(service.isRunning, isFalse);
      expect(service.address, isNull);
    },
  );

  testWidgets(
    'DN-188: unconfirmed close retains the listener for manual retry only',
    (tester) async {
      final listener = _Listener();
      final service = ModLanServer.loopback(listener);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: .light),
            localizationsDelegates: const [
              ...GlobalMaterialLocalizations.delegates,
              GlobalMuiLocalizations.delegate,
            ],
            builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
            home: ModLanWebPage.forTesting(service),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final labels = l10n.dailynotesNavigation;
      await tester.tap(find.byType(SwitchListTile).first);
      await tester.pumpAndSettle();
      listener.attempts.single.completeError(
        StateError('synthetic-internal-detail'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('synthetic-internal-detail'), findsNothing);
      expect(find.text(labels.lanStopFailed), findsOneWidget);
      expect(find.text(labels.lanStopped), findsNothing);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull,
      );
      expect(listener.attempts, hasLength(1));
      await tester.tap(find.text(labels.lanRetryStop));
      await tester.pumpAndSettle();
      expect(listener.attempts, hasLength(2));
      expect(find.text(labels.lanStopping), findsOneWidget);
      listener.attempts.last.complete();
      await tester.pumpAndSettle();
      expect(find.text(labels.lanStopped), findsOneWidget);
      expect(find.text(labels.lanRetryStop), findsNothing);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNotNull,
      );
    },
  );
}
