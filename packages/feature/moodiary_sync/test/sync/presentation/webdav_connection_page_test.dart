import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_components/moodiary_components.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_sync/src/data/webdav_connection_probe.dart';
import 'package:moodiary_sync/src/presentation/widget/webdav_connection_page.dart';

void main() {
  test('a WebDAV multistatus must confirm collection read access', () {
    const response = '''
<D:multistatus xmlns:D="DAV:"><D:response><D:href>/dav/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop>
<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>
''';
    expect(hasReadableWebDavCollection(response), isTrue);
    expect(
      hasReadableWebDavCollection(
        response.replaceAll('200 OK', '403 Forbidden'),
      ),
      isFalse,
    );
    expect(
      hasReadableWebDavCollection(response.replaceAll('<D:collection/>', '')),
      isFalse,
    );
    expect(hasReadableWebDavCollection('<html>Sign in</html>'), isFalse);
  });

  testWidgets(
    'test and save are separate, and changing fields clears verification',
    (tester) async {
      final tests = <List<String>>[];
      final saves = <List<String>>[];
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildMuiTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  child: const Text('Open'),
                  onPressed: () => Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => WebDavConnectionPage(
                        initial: const [
                          'https://dav.jianguoyun.com/dav/',
                          'test-user',
                          'demo-token',
                        ],
                        configured: true,
                        testOptions: (options) async => tests.add(options),
                        saveOptions: (options) async => saves.add(options),
                        clearOptions: () async {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final t = l10n.sync;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text(t.webdavUntested), findsOneWidget);
      final fields = find.byType(EditableText);
      expect(tester.widget<EditableText>(fields.at(2)).obscureText, isTrue);

      final testButton = find.widgetWithText(OutlinedButton, t.testConnection);
      await tester.ensureVisible(testButton);
      await tester.tap(testButton);
      await tester.pumpAndSettle();
      expect(tests, hasLength(1));
      expect(saves, isEmpty);
      expect(find.text(t.webdavReadAccessConfirmed), findsOneWidget);

      await tester.enterText(fields.at(1), 'another-user');
      await tester.pumpAndSettle();
      expect(find.text(t.webdavUntested), findsOneWidget);
      final saveButton = find.widgetWithText(
        FilledButton,
        t.webdavSaveConfiguration,
      );
      await tester.ensureVisible(saveButton);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(saves.single[1], 'another-user');
      expect(tests, hasLength(1));
      expect(find.text('Open'), findsOneWidget);
    },
  );
}
