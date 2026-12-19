/// What every page of the music index is built in ([BgmMusicScope]), tried with a page of the test's own and with the
/// app's pages opened from it:
///
/// - Opened from a link, a page reads the index of its board itself; a page opened from another one is handed that
///   page's index and asks nothing.
/// - The wait, then the content; a board that has no index says why, with a retry only where asking again may help.
/// - A refresh the member asked for reads again; one that gets no answer keeps what is shown and says so.
/// - The index changed through the app: the page on top reads it once; the page under it shows that read when it
///   comes back, without asking again; a page under another one does not read meanwhile.
/// - Another account: the page starts over and reads for it; the index handed over belonged to the account before.
/// - The manage mode is an editor's only, and the account's.
/// - Opening a page releases the focus, so the keyboard does not come back with the member.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_pages.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });

  late MusicFakeForum forum;
  late MusicTestApp app;

  /// The session of the test's page, set at every build of it.
  late BgmMusicSession session;

  /// How often the test's page was built.
  var builds = 0;

  setUp(() {
    BgmMusicRepository.resetMemory();
    BgmMusicMemory.reset();
    BgmMusicMemory.store = BgmMusicChoicesStore.memory();
    forum = MusicFakeForum(wall: musicMemberWall);
    app = MusicTestApp(forum);
    builds = 0;
  });
  tearDown(() => BgmMusicMemory.store = null);

  /// A page of the test's own in the scope: the number of releases as its content, and a search field.
  Widget probe(BgmMusicRepository Function() repo, {int? fid = 20, Object? initialData}) => BgmMusicScope(
    fid: fid,
    initialData: initialData,
    repository: repo,
    dataSaver: DataSaverMode.always,
    currentUid: () => forum.uid,
    builder: (context, s) {
      session = s;
      builds++;
      return Scaffold(
        appBar: AppBar(title: const Text('probe'), bottom: s.progress),
        body: s.body(
          (index) => Column(
            children: [
              const TextField(key: ValueKey('field')),
              Text('releases ${index.releases.length}'),
              Text('manage ${s.manage}'),
            ],
          ),
        ),
      );
    },
  );

  Future<void> show(WidgetTester tester, {int? fid = 20}) =>
      app.pump(tester, (repo) => probe(repo, fid: fid), currentUid: () => forum.uid);

  /// A text of the index's failures in the language shown.
  String errors(String Function(TranslationsBgmMusicErrorsEn tr) text) =>
      text(LocaleSettings.instance.currentTranslations.bgmMusic.errors);

  group('where the index comes from', () {
    testWidgets('opened by itself: it reads the index of its board, shows the wait, then the content', (tester) async {
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      // Not settled: the wait never stops moving.
      await app.pump(tester, probe, currentUid: () => forum.uid, settle: false);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'nothing is shown yet to refresh');
      expect(forum.gets.single, '$bgmMusicApiUrl&do=list&fid=20');
      held.complete(musicMemberWall());
      await tester.pumpAndSettle();
      expect(find.text('releases 6'), findsOneWidget);
      expect(session.fid, 20);
      expect(session.boardQuery, {'fid': '20'});
    });

    testWidgets('without a board: every music board', (tester) async {
      await show(tester, fid: null);
      expect(forum.gets.single, '$bgmMusicApiUrl&do=list');
      expect(session.fid, isNull);
      expect(session.boardQuery, isEmpty);
      await tester.pumpWidget(const SizedBox());
      forum.gets.clear();
      app = MusicTestApp(forum);
      await show(tester, fid: 0);
      expect(forum.gets.single, '$bgmMusicApiUrl&do=list');
      expect(session.fid, isNull);
    });

    testWidgets('a page opened from it is handed the index and asks nothing', (tester) async {
      await show(tester);
      expect(forum.walls, 1);
      unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '7001'}));
      await tester.pumpAndSettle();
      // The app's release page, with the name of the release from the index handed over.
      expect(find.widgetWithText(AppBar, '示例单曲'), findsOneWidget);
      expect(app.router.state.uri.toString(), '/bgmMusicRelease/7001?fid=20');
      expect(forum.walls, 1);
    });

    testWidgets('an index handed over for another board, or one nobody shows any more, is not used', (tester) async {
      final other = BgmMusicIndexSource(repository: forum.repo(), fid: 21)..retain();
      await other.load();
      expect(forum.walls, 1);
      await app.pump(tester, (repo) => probe(repo, initialData: other), currentUid: () => forum.uid);
      expect(session.source, isNot(same(other)));
      expect(forum.walls, 2);
      expect(forum.gets.last, '$bgmMusicApiUrl&do=list&fid=20');
      other.release();
      expect(other.disposed, isTrue);

      await tester.pumpWidget(const SizedBox());
      app = MusicTestApp(forum);
      await app.pump(tester, (repo) => probe(repo, fid: 21, initialData: other), currentUid: () => forum.uid);
      expect(session.source, isNot(same(other)));
      expect(forum.walls, 3);
      // Anything else as the route's extra is ignored.
      await tester.pumpWidget(const SizedBox());
      app = MusicTestApp(forum);
      await app.pump(tester, (repo) => probe(repo, initialData: 'not a source'), currentUid: () => forum.uid);
      expect(find.text('releases 6'), findsOneWidget);
    });

    testWidgets('the index lives on with the page it was handed to when the page that made it goes', (tester) async {
      await show(tester);
      final source = session.source;
      unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '7001'}));
      await tester.pumpAndSettle();
      // The first page is replaced under the release page (a link opened from it).
      app.router.go('/bgmMusicRelease/7001?fid=20', extra: source);
      await tester.pumpAndSettle();
      expect(source.disposed, isFalse);
      expect(find.widgetWithText(AppBar, '示例单曲'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(source.disposed, isTrue);
    });
  });

  group('no index', () {
    for (final (name, answer, message, retry) in <(String, BgmMusicHttp?, String Function(), bool)>[
      (
        'no music board',
        (status: 404, data: '{"error":"forum_disabled"}'),
        () => errors((tr) => tr.disabled),
        false,
      ),
      (
        'a member refused',
        (status: 403, data: '{"error":"no_permission","login":false}'),
        () => errors((tr) => tr.noPermission),
        false,
      ),
      (
        'a board with a password',
        (status: 403, data: '{"error":"forum_password","login":false}'),
        () => errors((tr) => tr.forumPassword),
        false,
      ),
      (
        'no plugin',
        (status: 200, data: '<root><![CDATA[插件不存在或已关闭]]></root>'),
        () => errors((tr) => tr.pluginMissing),
        false,
      ),
      ('no answer', null, () => errors((tr) => tr.failed), true),
    ]) {
      testWidgets("$name: said in the index's words${retry ? ', with a retry' : ''}", (tester) async {
        forum.wall = () => answer;
        await show(tester);
        expect(find.byType(FailureView), findsOneWidget);
        expect(find.text(message()), findsOneWidget);
        expect(tester.widget<FailureView>(find.byType(FailureView)).onRetry, retry ? isNotNull : isNull);
        expect(find.textContaining('releases'), findsNothing);
      });
    }

    testWidgets('the retry reads again and shows the index', (tester) async {
      forum.wall = () => null;
      await show(tester);
      forum.wall = musicMemberWall;
      tester.widget<FailureView>(find.byType(FailureView)).onRetry!();
      await tester.pumpAndSettle();
      expect(find.text('releases 6'), findsOneWidget);
      expect(forum.walls, 2);
    });
  });

  group('a refresh', () {
    testWidgets('reads again, the line under the bar moving meanwhile', (tester) async {
      await show(tester);
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      final refresh = session.refresh();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('releases 6'), findsOneWidget, reason: 'what was shown stays');
      // A press while it reads does nothing.
      await session.refresh();
      expect(forum.walls, 2);
      held.complete(musicMemberWall()..['releases'] = <String, Object?>{});
      await refresh;
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('releases 0'), findsOneWidget);
    });

    testWidgets('no answer: what is shown stays, and the member is told', (tester) async {
      await show(tester);
      forum.wall = () => null;
      final refresh = session.refresh();
      await tester.pump();
      await refresh;
      await tester.pump();
      expect(find.text('releases 6'), findsOneWidget);
      expect(find.widgetWithText(SnackBar, errors((tr) => tr.failed)), findsOneWidget);
      // The time of the message.
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  });

  group('the index changed through the app', () {
    testWidgets('on top: read once; under another page: only once back', (tester) async {
      await show(tester);
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'a change told while the page is on top (an undo from a message)');

      // An editor page on top makes two changes.
      unawaited(session.openEditor<void>(ScreenPaths.bgmMusicEdit));
      await tester.pumpAndSettle();
      expect(app.opened.single, '/bgmMusicEdit');
      expect(app.extras.single, same(session.source), reason: 'the index is handed to every page opened');
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'nothing read under the editor');
      await app.back(tester);
      expect(forum.walls, 3, reason: 'once, for both changes');
      expect(find.text('releases 6'), findsOneWidget);
    });

    testWidgets('a page that shares the index reads it; the page under it shows that read without asking', (
      tester,
    ) async {
      await show(tester);
      unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '7001'}));
      await tester.pumpAndSettle();
      expect(forum.walls, 1);
      // An edit made from the release page (its editor closed again): the index now names the release otherwise.
      final edited = musicMemberWall();
      ((edited['releases'] as Map)['7001'] as Map)['cn'] = '改过的名字';
      (edited['releases'] as Map).remove('7003');
      forum.wall = () => edited;
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'the page on top reads');
      expect(find.widgetWithText(AppBar, '改过的名字'), findsOneWidget);
      final before = builds;
      await app.back(tester);
      expect(forum.walls, 2, reason: 'the page under it shows the same read');
      expect(find.text('releases 5'), findsOneWidget);
      expect(builds, greaterThanOrEqualTo(before));
    });
  });

  group('another account', () {
    testWidgets('the page starts over and reads for it', (tester) async {
      forum.wall = () => forum.uid == 1000 ? musicEditorWall() : musicMemberWall();
      await show(tester);
      session.manage = true;
      await tester.pumpAndSettle();
      expect(find.text('manage true'), findsOneWidget);
      final first = session.source;

      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(session.source, isNot(same(first)));
      expect(first.disposed, isTrue);
      expect(session.source.repository.ownerUid, 1001);
      expect(find.text('manage false'), findsOneWidget, reason: "1001 edits nothing, and 1000's choice is not its");
      expect(BgmMusicMemory.manage, isFalse);
    });

    testWidgets('found out by a read (a cookie changed under the app): the same', (tester) async {
      await show(tester);
      // No word from the account stream.
      forum.uid = 1001;
      unawaited(session.refresh());
      await tester.pumpAndSettle();
      expect(session.source.repository.ownerUid, 1001);
      expect(find.text('releases 6'), findsOneWidget);
      expect(forum.walls, 2, reason: 'one read for the new account; the refused one never left');
    });

    testWidgets('on a page that was handed an index: its own index for the new account', (tester) async {
      await show(tester);
      final shared = session.source;
      unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '7001'}));
      await tester.pumpAndSettle();
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      // The release page reads for 1001; the page under it starts over only once it shows again.
      expect(forum.walls, 2);
      expect(shared.disposed, isFalse, reason: 'the page under it still holds it until it shows again');
      await app.back(tester);
      expect(forum.walls, 3);
      expect(shared.disposed, isTrue);
      expect(session.source.repository.ownerUid, 1001);
    });
  });

  group('the manage mode', () {
    testWidgets("an editor's only; kept for the account", (tester) async {
      await show(tester);
      expect(session.canEdit, isFalse);
      session.manage = true;
      await tester.pumpAndSettle();
      expect(find.text('manage false'), findsOneWidget, reason: 'a member who edits nothing has no manage mode');

      await tester.pumpWidget(const SizedBox());
      BgmMusicMemory.reset();
      forum.wall = musicEditorWall;
      app = MusicTestApp(forum);
      await show(tester);
      expect(session.canEdit, isTrue);
      expect(find.text('manage true'), findsOneWidget, reason: 'what 1000 chose came back');
      session.manage = false;
      await tester.pumpAndSettle();
      expect(find.text('manage false'), findsOneWidget);
      await BgmMusicMemory.store!.pending;
      expect((await BgmMusicMemory.store!.load(1000))?.manage, isFalse);
    });
  });

  group('opening the editor', () {
    testWidgets('for the board of the page when the member edits it, else for every board they edit', (tester) async {
      forum.wall = musicEditorWall;
      // Board 20 is a parent of the boards the member edits (21 and 22): no board is named.
      await show(tester);
      unawaited(session.openEditor<void>(ScreenPaths.bgmMusicEdit, queryParameters: {'tab': 'doubt'}));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicEdit?tab=doubt');
      await app.back(tester);
      // A thread: its own board.
      unawaited(
        session.openEditor<void>(ScreenPaths.bgmMusicAssign, pathParameters: {'tid': '1011'}, threadFid: 22),
      );
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicAssign/1011?fid=22');
      expect(app.extras.last, same(session.source));
      await app.back(tester);

      await tester.pumpWidget(const SizedBox());
      final wall = musicEditorWall()..['forum'] = {'fid': 21, 'name': 'Board'};
      forum.wall = () => wall;
      app = MusicTestApp(forum);
      await show(tester, fid: 21);
      unawaited(session.openEditor<void>(ScreenPaths.bgmMusicReleaseEdit, pathParameters: {'sid': '7001'}));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicReleaseEdit/7001?fid=21');
    });

    testWidgets('a page of the index opened with another board named keeps that board', (tester) async {
      await show(tester);
      unawaited(session.open<void>(ScreenPaths.bgmMusicUnsorted, queryParameters: {'fid': '22'}));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '/bgmMusicUnsorted?fid=22');
    });
  });

  testWidgets('opening a page releases the focus of a field, so the keyboard does not come back with the member', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '7001'}));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await app.back(tester);
    expect(tester.testTextInput.isVisible, isFalse, reason: 'back on the page: the field is not focused again');
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));
  });
}
