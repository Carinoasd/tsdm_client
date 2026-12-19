/// The pages of the music index plugin in a test app: fake forum answers, a router with the pages they open (the
/// music pages themselves; the editor's pages, the thread page and the anime index's work page as stand-ins recording
/// where they were opened), English or Chinese texts.
///
/// The wall the pages show is `test/data/bgmmusic/list_member.json` ([musicMemberWall]): boards 21 and 22 under 20;
/// releases 7001 (a single with a download and a CD edition, held by album 7002), 7002 (an album), 7003 (a soundtrack
/// of game 5002), 7004 (a concert), 7006 (a second single of the same name and artist as 7001, so shown on 7001's
/// card) and 3000000001 (imported from a store); artists 9001, 9002 and 3000000002; works 5001 (an anime the anime
/// index of board 11 has), 5002 (a game), 5003 (a drama), 5004 (a film); threads 1001 to 1007.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_unsorted_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_work_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Load the languages the tests show (deferred libraries, loaded outside a widget test's fake clock): call it in
/// `setUpAll`; [MusicTestApp.pump] then switches between them at once.
Future<void> musicLoadLocales() async {
  for (final locale in [AppLocale.en, AppLocale.zhTw, AppLocale.zhCn]) {
    await LocaleSettings.setLocale(locale);
  }
}

/// A sample of `test/data/bgmmusic`.
String musicSample(String name) => File('test/data/bgmmusic/$name').readAsStringSync();

/// The wall a member who edits nothing gets (`list_member.json`), decoded to change.
Map<String, dynamic> musicMemberWall() => jsonDecode(musicSample('list_member.json')) as Map<String, dynamic>;

/// The same wall as an editor of boards 21 and 22 gets it: `edit`, two threads still being matched, and two threads
/// linked to no release (1010 in board 21, 1011 in board 22).
Map<String, dynamic> musicEditorWall() {
  final wall = musicMemberWall()
    ..['admin'] = 1
    ..['pending'] = 2
    ..['edit'] = {
      'url': 'plugin.php?id=bgmmusic:mod',
      'fids': [21, 22],
    };
  Map<String, dynamic> unmatched(int tid, int fid, String subject, String author, int day) => {
    'id': tid,
    'f': fid,
    't': fid == 21 ? 1 : 0,
    's': subject,
    'a': author,
    'd': 1700000000 + day * 86400,
    'lp': 1700000000 + day * 86400 + 3600,
    'r': 0,
    'v': 2,
    'p': 0,
    'rp': 0,
    'm': 'audio',
    'hr': 0,
    'fm': <String>[],
    'sids': <int>[],
    'rd': '',
    'mb': 0,
  };

  (wall['threads'] as List)
    ..insert(0, unmatched(1010, 21, '[Alice] Unmatched thread one [FLAC]', 'Carol', 2))
    ..add(unmatched(1011, 22, '[Bob] Unmatched thread two', 'Bob', -30));
  return wall;
}

/// A forum answering the music index plugin: the wall from [wall] (an object, or an answer), the details of a
/// release from [release] and of an artist from [artist]; every url asked is in [gets].
final class MusicFakeForum {
  /// Constructor.
  MusicFakeForum({required this.wall, this.release, this.artist});

  /// The answer to `do=list`: a JSON object (status 200) or an answer, or a future of either.
  Object? Function() wall;

  /// The answer to `do=release`; the sample `release.json` by default.
  FutureOr<BgmMusicHttp?> Function(int sid)? release;

  /// The answer to `do=artist`; the sample `artist.json` by default.
  FutureOr<BgmMusicHttp?> Function(int aid)? artist;

  /// The urls asked.
  final gets = <String>[];

  /// The account logged in now; changed by a test to make the answers belong to the account before.
  int uid = 1000;

  /// The `do=list` asked.
  int get walls => gets.where((u) => u.contains('do=list')).length;

  /// The repository of the account logged in when it is made (1000 unless [uid] was changed).
  BgmMusicRepository repo() => BgmMusicRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      int idOf(String key) => int.parse(RegExp('$key=(\\d+)').firstMatch(url)!.group(1)!);
      if (url.contains('do=release')) {
        if (release case final answer?) return answer(idOf('sid'));
        return (status: 200, data: musicSample('release.json'));
      }
      if (url.contains('do=artist')) {
        if (artist case final answer?) return answer(idOf('aid'));
        return (status: 200, data: musicSample('artist.json'));
      }
      var w = wall();
      // A held answer: a future of one.
      if (w is Future<Object?>) w = await w;
      return w is BgmMusicHttp? ? w : (status: 200, data: jsonEncode(w));
    },
  );
}

/// The account in use as the pages' `AccountReloadScope`s follow it: [forum]'s uid, changed with [switchTo].
final class MusicFakeAuth extends Fake implements AuthenticationRepository {
  /// Constructor.
  MusicFakeAuth(this.forum);

  /// The forum whose account it is.
  final MusicFakeForum forum;

  final _statuses = StreamController<AuthStatus>.broadcast();

  @override
  int? get effectiveCurrentUid => forum.uid;

  @override
  Stream<AuthStatus> get status => _statuses.stream;

  /// Log in as [uid] (0 to log out), as the login page or the account switch does.
  void switchTo(int uid) {
    forum.uid = uid;
    _statuses.add(const AuthStatusNotAuthed());
  }

  /// Close the stream.
  Future<void> close() => _statuses.close();
}

/// The app around the pages: `home` first, the music pages as the router builds them, stand-ins elsewhere that record
/// the location they were opened at in [opened].
final class MusicTestApp {
  /// Constructor.
  MusicTestApp(this.forum);

  /// The forum.
  final MusicFakeForum forum;

  /// The locations of the stand-in pages opened.
  final opened = <String>[];

  /// The route extras of the stand-in pages opened, as [opened].
  final extras = <Object?>[];

  /// The account the pages follow.
  late final auth = MusicFakeAuth(forum);

  /// The router.
  late final GoRouter router;

  Widget _stand(GoRouterState state) {
    opened.add(state.uri.toString());
    extras.add(state.extra);
    return Scaffold(
      appBar: AppBar(title: const Text('stand-in')),
      body: const SizedBox(),
    );
  }

  /// Show [home] (built with what makes the forum's repository of the account logged in, and no picture loaded), forum
  /// text in the script [chineseDisplay] (its dictionary set by the test with `ChineseDisplay.instance.useConverters`).
  /// The pages the router builds take the account of their choices from [currentUid] (the app's otherwise). A page
  /// of [pages] (by its route path) replaces the stand-in or the page the router would build: the editor's pages of a
  /// test that needs the real ones. With [shortcuts], under the app's keys. [size] is the window's (a tall tablet by
  /// default, so that a page shows whole; a phone is `Size(400, 800)`). Without [settle] only the first frames are
  /// pumped: for a page that waits for an answer the test holds back (its wait never stops moving).
  Future<void> pump(
    WidgetTester tester,
    Widget Function(BgmMusicRepository Function() repo) home, {
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
    int Function()? currentUid,
    Map<String, Widget Function(GoRouterState state)> pages = const {},
    bool shortcuts = false,
    Size size = const Size(800, 2400),
    bool settle = true,
  }) async {
    LocaleSettings.setLocaleSync(locale);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = forum.repo;
    int? fidOf(GoRouterState state) => int.tryParse(state.uri.queryParameters['fid'] ?? '');
    final own = <String, Widget Function(GoRouterState state)>{
      ScreenPaths.bgmMusicWall: (state) => BgmMusicWallPage(
        fid: fidOf(state),
        typeId: int.tryParse(state.uri.queryParameters['typeid'] ?? ''),
        initialData: state.extra,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: currentUid,
      ),
      ScreenPaths.bgmMusicRelease: (state) => BgmMusicReleasePage(
        sid: int.parse(state.pathParameters['sid']!),
        fid: fidOf(state),
        initialData: state.extra,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: currentUid,
      ),
      ScreenPaths.bgmMusicArtist: (state) => BgmMusicArtistPage(
        aid: int.parse(state.pathParameters['aid']!),
        fid: fidOf(state),
        initialData: state.extra,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: currentUid,
      ),
      ScreenPaths.bgmMusicWork: (state) => BgmMusicWorkPage(
        sid: int.parse(state.pathParameters['sid']!),
        fid: fidOf(state),
        initialData: state.extra,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: currentUid,
      ),
      ScreenPaths.bgmMusicUnsorted: (state) => BgmMusicUnsortedPage(
        fid: fidOf(state),
        initialData: state.extra,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: currentUid,
      ),
    };
    router = GoRouter(
      routes: [
        GoRoute(path: '/', name: '/', builder: (_, _) => home(repo)),
        for (final MapEntry(key: path, value: build) in own.entries)
          GoRoute(path: path, name: path, builder: (_, state) => (pages[path] ?? build)(state)),
        for (final path in [
          ScreenPaths.bgmMusicEdit,
          ScreenPaths.bgmMusicAssign,
          ScreenPaths.bgmMusicReleaseEdit,
          ScreenPaths.bgmIndexWork,
          ScreenPaths.threadV1,
        ])
          GoRoute(path: path, name: path, builder: (_, state) => (pages[path] ?? _stand)(state)),
      ],
    );
    addTearDown(router.dispose);
    addTearDown(auth.close);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: auth,
        child: TranslationProvider(
          child: ChineseDisplayHost(
            mode: chineseDisplay,
            child: MaterialApp.router(
              scaffoldMessengerKey: snackbarKey,
              routerConfig: router,
              // The app's keys (F5, …), as the app puts them around every page.
              builder: shortcuts
                  ? (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!)
                  : null,
            ),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
  }

  /// Go back from a stand-in or a page.
  Future<void> back(WidgetTester tester) async {
    router.pop();
    await tester.pumpAndSettle();
  }
}
