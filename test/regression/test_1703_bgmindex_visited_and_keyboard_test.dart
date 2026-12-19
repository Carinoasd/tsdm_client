/// Two things a member trips on in the pages of the Bangumi index, fixed:
///
/// - On a work page, a thread opened before is dimmed, as in the app's thread lists: a work may have dozens of
///   threads and which ones were looked at could not be told. A thread never opened is not; nothing is dimmed while
///   the setting that marks read threads is off.
/// - On the assign page, sending a search puts the on-screen keyboard away: it covered the results and the save bar.
///   With a hardware keyboard (no keyboard on screen) the search box keeps the focus, as the web page's does, so
///   that the next Enter searches again.
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

import 'bgmindex_assign_fakes.dart';

/// The reading records of an account that read threads [read].
final class _Records implements ReadingProgressStore {
  _Records(this.read);

  final Set<int> read;

  @override
  Stream<Map<int, ReadingProgress>> watch(int uid) => Stream.value({
    for (final tid in read) tid: const ReadingProgress(page: 1, floor: 2),
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => fail('not expected: ${invocation.memberName}');
}

BgmIndexThread _thread(int tid, String subject) => BgmIndexThread(tid: tid, subject: subject, author: 'Alice');

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });

  group('a thread opened before is dimmed on the work page', () {
    /// The rows of threads 1 and 2 for an account that read thread 2; [settings] to follow the app's setting.
    Future<void> pumpRows(WidgetTester tester, {SettingsBloc? settings, ThemeData? theme}) async {
      final progress = ReadingProgressCubit(store: _Records({2}), uid: 1000);
      addTearDown(progress.close);
      Widget app = BlocProvider<ReadingProgressCubit>.value(
        value: progress,
        child: TranslationProvider(
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  for (final tid in [1, 2])
                    WorkThreadRow(
                      key: ValueKey('row-$tid'),
                      thread: _thread(tid, 'thread number $tid'),
                      typeName: 'type',
                      forum: '',
                      onTap: () {},
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      if (settings != null) {
        app = BlocProvider<SettingsBloc>.value(value: settings, child: app);
      }
      await tester.pumpWidget(app);
      await tester.pump();
    }

    Color colorOf(WidgetTester tester, int tid) {
      final text = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(ValueKey('row-$tid')),
          matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('thread number')),
        ),
      );
      return text.text.style!.color!;
    }

    testWidgets('fainter than one never opened, in a light and a dark theme', (tester) async {
      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        await pumpRows(tester, theme: theme);
        final fresh = colorOf(tester, 1);
        final visited = colorOf(tester, 2);
        expect(fresh.a, 1, reason: 'a thread never opened keeps its color');
        expect(visited.a, lessThan(1));
        expect((visited.r, visited.g, visited.b), (fresh.r, fresh.g, fresh.b), reason: 'the same color, fainter');
        await tester.pumpWidget(const SizedBox());
      }
    });

    group("with the app's settings", () {
      // Made and closed outside the tests' fake clock: the database works on real time.
      late AppDatabase db;
      late SettingsRepository repository;
      late SettingsBloc settings;

      setUp(() async {
        db = AppDatabase(NativeDatabase.memory());
        repository = SettingsRepository(StorageProvider(db, {}, {}));
        await repository.init();
        settings = SettingsBloc(settingsRepository: repository, fragmentsRepository: FragmentsRepository());
      });
      tearDown(() async {
        await settings.close();
        await repository.dispose();
        await db.close();
      });

      testWidgets('dimmed while the setting that marks read threads is on (the default)', (tester) async {
        await pumpRows(tester, settings: settings);
        expect(colorOf(tester, 2).a, lessThan(1));
      });

      testWidgets('not while that setting is off', (tester) async {
        settings.add(const SettingsValueChanged(SettingsKeys.threadCardMarkVisited, false));
        // The bloc stores the value in the database, on real time: turns of the real and the fake clock until it
        // holds it, however long a slow machine takes; the bound only ends a test where it never does.
        bool stored() => !settings.state.settingsMap.threadCardMarkVisited;
        for (var turn = 0; turn < 500 && !stored(); turn++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        expect(stored(), isTrue);
        await pumpRows(tester, settings: settings);
        expect(colorOf(tester, 2).a, 1);
        expect(colorOf(tester, 2), colorOf(tester, 1));
      });
    });
  });

  group('the assign page puts the on-screen keyboard away when a search is sent', () {
    setUp(BgmIndexRepository.resetMemory);
    tearDown(() => snackbarKey.currentState?.clearSnackBars());

    const query = ValueKey<String>('bgm-assign-query');

    // Whether the search box holds the focus (the node is the box's own, whatever widget carries it).
    bool boxFocused(WidgetTester tester) => tester
        .widget<EditableText>(find.descendant(of: find.byKey(query), matching: find.byType(EditableText)))
        .focusNode
        .hasFocus;

    Future<AssignForum> openSearch(WidgetTester tester) async {
      final forum = AssignForum();
      await pumpAssignPage(
        tester,
        BgmIndexAssignPage(tid: 1001, repository: forum.repository),
        size: const Size(400, 800),
      );
      // A window of a phone's size: the page's list builds its rows as they come into view.
      final list = find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-list')),
        matching: find.byType(Scrollable),
      );
      final searchTab = find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-sources')),
        matching: find.text(assignTr.bgmIndex.assign.sources.search),
      );
      await tester.scrollUntilVisible(searchTab, 120, scrollable: list.first);
      await tester.tap(searchTab);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(query), 120, scrollable: list.first);
      await tester.tap(find.byKey(query));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(boxFocused(tester), isTrue);
      return forum;
    }

    testWidgets('a keyboard on screen: gone after the search, the save bar in sight', (tester) async {
      final forum = await openSearch(tester);
      // The keyboard of a phone takes the lower part of the screen.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      final sent = forum.bodiesOf('search').length;
      await tester.enterText(find.byKey(query), '示例作品');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('search'), hasLength(sent + 1), reason: 'the search went out once');
      expect(forum.bodiesOf('search').last, containsPair('kw', '示例作品'));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(boxFocused(tester), isFalse);
    });

    testWidgets('a hardware keyboard: the box keeps the focus, the next Enter searches again', (tester) async {
      final forum = await openSearch(tester);
      final sent = forum.bodiesOf('search').length;
      await tester.enterText(find.byKey(query), '示例作品');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('search'), hasLength(sent + 1));
      expect(tester.testTextInput.isVisible, isTrue);
      expect(boxFocused(tester), isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('search'), hasLength(sent + 2));
    });
  });
}
