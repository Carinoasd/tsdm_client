/// The editor of the Bangumi index plugin (`bgmindex:mod`) through `BgmIndexRepository`.
///
/// - The configuration is read from the `data-conf` attribute of the editor's page, its HTML entities decoded (named,
///   decimal and hex); a page without one (no permission, not logged in) is no editor.
/// - Every `op` is a POST to `bgmindex:mod&op=OP` with the form hash, reads too; lists are joined by commas and a map
///   is sent as PHP array fields, as the web page's `mod.js` does.
/// - HTTP 400 `bad_request` (the form hash missing or stale) was not carried out: the page is asked again and the `op`
///   sent once more; a second `bad_request`, or no configuration then, fails. Nothing else is sent again: a write
///   without an answer has an unknown outcome.
/// - The tabs go out by the plugin's names (`bgmindex_manage::rows`): the queued tab is `pending`; a name it does not
///   know would give the unmatched tab. The log takes no forum (the plugin does not filter it).
/// - The plugin's errors are told apart: `no_permission`, `no_thread`, `no_subject` (404, or 200 of `override`),
///   `bad_op`, `busy`, `bad_subject` (and whether Bangumi limited the plugin), an answer that is no JSON. A refresh
///   answered `ok: 0` did nothing.
///
/// Fake transports only, with the samples of test/data/bgmindex.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/instance.dart';

String _sample(String name) => File('test/data/bgmindex/$name').readAsStringSync();

const String _page = BgmIndexRepository.modUrl;

/// The editor of a forum: the page answers [pages] in turn (the last one again), each POST what [answer] gives.
final class _Editor {
  _Editor({List<String>? pages, BgmIndexHttp? Function(String op, Map<String, String> body)? answer})
    : pages = pages ?? [_sample('mod_page.html')],
      answer = answer ?? ((_, _) => (status: 200, data: '{"batch":1}'));

  final List<String> pages;
  final BgmIndexHttp? Function(String op, Map<String, String> body) answer;
  int? uid = 1000;
  final gets = <String>[];
  final posts = <(String, Map<String, String>)>[];

  BgmIndexRepository repo() => BgmIndexRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      final page = pages[(gets.length - 1).clamp(0, pages.length - 1)];
      return (status: 200, data: page);
    },
    post: (url, body) async {
      posts.add((url, body));
      expect(url, startsWith('$_page&op='));
      return answer(url.substring('$_page&op='.length), body);
    },
  );
}

/// A page with the form hash [hash].
String _pageWith(String hash) => _sample('mod_page.html').replaceAll('XXXXXXXX', hash);

Matcher _fails(BgmIndexFailure kind, {String? code, int? status}) {
  var m = isA<BgmIndexException>().having((e) => e.kind, 'kind', kind);
  if (code != null) m = m.having((e) => e.code, 'code', code);
  if (status != null) m = m.having((e) => e.status, 'status', status);
  return throwsA(m);
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmIndexRepository.resetMemory);

  group('A. the configuration', () {
    test('data-conf with its entities decoded', () async {
      final editor = _Editor();
      final conf = (await editor.repo().editorConf())!;
      expect(editor.gets, [_page]);
      expect(conf.forums.map((e) => (e.fid, e.name)), [(11, '高清区'), (12, "求助区 & <旧> 'A'")]);
      expect(conf.tid, 1001);
      expect(conf.tab, 'unmatched');
      expect(conf.admin, isTrue);
      expect(conf.formHash, 'XXXXXXXX');
    });

    test('the attribute alone', () {
      expect(
        BgmIndexRepository.dataConfOf('<div data-conf="{&quot;a&quot;:&#34;&#x41;&#66;&quot;}"></div>'),
        '{"a":"AB"}',
      );
      expect(BgmIndexRepository.dataConfOf("<div data-conf='{\"hash\":\"x\"}'>"), '{"hash":"x"}');
      expect(BgmIndexRepository.dataConfOf('<div></div>'), isNull);
    });

    test('no data-conf, or one without a form hash: no editor, and no op is sent', () async {
      for (final page in [
        _sample('mod_denied.html'),
        '<div data-conf="{&quot;forums&quot;:[]}"></div>',
        '<div data-conf="not json"></div>',
      ]) {
        BgmIndexRepository.resetMemory();
        final editor = _Editor(pages: [page]);
        expect(await editor.repo().editorConf(), isNull);
        await expectLater(editor.repo().list(BgmIndexTab.unmatched), _fails(BgmIndexFailure.notEditor));
        expect(editor.posts, isEmpty);
      }
    });

    test('the form hash is kept for the account: asked once', () async {
      final editor = _Editor();
      final repo = editor.repo();
      await repo.thread(1001);
      await repo.thread(1002);
      await editor.repo().log();
      expect(editor.gets, hasLength(1));
      expect(editor.posts.map((e) => e.$2['formhash']), everyElement('XXXXXXXX'));
    });

    test('another account asks for its own', () async {
      final editor = _Editor(pages: [_sample('mod_page.html'), _pageWith('YYYYYYYY')]);
      await editor.repo().thread(1001);
      editor.uid = 1001;
      await editor.repo().thread(1001);
      expect(editor.gets, hasLength(2));
      expect(editor.posts.map((e) => e.$2['formhash']), ['XXXXXXXX', 'YYYYYYYY']);
    });
  });

  group('B. the ops and their bodies', () {
    Future<(String, Map<String, String>)> sent(Future<Object?> Function(BgmIndexRepository repo) call) async {
      final editor = _Editor(
        answer: (op, _) => (status: 200, data: '{"batch":7,"items":[],"series":{},"rows":[],"preview":{}}'),
      );
      await call(editor.repo());
      final (url, body) = editor.posts.single;
      expect(url, isNot(contains('tsdmapp')));
      expect(body['formhash'], 'XXXXXXXX');
      return (url.substring('$_page&op='.length), {...body}..remove('formhash'));
    }

    final cases = <(String, Future<Object?> Function(BgmIndexRepository), String, Map<String, String>)>[
      (
        'list',
        (r) => r.list(BgmIndexTab.doubt, fid: 12, page: 2, kw: '示例'),
        'list',
        {'tab': 'doubt', 'fid': '12', 'page': '2', 'kw': '示例'},
      ),
      ('list, all forums', (r) => r.list(BgmIndexTab.pending), 'list', {'tab': 'pending', 'page': '1'}),
      ('log', (r) => r.log(page: 3), 'log', {'page': '3'}),
      ('log, first page', (r) => r.log(), 'log', {'page': '1'}),
      ('thread', (r) => r.thread(1001), 'thread', {'tid': '1001'}),
      (
        'search',
        (r) => r.search('bgm.tv/subject/5001', limit: 25),
        'search',
        {'kw': 'bgm.tv/subject/5001', 'limit': '25'},
      ),
      ('related', (r) => r.related(5001), 'related', {'sid': '5001'}),
      ('series', (r) => r.series([5001, 5002]), 'series', {'sids': '5001,5002'}),
      ('subject', (r) => r.subjectInfo(5001), 'subject', {'sid': '5001'}),
      (
        'assign',
        (r) => r.assign([1001, 1002, 1003], [5001, 5002]),
        'assign',
        {'tids': '1001,1002,1003', 'sids': '5001,5002'},
      ),
      ('assign nothing: exclude', (r) => r.assign([1001], []), 'assign', {'tids': '1001', 'sids': ''}),
      ('best', (r) => r.best([1001, 1002]), 'best', {'tids': '1001,1002'}),
      ('exclude', (r) => r.exclude([1001]), 'exclude', {'tids': '1001'}),
      ('requeue', (r) => r.requeue([1001]), 'requeue', {'tids': '1001'}),
      ('confirm', (r) => r.confirm([1001, 1004]), 'confirm', {'tids': '1001,1004'}),
      ('rematch', (r) => r.rematch(1001), 'rematch', {'tid': '1001'}),
      ('move', (r) => r.move(5001, [5002, 5003]), 'move', {'sid': '5001', 'sids': '5002,5003'}),
      (
        'override',
        (r) => r.override(5001, {'name_cn': '示例作品', 'summary_tw': 'A & B=C'}),
        'override',
        {'sid': '5001', 'ov[name_cn]': '示例作品', 'ov[summary_tw]': 'A & B=C'},
      ),
      ('refresh', (r) => r.refresh(5001), 'refresh', {'sid': '5001'}),
      ('undo', (r) => r.undo(24), 'undo', {'batch': '24'}),
    ];
    for (final (name, call, op, body) in cases) {
      test(name, () async {
        final (sentOp, sentBody) = await sent(call);
        expect(sentOp, op);
        expect(sentBody, body);
      });
    }

    test("the tabs' names are the plugin's", () async {
      final editor = _Editor(answer: (_, _) => (status: 200, data: '{"rows":[]}'));
      final repo = editor.repo();
      for (final tab in BgmIndexTab.values) {
        await repo.list(tab);
      }
      expect(editor.posts.map((e) => e.$2['tab']), ['unmatched', 'doubt', 'pending', 'matched', 'excluded']);
    });

    test('refused locally: a move onto itself or nowhere, a limit the plugin does not offer', () async {
      final editor = _Editor();
      await expectLater(() => editor.repo().move(5001, [5002, 5001]), throwsArgumentError);
      await expectLater(() => editor.repo().move(5001, []), throwsArgumentError);
      await expectLater(() => editor.repo().search('x', limit: 20), throwsArgumentError);
      expect(editor.posts, isEmpty);
      expect(editor.gets, isEmpty);
    });

    test('the answers read', () async {
      final answers = {
        'list': _sample('mod_list_matched.json'),
        'log': _sample('mod_log.json'),
        'thread': _sample('mod_thread.json'),
        'search': _sample('mod_search.json'),
        'related': _sample('mod_related.json'),
        'series': _sample('mod_series.json'),
        'subject': _sample('mod_subject.json'),
        'assign': '{"n":1,"batch":26,"sids":[5001],"same":[{"tid":1008,"subject":"同名的帖子"}],"partial":false}',
        'rematch': '{"sids":[5001],"score":0.9,"batch":27,"limited":true}',
        'undo': '{"n":2,"skip":0}',
        'override': '{"ok":1,"batch":28}',
        'best': '{"n":1,"batch":29}',
      };
      final editor = _Editor(answer: (op, _) => (status: 200, data: answers[op]));
      final repo = editor.repo();
      expect((await repo.list(BgmIndexTab.matched)).rows.single.tid, 1001);
      expect((await repo.log()).rows, hasLength(2));
      expect((await repo.thread(1001)).candidates, hasLength(2));
      expect((await repo.search('示例')).limited, isTrue);
      expect((await repo.related(5001)).items.single.relation, '续集');
      expect((await repo.series([5001])).series[5001], hasLength(2));
      expect((await repo.subjectInfo(5001)).auto['name_cn'], '示例作品');
      final assign = await repo.assign([1001], [5001]);
      expect((assign.batch, assign.same.single.tid), (26, 1008));
      final rematch = await repo.rematch(1001);
      expect((rematch.score, rematch.limited), (0.9, true));
      expect((await repo.undo(26)).count, 2);
      expect((await repo.override(5001, {'name_cn': '示例作品'})).ok, isTrue);
      expect((await repo.best([1001])).ok, isNull, reason: 'no ok in its answer');
      // A JSON object dio decoded is read as its text is.
      final decoded = _Editor(answer: (_, _) => (status: 200, data: jsonDecode('{"batch":30}')));
      expect((await decoded.repo().best([1001])).batch, 30);
    });
  });

  group('C. a stale form hash', () {
    test('bad_request: the page asked again, sent once more with the new form hash', () async {
      var n = 0;
      final editor = _Editor(
        pages: [_sample('mod_page.html'), _pageWith('YYYYYYYY')],
        answer: (op, body) => n++ == 0
            ? (status: 400, data: '{"error":"bad_request"}')
            : (status: 200, data: '{"n":1,"batch":31,"sids":[]}'),
      );
      final result = await editor.repo().assign([1001], []);
      expect(result.batch, 31);
      expect(editor.gets, hasLength(2));
      expect(editor.posts.map((e) => e.$2['formhash']), ['XXXXXXXX', 'YYYYYYYY']);
      expect(editor.posts.map((e) => e.$2['tids']), ['1001', '1001']);
    });

    test('a second bad_request fails, without a third send', () async {
      final editor = _Editor(answer: (_, _) => (status: 400, data: '{"error":"bad_request"}'));
      await expectLater(editor.repo().exclude([1001]), _fails(BgmIndexFailure.badRequest, status: 400));
      expect(editor.posts, hasLength(2));
      expect(editor.gets, hasLength(2));
    });

    test('no configuration when asked again: no editor, nothing sent again', () async {
      final editor = _Editor(
        pages: [_sample('mod_page.html'), _sample('mod_denied.html')],
        answer: (_, _) => (status: 400, data: '{"error":"bad_request"}'),
      );
      await expectLater(editor.repo().thread(1001), _fails(BgmIndexFailure.notEditor));
      expect(editor.posts, hasLength(1));
    });

    test('a read is retried the same way', () async {
      var n = 0;
      final editor = _Editor(
        answer: (_, _) =>
            n++ == 0 ? (status: 400, data: '{"error":"bad_request"}') : (status: 200, data: '{"items":[]}'),
      );
      expect((await editor.repo().search('x')).items, isEmpty);
      expect(editor.posts, hasLength(2));
    });
  });

  group('D. failures', () {
    for (final (what, answer, kind, code) in <(String, BgmIndexHttp, BgmIndexFailure, String)>[
      ('busy', (status: 200, data: '{"error":"busy"}'), BgmIndexFailure.busy, 'busy'),
      ('bad_subject', (status: 200, data: '{"error":"bad_subject"}'), BgmIndexFailure.badSubject, 'bad_subject'),
      (
        'no_permission',
        (status: 403, data: '{"error":"no_permission"}'),
        BgmIndexFailure.noPermission,
        'no_permission',
      ),
      ('no_thread', (status: 403, data: '{"error":"no_thread"}'), BgmIndexFailure.noThread, 'no_thread'),
      ('no_subject', (status: 404, data: '{"error":"no_subject"}'), BgmIndexFailure.noSubject, 'no_subject'),
      ('bad_op', (status: 400, data: '{"error":"bad_op"}'), BgmIndexFailure.badOp, 'bad_op'),
      ('another code', (status: 200, data: '{"error":"later"}'), BgmIndexFailure.other, 'later'),
      ('a 500 page', (status: 500, data: '<html>error</html>'), BgmIndexFailure.unreadable, ''),
      ('a 200 page', (status: 200, data: _sample('mod_denied.html')), BgmIndexFailure.unreadable, ''),
      ('a JSON list', (status: 200, data: '[]'), BgmIndexFailure.unreadable, ''),
    ]) {
      test('$what: told, sent once', () async {
        final editor = _Editor(answer: (_, _) => answer);
        await expectLater(editor.repo().assign([1001], [5001]), _fails(kind, code: code, status: answer.status));
        expect(editor.posts, hasLength(1));
      });
    }

    test('bad_subject: whether Bangumi limited the plugin', () async {
      for (final limited in [true, false]) {
        final editor = _Editor(
          answer: (_, _) => (status: 200, data: jsonEncode({'error': 'bad_subject', 'limited': limited})),
        );
        await expectLater(
          editor.repo().assign([1001], [5001]),
          throwsA(
            isA<BgmIndexException>()
                .having((e) => e.kind, 'kind', BgmIndexFailure.badSubject)
                .having((e) => e.limited, 'limited', limited),
          ),
        );
      }
    });

    test('override of a subject the plugin does not have: 200 no_subject', () async {
      final editor = _Editor(answer: (_, _) => (status: 200, data: '{"error":"no_subject"}'));
      await expectLater(
        editor.repo().override(5009, {'name_cn': 'x'}),
        _fails(BgmIndexFailure.noSubject, code: 'no_subject', status: 200),
      );
    });

    test('a refresh that could not fetch the subject: ok false', () async {
      final editor = _Editor(answer: (_, _) => (status: 200, data: '{"ok":0,"limited":true}'));
      final result = await editor.repo().refresh(5009);
      expect(result.ok, isFalse);
      expect(result.limited, isTrue);
      final done = await _Editor(
        answer: (_, _) => (status: 200, data: '{"ok":1,"limited":false}'),
      ).repo().refresh(5001);
      expect((done.ok, done.limited), (true, false));
    });

    test('a write without an answer: outcome unknown, not sent again', () async {
      final editor = _Editor(answer: (_, _) => null);
      await expectLater(editor.repo().assign([1001], [5001]), _fails(BgmIndexFailure.outcomeUnknown, status: 0));
      await expectLater(editor.repo().undo(24), _fails(BgmIndexFailure.outcomeUnknown));
      expect(editor.posts, hasLength(2));
    });

    test('a read without an answer: no answer', () async {
      final editor = _Editor(answer: (_, _) => null);
      await expectLater(editor.repo().list(BgmIndexTab.unmatched), _fails(BgmIndexFailure.noAnswer));
      expect(editor.posts, hasLength(1));
    });

    test('the editor page without an answer', () async {
      final repo = BgmIndexRepository(
        currentUid: () => 1000,
        get: (_) async => null,
        post: (url, body) async => fail('not sent'),
      );
      await expectLater(repo.editorConf(), _fails(BgmIndexFailure.noAnswer));
      await expectLater(repo.best([1001]), _fails(BgmIndexFailure.noAnswer));
    });
  });

  group('E. the account', () {
    test('changed before a write: not sent', () async {
      final editor = _Editor();
      final repo = editor.repo();
      await repo.thread(1001);
      editor.uid = 1001;
      await expectLater(repo.exclude([1001]), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
    });

    test('changed while a write was out: dropped, not sent again', () async {
      late _Editor editor;
      editor = _Editor(
        answer: (_, _) {
          editor.uid = 0;
          return (status: 400, data: '{"error":"bad_request"}');
        },
      );
      await expectLater(editor.repo().confirm([1001]), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
    });

    // The plugin carried the write out, but for the account logged in when it was sent: its batch is not this
    // account's to show or undo. Answered 200, so only the check after the post can catch it (a `bad_request` would
    // be caught by the page asked again).
    test('changed while a write was out, answered 200: dropped', () async {
      late _Editor editor;
      editor = _Editor(
        answer: (_, _) {
          editor.uid = 1001;
          return (status: 200, data: '{"n":1,"batch":5}');
        },
      );
      await expectLater(editor.repo().exclude([1]), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
    });

    test('changed while a read was out, answered 200: dropped', () async {
      late _Editor editor;
      editor = _Editor(
        answer: (_, _) {
          editor.uid = 1001;
          return (status: 200, data: '{"total":0,"perpage":30,"rows":[],"counts":{}}');
        },
      );
      await expectLater(editor.repo().list(BgmIndexTab.unmatched), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
    });

    test('changed while the page was asked', () async {
      late BgmIndexRepository repo;
      var uid = 1000;
      repo = BgmIndexRepository(
        currentUid: () => uid,
        get: (_) async {
          uid = 1001;
          return (status: 200, data: _sample('mod_page.html'));
        },
        post: (url, body) async => fail('not sent'),
      );
      await expectLater(repo.thread(1001), throwsA(isA<IdentityChangedException>()));
    });
  });

  group('E. the change counter', () {
    test('a write the plugin carried out, or whose outcome is unknown, moves it; reads and refusals do not', () async {
      final answers = <BgmIndexHttp?>[
        (status: 200, data: '{"total":0,"perpage":30,"rows":[],"counts":{}}'),
        (status: 200, data: '{"n":1,"batch":7}'),
        (status: 200, data: '{"error":"busy"}'),
        (status: 403, data: '{"error":"no_permission"}'),
        null,
        (status: 502, data: '<html>bad gateway</html>'),
        (status: 200, data: '{"n":1,"skip":0}'),
      ];
      var i = 0;
      final repo = _Editor(answer: (_, _) => answers[i++]).repo();
      final changes = BgmIndexRepository.changes;
      final start = changes.value;

      await repo.list(BgmIndexTab.unmatched);
      expect(changes.value, start, reason: 'a read changes nothing');
      await repo.exclude([1001]);
      expect(changes.value, start + 1, reason: 'carried out');
      await expectLater(repo.exclude([1001]), _fails(BgmIndexFailure.busy));
      expect(changes.value, start + 1, reason: 'busy: the plugin refused, nothing changed');
      await expectLater(repo.exclude([1001]), _fails(BgmIndexFailure.noPermission));
      expect(changes.value, start + 1, reason: 'refused');
      await expectLater(repo.exclude([1001]), _fails(BgmIndexFailure.outcomeUnknown));
      expect(changes.value, start + 2, reason: 'no answer: it may have been carried out');
      await expectLater(repo.exclude([1001]), _fails(BgmIndexFailure.unreadable));
      expect(changes.value, start + 3, reason: 'an answer that is no JSON: it may have been carried out');
      await repo.undo(7);
      expect(changes.value, start + 4, reason: 'an undo carried out');
    });

    test('a refused form hash is no change; the write sent again with a fresh one is', () async {
      var n = 0;
      final repo = _Editor(
        pages: [_pageWith('AAAAAAAA'), _pageWith('BBBBBBBB')],
        answer: (_, _) =>
            n++ == 0 ? (status: 400, data: '{"error":"bad_request"}') : (status: 200, data: '{"batch":2}'),
      ).repo();
      final start = BgmIndexRepository.changes.value;
      await repo.exclude([1001]);
      expect(BgmIndexRepository.changes.value, start + 1);
    });
  });
}
