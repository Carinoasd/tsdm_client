/// What the pages of the music index's editor share:
///
/// - The words of a failure are the web page's (`mod.js` `fail()`): a refused write says "no permission", a refused
///   read the lost right to fix; an unreadable answer of a write is an unknown outcome; a limited outside site is
///   noted; every failure has words in each language.
/// - The message of a write has an undo, which undoes its batch once and tells what it came to; a refresh (no batch)
///   has none. A large batch is undone in parts: while rows are left the message keeps its undo. A refused undo
///   changed nothing; one without an answer may have: the page reads again. Another account: said, nothing redone.
/// - The editor's link to the music wall goes back down to the wall it was opened from, through the pages of the
///   index between them, and never closes a page the member may be filling in; without such a wall the caller opens
///   one.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';

Translations get _t => LocaleSettings.instance.currentTranslations;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(() {
    BgmMusicRepository.resetMemory();
    BgmMusicModRepository.resetMemory();
    BgmMusicMemory.reset();
    BgmMusicMemory.store = BgmMusicChoicesStore.memory();
    LocaleSettings.setLocaleSync(AppLocale.zhCn);
  });
  tearDown(() => BgmMusicMemory.store = null);

  group('the words of a failure', () {
    String text(BgmMusicFailure kind, {bool write = false, bool limited = false}) =>
        bgmMusicFailureText(_t, BgmMusicException(kind, limited: limited), write: write);

    test("the web page's words, by what was refused", () {
      expect(text(BgmMusicFailure.busy), '其他人正在修改，请稍后再试');
      expect(text(BgmMusicFailure.noThread), '帖子不在你可编辑的版块');
      expect(text(BgmMusicFailure.noSubject), '找不到这张发行');
      expect(text(BgmMusicFailure.badSubject), '没有读到这个发行的资料');
      expect(text(BgmMusicFailure.noName), '请填写发行名称');
      expect(text(BgmMusicFailure.tooFast), '操作太频繁，请稍等几秒再试');
      expect(text(BgmMusicFailure.notUpgraded), contains('升级'));
      // The same whether a read or a write was refused.
      for (final kind in [BgmMusicFailure.busy, BgmMusicFailure.noThread, BgmMusicFailure.tooFast]) {
        expect(text(kind, write: true), text(kind));
      }
    });

    test('a refused write says "no permission"; a refused read, the lost right to fix', () {
      expect(text(BgmMusicFailure.noPermission, write: true), '没有权限');
      expect(text(BgmMusicFailure.noPermission), '只有音乐版块的版主可以使用修正页');
      expect(text(BgmMusicFailure.notEditor), text(BgmMusicFailure.noPermission));
    });

    test('a write without a readable answer has an unknown outcome; a read simply failed', () {
      expect(text(BgmMusicFailure.outcomeUnknown, write: true), '没有收到回应，请先确认结果再重试');
      expect(text(BgmMusicFailure.unreadable, write: true), text(BgmMusicFailure.outcomeUnknown, write: true));
      expect(text(BgmMusicFailure.unreadable), '加载失败');
      expect(bgmMusicOutcomeUnknown(const BgmMusicException(BgmMusicFailure.outcomeUnknown)), isTrue);
      expect(bgmMusicOutcomeUnknown(const BgmMusicException(BgmMusicFailure.unreadable)), isTrue);
      expect(bgmMusicOutcomeUnknown(const BgmMusicException(BgmMusicFailure.busy)), isFalse);
    });

    test('any other failed write changed nothing; any other failed read failed', () {
      for (final kind in [BgmMusicFailure.badOp, BgmMusicFailure.badRequest, BgmMusicFailure.other]) {
        expect(text(kind, write: true), '操作失败', reason: '$kind');
        expect(text(kind), '加载失败', reason: '$kind');
      }
    });

    test('a limited outside site is noted', () {
      expect(text(BgmMusicFailure.badSubject, limited: true), '没有读到这个发行的资料（外部网站限速中，部分资料可能不完整，请稍后再试）');
    });

    test('every failure has words in each language, for a read and for a write', () {
      for (final locale in AppLocale.values) {
        LocaleSettings.setLocaleSync(locale);
        for (final kind in BgmMusicFailure.values) {
          expect(text(kind), isNotEmpty, reason: '$locale $kind');
          expect(text(kind, write: true), isNotEmpty, reason: '$locale $kind write');
        }
      }
    });
  });

  group('the message of a write', () {
    late BgmMusicFakeEditor editor;
    late List<BgmMusicHttp?> undoAnswers;
    late int undone;

    setUp(() {
      undone = 0;
      undoAnswers = [(status: 200, data: '{"n":3,"skip":0,"left":0}')];
      editor = BgmMusicFakeEditor(
        answer: (op, body) {
          expect(op, 'undo');
          expect(body['batch'], '41');
          return undoAnswers.length > 1 ? undoAnswers.removeAt(0) : undoAnswers.single;
        },
      );
    });

    Future<void> show(WidgetTester tester) => MusicTestApp(
      MusicFakeForum(wall: musicMemberWall),
    ).pump(tester, (_) => const Scaffold(body: Text('page')));

    void tell({int batch = 41, bool queue = false}) => bgmMusicTellWrite(
      t: _t,
      message: 'saved',
      batch: batch,
      repository: editor.repo(),
      onUndone: () => undone++,
      queue: queue,
    );

    /// The frames of a message coming up: only then does its time start to run, and can its button be pressed.
    Future<void> comeUp(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
    }

    Future<void> pressUndo(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(SnackBarAction, '撤销'));
      // The undo's answer, the message of the write going, then the next message coming up.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
      await comeUp(tester);
    }

    testWidgets('an undo that undoes its batch once and tells what it came to', (tester) async {
      await show(tester);
      final before = bgmMusicChanges.value;
      tell();
      await comeUp(tester);
      expect(find.text('saved'), findsOneWidget);
      await pressUndo(tester);
      expect(editor.posts.map((p) => p.$1), ['undo']);
      expect(find.text('已撤销 3 项'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing, reason: 'nothing left to undo');
      expect(undone, 1);
      expect(bgmMusicChanges.value, greaterThan(before), reason: 'the pages of the index read again by themselves');
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('the message stays for the nine seconds of the web page, then goes', (tester) async {
      await show(tester);
      tell();
      await comeUp(tester);
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('saved'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('saved'), findsNothing);
      expect(editor.posts, isEmpty);
    });

    testWidgets('a refresh is no batch: told without an undo', (tester) async {
      await show(tester);
      tell(batch: 0);
      await comeUp(tester);
      expect(find.text('saved'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('rows left alone are told', (tester) async {
      await show(tester);
      undoAnswers = [(status: 200, data: '{"n":2,"skip":1,"left":0}')];
      tell();
      await comeUp(tester);
      await pressUndo(tester);
      expect(find.text('已撤销 2 项，1 项之后又被改过或没有权限，未撤销'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('a large batch is undone in parts: the message keeps its undo while rows are left', (tester) async {
      await show(tester);
      undoAnswers = [
        (status: 200, data: '{"n":200,"skip":0,"left":150}'),
        (status: 200, data: '{"n":120,"skip":30,"left":0}'),
      ];
      tell();
      await comeUp(tester);
      await pressUndo(tester);
      expect(find.text('已撤销 200 项，还剩 150 项'), findsOneWidget);
      expect(undone, 1);
      // The same batch again, from the message of the part done.
      await pressUndo(tester);
      expect(editor.posts.map((p) => p.$1), ['undo', 'undo']);
      expect(find.text('已撤销 120 项，30 项之后又被改过或没有权限，未撤销'), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      expect(undone, 2);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('both at once: rows left alone and rows left to undo', (tester) async {
      await show(tester);
      undoAnswers = [(status: 200, data: '{"n":5,"skip":2,"left":7}')];
      tell();
      await comeUp(tester);
      await pressUndo(tester);
      expect(find.text('已撤销 5 项，2 项之后又被改过或没有权限，未撤销，还剩 7 项'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, '撤销'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('a refused undo changed nothing: said, and nothing read again', (tester) async {
      await show(tester);
      final before = bgmMusicChanges.value;
      undoAnswers = [(status: 200, data: '{"error":"busy"}')];
      tell();
      await comeUp(tester);
      await pressUndo(tester);
      expect(find.text('其他人正在修改，请稍后再试'), findsOneWidget);
      expect(undone, 0);
      expect(bgmMusicChanges.value, before);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('an undo without an answer may have been carried out: said so, read again, never sent twice', (
      tester,
    ) async {
      await show(tester);
      undoAnswers = [null];
      tell();
      await comeUp(tester);
      await pressUndo(tester);
      expect(find.text('没有收到回应，请先确认结果再重试'), findsOneWidget);
      expect(undone, 1);
      expect(editor.posts, hasLength(1));
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('another account logged in before the undo: said, nothing sent', (tester) async {
      await show(tester);
      tell();
      await comeUp(tester);
      editor.uid = 1001;
      await pressUndo(tester);
      expect(editor.posts, isEmpty);
      expect(find.text('账号已切换，请重新打开此页。'), findsOneWidget);
      expect(undone, 0);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('told on the app, not on the page: it outlives the page that did the write', (tester) async {
      final app = MusicTestApp(MusicFakeForum(wall: musicMemberWall));
      await app.pump(tester, (_) => const Scaffold(body: Text('home')));
      unawaited(app.router.pushNamed(ScreenPaths.bgmMusicEdit));
      await tester.pumpAndSettle();
      tell();
      await comeUp(tester);
      await app.back(tester);
      expect(find.text('home'), findsOneWidget);
      expect(find.text('saved'), findsOneWidget);
      await pressUndo(tester);
      expect(find.text('已撤销 3 项'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });
  });

  group("the editor's link to the music wall", () {
    late MusicFakeForum forum;
    late MusicTestApp app;

    /// The context of the editor's stand-in page, and the extra it was opened with.
    BuildContext? editor;
    Object? origin;

    setUp(() {
      forum = MusicFakeForum(wall: musicEditorWall);
      app = MusicTestApp(forum);
      editor = null;
      origin = null;
    });

    Widget editorPage(Object? extra) => Builder(
      builder: (context) {
        editor = context;
        origin = extra;
        return const Scaffold(body: Text('editor'));
      },
    );

    Future<void> showWall(WidgetTester tester) => app.pump(
      tester,
      (repo) => BgmMusicWallPage(
        fid: 20,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      ),
      currentUid: () => forum.uid,
      pages: {
        ScreenPaths.bgmMusicEdit: (state) => editorPage(state.extra),
        ScreenPaths.bgmMusicAssign: (state) => editorPage(state.extra),
      },
    );

    BgmMusicIndexSource sourceOfWall(WidgetTester tester) {
      late BgmMusicSession session;
      tester.element(find.byType(BgmMusicWallPage)).visitChildElements((e) {
        void walk(Element el) {
          if (el is StatefulElement && el.state is BgmMusicSession) session = el.state as BgmMusicSession;
          el.visitChildElements(walk);
        }

        walk(e);
      });
      return session.source;
    }

    Future<void> push(WidgetTester tester, String name, {Map<String, String> path = const {}, Object? extra}) async {
      unawaited(app.router.pushNamed(name, pathParameters: path, queryParameters: {'fid': '20'}, extra: extra));
      await tester.pumpAndSettle();
    }

    testWidgets('opened from the wall: back to that wall', (tester) async {
      await showWall(tester);
      final source = sourceOfWall(tester);
      expect(source.wallRoute, isNotNull);
      await push(tester, ScreenPaths.bgmMusicEdit, extra: source);
      expect(find.text('editor'), findsOneWidget);
      expect(bgmMusicBackToWall(editor!, origin), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicWallPage), findsOneWidget);
      expect(find.text('editor'), findsNothing);
      expect(app.router.state.uri.path, '/');
      expect(forum.walls, 1, reason: 'the wall was not opened a second time');
    });

    testWidgets('opened from a release opened from an artist opened from the wall: back down to the wall', (
      tester,
    ) async {
      await showWall(tester);
      final source = sourceOfWall(tester);
      await push(tester, ScreenPaths.bgmMusicArtist, path: {'aid': '9001'}, extra: source);
      await push(tester, ScreenPaths.bgmMusicRelease, path: {'sid': '7001'}, extra: source);
      await push(tester, ScreenPaths.bgmMusicAssign, path: {'tid': '1001'}, extra: source);
      expect(bgmMusicBackToWall(editor!, origin), isTrue);
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/');
      expect(find.byType(BgmMusicWallPage), findsOneWidget);
      expect(forum.walls, 1);
    });

    testWidgets('a page between that is not one of the index is never closed behind the member', (tester) async {
      await showWall(tester);
      final source = sourceOfWall(tester);
      // A thread page between the wall and the editor.
      await push(tester, ScreenPaths.threadV1);
      await push(tester, ScreenPaths.bgmMusicEdit, extra: source);
      expect(bgmMusicBackToWall(editor!, origin), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('editor'), findsOneWidget, reason: 'nothing was closed');
    });

    testWidgets('opened from a link, or with anything else as its extra: no wall to go back to', (tester) async {
      await showWall(tester);
      await push(tester, ScreenPaths.bgmMusicEdit);
      expect(bgmMusicBackToWall(editor!, origin), isFalse);
      await app.back(tester);
      await push(tester, ScreenPaths.bgmMusicEdit, extra: 'not a source');
      expect(bgmMusicBackToWall(editor!, origin), isFalse);
      expect(find.text('editor'), findsOneWidget);
    });

    testWidgets('the wall is gone (replaced under the editor): no wall to go back to', (tester) async {
      await showWall(tester);
      final source = sourceOfWall(tester)..retain();
      addTearDown(source.release);
      // The editor replaces everything (a link opened it at the root).
      app.router.goNamed(ScreenPaths.bgmMusicEdit, extra: source);
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicWallPage), findsNothing);
      expect(source.wallRoute, isNull, reason: 'the wall took its route back when it went');
      expect(bgmMusicBackToWall(editor!, origin), isFalse);
    });

    testWidgets('a release page opened from a link has no wall: its editor does not go "back" to it', (tester) async {
      // No wall anywhere: the release page reads the index itself.
      await app.pump(
        tester,
        (_) => const Scaffold(body: Text('home')),
        currentUid: () => forum.uid,
        pages: {ScreenPaths.bgmMusicEdit: (state) => editorPage(state.extra)},
      );
      await push(tester, ScreenPaths.bgmMusicRelease, path: {'sid': '7001'});
      late BgmMusicSession session;
      void walk(Element el) {
        if (el is StatefulElement && el.state is BgmMusicSession) session = el.state as BgmMusicSession;
        el.visitChildElements(walk);
      }

      tester.binding.rootElement!.visitChildElements(walk);
      expect(session.source.wallRoute, isNull);
      unawaited(session.openEditor<void>(ScreenPaths.bgmMusicEdit));
      await tester.pumpAndSettle();
      expect(origin, same(session.source));
      expect(bgmMusicBackToWall(editor!, origin), isFalse);
    });
  });
}
