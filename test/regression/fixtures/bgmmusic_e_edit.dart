/// The music editor's main page in a test app (tests 1674 to 1679): a fake editor of the plugin whose answers can be
/// held back (the shared `BgmMusicFakeEditor` answers at once), answering from the samples `test/data/bgmmusic/mod_*`
/// by default, inside the shared [MusicTestApp] with the real page on the editor's route.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_edit_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';

import 'bgmmusic_mod_editor.dart';
import 'bgmmusic_pages.dart';

/// What every test of the editor's page starts from: the languages loaded, nothing remembered of a test before (form
/// hashes, the choices of an account), Simplified Chinese, and no message left on the messenger.
void musicEditSetUp() {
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
  tearDown(() {
    BgmMusicMemory.store = null;
    snackbarKey.currentState?.clearSnackBars();
  });
}

/// The translations of the locale the test set.
Translations get musicTr => LocaleSettings.instance.currentTranslations;

/// The editor's page with the configuration of [forums] (id and name as the forum stores it, HTML-escaped) for a
/// site administrator or not, entities escaped once more as the forum writes the attribute.
String musicEditPage({
  bool admin = true,
  List<(int, String)> forums = const [(21, '音乐区'), (22, '原声 &amp; 同人')],
}) {
  final conf = {
    'forums': [
      for (final (fid, name) in forums) {'fid': fid, 'name': name},
    ],
    'fid': 0,
    'tid': 0,
    'sid': 0,
    'tab': '',
    'hash': 'XXXXXXXX',
    'admin': admin ? 1 : 0,
    'sources': {
      'Bangumi': {'bgm': 'Bangumi'},
    },
    'hints': <String, String>{},
    'idBase': 3000000000,
  };
  return '<!DOCTYPE html><html><body><div id="bgmm-mod" data-conf="'
      '${const HtmlEscape(HtmlEscapeMode.attribute).convert(jsonEncode(conf))}"></div></body></html>';
}

/// A row of a list: thread [tid] of board [fid], unmatched unless [status] says otherwise.
Map<String, Object?> musicRow(
  int tid, {
  int fid = 21,
  String? subject,
  int status = 3,
  String title = '',
  String artist = '',
  List<String> doubts = const [],
  List<Map<String, Object?>> links = const [],
  Map<String, Object?>? best,
  int? candidates,
}) => {
  'tid': tid,
  'fid': fid,
  'forum': fid == 21 ? '音乐区' : '原声 &amp; 同人',
  'subject': subject ?? '[示例] 帖子 $tid',
  'author': 'Alice',
  'date': '2026-12-1',
  'status': status,
  'score': 0.5,
  'title': title,
  'artist': artist,
  'doubts': doubts,
  'links': links,
  'best': best,
  'ncand': candidates ?? (best == null ? 0 : 1),
};

/// A release of a row (a link or a candidate); no cover, so nothing is fetched.
Map<String, Object?> musicItem(
  int sid, {
  String name = 'Sample Single',
  String cn = '示例单曲',
  String artist = 'Alice',
  String link = '',
  String url = '',
  double? score,
}) => {
  'sid': sid,
  'url': url,
  'link': link,
  'name': name,
  'cn': cn,
  'artist': artist,
  'date': '2024-04-01',
  'img': '',
  'pf': 'Bangumi · 单曲',
  'eps': 0,
  'sum': '',
  'score': ?score,
};

/// An answer of `op=list`.
Map<String, Object?> musicList(
  List<Map<String, Object?>> rows, {
  int? total,
  Map<String, int> counts = const {'unmatched': 2, 'pending': 1, 'matched': 3, 'excluded': 2},
}) => {'total': total ?? rows.length, 'perpage': 30, 'rows': rows, 'counts': counts};

/// The fake editor of the plugin.
final class MusicEditForum {
  /// [page] the editor's page (the sample `mod_page.html`: boards 21 and 22, a site administrator); [answer] the
  /// answer of each `op` (null: none came), [defaultAnswer] otherwise.
  MusicEditForum({String? page, this.answer}) : page = page ?? bgmMusicSample('mod_page.html');

  /// Holds the answer of an `op` back until the future it returns completes; null answers at once.
  Future<void>? Function(String op, Map<String, String> body)? hold;

  /// Holds the editor's page back until the future it returns completes; null answers at once.
  Future<void>? Function()? holdPage;

  /// The account the forum serves now: a repository refuses its answers once it is another than the one it was made
  /// for.
  int uid = 1000;

  /// The editor's page; null: no answer.
  String? page;

  /// The answer of an `op` with its body: an answer, or a JSON object answered with 200.
  Object? Function(String op, Map<String, String> body)? answer;

  /// The GETs.
  final gets = <String>[];

  /// The POSTs: the `op` and the body.
  final posts = <(String, Map<String, String>)>[];

  /// The `op`s sent, in order.
  List<String> get ops => [for (final (op, _) in posts) op];

  /// The bodies of `op` [op], without their form hash.
  List<Map<String, String>> bodiesOf(String op) => [
    for (final (o, body) in posts)
      if (o == op) {...body}..remove('formhash'),
  ];

  /// A repository over this forum, of the account logged in now.
  BgmMusicModRepository repository() => BgmMusicModRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      final held = holdPage?.call();
      if (held != null) await held;
      return page == null ? null : (status: 200, data: page);
    },
    post: (url, body) async {
      final op = url.substring('$bgmMusicModUrl&op='.length);
      posts.add((op, body));
      final held = hold?.call(op, body);
      if (held != null) await held;
      // As the forum sends it: a text, decoded by the repository.
      return switch ((answer ?? defaultAnswer)(op, body)) {
        null => null,
        final BgmMusicHttp http => http,
        final other => (status: 200, data: jsonEncode(other)),
      };
    },
  );

  BgmMusicModRepository? _repository;
  int? _repositoryUid;

  /// One repository for every page of an account, as the app's pages share the account's client; another one for
  /// another account.
  BgmMusicModRepository current() {
    if (_repository == null || _repositoryUid != uid) {
      _repository = repository();
      _repositoryUid = uid;
    }
    return _repository!;
  }

  /// The plugin's samples: the list of the tab asked, the log, and each write's own answer.
  static Object? defaultAnswer(String op, Map<String, String> body) => (
    status: 200,
    data: bgmMusicSample(switch (op) {
      'list' => switch (body['tab']) {
        'doubt' => 'mod_list_doubt.json',
        'pending' => 'mod_list_pending.json',
        'matched' => 'mod_list_matched.json',
        'excluded' => 'mod_list_excluded.json',
        _ => 'mod_list_unmatched.json',
      },
      'log' => 'mod_log.json',
      'undo' => 'mod_undo_done.json',
      'best' => 'mod_best.json',
      'rematch' => 'mod_rematch.json',
      'requeue' => 'mod_requeue.json',
      'confirm' => 'mod_confirm.json',
      _ => 'mod_exclude.json',
    }),
  );
}

/// The pages of a [MusicTestApp] with the real editor's page of [edit] on the editor's route, for a page that opens
/// it. Another page of [pages] replaces a stand-in.
Map<String, Widget Function(GoRouterState state)> musicEditRoutes(
  MusicEditForum edit, [
  Map<String, Widget Function(GoRouterState state)> pages = const {},
]) => {
  ScreenPaths.bgmMusicEdit: (state) =>
      BgmMusicEditPage.fromRoute(state, repository: edit.current, dataSaver: DataSaverMode.always),
  ...pages,
};

/// Pump the editor's page of [edit] (route [fid] and [tab]) as the first page of a [MusicTestApp], which is returned:
/// its stand-ins record the pages the editor opens (`opened`, `extras`). With [shortcuts], under the app's keys;
/// [settle] false leaves it loading.
Future<MusicTestApp> pumpMusicEdit(
  WidgetTester tester,
  MusicEditForum edit, {
  int? fid,
  String? tab,
  Object? fromWall,
  Size size = const Size(900, 1800),
  AppLocale locale = AppLocale.zhCn,
  ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
  bool shortcuts = false,
  bool settle = true,
  Map<String, Widget Function(GoRouterState state)> pages = const {},
}) async {
  final app = MusicTestApp(MusicFakeForum(wall: musicEditorWall)..uid = edit.uid);
  await app.pump(
    tester,
    (_) => BgmMusicEditPage(
      fid: fid,
      tab: tab,
      fromWall: fromWall,
      repository: edit.current,
      dataSaver: DataSaverMode.always,
    ),
    locale: locale,
    chineseDisplay: chineseDisplay,
    size: size,
    shortcuts: shortcuts,
    settle: settle,
    pages: musicEditRoutes(edit, pages),
  );
  return app;
}

/// Log in as [uid] on the forum of [app] and on [edit], as the account switch does.
Future<void> musicEditSwitch(WidgetTester tester, MusicTestApp app, MusicEditForum edit, int uid) async {
  edit.uid = uid;
  app.auth.switchTo(uid);
  await tester.pumpAndSettle();
}

/// The text of the snack bar shown, null for none.
String? musicSnackText(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  final content = tester.widget<SnackBar>(bar.first).content;
  return content is Text ? content.data : null;
}

/// The widget of the editor's page keyed `bgmmusic-edit-[name]`.
Finder musicEditKey(String name) => find.byKey(ValueKey('bgmmusic-edit-$name'));
