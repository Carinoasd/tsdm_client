/// The editor of the music index plugin (`bgmmusic:mod`, 1.7.0) through `BgmMusicModRepository`: the configuration,
/// the reads and their failures. The writes are in test_1651.
///
/// - The configuration is read from the `data-conf` attribute of the editor's page, its HTML entities decoded; a page
///   without one (not an editor, not logged in, the plugin's upgrade not run) is no editor, and then no `op` is sent.
/// - The form hash is kept for the account; another account asks for its own.
/// - Every read is a POST to `bgmmusic:mod&op=OP` with the form hash: `list` of every tab by the plugin's names,
///   `log` (which takes no board), `thread` (as `tids`), `search` of each kind of source with `src`, `kw` and `limit`,
///   `related`, `subject`.
/// - A stale form hash (`bad_request`) asks the page again and sends once more; nothing else is sent twice.
/// - Every refusal is told apart with its status and `limited`: `too_fast` of a search, `not_upgraded`,
///   `no_permission`, `no_thread`, `no_subject`, `bad_op`; a read without an answer is "no answer"; an answer that is
///   no JSON is unreadable.
/// - A read never moves the change stamp; an answer for another account is dropped, the configuration's too (and its
///   form hash is not kept).
/// - Through the app's client every `op` is a single attempt (no transport retry, no redirect followed); a redirect
///   of an `op` is no answer.
///
/// Fake transports only (`fixtures/bgmmusic_mod_editor.dart`), with the samples of test/data/bgmmusic.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';

import 'fixtures/bgmmusic_mod_editor.dart';

/// A forum with the plugin behind the app's own client: the editor's page, and each `op` answered [answers] (its
/// sample) with [statuses] (200 by default). Records what was sent.
final class _Forum implements HttpClientAdapter {
  _Forum({this.answers = const {}, this.statuses = const {}});

  final Map<String, String> answers;
  final Map<String, int> statuses;

  /// Method, url, body, receive time and whether it may be sent only once, of each request.
  final requests =
      <({String method, Uri uri, String body, Duration? receiveTimeout, Object? single, bool redirects})>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final sent = requestStream == null ? '' : utf8.decode(await requestStream.expand((e) => e).toList());
    requests.add((
      method: options.method,
      uri: options.uri,
      body: sent,
      receiveTimeout: options.receiveTimeout,
      single: options.extra[singleAttemptHttpRequestKey],
      redirects: options.followRedirects,
    ));
    final op = options.uri.queryParameters['op'];
    final body = op == null ? bgmMusicSample('mod_page.html') : (answers[op] ?? '{"batch":1}');
    return ResponseBody.fromBytes(
      utf8.encode(body),
      statuses[op] ?? 200,
      headers: {
        Headers.contentTypeHeader: [if (op == null) 'text/html; charset=utf-8' else 'application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmMusicModRepository.resetMemory);

  group('A. the configuration', () {
    test('data-conf with its entities decoded', () async {
      final editor = BgmMusicFakeEditor();
      final conf = (await editor.repo().editorConf())!;
      expect(editor.gets, [bgmMusicModUrl]);
      expect(bgmMusicModUrl, '$baseUrl/plugin.php?id=bgmmusic:mod');
      expect(conf.forums.map((e) => (e.fid, e.name)), [(21, '音乐区'), (22, "原声 & 同人 'A'")]);
      expect((conf.fid, conf.tid, conf.tab, conf.admin, conf.formHash), (21, 2001, 'doubt', true, 'XXXXXXXX'));
      expect(conf.sources.expand((g) => g.sources).map((s) => s.key), [
        'bgm',
        'local',
        'mb',
        'discogs',
        'apple',
        'mora',
        'ototoy',
        'bandcamp',
        'sonyselect',
        'steam',
      ]);
      expect(conf.hints, hasLength(4));
      expect(conf.idBase, 3000000000);
    });

    test('the attribute alone', () {
      expect(
        BgmMusicModRepository.dataConfOf('<div data-conf="{&quot;a&quot;:&#34;&#x41;&#66;&quot;}"></div>'),
        '{"a":"AB"}',
      );
      expect(BgmMusicModRepository.dataConfOf("<div data-conf='{\"hash\":\"x\"}'>"), '{"hash":"x"}');
      expect(BgmMusicModRepository.dataConfOf('<div></div>'), isNull);
    });

    test('no data-conf, or one without a form hash: no editor, and no op is sent', () async {
      for (final page in [
        bgmMusicSample('mod_page_denied.html'),
        bgmMusicSample('mod_page_not_upgraded.html'),
        '<div data-conf="{&quot;forums&quot;:[]}"></div>',
        '<div data-conf="not json"></div>',
      ]) {
        BgmMusicModRepository.resetMemory();
        final editor = BgmMusicFakeEditor(pages: [page]);
        expect(await editor.repo().editorConf(), isNull);
        await expectLater(editor.repo().list(BgmMusicTab.unmatched), bgmMusicFails(BgmMusicFailure.notEditor));
        expect(editor.posts, isEmpty);
      }
    });

    test('an error status of the page is no editor either', () async {
      final repo = BgmMusicModRepository(
        currentUid: () => 1000,
        get: (_) async => (status: 503, data: bgmMusicSample('mod_page.html')),
        post: (url, body) async => fail('not sent'),
      );
      expect(await repo.editorConf(), isNull);
    });

    test('the form hash is kept for the account: asked once', () async {
      final editor = BgmMusicFakeEditor();
      final repo = editor.repo();
      await repo.thread(2001);
      await repo.thread(2002);
      await editor.repo().log();
      expect(editor.gets, hasLength(1));
      expect(editor.posts.map((e) => e.$2['formhash']), everyElement('XXXXXXXX'));
    });

    test('a page that lost its configuration forgets the form hash', () async {
      final editor = BgmMusicFakeEditor(
        pages: [bgmMusicSample('mod_page.html'), bgmMusicSample('mod_page_denied.html')],
      );
      final repo = editor.repo();
      await repo.log();
      expect(await repo.editorConf(), isNull);
      await expectLater(repo.log(), bgmMusicFails(BgmMusicFailure.notEditor));
      expect(editor.posts, hasLength(1));
    });

    test('another account asks for its own', () async {
      final editor = BgmMusicFakeEditor(pages: [bgmMusicSample('mod_page.html'), bgmMusicModPage('YYYYYYYY')]);
      final first = editor.repo();
      await first.thread(2001);
      expect((first.ownerUid, first.isCurrent), (1000, true));
      editor.uid = 1001;
      expect(first.isCurrent, isFalse);
      await editor.repo().thread(2001);
      expect(editor.gets, hasLength(2));
      expect(editor.posts.map((e) => e.$2['formhash']), ['XXXXXXXX', 'YYYYYYYY']);
    });
  });

  group('B. the reads: what is sent', () {
    final cases = <(String, Future<Object?> Function(BgmMusicModRepository), String, Map<String, String>)>[
      (
        'list',
        (r) => r.list(BgmMusicTab.doubt, fid: 22, page: 2, kw: '示例'),
        'list',
        {'tab': 'doubt', 'fid': '22', 'page': '2', 'kw': '示例'},
      ),
      ('list, all boards', (r) => r.list(BgmMusicTab.pending), 'list', {'tab': 'pending', 'page': '1'}),
      ('log', (r) => r.log(page: 3), 'log', {'page': '3'}),
      ('log, first page', (r) => r.log(), 'log', {'page': '1'}),
      ('thread', (r) => r.thread(2002), 'thread', {'tids': '2002'}),
      (
        'search, the defaults',
        (r) => r.search('Sample Single Alice'),
        'search',
        {'src': 'bgm', 'kw': 'Sample Single Alice', 'limit': '25'},
      ),
      (
        'search of the index',
        (r) => r.search('示例', source: 'local', limit: 50),
        'search',
        {'src': 'local', 'kw': '示例', 'limit': '50'},
      ),
      (
        'search of a store',
        (r) => r.search('Alice', source: 'mora', limit: 10),
        'search',
        {'src': 'mora', 'kw': 'Alice', 'limit': '10'},
      ),
      (
        'search of a pasted page',
        (r) => r.search('https://db.example.com/release/1?a=1&b=2', source: 'mb'),
        'search',
        {'src': 'mb', 'kw': 'https://db.example.com/release/1?a=1&b=2', 'limit': '25'},
      ),
      ('related', (r) => r.related(3000000001), 'related', {'sid': '3000000001'}),
      ('subject', (r) => r.subjectInfo(7001), 'subject', {'sid': '7001'}),
    ];
    for (final (name, call, op, body) in cases) {
      test(name, () async {
        final editor = BgmMusicFakeEditor(answer: (_, _) => (status: 200, data: '{"items":[],"rows":[]}'));
        await call(editor.repo());
        expect(editor.posts.single.$1, op);
        expect(editor.posts.single.$2['formhash'], 'XXXXXXXX');
        expect(editor.bodies.single, body);
      });
    }

    test("the tabs' names are the plugin's", () async {
      final editor = BgmMusicFakeEditor(answer: (_, _) => (status: 200, data: '{"rows":[]}'));
      final repo = editor.repo();
      for (final tab in BgmMusicTab.values) {
        await repo.list(tab);
      }
      expect(editor.posts.map((e) => e.$2['tab']), ['unmatched', 'doubt', 'pending', 'matched', 'excluded']);
    });

    test('a limit the web page does not offer is not sent', () async {
      final editor = BgmMusicFakeEditor();
      for (final limit in [0, 20, 100]) {
        await expectLater(() => editor.repo().search('x', limit: limit), throwsArgumentError);
      }
      expect(BgmMusicModRepository.searchLimits, [10, 25, 50]);
      expect(editor.posts, isEmpty);
      expect(editor.gets, isEmpty);
    });
  });

  group('C. the reads: what is answered', () {
    BgmMusicFakeEditor answering(Map<String, String> samples) =>
        BgmMusicFakeEditor(answer: (op, _) => (status: 200, data: bgmMusicSample(samples[op]!)));

    test('the list of every tab', () async {
      for (final (tab, total, tids) in [
        (BgmMusicTab.unmatched, 2, [2002, 2001]),
        (BgmMusicTab.doubt, 1, [2003]),
        (BgmMusicTab.pending, 1, [2004]),
        (BgmMusicTab.matched, 3, [2007, 2006, 2003]),
        (BgmMusicTab.excluded, 2, [2009, 2008]),
      ]) {
        final editor = BgmMusicFakeEditor(
          answer: (_, body) => (status: 200, data: bgmMusicSample('mod_list_${body['tab']}.json')),
        );
        final list = await editor.repo().list(tab);
        expect(list.total, total, reason: tab.name);
        expect(list.rows.map((e) => e.tid), tids, reason: tab.name);
        expect(list.counts['matched'], 3);
      }
    });

    test('log, thread, related, subject', () async {
      final repo = answering({
        'log': 'mod_log.json',
        'thread': 'mod_thread.json',
        'related': 'mod_related.json',
        'subject': 'mod_subject_manual.json',
      }).repo();
      expect((await repo.log()).rows.map((e) => e.batch), [44, 43, 42, 41]);
      final thread = await repo.thread(2002);
      expect((thread.preview.tid, thread.candidates.length, thread.manual.name), (2002, 3, 'Sample Single'));
      expect((await repo.related(7001)).items.map((e) => e.sid), [7004, 7005]);
      final subject = await repo.subjectInfo(3000000002);
      expect((subject.item!.sid, subject.manual!.catno), (3000000002, 'SMPL-001'));
    });

    test('search of each kind of source', () async {
      final editor = BgmMusicFakeEditor(
        answer: (_, body) => (
          status: 200,
          data: bgmMusicSample(switch (body['src']) {
            'bgm' => 'mod_search_bgm.json',
            'local' => 'mod_search_local.json',
            'mb' => 'mod_search_url.json',
            'discogs' => 'mod_search_limited.json',
            _ => 'mod_search_store.json',
          }),
        ),
      );
      final repo = editor.repo();
      final bgm = await repo.search('Sample');
      expect(bgm.items.every((e) => e.hasId && e.url.isEmpty), isTrue);
      final local = await repo.search('Sample', source: 'local');
      expect(local.items.first.sid, 3000000001);
      final store = await repo.search('Sample', source: 'mora');
      expect((store.cached, store.items.every((e) => !e.hasId && e.url.startsWith('https://'))), (true, true));
      final pasted = await repo.search(
        'https://db.example.com/release/00000000-0000-4000-8000-000000000001',
        source: 'mb',
      );
      expect(pasted.items.single.key, 'uhttps://db.example.com/release/00000000-0000-4000-8000-000000000001');
      final limited = await repo.search('Sample', source: 'discogs');
      expect(limited.items, isEmpty);
      expect(limited.limited, isTrue);
    });

    test('an answer dio decoded is read as its text is', () async {
      final editor = BgmMusicFakeEditor(
        answer: (_, _) => (status: 200, data: jsonDecode(bgmMusicSample('mod_related.json'))),
      );
      expect((await editor.repo().related(7001)).items, hasLength(2));
    });
  });

  group('D. a stale form hash', () {
    test('bad_request: the page asked again, the read sent once more with the new form hash', () async {
      var n = 0;
      final editor = BgmMusicFakeEditor(
        pages: [bgmMusicSample('mod_page.html'), bgmMusicModPage('YYYYYYYY')],
        answer: (_, _) => n++ == 0
            ? (status: 400, data: bgmMusicSample('mod_err_bad_request.json'))
            : (status: 200, data: bgmMusicSample('mod_search_local.json')),
      );
      expect((await editor.repo().search('示例', source: 'local')).items, hasLength(3));
      expect(editor.gets, hasLength(2));
      expect(editor.posts.map((e) => e.$2['formhash']), ['XXXXXXXX', 'YYYYYYYY']);
      expect(editor.posts.map((e) => e.$2['kw']), ['示例', '示例']);
    });

    test('a second bad_request fails, without a third send', () async {
      final editor = BgmMusicFakeEditor(
        answer: (_, _) => (status: 400, data: bgmMusicSample('mod_err_bad_request.json')),
      );
      await expectLater(
        editor.repo().thread(2001),
        bgmMusicFails(BgmMusicFailure.badRequest, code: 'bad_request', status: 400),
      );
      expect(editor.posts, hasLength(2));
      expect(editor.gets, hasLength(2));
    });

    test('no configuration when asked again: no editor, nothing sent again', () async {
      final editor = BgmMusicFakeEditor(
        pages: [bgmMusicSample('mod_page.html'), bgmMusicSample('mod_page_denied.html')],
        answer: (_, _) => (status: 400, data: bgmMusicSample('mod_err_bad_request.json')),
      );
      await expectLater(editor.repo().thread(2001), bgmMusicFails(BgmMusicFailure.notEditor));
      expect(editor.posts, hasLength(1));
    });
  });

  group('E. failures of the reads', () {
    for (final (what, sample, status, kind) in <(String, String, int, BgmMusicFailure)>[
      ('too_fast', 'mod_err_too_fast.json', 200, BgmMusicFailure.tooFast),
      ('not_upgraded', 'mod_err_not_upgraded.json', 200, BgmMusicFailure.notUpgraded),
      ('no_permission', 'mod_err_no_permission.json', 403, BgmMusicFailure.noPermission),
      ('no_thread', 'mod_err_no_thread.json', 403, BgmMusicFailure.noThread),
      ('no_subject', 'mod_err_no_subject.json', 404, BgmMusicFailure.noSubject),
      ('bad_op', 'mod_err_bad_op.json', 400, BgmMusicFailure.badOp),
    ]) {
      test('$what: told with its status, sent once, no change stamped', () async {
        final editor = BgmMusicFakeEditor(answer: (_, _) => (status: status, data: bgmMusicSample(sample)));
        final start = bgmMusicChanges.value;
        final repo = editor.repo();
        for (final call in <Future<Object?> Function()>[
          () => repo.search('Sample', source: 'mora'),
          () => repo.subjectInfo(7001),
          () => repo.thread(2001),
          () => repo.list(BgmMusicTab.unmatched),
          repo.log,
          () => repo.related(7001),
        ]) {
          await expectLater(call(), bgmMusicFails(kind, code: what, status: status, limited: false));
        }
        expect(editor.posts, hasLength(6));
        expect(editor.gets, hasLength(1));
        expect(bgmMusicChanges.value, start);
      });
    }

    test('a refusal is its code only at the status the plugin gives it', () async {
      for (final (status, code) in [(200, 'no_permission'), (200, 'no_thread'), (403, 'busy'), (404, 'too_fast')]) {
        final editor = BgmMusicFakeEditor(answer: (_, _) => (status: status, data: '{"error":"$code"}'));
        await expectLater(
          editor.repo().search('x'),
          bgmMusicFails(BgmMusicFailure.other, code: code, status: status),
        );
      }
    });

    for (final (what, answer, kind, code) in <(String, BgmMusicHttp, BgmMusicFailure, String)>[
      ('another code', (status: 200, data: '{"error":"later"}'), BgmMusicFailure.other, 'later'),
      ('a 500 page', (status: 500, data: '<html>error</html>'), BgmMusicFailure.unreadable, ''),
      ('a 200 page', (status: 200, data: '<html>提示信息</html>'), BgmMusicFailure.unreadable, ''),
      ('a JSON list', (status: 200, data: '[]'), BgmMusicFailure.unreadable, ''),
      ('no body', (status: 502, data: null), BgmMusicFailure.unreadable, ''),
      ('an error status with JSON', (status: 500, data: '{"items":[]}'), BgmMusicFailure.other, ''),
    ]) {
      test('$what: told, sent once', () async {
        final editor = BgmMusicFakeEditor(answer: (_, _) => answer);
        await expectLater(editor.repo().search('x'), bgmMusicFails(kind, code: code, status: answer.status));
        expect(editor.posts, hasLength(1));
      });
    }

    test('a read without an answer: no answer, sent once, no change stamped', () async {
      final editor = BgmMusicFakeEditor(answer: (_, _) => null);
      final start = bgmMusicChanges.value;
      await expectLater(editor.repo().list(BgmMusicTab.unmatched), bgmMusicFails(BgmMusicFailure.noAnswer, status: 0));
      await expectLater(editor.repo().search('x'), bgmMusicFails(BgmMusicFailure.noAnswer));
      expect(editor.posts, hasLength(2));
      expect(bgmMusicChanges.value, start);
    });

    test('a read that is answered does not stamp a change either', () async {
      final editor = BgmMusicFakeEditor(
        answer: (_, _) => (status: 200, data: bgmMusicSample('mod_list_matched.json')),
      );
      final start = bgmMusicChanges.value;
      final repo = editor.repo();
      await repo.list(BgmMusicTab.matched);
      await repo.log();
      await repo.thread(2001);
      await repo.search('x');
      await repo.related(7001);
      await repo.subjectInfo(7001);
      expect(bgmMusicChanges.value, start);
    });

    test('the editor page without an answer', () async {
      final repo = BgmMusicModRepository(
        currentUid: () => 1000,
        get: (_) async => null,
        post: (url, body) async => fail('not sent'),
      );
      await expectLater(repo.editorConf(), bgmMusicFails(BgmMusicFailure.noAnswer));
      await expectLater(repo.log(), bgmMusicFails(BgmMusicFailure.noAnswer));
    });
  });

  group('F. the account', () {
    test('changed before a read: not sent', () async {
      final editor = BgmMusicFakeEditor();
      final repo = editor.repo();
      await repo.thread(2001);
      editor.uid = 1001;
      await expectLater(repo.log(), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.editorConf(), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
      expect(editor.gets, hasLength(1));
    });

    test('changed while a read was out: the answer is dropped', () async {
      late BgmMusicFakeEditor editor;
      editor = BgmMusicFakeEditor(
        answer: (_, _) {
          editor.uid = 1001;
          return (status: 200, data: bgmMusicSample('mod_list_matched.json'));
        },
      );
      await expectLater(editor.repo().list(BgmMusicTab.matched), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
    });

    test('changed while the page was asked: no op goes out with the other account', () async {
      var uid = 1000;
      final repo = BgmMusicModRepository(
        currentUid: () => uid,
        get: (_) async {
          uid = 1001;
          return (status: 200, data: bgmMusicSample('mod_page.html'));
        },
        post: (url, body) async => fail('not sent'),
      );
      await expectLater(repo.thread(2001), throwsA(isA<IdentityChangedException>()));
    });

    test('changed while the configuration was asked: dropped, and its form hash is not kept', () async {
      var uid = 1000;
      final gets = <String>[];
      final hashes = <String?>[];
      final repo = BgmMusicModRepository(
        currentUid: () => uid,
        get: (url) async {
          gets.add(url);
          if (gets.length == 1) {
            uid = 1001;
            return (status: 200, data: bgmMusicModPage('STALE000'));
          }
          return (status: 200, data: bgmMusicSample('mod_page.html'));
        },
        post: (url, body) async {
          hashes.add(body['formhash']);
          return (status: 200, data: bgmMusicSample('mod_log.json'));
        },
      );
      await expectLater(repo.editorConf(), throwsA(isA<IdentityChangedException>()));
      expect(gets, hasLength(1));
      // Back to the first account: the page answered meanwhile was read with whatever session was logged in by
      // then, so nothing of it was kept and the page is asked again.
      uid = 1000;
      await repo.log();
      expect(gets, hasLength(2));
      expect(hashes, ['XXXXXXXX']);
    });

    test('a guest is bound to no account and stays so', () async {
      final editor = BgmMusicFakeEditor()..uid = null;
      final repo = editor.repo();
      expect((repo.ownerUid, repo.isCurrent), (0, true));
      editor.uid = 1000;
      expect(repo.isCurrent, isFalse);
    });
  });

  group("G. through the app's client", () {
    setUpAll(() => getIt.registerSingleton<NetErrorSaver>(NetErrorSaver()));
    tearDownAll(getIt.reset);

    BgmMusicModRepository network(_Forum forum) => BgmMusicModRepository.network(
      NetClientProvider.buildNoCookie(
        dio: Dio(BaseOptions(baseUrl: baseUrl, receiveTimeout: const Duration(seconds: 60)))..httpClientAdapter = forum,
        cookie: CookieProvider.buildEmpty(),
      ),
      currentUid: () => 1000,
    );

    test("an op is a form POST without the app API's write mode, waited past the plugin's own time", () async {
      final forum = _Forum(answers: {'search': bgmMusicSample('mod_search_store.json')});
      final repo = network(forum);
      final found = await repo.search('Sample & Single', source: 'mora', limit: 10);
      expect(found.items, hasLength(2));

      final page = forum.requests.first;
      expect(page.method, 'GET');
      expect('${page.uri}', startsWith(bgmMusicModUrl));
      expect(page.uri.queryParameters.containsKey('op'), isFalse);
      expect(page.receiveTimeout, const Duration(seconds: 60), reason: "the page keeps the client's time");

      final op = forum.requests.last;
      expect(op.method, 'POST');
      // The client adds its own `mobile=no`; the plugin reads `id` and `op`.
      expect((op.uri.queryParameters['id'], op.uri.queryParameters['op']), ('bgmmusic:mod', 'search'));
      expect(op.uri.queryParameters.containsKey('tsdmapp'), isFalse);
      expect(Uri.splitQueryString(op.body), {
        'src': 'mora',
        'kw': 'Sample & Single',
        'limit': '10',
        'formhash': 'XXXXXXXX',
      });
      expect(op.receiveTimeout, BgmMusicModRepository.modTimeout);
      expect(BgmMusicModRepository.modTimeout, greaterThan(const Duration(seconds: 120)));
      expect(forum.requests, hasLength(2));
    });

    test('every op is a single attempt: no transport retry, no redirect followed', () async {
      final forum = _Forum(
        answers: {
          'list': bgmMusicSample('mod_list_matched.json'),
          'thread': bgmMusicSample('mod_thread.json'),
          'subject': bgmMusicSample('mod_subject.json'),
        },
      );
      final repo = network(forum);
      await repo.list(BgmMusicTab.matched);
      await repo.log();
      await repo.thread(2001);
      await repo.search('Sample');
      await repo.related(7001);
      await repo.subjectInfo(7001);
      await repo.exclude([2001]);
      final posts = forum.requests.where((e) => e.method == 'POST').toList();
      expect(posts.map((e) => e.uri.queryParameters['op']), [
        'list',
        'log',
        'thread',
        'search',
        'related',
        'subject',
        'exclude',
      ]);
      for (final post in posts) {
        final op = post.uri.queryParameters['op'];
        expect(post.single, isTrue, reason: '$op: no transport retry');
        expect(post.redirects, isFalse, reason: '$op: a redirect followed would send it again');
        expect(post.receiveTimeout, BgmMusicModRepository.modTimeout, reason: op);
      }
    });

    // The client does not follow the redirect of a single attempt, and the status is none the plugin answers with.
    test('a redirect of an op is no answer, and is not asked again', () async {
      final forum = _Forum(statuses: {'log': 302, 'subject': 304});
      final repo = network(forum);
      await expectLater(repo.log(), bgmMusicFails(BgmMusicFailure.noAnswer, status: 0));
      await expectLater(repo.subjectInfo(7001), bgmMusicFails(BgmMusicFailure.noAnswer, status: 0));
      expect(forum.requests.where((e) => e.method == 'POST'), hasLength(2));
    });

    test("the plugin's refusals by status come through as answers", () async {
      for (final (status, sample, kind) in [
        (403, 'mod_err_no_permission.json', BgmMusicFailure.noPermission),
        (404, 'mod_err_no_subject.json', BgmMusicFailure.noSubject),
        (400, 'mod_err_bad_op.json', BgmMusicFailure.badOp),
        (200, 'mod_err_too_fast.json', BgmMusicFailure.tooFast),
      ]) {
        BgmMusicModRepository.resetMemory();
        final forum = _Forum(answers: {'subject': bgmMusicSample(sample)}, statuses: {'subject': status});
        await expectLater(network(forum).subjectInfo(7001), bgmMusicFails(kind, status: status));
        expect(forum.requests.where((e) => e.method == 'POST'), hasLength(1));
      }
    });
  });
}
