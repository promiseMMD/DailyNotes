// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/mod_lan_page.dart';
import 'package:moodiary_mobile/app/home/mod_lan_service.dart';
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
    expect(force, isTrue);
    final attempt = Completer<void>();
    attempts.add(attempt);
    await attempt.future;
    await requests.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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
