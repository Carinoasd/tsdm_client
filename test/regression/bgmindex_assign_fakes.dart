/// A fake forum for the assignment page and the editor's page of a work (tests 1630 to 1639): the editor's page with
/// a configuration, and every `op` answered by a handler, each request recorded. No network; the covers of the
/// samples are left out, so no picture is fetched.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The translations of the locale the tests set.
Translations get assignTr => LocaleSettings.instance.currentTranslations;

/// The editor's page, its configuration in `data-conf` with the entities escaped as the forum writes them.
final String assignEditorPage =
    '<!DOCTYPE html><html><body><div id="bgmi-mod" data-conf="'
    '${const HtmlEscape(HtmlEscapeMode.attribute).convert(jsonEncode({
      'forums': [
        {'fid': 10, 'name': '高清区'},
      ],
      'fid': 0,
      'tid': 0,
      'sid': 0,
      'tab': 'unmatched',
      'hash': 'XXXXXXXX',
      'admin': 1,
    }))}"></div></body></html>';

/// [value] with every picture (`img`) emptied.
Object? _withoutImages(Object? value) => switch (value) {
  final Map<String, dynamic> map => {
    for (final MapEntry(:key, value: v) in map.entries) key: key == 'img' ? '' : _withoutImages(v),
  },
  final List<dynamic> list => [for (final e in list) _withoutImages(e)],
  _ => value,
};

/// The JSON sample [name] of test/data/bgmindex, its pictures left out.
Map<String, dynamic> assignSample(String name) =>
    _withoutImages(jsonDecode(File('test/data/bgmindex/$name').readAsStringSync()))! as Map<String, dynamic>;

/// A subject of a list: [sid] named [cn], with [score] for a candidate and [rel] for a related one.
Map<String, Object?> assignItem(int sid, {String cn = '示例作品', double? score, String? rel, int? n}) => {
  'sid': sid,
  'name': 'サンプル $sid',
  'cn': cn,
  'date': '2024-04-05',
  'pf': 'TV',
  'eps': 12,
  'img': '',
  'sum': '一段示例简介',
  'score': ?score,
  'rel': ?rel,
  'n': ?n,
};

/// The accounts of the app for the pages of the editor, which are built afresh for another account
/// (`AccountReloadScope`): [switchTo] changes the account in use and says so as the app does.
final class BgmAccounts extends Fake implements AuthenticationRepository {
  final _status = StreamController<AuthStatus>.broadcast();

  /// The account in use; null for none.
  int? uid = 1000;

  @override
  int? get effectiveCurrentUid => uid;

  @override
  Stream<AuthStatus> get status => _status.stream;

  /// Use account [next] (null: log out), as a switch from the avatar menu ends.
  void switchTo(int? next) {
    uid = next;
    _status.add(
      next == null ? const AuthStatusNotAuthed() : AuthStatusAuthed(UserLoginInfo(username: 'Bob', uid: next)),
    );
  }

  /// Close the stream.
  Future<void> close() => _status.close();
}

/// [app] with [accounts] (new ones when null) for the pages that follow the account in use.
Widget withBgmAccounts(Widget app, [BgmAccounts? accounts]) {
  final value = accounts ?? BgmAccounts();
  addTearDown(value.close);
  return RepositoryProvider<AuthenticationRepository>.value(value: value, child: app);
}

/// The answer of an `op`: a status and a JSON object, a text as it is, or null when none came.
typedef AssignAnswer = BgmIndexHttp? Function(String op, Map<String, String> body);

/// The fake forum.
final class AssignForum {
  /// [answer] answers each `op` before [defaultAnswer]; returning null hands it on. [hold] keeps the answer of an
  /// `op` back until the future it returns completes (null: answered at once).
  AssignForum({this.answer, this.hold});

  /// The account the forum serves now: the repository refuses its answers once it is another than the one it was
  /// made for.
  int uid = 1000;

  /// Holds the answer of an `op` back until its future completes; null answers at once.
  Future<void>? Function(String op)? hold;

  /// The answer of an `op`, [none] when none comes, null to leave it to [defaultAnswer].
  AssignAnswer? answer;

  /// Returned by [answer] when no answer comes (a timeout).
  static const BgmIndexHttp none = (status: -2, data: null);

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
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      return (status: 200, data: assignEditorPage);
    },
    post: (url, body) async {
      final op = url.substring('${BgmIndexRepository.modUrl}&op='.length);
      posts.add((op, body));
      final held = hold?.call(op);
      if (held != null) await held;
      final reply = answer?.call(op, body) ?? defaultAnswer(op, body);
      if (reply.status == none.status) return null;
      // As the forum sends it: a text, decoded by the repository.
      return switch (reply) {
        (:final status, :final String data) => (status: status, data: data),
        (:final status, :final data) => (status: status, data: jsonEncode(data)),
      };
    },
  );

  /// The samples: the thread, a search, related works, a season row, a work; a write answers batch 7 for its
  /// threads.
  static BgmIndexHttp defaultAnswer(String op, Map<String, String> body) => switch (op) {
    'thread' => (status: 200, data: assignSample('mod_thread.json')),
    'search' => (status: 200, data: assignSample('mod_search.json')),
    'related' => (status: 200, data: assignSample('mod_related.json')),
    'series' => (status: 200, data: assignSample('mod_series.json')),
    'subject' => (status: 200, data: assignSample('mod_subject.json')),
    'undo' => (status: 200, data: {'n': 1, 'skip': 0}),
    'refresh' => (status: 200, data: {'ok': 1, 'limited': false}),
    'override' => (status: 200, data: {'ok': 1, 'batch': 8}),
    'move' => (status: 200, data: {'n': 1, 'batch': 9}),
    'rematch' => (
      status: 200,
      data: {
        'sids': [5002],
        'score': 0.91,
        'batch': 10,
        'limited': false,
      },
    ),
    _ => (
      status: 200,
      data: {
        'n': (body['tids'] ?? '').split(',').length,
        'batch': 7,
        'sids': (body['sids'] ?? '').split(',').where((e) => e.isNotEmpty).map(int.parse).toList(),
        'same': <Object?>[],
        'partial': false,
      },
    ),
  };
}

/// Pump [page] in an app with the messenger of the snack bars, as a route pushed over another page: the result the
/// page closes with is added to [results]. [settle] false leaves it loading.
Future<void> pumpAssignPage(
  WidgetTester tester,
  Widget page, {
  List<Object?>? results,
  Size size = const Size(900, 2400),
  ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
  BgmAccounts? accounts,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    withBgmAccounts(
      TranslationProvider(
        child: ChineseDisplayHost(
          mode: chineseDisplay,
          child: MaterialApp(
            scaffoldMessengerKey: snackbarKey,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    key: const ValueKey('opener'),
                    onPressed: () async {
                      final result = await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => page));
                      results?.add(result);
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      accounts,
    ),
  );
  await tester.tap(find.byKey(const ValueKey('opener')));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // The route's transition, the page still loading.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// The text of the snack bar shown, null for none.
String? assignSnackText(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  final content = tester.widget<SnackBar>(bar.first).content;
  return content is Text ? content.data : null;
}
