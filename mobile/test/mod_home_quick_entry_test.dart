// The app still uses this compatibility bridge for its native widget themes.
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moodiary_data/moodiary_data.dart';
import 'package:moodiary_di/moodiary_di.dart';
import 'package:moodiary_i18n/moodiary_i18n.dart';
import 'package:moodiary_mobile/app/home/diary_long_records.dart';
import 'package:moodiary_mobile/app/home/mod_continuous.dart';
import 'package:moodiary_mobile/app/home/mod_month_composer.dart';
import 'package:moodiary_mobile/app/home/mod_month_page.dart';
import 'package:moodiary_models/moodiary_models.dart';
import 'package:moodiary_storage/moodiary_storage.dart';
import 'package:moodiary_storage/testing.dart';
import 'package:mui/mui.dart';

class _Repository implements DiaryRepository {
  final events = StreamController<DiaryEvent>.broadcast();
  final topic = Diary.create(
    title: 'Pinned topic',
    content: '',
    contentText: '',
    imageName: [],
    audioName: [],
    videoName: [],
    type: DiaryType.tiptap,
    tags: [ModDiary.topicTag, ModDiary.pinTag, '${ModDiary.rankPrefix}0'],
  );
  @override
  Stream<DiaryEvent> get diaryEvents => events.stream;
  late final records = [topic];
  @override
  Future<List<Diary>> getAllDiaries() async => records;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MoodiaryDatabase db;
  late _Repository repository;
  setUp(() {
    getIt.registerSingleton<IKVStorage>(MemoryKVStorage());
    db = MoodiaryDatabase.forTesting(NativeDatabase.memory());
    repository = _Repository();
    getIt.registerSingleton<MoodiaryDatabase>(db);
    getIt.registerSingleton<DiaryRepository>(repository);
  });
  tearDown(() async {
    await repository.events.close();
    await db.close();
    await getIt.reset();
  });
  testWidgets(
    'home plus opens one protected sheet without pushing a topic page',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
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
            builder: (context, child) =>
                MaterialUiCompatibilityBridge(child: child!),
            home: const Scaffold(
              body: DiaryLongRecords(
                showAll: false,
                selecting: false,
                home: Text('Original home'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.month.append));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsOneWidget);
      expect(find.byType(ModTopicPage), findsNothing);
      expect(find.byType(ModMonthPage), findsNothing);
      await tester.tapAt(const Offset(380, 500));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.common.close));
      await tester.pumpAndSettle();
      expect(find.byType(ModMonthComposer), findsNothing);
      expect(find.text('Original home'), findsOneWidget);
      expect(find.byType(ModTopicPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('long record sorting also changes the home preview', (
    tester,
  ) async {
    final baseline = DateTime.utc(2026, 1);
    repository.records
      ..clear()
      ..addAll([
        for (var i = 0; i < 4; i++)
          repository.topic.copyWith(
            id: 'topic-$i',
            title: 'Record $i',
            time: baseline.add(Duration(days: i)),
            tags: [ModDiary.topicTag],
          ),
        repository.topic.copyWith(
          id: 'ordinary',
          title: 'Ordinary pin',
          tags: [ModDiary.pinTag],
        ),
        repository.topic.copyWith(
          id: 'hidden',
          title: 'Deleted topic',
          show: false,
        ),
      ]);
    Future<void> show({required bool all}) async {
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
              body: DiaryLongRecords(
                showAll: all,
                selecting: false,
                home: const Text('Ordinary diary feed'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(all: false);
    expect(find.text('Record 0'), findsNothing);
    expect(find.text('Record 3'), findsOneWidget);
    expect(find.text('Ordinary diary feed'), findsOneWidget);
    expect(find.text('Ordinary pin'), findsNothing);
    expect(find.text('Deleted topic'), findsNothing);
    await show(all: true);
    expect(find.text('Record 0'), findsOneWidget);
    expect(find.text('Record 3'), findsOneWidget);
    expect(find.text('Ordinary diary feed'), findsNothing);
    await tester.tap(find.byTooltip(l10n.diary.sortTitle));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text(l10n.dailynotes.diaryLongRecordSortTitle),
        matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
      ),
    );
    await tester.pumpAndSettle();
    await show(all: false);
    expect(find.text('Record 0'), findsOneWidget);
    expect(find.text('Record 3'), findsNothing);
  });
}
