/// The transport of the Bangumi index plugin in the app (`BgmIndexRepository.network`), through the app's
/// [NetClientProvider] to a fake forum that records every request.
///
/// - The plugin tells its refusals by status with a JSON body (400 `bad_request`, 403 `no_permission`, 404
///   `forum_disabled`, 500): every such body reaches the repository, on a GET as on an `op`. Without it a stale form
///   hash would not be asked again, and a refusal would be told as an answer that cannot be read.
/// - An `op` is sent once (the single-attempt extra, no redirect followed), without the app API's write mode
///   (`tsdmapp=json`, which would change the forum's answer), and waited for past the plugin's own 120 s; a write
///   without an answer is not sent again.
/// - A GET keeps the text as it came, whatever its content type: a large wall is then decoded in another isolate.
///
/// Fake transport only, with the samples of test/data/bgmindex.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';

String _sample(String name) => File('test/data/bgmindex/$name').readAsStringSync();

/// An answer of the fake forum: the status and the text, sent as JSON unless `html`.
typedef _Answer = ({int status, String body, bool html});

_Answer _json(int status, String body) => (status: status, body: body, html: false);

_Answer _html(String body) => (status: 200, body: body, html: true);

/// A request the fake forum got: its options and, for a POST, its form.
typedef _Request = ({RequestOptions options, Map<String, String> form});

/// A forum answering the editor's page with the sample page, each `op` with what [op] gives (null: the connection
/// drops) and each read of the plugin with what [api] gives.
final class _Forum implements HttpClientAdapter {
  _Forum({_Answer? Function(String op, int n)? op, _Answer Function(Uri uri)? api})
    : op = op ?? ((_, _) => _json(200, '{"n":1,"batch":5}')),
      api = api ?? ((_) => _json(200, _sample('probe_member.json')));

  final _Answer? Function(String op, int n) op;
  final _Answer Function(Uri uri) api;
  final requests = <_Request>[];

  Iterable<_Request> get posts => requests.where((e) => e.options.method == 'POST');

  Iterable<_Request> get pages =>
      requests.where((e) => e.options.method == 'GET' && e.options.uri.queryParameters['id'] == 'bgmindex:mod');

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final bytes = <int>[];
    await requestStream?.forEach(bytes.addAll);
    final form = bytes.isEmpty ? const <String, String>{} : Uri.splitQueryString(utf8.decode(bytes));
    requests.add((options: options, form: form));
    final q = options.uri.queryParameters;
    final _Answer? answer;
    if (q['id'] == 'bgmindex:api') {
      answer = api(options.uri);
    } else if (q['op'] case final name?) {
      answer = op(name, posts.length);
    } else {
      answer = _html(_sample('mod_page.html'));
    }
    if (answer == null) {
      throw const SocketException('Connection reset by peer');
    }
    return ResponseBody.fromBytes(
      utf8.encode(answer.body),
      answer.status,
      headers: {
        Headers.contentTypeHeader: [if (answer.html) 'text/html; charset=utf-8' else 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

BgmIndexRepository _repo(_Forum forum) => BgmIndexRepository.network(
  NetClientProvider.buildNoCookie(
    dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
    cookie: CookieProvider.buildEmpty(),
  ),
  currentUid: () => 1000,
);

Matcher _fails(BgmIndexFailure kind, {String? code, int? status}) {
  var m = isA<BgmIndexException>().having((e) => e.kind, 'kind', kind);
  if (code != null) m = m.having((e) => e.code, 'code', code);
  if (status != null) m = m.having((e) => e.status, 'status', status);
  return throwsA(m);
}

/// An `op` as it must go out: once, without the app API's write mode, waited for past the plugin's own time.
void _expectSentOnce(_Request post) {
  final o = post.options;
  expect(o.extra[singleAttemptHttpRequestKey], isTrue, reason: 'no transport retry');
  expect(o.followRedirects, isFalse);
  expect(o.uri.toString(), isNot(contains(tsdmAppJsonQuery)));
  expect(o.uri.toString(), isNot(contains('tsdmapp')));
  expect(post.form.keys, isNot(contains('tsdmapp')));
  expect(o.receiveTimeout, BgmIndexRepository.modTimeout);
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    // The client's error handler tells pages of the outcome of a forum's request through it.
    getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
  });
  tearDownAll(getIt.reset);
  setUp(BgmIndexRepository.resetMemory);

  group('A. the ops', () {
    test('a write: sent once, as the plugin takes it', () async {
      final forum = _Forum();
      final result = await _repo(forum).exclude([1001, 1002]);
      expect(result.batch, 5);
      final post = forum.posts.single;
      expect(post.options.uri.queryParameters['op'], 'exclude');
      expect(post.form, {'tids': '1001,1002', 'formhash': 'XXXXXXXX'});
      _expectSentOnce(post);
    });

    test('400 bad_request reaches the repository: the page asked again, the op sent once more', () async {
      final forum = _Forum(
        op: (_, n) => n == 1 ? _json(400, '{"error":"bad_request"}') : _json(200, '{"n":1,"batch":5}'),
      );
      expect((await _repo(forum).confirm([1001])).batch, 5);
      expect(forum.posts, hasLength(2));
      expect(forum.pages, hasLength(2));
      forum.posts.forEach(_expectSentOnce);
    });

    test("the plugin's other refusals: their codes kept", () async {
      for (final (answer, kind, code) in [
        (_json(403, '{"error":"no_permission"}'), BgmIndexFailure.noPermission, 'no_permission'),
        (_json(403, '{"error":"no_thread"}'), BgmIndexFailure.noThread, 'no_thread'),
        (_json(400, '{"error":"bad_op"}'), BgmIndexFailure.badOp, 'bad_op'),
        (_json(500, '{"error":"db_error"}'), BgmIndexFailure.other, 'db_error'),
      ]) {
        BgmIndexRepository.resetMemory();
        final forum = _Forum(op: (_, _) => answer);
        await expectLater(_repo(forum).best([1001]), _fails(kind, code: code, status: answer.status));
        expect(forum.posts, hasLength(1));
      }
    });

    test('a read is sent the same way', () async {
      final forum = _Forum(op: (_, _) => _json(200, _sample('mod_thread.json')));
      await _repo(forum).thread(1001);
      _expectSentOnce(forum.posts.single);
    });

    test('a write without an answer: outcome unknown, sent once', () async {
      final forum = _Forum(op: (_, _) => null);
      await expectLater(_repo(forum).exclude([1001]), _fails(BgmIndexFailure.outcomeUnknown));
      expect(forum.posts, hasLength(1));
    });
  });

  group('B. the reads', () {
    test('a refusal with its body: 403 and 404 told as the plugin says', () async {
      final forum = _Forum(
        api: (uri) => uri.queryParameters['fid'] == '15'
            ? _json(403, '{"error":"no_permission","login":true}')
            : _json(404, '{"error":"forum_disabled"}'),
      );
      final repo = _repo(forum);
      final forbidden = (await repo.probe(15)) as BgmIndexForbidden;
      expect(forbidden.code, 'no_permission');
      expect(forbidden.login, isTrue);
      expect((await repo.wall(14) as BgmIndexWallUnavailable).access, isA<BgmIndexDisabled>());
      expect(await repo.subject(5009), isNull, reason: 'a 404 of a subject');
    });

    test('the text kept as it came, though sent as JSON: a large wall is decoded away from the UI', () async {
      final json = jsonDecode(_sample('list_editor.json')) as Map<String, dynamic>;
      final thread = (json['threads'] as List).first as Map<String, dynamic>;
      json['threads'] = [
        for (var i = 0; i < 1000; i++) {...thread, 'id': 2000 + i, 's': '示例帖子 $i'},
      ];
      final text = jsonEncode(json);
      expect(text.length, greaterThan(BgmIndexRepository.isolateThreshold));
      final forum = _Forum(api: (_) => _json(200, text));
      final result = await _repo(forum).wall(10);
      expect((result as BgmIndexWallLoaded).wall.threads, hasLength(1000));
      expect(BgmIndexRepository.wallsDecodedInIsolate, 1);
      final get = forum.requests.single.options;
      expect(get.responseType, ResponseType.plain);
      expect(get.uri.toString(), isNot(contains('tsdmapp')));
    });
  });
}
