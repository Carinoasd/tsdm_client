/// The details of a release and of an artist (`bgmmusic:api`, `do=release`, `do=artist`) through
/// `BgmMusicRepository`, and its transport in the app (`BgmMusicRepository.network`) through the app's
/// [NetClientProvider] to a fake forum that records every request.
///
/// - The details: null for the plugin's 404 `not_found` only; `BgmMusicException` for no answer, an answer that is
///   not the plugin's JSON (a 404 of something else included) and any other error; `IdentityChangedException` when
///   the account changed before or after the request.
/// - The transport: the plugin tells its refusals by status with a JSON body, and every such body reaches the
///   repository; the text is kept as it came, whatever its content type (a large wall is then decoded in another
///   isolate, and the probe's page is read as a text); nothing is sent twice, not even a request that got no answer.
///
/// Fake transports only, with the made-up samples of test/data/bgmmusic.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';

String _sample(String name) => File('test/data/bgmmusic/$name').readAsStringSync();

/// A repository over a transport answering each GET with what [answer] gives, its urls noted in [gets].
BgmMusicRepository _fake(
  FutureOr<BgmMusicHttp?> Function(String url) answer, {
  List<String>? gets,
  int? Function()? uid,
}) => BgmMusicRepository(
  currentUid: uid ?? () => 1000,
  get: (url) async {
    gets?.add(url);
    return answer(url);
  },
);

Matcher _fails(BgmMusicFailure kind, {String code = '', int? status}) {
  var m = isA<BgmMusicException>().having((e) => e.kind, 'kind', kind).having((e) => e.code, 'code', code);
  if (status != null) m = m.having((e) => e.status, 'status', status);
  return throwsA(m);
}

/// An answer of the fake forum: the status and the text, sent as JSON unless `html`.
typedef _Answer = ({int status, String body, bool html});

_Answer _json(int status, String body) => (status: status, body: body, html: false);

_Answer _html(String body) => (status: 200, body: body, html: true);

/// A forum answering each request with what [answer] gives for its uri (null: the connection drops).
final class _Forum implements HttpClientAdapter {
  _Forum(this.answer);

  final _Answer? Function(Uri uri) answer;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    requests.add(options);
    final a = answer(options.uri);
    if (a == null) {
      throw const SocketException('Connection reset by peer');
    }
    return ResponseBody.fromBytes(
      utf8.encode(a.body),
      a.status,
      headers: {
        Headers.contentTypeHeader: [if (a.html) 'text/html; charset=utf-8' else 'application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The url of a request the forum got, without `mobile=no`: the app's client adds it to every request of the forum
/// (the desktop layout), and the plugin ignores it.
String _sent(RequestOptions options) {
  final url = options.uri.toString();
  expect(url, endsWith('&mobile=no'));
  return url.substring(0, url.length - '&mobile=no'.length);
}

BgmMusicRepository _network(_Forum forum, {int? Function()? uid}) => BgmMusicRepository.network(
  NetClientProvider.buildNoCookie(
    dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
    cookie: CookieProvider.buildEmpty(),
  ),
  currentUid: uid ?? () => 1000,
);

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    // The client's error handler tells pages of the outcome of a forum's request through it.
    getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
  });
  tearDownAll(getIt.reset);
  setUp(BgmMusicRepository.resetMemory);

  group("A. a release's details", () {
    test('the details, asked once on the read endpoint', () async {
      final gets = <String>[];
      final d = (await _fake((_) => (status: 200, data: _sample('release.json')), gets: gets).release(7002))!;
      expect(gets, ['$bgmMusicApiUrl&do=release&sid=7002']);
      expect(gets.single, isNot(contains('tsdmapp')));
      expect(d.id, 7002);
      expect(d.tracks, hasLength(4));
      expect(d.credits.keys, ['艺术家', '作曲', '作词', '编曲']);
      expect(d.stores, hasLength(7));
    });

    test('a ten-digit id goes out whole; a JSON object dio decoded is read too', () async {
      final gets = <String>[];
      final json = jsonDecode(_sample('release_ototoy.json'));
      final d = (await _fake((_) => (status: 200, data: json), gets: gets).release(3000000001))!;
      expect(gets, ['$bgmMusicApiUrl&do=release&sid=3000000001']);
      expect(d.id, 3000000001);
      expect(d.tracks, hasLength(2));
      expect(d.credits['艺术家']!.single.id, 3000000002);
      expect(d.stores['ototoy']!.trackNames, hasLength(2));
    });

    test('the id asked when the answer has none', () async {
      final d = (await _fake((_) => (status: 200, data: '{"summary":"x"}')).release(7009))!;
      expect((d.id, d.summary), (7009, 'x'));
    });

    test('404 not_found: no such release, null; asked once', () async {
      final gets = <String>[];
      expect(await _fake((_) => (status: 404, data: '{"error":"not_found"}'), gets: gets).release(7999), isNull);
      expect(gets, hasLength(1));
    });

    test('no answer: told, not asked again', () async {
      final gets = <String>[];
      await expectLater(_fake((_) => null, gets: gets).release(7002), _fails(BgmMusicFailure.noAnswer, status: 0));
      expect(gets, hasLength(1));
    });

    test("an answer that is not the plugin's JSON: unreadable with its status, a 404 included", () async {
      for (final answer in <BgmMusicHttp>[
        (status: 200, data: _sample('plugin_missing.xml')),
        (status: 200, data: '<html>站点维护中</html>'),
        (status: 200, data: '[]'),
        (status: 200, data: ''),
        (status: 200, data: null),
        (status: 404, data: '<html>404 Not Found</html>'),
        (status: 404, data: null),
        (status: 502, data: '<html>Bad Gateway</html>'),
        (status: 0, data: null),
      ]) {
        final gets = <String>[];
        await expectLater(
          _fake((_) => answer, gets: gets).release(7002),
          _fails(BgmMusicFailure.unreadable, status: answer.status),
          reason: '$answer',
        );
        expect(gets, hasLength(1));
      }
    });

    test('another error: its code and status', () async {
      for (final (status, body, code) in [
        (400, '{"error":"bad_request"}', 'bad_request'),
        (403, '{"error":"no_permission"}', 'no_permission'),
        (500, '{"error":"db_error"}', 'db_error'),
        (500, '{}', ''),
        (404, '{"error":"forum_disabled"}', 'forum_disabled'),
        (404, '{}', ''),
        (200, '{"error":"not_found"}', 'not_found'),
        (200, '{"error":"busy"}', 'busy'),
      ]) {
        final gets = <String>[];
        await expectLater(
          _fake((_) => (status: status, data: body), gets: gets).release(7002),
          _fails(BgmMusicFailure.other, code: code, status: status),
          reason: '$status $body',
        );
        expect(gets, hasLength(1));
      }
    });

    test('the account changed before the request: nothing sent; after it: the answer dropped', () async {
      int? uid = 1000;
      final gets = <String>[];
      final repo = _fake(
        (_) {
          uid = 1001;
          return (status: 200, data: _sample('release.json'));
        },
        gets: gets,
        uid: () => uid,
      );
      await expectLater(repo.release(7002), throwsA(isA<IdentityChangedException>()));
      expect(gets, hasLength(1));
      await expectLater(repo.release(7002), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.artist(9001), throwsA(isA<IdentityChangedException>()));
      expect(gets, hasLength(1), reason: 'not sent for another account');
    });

    test('the account changed while a failure was out: the account change is what is told', () async {
      int? uid = 1000;
      final repo = _fake((_) {
        uid = null;
        return null;
      }, uid: () => uid);
      await expectLater(repo.release(7002), throwsA(isA<IdentityChangedException>()));
    });
  });

  group("B. an artist's details", () {
    test('the summary, asked once on the read endpoint', () async {
      final gets = <String>[];
      final d = (await _fake((_) => (status: 200, data: _sample('artist.json')), gets: gets).artist(9001))!;
      expect(gets, ['$bgmMusicApiUrl&do=artist&aid=9001']);
      expect(d.id, 9001);
      expect(d.summary, startsWith('示例歌手'));
    });

    test('a ten-digit id; the id asked when the answer has none', () async {
      final gets = <String>[];
      final d = (await _fake((_) => (status: 200, data: '{"summary":""}'), gets: gets).artist(3000000002))!;
      expect(gets, ['$bgmMusicApiUrl&do=artist&aid=3000000002']);
      expect((d.id, d.summary), (3000000002, ''));
    });

    test('404 not_found is null; the failures as for a release', () async {
      expect(await _fake((_) => (status: 404, data: '{"error":"not_found"}')).artist(9999), isNull);
      await expectLater(_fake((_) => null).artist(9001), _fails(BgmMusicFailure.noAnswer));
      await expectLater(
        _fake((_) => (status: 404, data: '<html></html>')).artist(9001),
        _fails(BgmMusicFailure.unreadable, status: 404),
      );
      await expectLater(
        _fake((_) => (status: 500, data: '{"error":"db_error"}')).artist(9001),
        _fails(BgmMusicFailure.other, code: 'db_error', status: 500),
      );
    });

    test('a failure says what it is', () {
      expect(
        const BgmMusicException(BgmMusicFailure.other, code: 'db_error', status: 500).toString(),
        'BgmMusicException(other, db_error, 500)',
      );
    });
  });

  group('C. the transport of the app', () {
    test('the details: the urls on the forum, the text kept as it came though sent as JSON', () async {
      final forum = _Forum(
        (uri) => _json(200, _sample(uri.queryParameters['do'] == 'artist' ? 'artist.json' : 'release.json')),
      );
      final repo = _network(forum);
      expect((await repo.release(7002))!.tracks, hasLength(4));
      expect((await repo.artist(9001))!.id, 9001);
      expect(forum.requests.map(_sent), [
        '$baseUrl/plugin.php?id=bgmmusic:api&do=release&sid=7002',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=artist&aid=9001',
      ]);
      for (final get in forum.requests) {
        expect(get.method, 'GET');
        expect(get.responseType, ResponseType.plain);
        expect(get.uri.toString(), isNot(contains('tsdmapp')));
      }
    });

    test('statuses are answers: 404 not_found is null, the other refusals keep their codes', () async {
      final forum = _Forum(
        (uri) => switch (uri.queryParameters['sid']) {
          '7999' => _json(404, '{"error":"not_found"}'),
          '7998' => _json(400, '{"error":"bad_request"}'),
          '7997' => _json(500, '{"error":"db_error"}'),
          _ => (status: 404, body: '<html>404 Not Found</html>', html: true),
        },
      );
      final repo = _network(forum);
      expect(await repo.release(7999), isNull);
      await expectLater(repo.release(7998), _fails(BgmMusicFailure.other, code: 'bad_request', status: 400));
      await expectLater(repo.release(7997), _fails(BgmMusicFailure.other, code: 'db_error', status: 500));
      await expectLater(repo.release(7996), _fails(BgmMusicFailure.unreadable, status: 404));
      expect(forum.requests, hasLength(4), reason: 'each asked once');
    });

    test("the wall's refusals reach the repository with their bodies", () async {
      final forum = _Forum(
        (uri) => switch (uri.queryParameters['fid']) {
          '11' => _json(404, '{"error":"forum_disabled"}'),
          '20' => _json(403, '{"error":"forum_not_found","login":false}'),
          '21' => _json(403, '{"error":"no_permission","login":true}'),
          _ => _html(_sample('plugin_missing.xml')),
        },
      );
      final repo = _network(forum);
      expect(((await repo.wall(fid: 11) as BgmMusicWallUnavailable).access as BgmMusicDisabled).code, 'forum_disabled');
      expect(
        ((await repo.wall(fid: 20) as BgmMusicWallUnavailable).access as BgmMusicDisabled).code,
        'forum_not_found',
      );
      final forbidden = (await repo.wall(fid: 21) as BgmMusicWallUnavailable).access as BgmMusicForbidden;
      expect((forbidden.code, forbidden.login), ('no_permission', true));
      expect((await repo.wall() as BgmMusicWallUnavailable).access, isA<BgmMusicPluginAbsent>());
      expect(forum.requests.map(_sent), [
        '$baseUrl/plugin.php?id=bgmmusic:api&do=list&fid=11',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=list&fid=20',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=list&fid=21',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=list',
      ]);
    });

    test('a large wall sent as JSON stays a text: decoded away from the UI', () async {
      final json = jsonDecode(_sample('list_member.json')) as Map<String, dynamic>;
      final thread = (json['threads'] as List).first as Map<String, dynamic>;
      json['threads'] = [
        for (var i = 0; i < 1000; i++) {...thread, 'id': 2000 + i, 's': '示例帖子 $i'},
      ];
      final text = jsonEncode(json);
      expect(text.length, greaterThan(BgmMusicRepository.isolateThreshold));
      final forum = _Forum((_) => _json(200, text));
      final result = await _network(forum).wall(fid: 20);
      final wall = (result as BgmMusicWallLoaded).wall;
      expect(wall.threads, hasLength(1000));
      expect(wall.releases[3000000001]!.id, 3000000001);
      expect(BgmMusicRepository.wallsDecodedInIsolate, 1);
      expect(forum.requests.single.responseType, ResponseType.plain);
    });

    test("the probe: the page's url, its text read whatever the forum calls it", () async {
      final forum = _Forum(
        (uri) => switch (uri.queryParameters['fid']) {
          '21' => _html(_sample('probe_board.html')),
          '11' => (status: 200, body: _sample('probe_other.xml'), html: true),
          _ => (status: 503, body: '<html>Service Unavailable</html>', html: true),
        },
      );
      final repo = _network(forum);
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(await repo.probe(11), isA<BgmMusicDisabled>());
      expect(await repo.probe(12), isA<BgmMusicUnanswered>(), reason: 'an error status is no answer');
      expect(forum.requests.map(_sent), [
        '$baseUrl/plugin.php?id=bgmmusic&fid=21&embed=1&frame=app&inajax=1',
        '$baseUrl/plugin.php?id=bgmmusic&fid=11&embed=1&frame=app&inajax=1',
        '$baseUrl/plugin.php?id=bgmmusic&fid=12&embed=1&frame=app&inajax=1',
      ]);
    });

    test('no answer: told by each read, and nothing sent twice', () async {
      final forum = _Forum((_) => null);
      final repo = _network(forum);
      await expectLater(repo.release(7002), _fails(BgmMusicFailure.noAnswer));
      await expectLater(repo.artist(9001), _fails(BgmMusicFailure.noAnswer));
      expect((await repo.wall(fid: 21) as BgmMusicWallUnavailable).access, isA<BgmMusicUnanswered>());
      expect(await repo.probe(21), isA<BgmMusicUnanswered>());
      expect(forum.requests.map(_sent), [
        '$baseUrl/plugin.php?id=bgmmusic:api&do=release&sid=7002',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=artist&aid=9001',
        '$baseUrl/plugin.php?id=bgmmusic:api&do=list&fid=21',
        '$baseUrl/plugin.php?id=bgmmusic&fid=21&embed=1&frame=app&inajax=1',
      ]);
    });

    test('bound to its account through the factory too', () async {
      int? uid = 1000;
      final forum = _Forum((_) => _json(200, _sample('artist.json')));
      final repo = _network(forum, uid: () => uid);
      expect(repo.ownerUid, 1000);
      uid = 1001;
      await expectLater(repo.artist(9001), throwsA(isA<IdentityChangedException>()));
      expect(forum.requests, isEmpty);
    });
  });
}
