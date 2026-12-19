/// The poster wall and work pages of the Bangumi index plugin in a test app: fake forum answers, a router with the
/// pages they open (the edit pages and the thread page as stand-ins recording where they were opened), English or
/// Chinese texts.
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
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/routes/search_focus_observer.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Load the languages the tests show (deferred libraries, loaded outside a widget test's fake clock): call it in
/// `setUpAll`; [BgmTestApp.pump] then switches between them at once.
Future<void> bgmLoadLocales() async {
  for (final locale in [AppLocale.en, AppLocale.zhTw, AppLocale.zhCn]) {
    await LocaleSettings.setLocale(locale);
  }
}

/// The wall sample of an editor (`test/data/bgmindex/list_editor.json`), decoded to change.
Map<String, dynamic> bgmEditorWall() =>
    jsonDecode(File('test/data/bgmindex/list_editor.json').readAsStringSync()) as Map<String, dynamic>;

/// The same wall as a member who edits nothing gets it: no `edit`, no unsorted thread.
Map<String, dynamic> bgmMemberWall() {
  final wall = bgmEditorWall()
    ..['edit'] = null
    ..['admin'] = 0;
  (wall['threads'] as List).removeWhere((t) => ((t as Map)['sids'] as List).isEmpty);
  return wall;
}

/// A forum answering the index plugin: the wall from [wall] (an object, or an answer), a subject's details from
/// [subject]; every url asked is in [gets].
final class BgmFakeForum {
  /// Constructor.
  BgmFakeForum({required this.wall, this.subject});

  /// The answer to `do=list`: a JSON object (status 200) or an answer, or a future of either.
  Object? Function() wall;

  /// The answer to `do=subject`, the sample's subject by default.
  FutureOr<BgmIndexHttp?> Function(int sid)? subject;

  /// The urls asked.
  final gets = <String>[];

  /// The account logged in now; changed by a test to make the answers belong to the account before.
  int uid = 1000;

  /// The `do=list` asked.
  int get walls => gets.where((u) => u.contains('do=list')).length;

  /// The repository of the account logged in when it is made (1000 unless [uid] was changed).
  BgmIndexRepository repo() => BgmIndexRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      if (url.contains('do=subject')) {
        final sid = int.parse(RegExp(r'sid=(\d+)').firstMatch(url)!.group(1)!);
        if (subject case final answer?) return answer(sid);
        return (status: 200, data: File('test/data/bgmindex/subject.json').readAsStringSync());
      }
      var w = wall();
      // A held answer: a future of one.
      if (w is Future<Object?>) w = await w;
      return w is BgmIndexHttp? ? w : (status: 200, data: jsonEncode(w));
    },
    post: (url, body) async => fail('no POST expected: $url'),
  );
}

/// The account in use as the pages' `AccountReloadScope`s follow it: [forum]'s uid, changed with [switchTo].
final class BgmFakeAuth extends Fake implements AuthenticationRepository {
  /// Constructor.
  BgmFakeAuth(this.forum);

  /// The forum whose account it is.
  final BgmFakeForum forum;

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

/// The app around the pages: `home` first, the work page as the router builds it, stand-ins elsewhere that record the
/// location they were opened at in [opened].
final class BgmTestApp {
  /// Constructor.
  BgmTestApp(this.forum);

  /// The forum.
  final BgmFakeForum forum;

  /// The locations of the stand-in pages opened.
  final opened = <String>[];

  /// The route extras of the stand-in pages opened, as [opened].
  final extras = <Object?>[];

  /// The account the pages follow.
  late final auth = BgmFakeAuth(forum);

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
  /// The pages the router builds take the account of their wall choices from [currentUid] (the app's otherwise). The
  /// editor is [editor] when given (the real page), a stand-in otherwise. With [shortcuts], under the app's keys.
  Future<void> pump(
    WidgetTester tester,
    Widget Function(BgmIndexRepository Function() repo) home, {
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
    int Function()? currentUid,
    Widget Function(GoRouterState state)? editor,
    bool shortcuts = false,
  }) async {
    LocaleSettings.setLocaleSync(locale);
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = forum.repo;
    router = GoRouter(
      // As the app's router: the wall's search field gives its focus up when a page or a sheet opens over it.
      observers: [SearchFocusObserver()],
      routes: [
        GoRoute(path: '/', name: '/', builder: (_, _) => home(repo)),
        GoRoute(
          path: ScreenPaths.bgmIndexWork,
          name: ScreenPaths.bgmIndexWork,
          builder: (_, state) => BgmIndexWorkPage(
            sid: int.parse(state.pathParameters['sid']!),
            fid: int.tryParse(state.uri.queryParameters['fid'] ?? ''),
            initialData: state.extra,
            repository: repo,
            dataSaver: DataSaverMode.always,
            currentUid: currentUid,
          ),
        ),
        GoRoute(
          path: ScreenPaths.bgmIndexWall,
          name: ScreenPaths.bgmIndexWall,
          builder: (_, state) => BgmIndexWallPage(
            fid: int.parse(state.pathParameters['fid']!),
            initialFilter: state.extra,
            repository: repo,
            dataSaver: DataSaverMode.always,
            currentUid: currentUid,
          ),
        ),
        GoRoute(
          path: ScreenPaths.bgmIndexEdit,
          name: ScreenPaths.bgmIndexEdit,
          builder: (_, state) => editor?.call(state) ?? _stand(state),
        ),
        for (final path in [
          ScreenPaths.bgmIndexAssign,
          ScreenPaths.bgmIndexWorkEdit,
          ScreenPaths.threadV1,
        ])
          GoRoute(path: path, name: path, builder: (_, state) => _stand(state)),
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
    await tester.pumpAndSettle();
  }

  /// Go back from a stand-in or a page.
  Future<void> back(WidgetTester tester) async {
    router.pop();
    await tester.pumpAndSettle();
  }
}
