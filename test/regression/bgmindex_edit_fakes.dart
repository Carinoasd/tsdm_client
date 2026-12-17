/// A fake forum for the index editor's page (tests 1620 to 1623): the editor's page with a configuration, and every
/// `op` answered by a handler, each request recorded. No network.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_edit_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The translations of the locale the tests set.
Translations get bgmTr => LocaleSettings.instance.currentTranslations;

/// The editor's page with the configuration [conf] in its `data-conf`, entities escaped as the forum writes them.
String bgmEditorPage(Map<String, Object?> conf) =>
    '<!DOCTYPE html><html><body><div id="bgmi-mod" data-conf="'
    '${const HtmlEscape(HtmlEscapeMode.attribute).convert(jsonEncode(conf))}"></div></body></html>';

/// A configuration of two forums (an administrator unless [admin] is false), or of [forums].
Map<String, Object?> bgmConf({bool admin = true, List<(int, String)>? forums}) => {
  'forums': [
    for (final (fid, name) in forums ?? const [(10, '高清区'), (11, '求助区')]) {'fid': fid, 'name': name},
  ],
  'fid': 0,
  'tid': 0,
  'sid': 0,
  'tab': 'unmatched',
  'hash': 'XXXXXXXX',
  'admin': admin ? 1 : 0,
};

/// A row of a list: thread [tid] of forum [fid].
Map<String, Object?> bgmRow(
  int tid, {
  int fid = 10,
  String subject = '',
  List<String> names = const [],
  Object? se,
  bool movie = false,
  List<String> doubts = const [],
  List<Map<String, Object?>> links = const [],
  Map<String, Object?>? best,
}) => {
  'tid': tid,
  'fid': fid,
  'forum': fid == 10 ? '高清区' : '求助区',
  'subject': subject.isEmpty ? '[示例字幕组] 示例作品 $tid' : subject,
  'author': 'Alice',
  'date': '2026-12-16',
  'status': 3,
  'score': 0.5,
  'names': names,
  'se': se,
  'mv': movie,
  'doubts': doubts,
  'links': links,
  'best': best,
  'ncand': best == null ? 0 : 1,
};

/// A subject of a row (a link or a candidate); no cover, so nothing is fetched.
Map<String, Object?> bgmItem(int sid, {String cn = '示例作品', double? score}) => {
  'sid': sid,
  'name': 'サンプル',
  'cn': cn,
  'date': '2024-04-05',
  'pf': 'TV',
  'eps': 12,
  'img': '',
  'score': ?score,
};

/// An answer of `op=list`.
Map<String, Object?> bgmList(
  List<Map<String, Object?>> rows, {
  int? total,
  Map<String, int> counts = const {'unmatched': 3, 'pending': 2, 'matched': 4, 'excluded': 1},
}) => {'total': total ?? rows.length, 'perpage': 30, 'rows': rows, 'counts': counts};

/// The fake forum.
final class BgmEditForum {
  /// [page] the editor's page; [answer] the answer of each `op` (null: none came), a list of threads by default.
  BgmEditForum({String? page, this.answer, this.hold}) : page = page ?? bgmEditorPage(bgmConf());

  /// Holds the answer of an `op` back until the future it returns completes; null answers at once.
  Future<void>? Function(String op)? hold;

  /// The editor's page.
  String page;

  /// The answer of an `op` with its body; the default answers a list of three unmatched threads and a batch.
  BgmIndexHttp? Function(String op, Map<String, String> body)? answer;

  /// The GETs.
  final gets = <String>[];

  /// The POSTs: the `op` and the body.
  final posts = <(String, Map<String, String>)>[];

  /// The `op`s sent, in order.
  List<String> get ops => [for (final (op, _) in posts) op];

  /// The bodies of `op` [op].
  List<Map<String, String>> bodiesOf(String op) => [
    for (final (o, body) in posts)
      if (o == op) body,
  ];

  /// The repository over this forum.
  BgmIndexRepository repository() => BgmIndexRepository(
    currentUid: () => 1000,
    get: (url) async {
      gets.add(url);
      return (status: 200, data: page);
    },
    post: (url, body) async {
      final op = url.substring('${BgmIndexRepository.modUrl}&op='.length);
      posts.add((op, body));
      final held = hold?.call(op);
      if (held != null) await held;
      final handler = answer ?? defaultAnswer;
      // As the forum sends it: a text, decoded by the repository.
      return switch (handler(op, body)) {
        null => null,
        (:final status, :final String data) => (status: status, data: data),
        (:final status, :final data) => (status: status, data: jsonEncode(data)),
      };
    },
  );

  /// Three unmatched threads, the first with a best candidate; a write answers batch 7 for its threads.
  static BgmIndexHttp? defaultAnswer(String op, Map<String, String> body) => switch (op) {
    'list' => (
      status: 200,
      data: bgmList([
        bgmRow(1001, best: bgmItem(5001, score: 0.81)),
        bgmRow(1002, fid: 11),
        bgmRow(1003),
      ]),
    ),
    'undo' => (status: 200, data: {'n': 3, 'skip': 0}),
    _ => (status: 200, data: {'n': (body['tids'] ?? '').split(',').length, 'batch': 7}),
  };
}

/// Pump the editor's page of [forum] (route [fid] and [tab]) in an app with the messenger of the snack bars; with
/// [shortcuts], under the app's keyboard shortcuts.
Future<void> pumpBgmEdit(
  WidgetTester tester,
  BgmEditForum forum, {
  int? fid,
  String? tab,
  Size size = const Size(900, 1800),
  ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
  bool shortcuts = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    TranslationProvider(
      child: ChineseDisplayHost(
        mode: chineseDisplay,
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          // The app's keys (F5, N, P, …), as the app puts them around every page.
          builder: shortcuts
              ? (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!)
              : null,
          home: BgmIndexEditPage(key: UniqueKey(), fid: fid, tab: tab, repository: forum.repository()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Pump the editor's page of [forum] as the app routes it: the assignment page is the real route
/// ([BgmIndexAssignPage.fromRoute], its query parameters included) over the same repository, and a thread opens a
/// stand-in. The router is returned, to read the stack of pages.
Future<GoRouter> pumpBgmEditRouted(
  WidgetTester tester,
  BgmEditForum forum, {
  int? fid,
  String? tab,
  Size size = const Size(900, 1800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = forum.repository();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => BgmIndexEditPage(fid: fid, tab: tab, repository: repository),
      ),
      GoRoute(
        path: ScreenPaths.bgmIndexAssign,
        name: ScreenPaths.bgmIndexAssign,
        builder: (_, state) => BgmIndexAssignPage.fromRoute(state, repository: repository),
      ),
      GoRoute(
        path: ScreenPaths.threadV1,
        name: ScreenPaths.threadV1,
        builder: (_, state) => Scaffold(body: Text('thread ${state.uri.queryParameters['tid']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp.router(scaffoldMessengerKey: snackbarKey, routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// The text of the snack bar shown, null for none.
String? bgmSnackText(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  final content = tester.widget<SnackBar>(bar.first).content;
  return content is Text ? content.data : null;
}

/// Read the JSON sample [name] of test/data/bgmindex.
Map<String, Object?> bgmSample(String name) =>
    jsonDecode(File('test/data/bgmindex/$name').readAsStringSync()) as Map<String, Object?>;
